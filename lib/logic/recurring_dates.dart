/// 固定收支的日期計算（純函式，方便測試）

/// 某年某月的第 [day] 天；超過當月天數就取月底。
/// 例如 day = 31、2 月 → 2 月 28 日（或 29 日）。
/// 時間固定在中午，避免時區或夏令時間造成日期跑掉。
DateTime monthDay(int year, int month, int day) {
  final first = DateTime(year, month, 1, 12);
  final lastDay = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, day > lastDay ? lastDay : day, 12);
}

/// 從 [start] 開始、每月 [dayOfMonth] 號，到 [today]（含）為止，
/// 還沒記帳的到期日。[lastRun] 是上一次自動記帳的日期。
List<DateTime> dueDates({
  required DateTime start,
  required int dayOfMonth,
  DateTime? lastRun,
  required DateTime today,
  int limit = 600,
}) {
  DateTime next;
  if (lastRun != null) {
    next = monthDay(lastRun.year, lastRun.month + 1, dayOfMonth);
  } else {
    final candidate = monthDay(start.year, start.month, dayOfMonth);
    final startDay = DateTime(start.year, start.month, start.day);
    next = candidate.isBefore(startDay)
        ? monthDay(start.year, start.month + 1, dayOfMonth)
        : candidate;
  }

  final end = DateTime(today.year, today.month, today.day, 23, 59, 59);
  final result = <DateTime>[];
  while (!next.isAfter(end) && result.length < limit) {
    result.add(next);
    next = monthDay(next.year, next.month + 1, dayOfMonth);
  }
  return result;
}
