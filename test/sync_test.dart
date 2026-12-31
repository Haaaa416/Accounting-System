import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/cloud/cloud_api.dart';
import 'package:ledger/cloud/sync_service.dart';
import 'package:ledger/data/database.dart';

/// 假的雲端：行為跟 supabase 的 save_snapshot() 一樣（版本對不上就拒絕）。
/// 存進去的資料會把 key 順序打亂，模擬 PostgreSQL jsonb 不保留順序。
class FakeCloud implements CloudApi {
  FakeCloud(this.userId);

  @override
  String? userId;

  RemoteSnapshot? stored;
  int saveCalls = 0;

  @override
  Future<RemoteSnapshot?> fetchSnapshot() async {
    final s = stored;
    if (s == null) return null;
    return RemoteSnapshot(
      version: s.version,
      data: (jsonDecode(jsonEncode(s.data)) as Map).cast<String, dynamic>(),
      updatedAt: s.updatedAt,
      device: s.device,
    );
  }

  @override
  Future<SaveResult> saveSnapshot({
    required int expectedVersion,
    required Map<String, dynamic> data,
    required int schemaVersion,
    required int entryCount,
    String? device,
  }) async {
    saveCalls++;
    final current = stored?.version ?? 0;
    if (current != expectedVersion) {
      return SaveResult(ok: false, version: current);
    }
    stored = RemoteSnapshot(
      version: current + 1,
      data: _reverseKeys(jsonDecode(jsonEncode(data))) as Map<String, dynamic>,
      updatedAt: DateTime.now(),
      device: device,
    );
    return SaveResult(ok: true, version: current + 1);
  }

  static Object? _reverseKeys(Object? v) {
    if (v is Map) {
      final keys = v.keys.toList().reversed;
      return <String, dynamic>{for (final k in keys) '$k': _reverseKeys(v[k])};
    }
    if (v is List) return [for (final x in v) _reverseKeys(x)];
    return v;
  }
}

class Device {
  Device(FakeCloud cloud, String name)
      : db = AppDatabase(NativeDatabase.memory()) {
    sync = SyncService(db: db, api: cloud, deviceName: name);
  }

  final AppDatabase db;
  late final SyncService sync;

  Future<void> spend(int amount, {String? note}) => db.addEntry(
        EntriesCompanion.insert(
          amount: amount,
          categoryId: 1,
          date: DateTime(2026, 1, 1, 12),
          accountId: const Value(1),
          note: Value(note),
        ),
      );

  Future<List<int>> amounts() async =>
      (await db.getAllEntries()).map((v) => v.entry.amount).toList()..sort();

  Future<void> close() => db.close();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late FakeCloud cloud;
  late Device phone;
  late Device laptop;

  setUp(() {
    cloud = FakeCloud('user-1');
    phone = Device(cloud, 'phone');
    laptop = Device(cloud, 'laptop');
  });

  tearDown(() async {
    await phone.close();
    await laptop.close();
  });

  test('雲端沒有資料時，第一次同步會上傳；再同步不會重複上傳', () async {
    await phone.spend(100);
    expect(await phone.sync.sync(), SyncOutcome.uploaded);
    expect(cloud.stored!.version, 1);
    expect(await phone.sync.sync(), SyncOutcome.nothingToDo);
    expect(cloud.saveCalls, 1);
  });

  test('新裝置登入會直接下載雲端資料', () async {
    await phone.spend(100);
    await phone.spend(250);
    await phone.sync.sync();

    expect(await laptop.sync.sync(), SyncOutcome.downloaded);
    expect(await laptop.amounts(), [100, 250]);
    // 下載之後不需要再上傳（jsonb 打亂 key 順序也不影響判斷）
    expect(await laptop.sync.sync(), SyncOutcome.nothingToDo);
  });

  test('一台修改後上傳，另一台沒改過會自動下載', () async {
    await phone.spend(100);
    await phone.sync.sync();
    await laptop.sync.sync();

    await phone.spend(60);
    expect(await phone.sync.sync(), SyncOutcome.uploaded);
    expect(await laptop.sync.sync(), SyncOutcome.downloaded);
    expect(await laptop.amounts(), [60, 100]);
  });

  test('兩台都改了會變成衝突，不會互相覆蓋', () async {
    await phone.spend(100);
    await phone.sync.sync();
    await laptop.sync.sync();

    await phone.spend(1);
    await laptop.spend(2);
    expect(await phone.sync.sync(), SyncOutcome.uploaded);
    expect(await laptop.sync.sync(), SyncOutcome.conflict);
    expect(laptop.sync.status, SyncStatus.conflict);
    expect(laptop.sync.conflictRemote?.device, 'phone');

    // 雲端還是手機那一份
    expect(await laptop.amounts(), [2, 100]);
    expect(cloud.stored!.version, 2);
  });

  test('衝突時選「用這台的」：雲端改成這台的資料，另一台再同步會下載', () async {
    await phone.spend(100);
    await phone.sync.sync();
    await laptop.sync.sync();
    await phone.spend(1);
    await laptop.spend(2);
    await phone.sync.sync();
    await laptop.sync.sync();

    await laptop.sync.resolveKeepLocal();
    expect(laptop.sync.status, SyncStatus.idle);
    expect(cloud.stored!.version, 3);

    expect(await phone.sync.sync(), SyncOutcome.downloaded);
    expect(await phone.amounts(), [2, 100]);
  });

  test('衝突時選「用雲端的」：這台的修改被雲端取代', () async {
    await phone.spend(100);
    await phone.sync.sync();
    await laptop.sync.sync();
    await phone.spend(1);
    await laptop.spend(2);
    await phone.sync.sync();
    await laptop.sync.sync();

    await laptop.sync.resolveUseCloud();
    expect(laptop.sync.status, SyncStatus.idle);
    expect(await laptop.amounts(), [1, 100]);
    expect(await laptop.sync.sync(), SyncOutcome.nothingToDo);
  });

  test('別人在已經有資料的裝置上登入：不會自動蓋掉任何一邊', () async {
    // 雲端是 user-1 的資料
    await phone.spend(100);
    await phone.sync.sync();

    // laptop 原本是 user-2 用的，有自己的資料
    final otherCloud = FakeCloud('user-2');
    final shared = Device(otherCloud, 'shared');
    addTearDown(shared.close);
    await shared.spend(999);
    await shared.sync.sync();

    // 改用 user-1 登入同一台 → 應該要問使用者
    final asUser1 = SyncService(db: shared.db, api: cloud, deviceName: 'shared');
    expect(await asUser1.sync(), SyncOutcome.conflict);
    expect(await shared.amounts(), [999]);
    expect(cloud.stored!.version, 1);
  });

  test('沒登入時不會同步', () async {
    cloud.userId = null;
    await phone.spend(100);
    expect(await phone.sync.sync(), SyncOutcome.nothingToDo);
    expect(phone.sync.status, SyncStatus.off);
    expect(cloud.saveCalls, 0);
  });

  test('canonicalJson：key 順序不同但內容相同，會得到相同的 JSON', () {
    final a = canonicalJson({
      'b': 1,
      'a': {'d': 2, 'c': [3, {'z': 1, 'y': 2}]},
    });
    final b = canonicalJson({
      'a': {'c': [3, {'y': 2, 'z': 1}], 'd': 2},
      'b': 1,
    });
    expect(jsonEncode(a), jsonEncode(b));
    expect(jsonEncode(a), '{"a":{"c":[3,{"y":2,"z":1}],"d":2},"b":1}');
  });
}
