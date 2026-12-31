import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/data/backup.dart';

void main() {
  group('parseCsv', () {
    test('一般欄位與 BOM', () {
      expect(parseCsv('\uFEFFa,b,c\r\n1,2,3\r\n'), [
        ['a', 'b', 'c'],
        ['1', '2', '3'],
      ]);
    });

    test('引號、逗號、換行與跳脫的雙引號', () {
      final rows = parseCsv('x,"a,b","line1\nline2","say ""hi"""\n');
      expect(rows.single, ['x', 'a,b', 'line1\nline2', 'say "hi"']);
    });

    test('最後一列沒有換行也能讀到', () {
      expect(parseCsv('a,b\n1,2'), [
        ['a', 'b'],
        ['1', '2'],
      ]);
    });

    test('csvLine 和 parseCsv 互為反向', () {
      final fields = ['2026-01-01', '支出', '120', '餐飲', '現金', '', '午餐, "便當"'];
      expect(parseCsv(csvLine(fields)).single, fields);
    });
  });

  group('parseLooseDate', () {
    test('各種格式', () {
      expect(parseLooseDate('2026-01-05'), DateTime(2026, 1, 5, 12));
      expect(parseLooseDate('2026/1/5'), DateTime(2026, 1, 5, 12));
      expect(parseLooseDate('2026.01.05 08:30'), DateTime(2026, 1, 5, 12));
      expect(parseLooseDate('2026-01-05T08:30:00'), DateTime(2026, 1, 5, 12));
    });

    test('不存在的日期回傳 null', () {
      expect(parseLooseDate('2026-02-30'), isNull);
      expect(parseLooseDate('2026-13-01'), isNull);
      expect(parseLooseDate('昨天'), isNull);
    });
  });
}
