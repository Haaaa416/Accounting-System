import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../logic/recurring_dates.dart';

part 'database.g.dart';

// ───────────────────────── 資料表 ─────────────────────────

/// 帳戶（現金、銀行、信用卡…）
@DataClassName('Account')
class Accounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 30)();
  TextColumn get icon => text().withDefault(const Constant('wallet'))();
  IntColumn get color => integer().withDefault(const Constant(0xFFE6B450))();
  IntColumn get initialBalance => integer().withDefault(const Constant(0))();
}

/// 分類。資料類別不叫 Category，因為 Flutter 本身已經有一個同名類別。
@DataClassName('TxCategory')
class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 30)();
  BoolColumn get isIncome => boolean().withDefault(const Constant(false))();
  TextColumn get icon => text().withDefault(const Constant('other'))();
  IntColumn get color => integer().withDefault(const Constant(0xFF9CA3AF))();
  IntColumn get monthlyBudget => integer().nullable()(); // 只有支出分類會用到
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// 收入或支出。金額以整數（元）儲存，避免浮點誤差。
@DataClassName('Entry')
class Entries extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get amount => integer()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().nullable()();
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();
}

/// 帳戶之間的轉帳（例如：銀行繳信用卡費、提款）。
/// 不算收入也不算支出，只影響兩個帳戶的餘額。
@DataClassName('Transfer')
class Transfers extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get amount => integer()();
  IntColumn get fromAccountId => integer().references(Accounts, #id)();
  IntColumn get toAccountId => integer().references(Accounts, #id)();
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().nullable()();
}

/// 欠款：別人欠我 / 我欠別人。
/// accountId：錢從哪個帳戶借出（或借來的錢進了哪個帳戶），可不填。
/// settledAccountId：還款進出的帳戶，可不填。
@DataClassName('Debt')
class Debts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get person => text().withLength(min: 1, max: 30)();
  IntColumn get amount => integer()();
  BoolColumn get owedToMe => boolean()(); // true：別人欠我；false：我欠別人
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().nullable()();
  BoolColumn get settled => boolean().withDefault(const Constant(false))();
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();
  IntColumn get settledAccountId =>
      integer().nullable().references(Accounts, #id)();
  DateTimeColumn get settledAt => dateTime().nullable()();
}

/// 固定收支（房租、訂閱、薪水…），每月指定日期自動記一筆
@DataClassName('Recurring')
class Recurrings extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get amount => integer()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();
  IntColumn get dayOfMonth => integer()(); // 1–31，超過當月天數就記在月底
  TextColumn get note => text().nullable()();
  DateTimeColumn get startDate => dateTime()();
  DateTimeColumn get lastRun => dateTime().nullable()(); // 最後一次自動記帳的日期
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

/// 簡單的設定值（主題、總預算、上次備份時間…）
@DataClassName('Setting')
class Settings extends Table {
  TextColumn get settingKey => text()();
  TextColumn get settingValue => text()();

  @override
  Set<Column> get primaryKey => {settingKey};
}

// ───────────────────────── 顯示用的組合類別 ─────────────────────────

class EntryView {
  const EntryView(this.entry, this.category, this.account);
  final Entry entry;
  final TxCategory category;
  final Account? account;

  bool get isIncome => category.isIncome;

  /// 收入為正、支出為負
  int get signed => isIncome ? entry.amount : -entry.amount;
}

class TransferView {
  const TransferView(this.transfer, this.from, this.to);
  final Transfer transfer;
  final Account from;
  final Account to;
}

class AccountWithBalance {
  const AccountWithBalance(this.account, this.balance);
  final Account account;
  final int balance;
}

class RecurringView {
  const RecurringView(this.recurring, this.category, this.account);
  final Recurring recurring;
  final TxCategory category;
  final Account? account;
}

// ───────────────────────── 預設資料 ─────────────────────────

const _defaultExpense = [
  ('餐飲', 'food', 0xFFF59E0B),
  ('交通', 'transport', 0xFF60A5FA),
  ('購物', 'shopping', 0xFFF472B6),
  ('娛樂', 'fun', 0xFFA78BFA),
  ('居住', 'home', 0xFF34D399),
  ('醫療', 'health', 0xFFF87171),
  ('其他', 'other', 0xFF9CA3AF),
];

const _defaultIncome = [
  ('薪水', 'salary', 0xFF34D399),
  ('獎金', 'gift', 0xFFE6B450),
  ('其他收入', 'other', 0xFF9CA3AF),
];

// ───────────────────────── 資料庫 ─────────────────────────

@DriftDatabase(tables: [
  Accounts,
  Categories,
  Entries,
  Transfers,
  Debts,
  Recurrings,
  Settings,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  /// 目前的資料庫版本。
  /// v1：分類、紀錄
  /// v2：欠款
  /// v3：帳戶、分類圖示／顏色／預算、固定收支、設定
  /// v4：轉帳、欠款連動帳戶、分類排序
  static const currentSchemaVersion = 4;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seedDefaults();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(debts);
          }
          if (from < 3) {
            await m.createTable(accounts);
            await m.createTable(recurrings);
            await m.createTable(settings);
            await m.addColumn(categories, categories.icon);
            await m.addColumn(categories, categories.color);
            await m.addColumn(categories, categories.monthlyBudget);
            await m.addColumn(entries, entries.accountId);
            await _seedAccounts();
            // 舊紀錄全部歸到第一個帳戶「現金」
            await customStatement('UPDATE entries SET account_id = 1');
            for (final (name, icon, color) in [
              ..._defaultExpense,
              ..._defaultIncome
            ]) {
              await (update(categories)..where((c) => c.name.equals(name)))
                  .write(CategoriesCompanion(
                      icon: Value(icon), color: Value(color)));
            }
          }
          if (from < 4) {
            await m.createTable(transfers);
            await m.addColumn(categories, categories.sortOrder);
            await customStatement('UPDATE categories SET sort_order = id');
            // v2 才建立的 debts 已經是新結構；v2、v3 的 debts 要補欄位
            if (from >= 2) {
              await m.addColumn(debts, debts.accountId);
              await m.addColumn(debts, debts.settledAccountId);
              await m.addColumn(debts, debts.settledAt);
            }
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// 預設的帳戶和分類
  Future<void> _seedDefaults() async {
    await _seedAccounts();
    await batch((b) {
      b.insertAll(categories, [
        for (final (name, icon, color) in _defaultExpense)
          CategoriesCompanion.insert(
              name: name, icon: Value(icon), color: Value(color)),
        for (final (name, icon, color) in _defaultIncome)
          CategoriesCompanion.insert(
            name: name,
            isIncome: const Value(true),
            icon: Value(icon),
            color: Value(color),
          ),
      ]);
    });
    await customStatement('UPDATE categories SET sort_order = id');
  }

  /// 清除所有資料，回到剛安裝時的狀態（登出並清除這台裝置時使用）
  Future<void> resetToDefaults() async {
    await transaction(() async {
      await delete(entries).go();
      await delete(transfers).go();
      await delete(recurrings).go();
      await delete(debts).go();
      await delete(categories).go();
      await delete(accounts).go();
      await delete(settings).go();
      // 讓新的 id 從 1 開始，和全新安裝一樣
      await customStatement("DELETE FROM sqlite_sequence WHERE name IN "
          "('entries','transfers','recurrings','debts','categories','accounts')");
      await _seedDefaults();
    });
  }

  Future<void> _seedAccounts() => batch((b) {
        b.insertAll(accounts, [
          AccountsCompanion.insert(
              name: '現金',
              icon: const Value('wallet'),
              color: const Value(0xFFE6B450)),
          AccountsCompanion.insert(
              name: '銀行',
              icon: const Value('bank'),
              color: const Value(0xFF60A5FA)),
          AccountsCompanion.insert(
              name: '信用卡',
              icon: const Value('card'),
              color: const Value(0xFFF472B6)),
        ]);
      });

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'ledger',
      // Web 版需要把這兩個檔案放進 web/ 資料夾（見 README）
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }

  // ───────── 設定 ─────────

  Stream<String?> watchSetting(String key) =>
      (select(settings)..where((s) => s.settingKey.equals(key)))
          .watchSingleOrNull()
          .map((s) => s?.settingValue);

  Future<String?> getSetting(String key) async =>
      (await (select(settings)..where((s) => s.settingKey.equals(key)))
              .getSingleOrNull())
          ?.settingValue;

  Future<void> setSetting(String key, String? value) async {
    if (value == null) {
      await (delete(settings)..where((s) => s.settingKey.equals(key))).go();
    } else {
      await into(settings).insertOnConflictUpdate(
          SettingsCompanion.insert(settingKey: key, settingValue: value));
    }
  }

  // ───────── 帳戶 ─────────

  Stream<List<Account>> watchAccounts() =>
      (select(accounts)..orderBy([(a) => OrderingTerm(expression: a.id)]))
          .watch();

  /// 每個帳戶的目前餘額 =
  ///   初始金額
  ///   + 收入 − 支出
  ///   + 轉入 − 轉出
  ///   − 借給別人的錢 + 向別人借來的錢
  ///   + 別人還我的錢 − 我還別人的錢
  Selectable<AccountWithBalance> _balanceQuery() {
    return customSelect(
      'SELECT a.id, a.name, a.icon, a.color, a.initial_balance, '
      'a.initial_balance '
      '+ COALESCE((SELECT SUM(CASE WHEN c.is_income = 1 THEN e.amount '
      'ELSE -e.amount END) FROM entries e '
      'JOIN categories c ON c.id = e.category_id '
      'WHERE e.account_id = a.id), 0) '
      '+ COALESCE((SELECT SUM(t.amount) FROM transfers t '
      'WHERE t.to_account_id = a.id), 0) '
      '- COALESCE((SELECT SUM(t.amount) FROM transfers t '
      'WHERE t.from_account_id = a.id), 0) '
      '+ COALESCE((SELECT SUM(CASE WHEN d.owed_to_me = 1 THEN -d.amount '
      'ELSE d.amount END) FROM debts d WHERE d.account_id = a.id), 0) '
      '+ COALESCE((SELECT SUM(CASE WHEN d.owed_to_me = 1 THEN d.amount '
      'ELSE -d.amount END) FROM debts d '
      'WHERE d.settled = 1 AND d.settled_account_id = a.id), 0) '
      'AS balance '
      'FROM accounts a ORDER BY a.id',
      readsFrom: {accounts, entries, categories, transfers, debts},
    ).map((r) => AccountWithBalance(
          Account(
            id: r.read<int>('id'),
            name: r.read<String>('name'),
            icon: r.read<String>('icon'),
            color: r.read<int>('color'),
            initialBalance: r.read<int>('initial_balance'),
          ),
          r.read<int>('balance'),
        ));
  }

  Stream<List<AccountWithBalance>> watchAccountBalances() =>
      _balanceQuery().watch();

  Future<List<AccountWithBalance>> getAccountBalances() =>
      _balanceQuery().get();

  Future<int> addAccount(AccountsCompanion a) => into(accounts).insert(a);

  Future<bool> updateAccount(Account a) => update(accounts).replace(a);

  /// 沒有任何紀錄、轉帳、欠款或固定收支使用的帳戶才能刪除
  Future<bool> deleteAccountIfUnused(int id) async {
    final used = await customSelect(
      'SELECT '
      '(SELECT COUNT(*) FROM entries WHERE account_id = ?1) + '
      '(SELECT COUNT(*) FROM transfers WHERE from_account_id = ?1 '
      'OR to_account_id = ?1) + '
      '(SELECT COUNT(*) FROM debts WHERE account_id = ?1 '
      'OR settled_account_id = ?1) + '
      '(SELECT COUNT(*) FROM recurrings WHERE account_id = ?1) AS n',
      variables: [Variable.withInt(id)],
      readsFrom: {entries, transfers, debts, recurrings},
    ).getSingle();
    if (used.read<int>('n') > 0) return false;
    await (delete(accounts)..where((a) => a.id.equals(id))).go();
    return true;
  }

  // ───────── 分類 ─────────

  Stream<List<TxCategory>> watchCategories() => (select(categories)
        ..orderBy([
          (c) => OrderingTerm(expression: c.sortOrder),
          (c) => OrderingTerm(expression: c.id),
        ]))
      .watch();

  /// 新增分類，排在最後面
  Future<int> addCategory(CategoriesCompanion c) async {
    final id = await into(categories).insert(c);
    await (update(categories)..where((x) => x.id.equals(id)))
        .write(CategoriesCompanion(sortOrder: Value(id)));
    return id;
  }

  Future<bool> updateCategory(TxCategory c) => update(categories).replace(c);

  /// 依照傳入的順序重新排列分類
  Future<void> reorderCategories(List<int> orderedIds) async {
    await transaction(() async {
      for (var i = 0; i < orderedIds.length; i++) {
        await (update(categories)..where((c) => c.id.equals(orderedIds[i])))
            .write(CategoriesCompanion(sortOrder: Value(i)));
      }
    });
  }

  /// 沒有任何紀錄或固定收支使用的分類才能刪除
  Future<bool> deleteCategoryIfUnused(int id) async {
    final used = await customSelect(
      'SELECT (SELECT COUNT(*) FROM entries WHERE category_id = ?1) + '
      '(SELECT COUNT(*) FROM recurrings WHERE category_id = ?1) AS n',
      variables: [Variable.withInt(id)],
      readsFrom: {entries, recurrings},
    ).getSingle();
    if (used.read<int>('n') > 0) return false;
    await (delete(categories)..where((c) => c.id.equals(id))).go();
    return true;
  }

  // ───────── 收支紀錄 ─────────

  JoinedSelectStatement<HasResultSet, dynamic> _entryQuery() {
    return select(entries).join([
      innerJoin(categories, categories.id.equalsExp(entries.categoryId)),
      leftOuterJoin(accounts, accounts.id.equalsExp(entries.accountId)),
    ])
      ..orderBy([OrderingTerm.desc(entries.date), OrderingTerm.desc(entries.id)]);
  }

  List<EntryView> _toViews(List<TypedResult> rows) => rows
      .map((r) => EntryView(
            r.readTable(entries),
            r.readTable(categories),
            r.readTableOrNull(accounts),
          ))
      .toList();

  Stream<List<EntryView>> watchEntriesBetween(DateTime start, DateTime end) {
    final q = _entryQuery()
      ..where(entries.date.isBiggerOrEqualValue(start) &
          entries.date.isSmallerThanValue(end));
    return q.watch().map(_toViews);
  }

  Stream<List<EntryView>> watchEntriesInMonth(DateTime month) =>
      watchEntriesBetween(DateTime(month.year, month.month),
          DateTime(month.year, month.month + 1));

  Stream<List<EntryView>> watchAllEntries() =>
      _entryQuery().watch().map(_toViews);

  Future<List<EntryView>> getAllEntries() async =>
      _toViews(await _entryQuery().get());

  Future<int> countEntries() async {
    final r = await customSelect('SELECT COUNT(*) AS n FROM entries',
        readsFrom: {entries}).getSingle();
    return r.read<int>('n');
  }

  Future<int> addEntry(EntriesCompanion e) => into(entries).insert(e);

  Future<bool> updateEntry(Entry e) => update(entries).replace(e);

  Future<int> deleteEntry(int id) =>
      (delete(entries)..where((e) => e.id.equals(id))).go();

  /// 復原刪除：用原本的 id 放回去
  Future<void> restoreEntry(Entry e) => into(entries).insert(e);

  // ───────── 轉帳 ─────────

  // 轉帳要 join 兩次帳戶表，所以用別名區分「轉出」和「轉入」
  late final $AccountsTable _fromAcc = alias(accounts, 'from_acc');
  late final $AccountsTable _toAcc = alias(accounts, 'to_acc');

  JoinedSelectStatement<HasResultSet, dynamic> _transferQuery() {
    return select(transfers).join([
      innerJoin(_fromAcc, _fromAcc.id.equalsExp(transfers.fromAccountId)),
      innerJoin(_toAcc, _toAcc.id.equalsExp(transfers.toAccountId)),
    ])
      ..orderBy([
        OrderingTerm.desc(transfers.date),
        OrderingTerm.desc(transfers.id),
      ]);
  }

  List<TransferView> _toTransferViews(List<TypedResult> rows) => rows
      .map((r) => TransferView(
            r.readTable(transfers),
            r.readTable(_fromAcc),
            r.readTable(_toAcc),
          ))
      .toList();

  Stream<List<TransferView>> watchTransfersBetween(
      DateTime start, DateTime end) {
    final q = _transferQuery()
      ..where(transfers.date.isBiggerOrEqualValue(start) &
          transfers.date.isSmallerThanValue(end));
    return q.watch().map(_toTransferViews);
  }

  Stream<List<TransferView>> watchTransfersInMonth(DateTime month) =>
      watchTransfersBetween(DateTime(month.year, month.month),
          DateTime(month.year, month.month + 1));

  Stream<List<TransferView>> watchAllTransfers() =>
      _transferQuery().watch().map(_toTransferViews);

  Future<int> addTransfer(TransfersCompanion t) => into(transfers).insert(t);

  Future<bool> updateTransfer(Transfer t) => update(transfers).replace(t);

  Future<int> deleteTransfer(int id) =>
      (delete(transfers)..where((t) => t.id.equals(id))).go();

  Future<void> restoreTransfer(Transfer t) => into(transfers).insert(t);

  // ───────── 欠款 ─────────

  /// 全部欠款，未結清的排前面，同一組內新的在前
  Stream<List<Debt>> watchDebts() => (select(debts)
        ..orderBy([
          (d) => OrderingTerm(expression: d.settled),
          (d) => OrderingTerm.desc(d.date),
          (d) => OrderingTerm.desc(d.id),
        ]))
      .watch();

  Future<int> addDebt(DebtsCompanion d) => into(debts).insert(d);

  Future<bool> updateDebt(Debt d) => update(debts).replace(d);

  Future<int> deleteDebt(int id) =>
      (delete(debts)..where((d) => d.id.equals(id))).go();

  /// 標記為已還清（可指定還款進出的帳戶），或取消標記
  Future<int> setDebtSettled(int id, bool settled, {int? accountId}) =>
      (update(debts)..where((d) => d.id.equals(id))).write(DebtsCompanion(
        settled: Value(settled),
        settledAccountId: Value(settled ? accountId : null),
        settledAt: Value(settled ? DateTime.now() : null),
      ));

  // ───────── 固定收支 ─────────

  Stream<List<RecurringView>> watchRecurrings() {
    final q = select(recurrings).join([
      innerJoin(categories, categories.id.equalsExp(recurrings.categoryId)),
      leftOuterJoin(accounts, accounts.id.equalsExp(recurrings.accountId)),
    ])
      ..orderBy([OrderingTerm(expression: recurrings.dayOfMonth)]);
    return q.watch().map((rows) => rows
        .map((r) => RecurringView(
              r.readTable(recurrings),
              r.readTable(categories),
              r.readTableOrNull(accounts),
            ))
        .toList());
  }

  Future<int> addRecurring(RecurringsCompanion r) =>
      into(recurrings).insert(r);

  Future<bool> updateRecurring(Recurring r) => update(recurrings).replace(r);

  Future<int> deleteRecurring(int id) =>
      (delete(recurrings)..where((r) => r.id.equals(id))).go();

  /// 把到期的固定收支補記成紀錄，回傳新增的筆數。
  /// App 啟動、回到前景、每小時，以及新增／修改固定收支後會呼叫。
  Future<int> runRecurring({DateTime? now}) async {
    final today = now ?? DateTime.now();
    var created = 0;
    await transaction(() async {
      final list =
          await (select(recurrings)..where((r) => r.active.equals(true))).get();
      for (final r in list) {
        final dates = dueDates(
          start: r.startDate,
          dayOfMonth: r.dayOfMonth,
          lastRun: r.lastRun,
          today: today,
        );
        for (final d in dates) {
          await into(entries).insert(EntriesCompanion.insert(
            amount: r.amount,
            categoryId: r.categoryId,
            date: d,
            accountId: Value(r.accountId),
            note: Value(r.note),
          ));
          created++;
        }
        if (dates.isNotEmpty) {
          await (update(recurrings)..where((x) => x.id.equals(r.id)))
              .write(RecurringsCompanion(lastRun: Value(dates.last)));
        }
      }
    });
    return created;
  }
}
