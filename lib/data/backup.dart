import 'dart:convert';

import 'package:drift/drift.dart' show Value;

import '../utils/format.dart';
import 'crypto.dart';
import 'database.dart';

/// 解析後、還沒寫進資料庫的備份內容
class BackupData {
  BackupData({
    required this.schemaVersion,
    required this.exportedAt,
    required this.accounts,
    required this.categories,
    required this.entries,
    required this.transfers,
    required this.debts,
    required this.recurrings,
    required this.settings,
  });

  final int schemaVersion;
  final DateTime? exportedAt;
  final List<Account> accounts;
  final List<TxCategory> categories;
  final List<Entry> entries;
  final List<Transfer> transfers;
  final List<Debt> debts;
  final List<Recurring> recurrings;
  final List<Setting> settings;

  String get summary => '${accounts.length} 個帳戶、${categories.length} 個分類、'
      '${entries.length} 筆收支、${transfers.length} 筆轉帳、'
      '${debts.length} 筆欠款、${recurrings.length} 個固定收支';
}

/// CSV 匯出／匯入（收支與轉帳）與 JSON 完整備份／還原
class BackupService {
  BackupService(this.db);

  final AppDatabase db;

  static const lastBackupKey = 'last_backup_at';

  /// 只屬於這台裝置、不應該放進備份或同步的設定
  static bool isDeviceLocalSetting(String key) =>
      key == lastBackupKey ||
      key.startsWith('backup_') ||
      key.startsWith('cloud_');

  // ───────── CSV ─────────

  static const _hDate = '日期';
  static const _hType = '類型';
  static const _hAmount = '金額';
  static const _hCategory = '分類';
  static const _hAccount = '帳戶';
  static const _hToAccount = '轉入帳戶';
  static const _hNote = '備註';
  static const _csvHeader = [
    _hDate, _hType, _hAmount, _hCategory, _hAccount, _hToAccount, _hNote, //
  ];

