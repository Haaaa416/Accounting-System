import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/database.dart';
import '../data/ledger_item.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import 'edit_entry_page.dart';

enum _TypeFilter { all, expense, income, transfer }

/// 搜尋與篩選所有收支和轉帳
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();
  String _query = '';
  _TypeFilter _type = _TypeFilter.all;
  int? _catId;
  int? _accId;

  late final Stream<List<EntryView>> _entries = db.watchAllEntries();
  late final Stream<List<TransferView>> _transfers = db.watchAllTransfers();
  late final Stream<List<TxCategory>> _cats = db.watchCategories();
  late final Stream<List<Account>> _accs = db.watchAccounts();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  bool _textMatch(List<String?> fields, int amount) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (int.tryParse(q.replaceAll(',', '')) == amount) return true;
    return fields.any((f) => (f ?? '').toLowerCase().contains(q));
  }

  bool _matchEntry(EntryView v) {
    if (_type == _TypeFilter.transfer) return false;
    if (_type == _TypeFilter.expense && v.isIncome) return false;
    if (_type == _TypeFilter.income && !v.isIncome) return false;
    if (_catId != null && v.category.id != _catId) return false;
    if (_accId != null && v.entry.accountId != _accId) return false;
    return _textMatch(
        [v.entry.note, v.category.name, v.account?.name], v.entry.amount);
  }

  bool _matchTransfer(TransferView t) {
    if (_type != _TypeFilter.all && _type != _TypeFilter.transfer) {
      return false;
    }
    if (_catId != null) return false;
    if (_accId != null &&
        t.transfer.fromAccountId != _accId &&
        t.transfer.toAccountId != _accId) {
      return false;
    }
    return _textMatch(
        [t.transfer.note, t.from.name, t.to.name, '轉帳'], t.transfer.amount);
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => onTap(),
        ),
      );

  void _setType(_TypeFilter t) => setState(() {
        _type = t;
        _catId = null;
      });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: '搜尋備註、分類、帳戶或金額',
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
        actions: [
          if (_query.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: '清除',
              onPressed: () => setState(() {
                _ctrl.clear();
                _query = '';
              }),
            ),
        ],
      ),
      body: Column(
        children: [
          StreamBuilder<List<TxCategory>>(
            stream: _cats,
            builder: (context, catSnap) => StreamBuilder<List<Account>>(
              stream: _accs,
              builder: (context, accSnap) {
                final cats = (catSnap.data ?? const <TxCategory>[])
                    .where((c) => switch (_type) {
                          _TypeFilter.all => true,
                          _TypeFilter.expense => !c.isIncome,
                          _TypeFilter.income => c.isIncome,
                          _TypeFilter.transfer => false,
                        })
                    .toList();
                final accs = accSnap.data ?? const <Account>[];
                Widget row(List<Widget> children) => SizedBox(
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: children,
                      ),
                    );
                return Column(
                  children: [
                    row([
                      _chip('全部', _type == _TypeFilter.all,
                          () => _setType(_TypeFilter.all)),
                      _chip('支出', _type == _TypeFilter.expense,
                          () => _setType(_TypeFilter.expense)),
                      _chip('收入', _type == _TypeFilter.income,
                          () => _setType(_TypeFilter.income)),
                      _chip('轉帳', _type == _TypeFilter.transfer,
                          () => _setType(_TypeFilter.transfer)),
                      const SizedBox(width: 8),
                      for (final a in accs)
                        _chip(a.name, _accId == a.id, () => setState(() {
                              _accId = _accId == a.id ? null : a.id;
                            })),
                    ]),
                    if (cats.isNotEmpty)
                      row([
                        for (final c in cats)
                          _chip(c.name, _catId == c.id, () => setState(() {
                                _catId = _catId == c.id ? null : c.id;
                              })),
                      ]),
                  ],
                );
              },
            ),
          ),
          const Divider(),
          Expanded(
            child: StreamBuilder<List<EntryView>>(
              stream: _entries,
              builder: (context, entrySnap) =>
                  StreamBuilder<List<TransferView>>(
                stream: _transfers,
                builder: (context, transferSnap) {
                  if (!entrySnap.hasData || !transferSnap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final results = <LedgerItem>[
                    for (final v in entrySnap.data!)
                      if (_matchEntry(v)) EntryItem(v),
                    for (final t in transferSnap.data!)
                      if (_matchTransfer(t)) TransferItem(t),
                  ]..sort(compareLedgerItems);
                  if (results.isEmpty) {
                    return const EmptyHint('找不到符合的紀錄',
                        icon: Icons.search_off_rounded);
                  }

                  var income = 0;
                  var expense = 0;
                  for (final it in results) {
                    if (it is EntryItem) {
                      if (it.view.isIncome) {
                        income += it.view.entry.amount;
                      } else {
                        expense += it.view.entry.amount;
                      }
                    }
                  }

                  return ListView.builder(
                    padding: const EdgeInsets.only(bottom: 32),
                    itemCount: results.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                          child: Text(
                            '共 ${results.length} 筆　收入 ${formatMoney(income)}'
                            '　支出 ${formatMoney(expense)}',
                            style: moneyStyle(
                                13, FontWeight.w500, scheme.onSurfaceVariant),
                          ),
                        );
                      }
                      return switch (results[i - 1]) {
                        EntryItem(:final view) => EntryTile(
                            view: view,
                            showDate: true,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      EditEntryPage(existing: view)),
                            ),
                          ),
                        TransferItem(:final view) => TransferTile(
                            view: view,
                            showDate: true,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      EditEntryPage(existingTransfer: view)),
                            ),
                          ),
                      };
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
