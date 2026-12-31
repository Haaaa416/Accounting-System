import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/data/backup.dart';
import 'package:ledger/data/crypto.dart';
import 'package:ledger/data/database.dart';

// 預設資料的 id（見 database.dart 的 onCreate）
const cash = 1, bank = 2, card = 3;
const food = 1; // 第一個支出分類「餐飲」
const salary = 8; // 第一個收入分類「薪水」

AppDatabase memoryDb() => AppDatabase(NativeDatabase.memory());

Future<int> balanceOf(AppDatabase db, int accountId) async =>
    (await db.getAccountBalances())
        .firstWhere((b) => b.account.id == accountId)
        .balance;

Future<void> addEntry(AppDatabase db, int amount, int category, int account,
        {DateTime? date, String? note}) =>
    db.addEntry(EntriesCompanion.insert(
      amount: amount,
      categoryId: category,
      date: date ?? DateTime(2026, 1, 15, 12),
      accountId: Value(account),
      note: Value(note),
    ));

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  test('新資料庫有預設帳戶和分類', () async {
    final accounts = await db.select(db.accounts).get();
    final cats = await db.watchCategories().first;
    expect(accounts.map((a) => a.name), ['現金', '銀行', '信用卡']);
    expect(cats, hasLength(10));
    expect(cats.firstWhere((c) => c.id == food).name, '餐飲');
    expect(cats.firstWhere((c) => c.id == salary).isIncome, isTrue);
    expect(cats.first.sortOrder, cats.first.id);
  });

  group('帳戶餘額', () {
    test('收支、轉帳、欠款都會反映在餘額上', () async {
      await addEntry(db, 50000, salary, bank); // 薪水入銀行
      await addEntry(db, 1000, food, card); // 刷卡吃飯
      await db.addTransfer(TransfersCompanion.insert(
        amount: 1000,
        fromAccountId: bank,
        toAccountId: card,
        date: DateTime(2026, 1, 20, 12),
      )); // 銀行繳卡費
      final debtId = await db.addDebt(DebtsCompanion.insert(
        person: '小明',
        amount: 500,
        owedToMe: true,
        date: DateTime(2026, 1, 21, 12),
        accountId: const Value(cash),
      )); // 借小明 500 現金

      expect(await balanceOf(db, cash), -500);
      expect(await balanceOf(db, bank), 49000);
      expect(await balanceOf(db, card), 0); // 刷卡 −1000，繳費 +1000

      // 小明還錢到銀行
      await db.setDebtSettled(debtId, true, accountId: bank);
      expect(await balanceOf(db, cash), -500);
      expect(await balanceOf(db, bank), 49500);

      // 取消還清，回到原狀
      await db.setDebtSettled(debtId, false);
      expect(await balanceOf(db, bank), 49000);
    });

    test('我欠別人：借來的錢進帳戶，還錢時扣掉', () async {
      final id = await db.addDebt(DebtsCompanion.insert(
        person: '媽媽',
        amount: 2000,
        owedToMe: false,
        date: DateTime(2026, 2, 1, 12),
        accountId: const Value(bank),
      ));
      expect(await balanceOf(db, bank), 2000);
      await db.setDebtSettled(id, true, accountId: cash);
      expect(await balanceOf(db, bank), 2000);
      expect(await balanceOf(db, cash), -2000);
    });

    test('不影響帳戶的欠款不改變餘額', () async {
      await db.addDebt(DebtsCompanion.insert(
        person: '同事',
        amount: 300,
        owedToMe: true,
        date: DateTime(2026, 2, 1, 12),
      ));
      for (final b in await db.getAccountBalances()) {
        expect(b.balance, 0);
      }
    });

    test('有轉帳或欠款使用的帳戶不能刪除', () async {
      final newId =
          await db.addAccount(AccountsCompanion.insert(name: '悠遊卡'));
      await db.addTransfer(TransfersCompanion.insert(
        amount: 100,
        fromAccountId: cash,
        toAccountId: newId,
        date: DateTime(2026, 1, 1, 12),
      ));
      expect(await db.deleteAccountIfUnused(newId), isFalse);

      final unused =
          await db.addAccount(AccountsCompanion.insert(name: '沒用到的'));
      expect(await db.deleteAccountIfUnused(unused), isTrue);
    });
  });

  group('固定收支', () {
    test('補記到期的月份，第二次執行不會重複', () async {
      await db.addRecurring(RecurringsCompanion.insert(
        amount: 15000,
        categoryId: food,
        accountId: const Value(bank),
        dayOfMonth: 31,
        startDate: DateTime(2026, 1, 1),
        note: const Value('房租'),
      ));

      final created = await db.runRecurring(now: DateTime(2026, 4, 30, 9));
      expect(created, 4);
      final dates = (await db.getAllEntries()).map((v) => v.entry.date).toList()
        ..sort();
      expect(dates, [
        DateTime(2026, 1, 31, 12),
        DateTime(2026, 2, 28, 12),
        DateTime(2026, 3, 31, 12),
        DateTime(2026, 4, 30, 12),
      ]);

      expect(await db.runRecurring(now: DateTime(2026, 4, 30, 23)), 0);
      expect(await db.runRecurring(now: DateTime(2026, 5, 31, 12)), 1);
    });

    test('暫停的固定收支不會記帳', () async {
      final id = await db.addRecurring(RecurringsCompanion.insert(
        amount: 100,
        categoryId: food,
        dayOfMonth: 1,
        startDate: DateTime(2026, 1, 1),
        active: const Value(false),
      ));
      expect(id, greaterThan(0));
      expect(await db.runRecurring(now: DateTime(2026, 6, 1)), 0);
    });
  });

  test('分類排序', () async {
    final before = await db.watchCategories().first;
    final expenseIds = [
      for (final c in before)
        if (!c.isIncome) c.id
    ];
    final reversed = expenseIds.reversed.toList();
    await db.reorderCategories(reversed);
    final after = await db.watchCategories().first;
    expect([
      for (final c in after)
        if (!c.isIncome) c.id
    ], reversed);
  });

  group('備份', () {
    Future<void> seed(AppDatabase d) async {
      await addEntry(d, 120, food, cash, note: '午餐, "便當"');
      await addEntry(d, 50000, salary, bank);
      await d.addTransfer(TransfersCompanion.insert(
        amount: 3000,
        fromAccountId: bank,
        toAccountId: card,
        date: DateTime(2026, 1, 25, 12),
        note: const Value('繳卡費'),
      ));
      await d.addDebt(DebtsCompanion.insert(
        person: '小明',
        amount: 500,
        owedToMe: true,
        date: DateTime(2026, 1, 21, 12),
        accountId: const Value(cash),
      ));
      await d.setSetting('budget_total', '20000');
    }

    test('完整備份可以還原到另一個資料庫', () async {
      await seed(db);
      final json = await BackupService(db).exportJson();

      final other = memoryDb();
      addTearDown(other.close);
      final service = BackupService(other);
      final data = await service.parseBackup(json);
      expect(data.entries, hasLength(2));
      expect(data.transfers, hasLength(1));
      await service.restore(data);

      expect(await other.getSetting('budget_total'), '20000');
      for (final id in [cash, bank, card]) {
        expect(await balanceOf(other, id), await balanceOf(db, id));
      }
    });

    test('加密的備份沒給密碼會要求密碼', () async {
      final service = BackupService(db);
      // 測試用較少的迭代次數，避免太慢
      final encrypted =
          await service.exportJson(password: 'p@ssw0rd!', iterations: 1000);
      expect(() => service.parseBackup(encrypted),
          throwsA(isA<BackupPasswordRequired>()));
      expect(() => service.parseBackup(encrypted, password: 'wrong'),
          throwsA(isA<BackupPasswordWrong>()));
      final data = await service.parseBackup(encrypted, password: 'p@ssw0rd!');
      expect(data.accounts, hasLength(3));
    });

    test('拒絕來自較新版本的備份', () async {
      const json = '{"app":"ledger","schemaVersion":999}';
      expect(() => BackupService(db).parseBackup(json), throwsFormatException);
    });

    test('拒絕不是記帳本的檔案', () async {
      expect(() => BackupService(db).parseBackup('{"hello":1}'),
          throwsFormatException);
      expect(() => BackupService(db).parseBackup('not json'),
          throwsFormatException);
    });

    test('CSV 重複匯入同一個檔案不會變兩倍', () async {
      await seed(db);
      final service = BackupService(db);
      final csv = await service.exportCsv();

      final again = await service.importCsv(csv);
      expect(again.imported, 0);
      expect(again.skipped, 3);
      expect(await db.countEntries(), 2);

      // 匯入到全新的資料庫則全部匯入
      final other = memoryDb();
      addTearDown(other.close);
      final r = await BackupService(other).importCsv(csv);
      expect(r.imported, 3);
      expect(await balanceOf(other, card), 3000);
      final notes = (await other.getAllEntries()).map((v) => v.entry.note);
      expect(notes, contains('午餐, "便當"'));
    });
  });

  group('資料庫升級', () {
    const v1Schema = [
      'CREATE TABLE categories (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
          'name TEXT NOT NULL, is_income INTEGER NOT NULL DEFAULT 0)',
      'CREATE TABLE entries (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
          'amount INTEGER NOT NULL, category_id INTEGER NOT NULL '
          'REFERENCES categories (id), date INTEGER NOT NULL, note TEXT NULL)',
      "INSERT INTO categories (name, is_income) VALUES ('餐飲', 0), ('薪水', 1)",
      'INSERT INTO entries (amount, category_id, date, note) '
          "VALUES (100, 1, 1767225600, '舊資料')",
    ];

    const v2Debts =
        'CREATE TABLE debts (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'person TEXT NOT NULL, amount INTEGER NOT NULL, '
        'owed_to_me INTEGER NOT NULL, date INTEGER NOT NULL, note TEXT NULL, '
        'settled INTEGER NOT NULL DEFAULT 0)';

    Future<void> verifyUpgraded(AppDatabase d) async {
      // 舊紀錄還在，且歸到「現金」
      final entries = await d.getAllEntries();
      expect(entries, hasLength(1));
      expect(entries.single.entry.note, '舊資料');
      expect(entries.single.entry.accountId, cash);
      expect(entries.single.account?.name, '現金');

      // 預設分類套上圖示，並有排序
      final cats = await d.watchCategories().first;
      final eat = cats.firstWhere((c) => c.name == '餐飲');
      expect(eat.icon, 'food');
      expect(eat.sortOrder, eat.id);

      // 新的資料表和欄位可以使用
      await d.addTransfer(TransfersCompanion.insert(
        amount: 10,
        fromAccountId: cash,
        toAccountId: bank,
        date: DateTime(2026, 1, 1, 12),
      ));
      await d.addDebt(DebtsCompanion.insert(
        person: 'A',
        amount: 1,
        owedToMe: true,
        date: DateTime(2026, 1, 1, 12),
        accountId: const Value(bank),
      ));
      expect(await balanceOf(d, cash), -110);
    }

    test('v1 → 最新版', () async {
      final d = AppDatabase(NativeDatabase.memory(setup: (raw) {
        for (final sql in v1Schema) {
          raw.execute(sql);
        }
        raw.execute('PRAGMA user_version = 1');
      }));
      addTearDown(d.close);
      await verifyUpgraded(d);
    });

    test('v2（已有欠款表）→ 最新版', () async {
      final d = AppDatabase(NativeDatabase.memory(setup: (raw) {
        for (final sql in v1Schema) {
          raw.execute(sql);
        }
        raw.execute(v2Debts);
        raw.execute("INSERT INTO debts (person, amount, owed_to_me, date) "
            "VALUES ('舊朋友', 300, 1, 1767225600)");
        raw.execute('PRAGMA user_version = 2');
      }));
      addTearDown(d.close);
      await verifyUpgraded(d);
      final debts = await d.select(d.debts).get();
      expect(debts.first.person, '舊朋友');
      expect(debts.first.accountId, isNull);
    });
  });
}
