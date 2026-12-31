import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';

import '../data/backup.dart';
import '../data/database.dart';
import 'cloud_api.dart';

enum SyncStatus {
  /// 沒登入或沒設定雲端
  off,

  /// 已同步，或沒有需要同步的東西
  idle,

  /// 正在同步
  syncing,

  /// 這台裝置和雲端都有修改，需要使用者決定要留哪一份
  conflict,

  /// 發生錯誤（例如沒有網路），之後會再試
  error,
}

enum SyncOutcome { nothingToDo, uploaded, downloaded, conflict, failed }

/// 雲端同步：每個使用者在雲端有一份完整資料（和完整備份同樣格式）。
///
/// 判斷方式：記住「上次同步時的雲端版本」和「上次同步時資料的雜湊值」。
///   - 雲端版本沒變、這台有改 → 上傳
///   - 雲端版本變了、這台沒改 → 下載
///   - 兩邊都改了 → 衝突，讓使用者選
/// 上傳時雲端會再檢查一次版本，所以兩台裝置同時上傳也不會互相蓋掉。
class SyncService extends ChangeNotifier {
  SyncService({
    required this.db,
    required this.api,
    this.deviceName,
    this.debounce = const Duration(seconds: 4),
  });

  final AppDatabase db;
  final CloudApi api;
  final String? deviceName;
  final Duration debounce;

  static const versionKey = 'cloud_version';
  static const hashKey = 'cloud_hash';
  static const userKey = 'cloud_user';
  static const syncedAtKey = 'cloud_synced_at';

  SyncStatus _status = SyncStatus.off;
  SyncStatus get status => _status;

  String? _error;
  String? get error => _error;

  RemoteSnapshot? _conflictRemote;

  /// 衝突時雲端那一份的資訊（給畫面顯示「另一台裝置在何時修改」）
  RemoteSnapshot? get conflictRemote => _conflictRemote;

  DateTime? _lastSyncedAt;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  StreamSubscription<Object?>? _sub;
  Timer? _timer;
  bool _running = false;
  bool _again = false;

  BackupService get _backup => BackupService(db);

  void _set(SyncStatus s, {String? error}) {
    _status = s;
    _error = error;
    notifyListeners();
  }

  /// 開始自動同步：資料有變動後幾秒自動上傳
  Future<void> start() async {
    _lastSyncedAt =
        DateTime.tryParse(await db.getSetting(syncedAtKey) ?? '');
    _sub ??= db
        .tableUpdates(TableUpdateQuery.onAllTables([
          db.accounts,
          db.categories,
          db.entries,
          db.transfers,
          db.debts,
          db.recurrings,
        ]))
        .listen((_) => _schedule());
    if (_status == SyncStatus.off) _set(SyncStatus.idle);
  }

