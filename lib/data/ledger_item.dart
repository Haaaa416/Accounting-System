import 'database.dart';

/// 明細頁上的一列：收支或轉帳
sealed class LedgerItem {
  const LedgerItem();
  DateTime get date;
  int get sortId;
}

class EntryItem extends LedgerItem {
  const EntryItem(this.view);
  final EntryView view;
  @override
  DateTime get date => view.entry.date;
  @override
  int get sortId => view.entry.id;
}

class TransferItem extends LedgerItem {
  const TransferItem(this.view);
  final TransferView view;
  @override
  DateTime get date => view.transfer.date;
  @override
  int get sortId => view.transfer.id;
}

/// 依日期新到舊排序（同一天依建立順序新到舊）
int compareLedgerItems(LedgerItem a, LedgerItem b) {
  final c = b.date.compareTo(a.date);
  return c != 0 ? c : b.sortId.compareTo(a.sortId);
}
