import '../data/database.dart';

/// 各分類的支出合計（只算支出）
Map<int, int> spentByCategory(Iterable<EntryView> items) {
  final result = <int, int>{};
  for (final v in items) {
    if (v.isIncome) continue;
    result[v.category.id] = (result[v.category.id] ?? 0) + v.entry.amount;
  }
  return result;
}

/// 支出總額
int totalExpense(Iterable<EntryView> items) =>
    items.where((v) => !v.isIncome).fold(0, (s, v) => s + v.entry.amount);

/// 收入總額
int totalIncome(Iterable<EntryView> items) =>
    items.where((v) => v.isIncome).fold(0, (s, v) => s + v.entry.amount);

/// 超出預算的分類與超出的金額
List<({TxCategory category, int spent, int over})> overBudget(
  Iterable<TxCategory> categories,
  Map<int, int> spent,
) {
  return [
    for (final c in categories)
      if (!c.isIncome && c.monthlyBudget != null)
        if ((spent[c.id] ?? 0) > c.monthlyBudget!)
          (
            category: c,
            spent: spent[c.id] ?? 0,
            over: (spent[c.id] ?? 0) - c.monthlyBudget!,
          ),
  ];
}
