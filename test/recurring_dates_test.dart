import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/logic/recurring_dates.dart';

void main() {
  group('monthDay', () {
    test('一般日期', () {
      expect(monthDay(2026, 3, 15), DateTime(2026, 3, 15, 12));
    });

    test('31 號在短月份會記在月底', () {
      expect(monthDay(2026, 2, 31), DateTime(2026, 2, 28, 12));
      expect(monthDay(2028, 2, 31), DateTime(2028, 2, 29, 12)); // 閏年
      expect(monthDay(2026, 4, 31), DateTime(2026, 4, 30, 12));
    });

    test('月份超過 12 會跨年', () {
      expect(monthDay(2026, 13, 5), DateTime(2027, 1, 5, 12));
    });
  });

  group('dueDates', () {
    test('開始日當天就是扣款日：當天就記', () {
      final d = dueDates(
        start: DateTime(2026, 1, 5),
        dayOfMonth: 5,
        today: DateTime(2026, 1, 5, 8),
      );
      expect(d, [DateTime(2026, 1, 5, 12)]);
    });

    test('開始日已經過了當月扣款日：從下個月開始', () {
      final d = dueDates(
        start: DateTime(2026, 1, 20),
        dayOfMonth: 5,
        today: DateTime(2026, 3, 10),
      );
      expect(d, [DateTime(2026, 2, 5, 12), DateTime(2026, 3, 5, 12)]);
    });

    test('有 lastRun 時只補之後的月份', () {
      final d = dueDates(
        start: DateTime(2025, 1, 1),
        dayOfMonth: 10,
        lastRun: DateTime(2026, 1, 10, 12),
        today: DateTime(2026, 3, 9),
      );
      expect(d, [DateTime(2026, 2, 10, 12)]);
    });

    test('每月 31 號跨過 2 月', () {
      final d = dueDates(
        start: DateTime(2026, 1, 1),
        dayOfMonth: 31,
        today: DateTime(2026, 4, 30),
      );
      expect(d, [
        DateTime(2026, 1, 31, 12),
        DateTime(2026, 2, 28, 12),
        DateTime(2026, 3, 31, 12),
        DateTime(2026, 4, 30, 12),
      ]);
    });

    test('還沒到期就不記', () {
      final d = dueDates(
        start: DateTime(2026, 5, 1),
        dayOfMonth: 25,
        today: DateTime(2026, 5, 24),
      );
      expect(d, isEmpty);
    });
  });
}
