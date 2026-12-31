import '../data/database.dart';

/// 「常用」記帳範本：從最近的紀錄裡，找出重複出現的（分類、金額、帳戶、備註）組合
class QuickTemplate {
  const QuickTemplate({
    required this.category,
    required this.amount,
    required this.accountId,
    required this.note,
    required this.count,
  });

  final TxCategory category;
  final int amount;
  final int? accountId;
  final String? note;
  final int count;

  String get label => note ?? category.name;
}

/// 出現至少 [minCount] 次的組合，依次數多到少，最多 [limit] 個
List<QuickTemplate> buildQuickTemplates(
  Iterable<EntryView> recent, {
  int minCount = 2,
  int limit = 8,
}) {
  final groups = <String, ({EntryView sample, int count})>{};
  for (final v in recent) {
    final e = v.entry;
    final key = '${v.category.id}|${e.amount}|${e.accountId}|${e.note ?? ''}';
    final g = groups[key];
    groups[key] = (sample: g?.sample ?? v, count: (g?.count ?? 0) + 1);
  }
  final list = groups.values.where((g) => g.count >= minCount).toList()
    ..sort((a, b) => b.count.compareTo(a.count));
  return [
    for (final g in list.take(limit))
      QuickTemplate(
        category: g.sample.category,
        amount: g.sample.entry.amount,
        accountId: g.sample.entry.accountId,
        note: g.sample.entry.note,
        count: g.count,
      ),
  ];
}