  /// 停止自動同步（登出時）
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _timer?.cancel();
    _conflictRemote = null;
    _set(SyncStatus.off);
  }

  void _schedule() {
    if (_status == SyncStatus.off || _status == SyncStatus.conflict) return;
    _timer?.cancel();
    _timer = Timer(debounce, sync);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    super.dispose();
  }

  // ───────── 雜湊：判斷資料有沒有變 ─────────

  Future<(Map<String, dynamic>, String)> _localPayload() async {
    final data = (await _backup.exportData()).cast<String, dynamic>();
    return (data, await _hashOf(data));
  }

  /// 資料內容的雜湊值。先把 key 排序，因為雲端資料庫（jsonb）不保留 key 的順序。
  Future<String> _hashOf(Map<String, dynamic> data) async {
    final digest =
        await Sha256().hash(utf8.encode(jsonEncode(canonicalJson(data))));
    return base64Encode(digest.bytes);
  }

  Future<void> _remember(int version, String hash) async {
    final now = DateTime.now();
    await db.setSetting(versionKey, '$version');
    await db.setSetting(hashKey, hash);
    await db.setSetting(userKey, api.userId);
    await db.setSetting(syncedAtKey, now.toIso8601String());
    _lastSyncedAt = now;
  }

  /// 清掉這台裝置的同步記錄（登出時）
  Future<void> forget() async {
    for (final k in [versionKey, hashKey, userKey, syncedAtKey]) {
      await db.setSetting(k, null);
    }
    _lastSyncedAt = null;
  }

  // ───────── 同步 ─────────

  /// 跟雲端比對並同步。可以隨時呼叫（啟動、回到 App、資料變動後、手動）。
  Future<SyncOutcome> sync() async {
    if (api.userId == null) {
      _set(SyncStatus.off);
      return SyncOutcome.nothingToDo;
    }
    if (_running) {
      _again = true;
      return SyncOutcome.nothingToDo;
    }
    _running = true;
    _set(SyncStatus.syncing);
    try {
      final outcome = await _syncOnce();
      if (outcome != SyncOutcome.conflict) _set(SyncStatus.idle);
      return outcome;
    } catch (e) {
      _set(SyncStatus.error, error: '$e');
      return SyncOutcome.failed;
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        if (_status == SyncStatus.idle) unawaited(sync());
      }
    }
  }

  Future<SyncOutcome> _syncOnce() async {
    final remote = await api.fetchSnapshot();
    final (local, localHash) = await _localPayload();

    final sameUser = await db.getSetting(userKey) == api.userId;
    final baseVersion =
        sameUser ? int.tryParse(await db.getSetting(versionKey) ?? '') ?? 0 : 0;
    final baseHash = sameUser ? await db.getSetting(hashKey) : null;
    final localChanged = localHash != baseHash;
    final localEmpty = await _isLocalEmpty();

    // 雲端還沒有資料：上傳這台的
    if (remote == null) {
      return await _upload(local, localHash, expected: 0);
    }

    // 換裝置第一次登入（這台沒資料）：直接下載
    if (localEmpty && (!sameUser || !localChanged)) {
      await _apply(remote);
      return SyncOutcome.downloaded;
    }

    if (sameUser && remote.version == baseVersion) {
      if (!localChanged) return SyncOutcome.nothingToDo;
      return await _upload(local, localHash, expected: baseVersion);
    }

    // 雲端被別的裝置改過
    if (sameUser && !localChanged) {
      await _apply(remote);
      return SyncOutcome.downloaded;
    }

    // 兩邊內容其實一樣（例如兩台都還原了同一份備份）
    if (await _hashOf(remote.data) == localHash) {
      await _remember(remote.version, localHash);
      return SyncOutcome.nothingToDo;
    }

    _conflictRemote = remote;
    _set(SyncStatus.conflict);
    return SyncOutcome.conflict;
  }

  Future<bool> _isLocalEmpty() async =>
      await db.countEntries() == 0 &&
      (await db.select(db.transfers).get()).isEmpty &&
      (await db.select(db.debts).get()).isEmpty;

  Future<SyncOutcome> _upload(Map<String, dynamic> local, String hash,
      {required int expected}) async {
    final r = await api.saveSnapshot(
      expectedVersion: expected,
      data: local,
      schemaVersion: db.schemaVersion,
      entryCount: await db.countEntries(),
      device: deviceName,
    );
    if (r.ok) {
      await _remember(r.version, hash);
      return SyncOutcome.uploaded;
    }
    // 在比對和上傳之間，雲端剛好被別的裝置更新：重新判斷一次
    final remote = await api.fetchSnapshot();
    if (remote != null && await _hashOf(remote.data) == hash) {
      await _remember(remote.version, hash);
      return SyncOutcome.nothingToDo;
    }
    _conflictRemote = remote;
    _set(SyncStatus.conflict);
    return SyncOutcome.conflict;
  }

  /// 用雲端資料取代這台裝置的資料
  Future<void> _apply(RemoteSnapshot remote) async {
    final data = await _backup.parseBackup(jsonEncode(remote.data));
    await _backup.restore(data);
    final (_, hash) = await _localPayload();
    await _remember(remote.version, hash);
    _conflictRemote = null;
  }

  // ───────── 解決衝突 ─────────

  /// 衝突時：使用雲端的資料（這台的修改會被取代）
  Future<void> resolveUseCloud() async {
    _set(SyncStatus.syncing);
    try {
      final remote = await api.fetchSnapshot();
      if (remote != null) await _apply(remote);
      _set(SyncStatus.idle);
    } catch (e) {
      _set(SyncStatus.conflict, error: '$e');
    }
  }

  /// 衝突時：用這台裝置的資料覆蓋雲端
  Future<void> resolveKeepLocal() async {
    _set(SyncStatus.syncing);
    try {
      final remote = await api.fetchSnapshot();
      final (local, hash) = await _localPayload();
      final r = await api.saveSnapshot(
        expectedVersion: remote?.version ?? 0,
        data: local,
        schemaVersion: db.schemaVersion,
        entryCount: await db.countEntries(),
        device: deviceName,
      );
      if (!r.ok) {
        // 剛好又被改了，再比一次
        _set(SyncStatus.idle);
        await sync();
        return;
      }
      await _remember(r.version, hash);
      _conflictRemote = null;
      _set(SyncStatus.idle);
    } catch (e) {
      _set(SyncStatus.conflict, error: '$e');
    }
  }
}

/// 把 Map 的 key 依字母排序（遞迴），讓內容相同的資料產生相同的 JSON
Object? canonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: canonicalJson(value[k])};
  }
  if (value is List) return [for (final v in value) canonicalJson(v)];
  if (value is double && value == value.roundToDouble()) return value.toInt();
  return value;
}