  /// 匯出所有收支與轉帳，舊到新排序。開頭加 BOM，Excel 開啟中文才不會亂碼。
  Future<String> exportCsv() async {
    final entries = await db.getAllEntries();
    final transfers = await db.watchAllTransfers().first;

    final rows = <(DateTime, List<String>)>[
      for (final v in entries)
        (
          v.entry.date,
          [
            formatIsoDate(v.entry.date),
            v.isIncome ? '收入' : '支出',
            v.entry.amount.toString(),
            v.category.name,
            v.account?.name ?? '',
            '',
            v.entry.note ?? '',
          ]
        ),
      for (final t in transfers)
        (
          t.transfer.date,
          [
            formatIsoDate(t.transfer.date),
            '轉帳',
            t.transfer.amount.toString(),
            '',
            t.from.name,
            t.to.name,
            t.transfer.note ?? '',
          ]
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    final lines = [csvLine(_csvHeader), for (final r in rows) csvLine(r.$2)];
    return '\uFEFF${lines.join('\r\n')}\r\n';
  }

  /// 匯入 CSV（格式同匯出；也接受舊版沒有「轉入帳戶」欄位的檔案）。
  /// 找不到的分類和帳戶會自動建立。
  /// 跟資料庫裡已經有的紀錄完全相同的列會略過，所以同一個檔案重複匯入不會變兩倍。
  Future<({int imported, int skipped})> importCsv(String text) async {
    var rows = parseCsv(text);
    if (rows.isEmpty) return (imported: 0, skipped: 0);

    // 依標題找欄位；沒有標題就用舊版的欄位順序
    var col = <String, int>{
      _hDate: 0, _hType: 1, _hAmount: 2, _hCategory: 3, _hAccount: 4, //
      _hNote: 5,
    };
    if (rows.first.isNotEmpty && rows.first.first.trim() == _hDate) {
      col = {
        for (var i = 0; i < rows.first.length; i++) rows.first[i].trim(): i,
      };
      rows = rows.sublist(1);
    }
    String cell(List<String> r, String name) {
      final i = col[name];
      return (i == null || i >= r.length) ? '' : r[i].trim();
    }

    final cats = await (db.select(db.categories)).get();
    final accs = await (db.select(db.accounts)).get();
    final catIds = {for (final c in cats) '${c.isIncome}|${c.name}': c.id};
    final accIds = {for (final a in accs) a.name: a.id};

    // 現有紀錄的「指紋」計數，用來略過重複匯入
    final existing = <String, int>{};
    void count(String key) => existing[key] = (existing[key] ?? 0) + 1;
    for (final e in await db.select(db.entries).get()) {
      count(_entryKey(e.date, e.amount, e.categoryId, e.accountId, e.note));
    }
    for (final t in await db.select(db.transfers).get()) {
      count(_transferKey(
          t.date, t.amount, t.fromAccountId, t.toAccountId, t.note));
    }
    bool seen(String key) {
      final n = existing[key] ?? 0;
      if (n == 0) return false;
      existing[key] = n - 1;
      return true;
    }

    Future<int> accountId(String name) async {
      final clipped = _clip(name);
      final found = accIds[clipped];
      if (found != null) return found;
      final id = await db
          .into(db.accounts)
          .insert(AccountsCompanion.insert(name: clipped));
      accIds[clipped] = id;
      return id;
    }

    var imported = 0;
    var skipped = 0;
    await db.transaction(() async {
      for (final r in rows) {
        final date = parseLooseDate(cell(r, _hDate));
        final type = cell(r, _hType);
        final amount = int.tryParse(cell(r, _hAmount).replaceAll(',', ''));
        final noteText = cell(r, _hNote);
        final note = noteText.isEmpty ? null : noteText;
        if (date == null || amount == null || amount <= 0) {
          skipped++;
          continue;
        }

        if (type == '轉帳') {
          final fromName = cell(r, _hAccount);
          final toName = cell(r, _hToAccount);
          if (fromName.isEmpty || toName.isEmpty || fromName == toName) {
            skipped++;
            continue;
          }
          final from = await accountId(fromName);
          final to = await accountId(toName);
          if (seen(_transferKey(date, amount, from, to, note))) {
            skipped++;
            continue;
          }
          await db.into(db.transfers).insert(TransfersCompanion.insert(
                amount: amount,
                fromAccountId: from,
                toAccountId: to,
                date: date,
                note: Value(note),
              ));
          imported++;
          continue;
        }

        final isIncome = type == '收入';
        final catName = _clip(cell(r, _hCategory));
        if (catName.isEmpty) {
          skipped++;
          continue;
        }
        final catKey = '$isIncome|$catName';
        var catId = catIds[catKey];
        if (catId == null) {
          catId = await db.addCategory(CategoriesCompanion.insert(
              name: catName, isIncome: Value(isIncome)));
          catIds[catKey] = catId;
        }

        final accName = cell(r, _hAccount);
        final accId = accName.isEmpty ? null : await accountId(accName);

        if (seen(_entryKey(date, amount, catId, accId, note))) {
          skipped++;
          continue;
        }
        await db.into(db.entries).insert(EntriesCompanion.insert(
              amount: amount,
              categoryId: catId,
              date: date,
              accountId: Value(accId),
              note: Value(note),
            ));
        imported++;
      }
    });
    return (imported: imported, skipped: skipped);
  }

  static String _day(DateTime d) => formatIsoDate(d);

  static String _entryKey(
          DateTime d, int amount, int cat, int? acc, String? note) =>
      'e|${_day(d)}|$amount|$cat|${acc ?? ''}|${note ?? ''}';

  static String _transferKey(
          DateTime d, int amount, int from, int to, String? note) =>
      't|${_day(d)}|$amount|$from|$to|${note ?? ''}';

  // ───────── JSON 完整備份 ─────────

  /// 全部資料（不含匯出時間），雲端同步也用這個格式
  Future<Map<String, Object?>> exportData() async {
    return <String, Object?>{
      'app': 'ledger',
      'schemaVersion': db.schemaVersion,
      'accounts': [
        for (final x in await db.select(db.accounts).get()) x.toJson()
      ],
      'categories': [
        for (final x in await db.select(db.categories).get()) x.toJson()
      ],
      'entries': [for (final x in await db.select(db.entries).get()) x.toJson()],
      'transfers': [
        for (final x in await db.select(db.transfers).get()) x.toJson()
      ],
      'debts': [for (final x in await db.select(db.debts).get()) x.toJson()],
      'recurrings': [
        for (final x in await db.select(db.recurrings).get()) x.toJson()
      ],
      'settings': [
        for (final x in await db.select(db.settings).get())
          if (!isDeviceLocalSetting(x.settingKey)) x.toJson()
      ],
    };
  }

  /// 匯出全部資料；有給密碼就加密。[iterations] 只有測試會改。
  Future<String> exportJson({
    String? password,
    int iterations = BackupCrypto.defaultIterations,
  }) async {
    final data = {
      ...await exportData(),
      'exportedAt': DateTime.now().toIso8601String(),
    };
    final plain = const JsonEncoder.withIndent('  ').convert(data);
    if (password == null || password.isEmpty) return plain;
    return BackupCrypto.encrypt(plain, password, iterations: iterations);
  }

  /// 記錄「剛剛備份過」
  Future<void> markBackedUp() =>
      db.setSetting(lastBackupKey, DateTime.now().toIso8601String());

  /// 讀取備份檔。加密的檔案沒給密碼會丟出 [BackupPasswordRequired]，
  /// 密碼錯會丟出 [BackupPasswordWrong]。這一步不會動到資料庫。
  Future<BackupData> parseBackup(String text, {String? password}) async {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException('這不是有效的備份檔');
    }
    if (decoded is! Map<String, dynamic> || decoded['app'] != 'ledger') {
      throw const FormatException('這不是記帳本的備份檔');
    }

    var data = decoded;
    if (BackupCrypto.isEncrypted(data)) {
      if (password == null || password.isEmpty) {
        throw const BackupPasswordRequired();
      }
      final clear = await BackupCrypto.decrypt(data, password);
      final inner = jsonDecode(clear);
      if (inner is! Map<String, dynamic> || inner['app'] != 'ledger') {
        throw const FormatException('備份檔內容不正確');
      }
      data = inner;
    }

    final version = (data['schemaVersion'] as num?)?.toInt() ?? 1;
    if (version > AppDatabase.currentSchemaVersion) {
      throw FormatException(
          '這個備份檔來自比較新的版本（v$version），請先更新 App 再還原');
    }

    List<Map<String, dynamic>> list(String key) =>
        ((data[key] as List?) ?? const []).cast<Map<String, dynamic>>();

    try {
      return BackupData(
        schemaVersion: version,
        exportedAt: DateTime.tryParse(data['exportedAt'] as String? ?? ''),
        accounts: [for (final m in list('accounts')) _account(m)],
        categories: [for (final m in list('categories')) _category(m)],
        entries: [for (final m in list('entries')) _entry(m)],
        transfers: [for (final m in list('transfers')) _transfer(m)],
        debts: [for (final m in list('debts')) _debt(m)],
        recurrings: [for (final m in list('recurrings')) _recurring(m)],
        settings: [for (final m in list('settings')) _setting(m)],
      );
    } on _MissingField {
      throw const FormatException('備份檔內容不完整或格式不正確');
    } on TypeError {
      throw const FormatException('備份檔內容不完整或格式不正確');
    }
  }

  /// 用備份內容覆蓋目前所有資料。整段在交易裡執行，失敗就完全不變。
  /// 這台裝置自己的設定（上次備份時間、同步狀態）會保留。
  Future<void> restore(BackupData b) async {
    await db.transaction(() async {
      final keep = [
        for (final s in await db.select(db.settings).get())
          if (isDeviceLocalSetting(s.settingKey)) s
      ];
      // 先刪有外鍵的，再刪被參照的
      await db.delete(db.entries).go();
      await db.delete(db.transfers).go();
      await db.delete(db.recurrings).go();
      await db.delete(db.debts).go();
      await db.delete(db.categories).go();
      await db.delete(db.accounts).go();
      await db.delete(db.settings).go();

      await db.batch((batch) {
        batch.insertAll(db.accounts, b.accounts);
        batch.insertAll(db.categories, b.categories);
        batch.insertAll(db.entries, b.entries);
        batch.insertAll(db.transfers, b.transfers);
        batch.insertAll(db.debts, b.debts);
        batch.insertAll(db.recurrings, b.recurrings);
        batch.insertAll(db.settings, [
          for (final s in b.settings)
            if (!isDeviceLocalSetting(s.settingKey)) s,
          ...keep,
        ]);
      });
    });
  }

  // ───────── 從 JSON 建立資料（缺欄位時用預設值，舊版備份也能還原） ─────────

  static int _int(Map<String, dynamic> m, String k, [int? fallback]) {
    final v = m[k];
    if (v is num) return v.toInt();
    if (fallback != null) return fallback;
    throw const _MissingField();
  }

  static int? _intOrNull(Map<String, dynamic> m, String k) =>
      (m[k] as num?)?.toInt();

  static String _str(Map<String, dynamic> m, String k, [String? fallback]) {
    final v = m[k];
    if (v is String) return v;
    if (fallback != null) return fallback;
    throw const _MissingField();
  }

  static String? _strOrNull(Map<String, dynamic> m, String k) =>
      m[k] as String?;

  static bool _bool(Map<String, dynamic> m, String k, bool fallback) {
    final v = m[k];
    if (v is bool) return v;
    if (v is num) return v != 0;
    return fallback;
  }

  static DateTime? _dateOrNull(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
    if (v is String) return DateTime.tryParse(v);
    return null;
  }

  static DateTime _date(Map<String, dynamic> m, String k) =>
      _dateOrNull(m, k) ?? (throw const _MissingField());

  static Account _account(Map<String, dynamic> m) => Account(
        id: _int(m, 'id'),
        name: _clip(_str(m, 'name')),
        icon: _str(m, 'icon', 'wallet'),
        color: _int(m, 'color', 0xFFE6B450),
        initialBalance: _int(m, 'initialBalance', 0),
      );

  static TxCategory _category(Map<String, dynamic> m) => TxCategory(
        id: _int(m, 'id'),
        name: _clip(_str(m, 'name')),
        isIncome: _bool(m, 'isIncome', false),
        icon: _str(m, 'icon', 'other'),
        color: _int(m, 'color', 0xFF9CA3AF),
        monthlyBudget: _intOrNull(m, 'monthlyBudget'),
        sortOrder: _int(m, 'sortOrder', _int(m, 'id')),
      );

  static Entry _entry(Map<String, dynamic> m) => Entry(
        id: _int(m, 'id'),
        amount: _int(m, 'amount'),
        categoryId: _int(m, 'categoryId'),
        date: _date(m, 'date'),
        note: _strOrNull(m, 'note'),
        accountId: _intOrNull(m, 'accountId'),
      );

  static Transfer _transfer(Map<String, dynamic> m) => Transfer(
        id: _int(m, 'id'),
        amount: _int(m, 'amount'),
        fromAccountId: _int(m, 'fromAccountId'),
        toAccountId: _int(m, 'toAccountId'),
        date: _date(m, 'date'),
        note: _strOrNull(m, 'note'),
      );

  static Debt _debt(Map<String, dynamic> m) => Debt(
        id: _int(m, 'id'),
        person: _clip(_str(m, 'person')),
        amount: _int(m, 'amount'),
        owedToMe: _bool(m, 'owedToMe', true),
        date: _date(m, 'date'),
        note: _strOrNull(m, 'note'),
        settled: _bool(m, 'settled', false),
        accountId: _intOrNull(m, 'accountId'),
        settledAccountId: _intOrNull(m, 'settledAccountId'),
        settledAt: _dateOrNull(m, 'settledAt'),
      );

  static Recurring _recurring(Map<String, dynamic> m) => Recurring(
        id: _int(m, 'id'),
        amount: _int(m, 'amount'),
        categoryId: _int(m, 'categoryId'),
        accountId: _intOrNull(m, 'accountId'),
        dayOfMonth: _int(m, 'dayOfMonth').clamp(1, 31),
        note: _strOrNull(m, 'note'),
        startDate: _date(m, 'startDate'),
        lastRun: _dateOrNull(m, 'lastRun'),
        active: _bool(m, 'active', true),
      );

  static Setting _setting(Map<String, dynamic> m) => Setting(
        settingKey: _str(m, 'settingKey'),
        settingValue: _str(m, 'settingValue'),
      );

  // ───────── 工具 ─────────

  static String _clip(String s) => s.length > 30 ? s.substring(0, 30) : s;
}

/// 備份檔缺少必要欄位
class _MissingField implements Exception {
  const _MissingField();
}

/// 把一列資料轉成 CSV（必要時加引號）
String csvLine(List<String> fields) => fields.map((f) {
      if (f.contains(',') ||
          f.contains('"') ||
          f.contains('\n') ||
          f.contains('\r')) {
        return '"${f.replaceAll('"', '""')}"';
      }
      return f;
    }).join(',');

/// 簡單的 CSV 解析器，支援雙引號欄位和欄位內換行
List<List<String>> parseCsv(String input) {
  var text = input;
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      row.add(field.toString());
      field.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
    } else {
      field.write(ch);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows
      .where((r) => !(r.length == 1 && r.first.trim().isEmpty))
      .toList();
}

/// 接受 2026-11-12、2026/11/12、2026.11.12（可以帶時間）
DateTime? parseLooseDate(String s) {
  final parts = s.trim().split(RegExp(r'[-/.]'));
  if (parts.length < 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2].trim().split(RegExp(r'[ T]')).first);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final result = DateTime(y, m, d, 12);
  // 2 月 30 日這種不存在的日期會被 DateTime 自動進位，視為無效
  if (result.month != m) return null;
  return result;
}
