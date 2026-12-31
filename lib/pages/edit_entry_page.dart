import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../data/database.dart';
import '../logic/expression.dart';
import '../logic/quick_templates.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../utils/style.dart';
import '../widgets/common.dart';

enum EntryKind { expense, income, transfer }

/// 記一筆：支出、收入或轉帳。
/// [existing] 編輯收支、[existingTransfer] 編輯轉帳，兩個都沒給就是新增。
class EditEntryPage extends StatefulWidget {
  const EditEntryPage({super.key, this.existing, this.existingTransfer});

  final EntryView? existing;
  final TransferView? existingTransfer;

  @override
  State<EditEntryPage> createState() => _EditEntryPageState();
}

class _EditEntryPageState extends State<EditEntryPage> {
  late final TextEditingController _amountCtrl;
  late final TextEditingController _noteCtrl;
  late EntryKind _kind;
  int? _categoryId;
  int? _accountId; // 收支的帳戶，或轉帳的「轉出」帳戶
  int? _toAccountId; // 轉帳的「轉入」帳戶
  bool _accountInitialized = false;
  late DateTime _date;

  late final Stream<List<TxCategory>> _catStream = db.watchCategories();
  late final Stream<List<Account>> _accStream = db.watchAccounts();
  late final Stream<List<EntryView>> _recentStream = db.watchEntriesBetween(
    DateTime.now().subtract(const Duration(days: 90)),
    DateTime.now().add(const Duration(days: 1)),
  );

  bool get _isEditing =>
      widget.existing != null || widget.existingTransfer != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final t = widget.existingTransfer;
    if (t != null) {
      _kind = EntryKind.transfer;
      _amountCtrl = TextEditingController(text: '${t.transfer.amount}');
      _noteCtrl = TextEditingController(text: t.transfer.note ?? '');
      _accountId = t.transfer.fromAccountId;
      _toAccountId = t.transfer.toAccountId;
      _date = t.transfer.date;
      _accountInitialized = true;
    } else {
      _kind = (e?.isIncome ?? false) ? EntryKind.income : EntryKind.expense;
      _amountCtrl = TextEditingController(text: e?.entry.amount.toString() ?? '');
      _noteCtrl = TextEditingController(text: e?.entry.note ?? '');
      _categoryId = e?.entry.categoryId;
      _accountId = e?.entry.accountId;
      _accountInitialized = e != null;
      _date = e?.entry.date ?? DateTime.now();
    }
    _amountCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => _date = DateTime(
          picked.year, picked.month, picked.day, _date.hour, _date.minute));
    }
  }

  void _applyTemplate(QuickTemplate t) {
    _amountCtrl.text = '${t.amount}';
    _noteCtrl.text = t.note ?? '';
    setState(() {
      _categoryId = t.category.id;
      if (t.accountId != null) _accountId = t.accountId;
    });
  }

  Future<void> _save() async {
    final amount = evaluateAmount(_amountCtrl.text);
    if (amount == null) {
      showSnack(context, '請輸入大於 0 的金額（可以用 + − × ÷ 計算）');
      return;
    }
    final noteText = _noteCtrl.text.trim();
    final note = noteText.isEmpty ? null : noteText;

    if (_kind == EntryKind.transfer) {
      final from = _accountId;
      final to = _toAccountId;
      if (from == null || to == null) {
        showSnack(context, '請選擇轉出和轉入的帳戶');
        return;
      }
      if (from == to) {
        showSnack(context, '轉出和轉入不能是同一個帳戶');
        return;
      }
      final existing = widget.existingTransfer;
      if (existing == null) {
        await db.addTransfer(TransfersCompanion.insert(
          amount: amount,
          fromAccountId: from,
          toAccountId: to,
          date: _date,
          note: Value(note),
        ));
      } else {
        await db.updateTransfer(existing.transfer.copyWith(
          amount: amount,
          fromAccountId: from,
          toAccountId: to,
          date: _date,
          note: Value(note),
        ));
      }
    } else {
      final categoryId = _categoryId;
      if (categoryId == null) {
        showSnack(context, '請選擇分類');
        return;
      }
      final existing = widget.existing;
      if (existing == null) {
        await db.addEntry(EntriesCompanion.insert(
          amount: amount,
          categoryId: categoryId,
          date: _date,
          note: Value(note),
          accountId: Value(_accountId),
        ));
      } else {
        await db.updateEntry(existing.entry.copyWith(
          amount: amount,
          categoryId: categoryId,
          date: _date,
          note: Value(note),
          accountId: Value(_accountId),
        ));
      }
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, '刪除這筆紀錄？')) return;
    final e = widget.existing;
    final t = widget.existingTransfer;
    if (e != null) await db.deleteEntry(e.entry.id);
    if (t != null) await db.deleteTransfer(t.transfer.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = switch (_kind) {
      EntryKind.expense => expenseColor(context),
      EntryKind.income => incomeColor(context),
      EntryKind.transfer => scheme.onSurface,
    };
    final label =
        TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    final result = evaluateAmount(_amountCtrl.text);
    final showResult = looksLikeExpression(_amountCtrl.text);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? '編輯紀錄' : '記一筆'),
        actions: [
          if (_isEditing)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: '刪除',
              onPressed: _delete,
            ),
        ],
      ),
      body: StreamBuilder<List<TxCategory>>(
        stream: _catStream,
        builder: (context, catSnap) => StreamBuilder<List<Account>>(
          stream: _accStream,
          builder: (context, accSnap) => StreamBuilder<List<EntryView>>(
            stream: _recentStream,
            builder: (context, recentSnap) {
              if (!catSnap.hasData || !accSnap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final isIncome = _kind == EntryKind.income;
              final cats =
                  catSnap.data!.where((c) => c.isIncome == isIncome).toList();
              final accounts = accSnap.data!;
              if (!_accountInitialized) {
                _accountId = accounts.isEmpty ? null : accounts.first.id;
                _accountInitialized = true;
              }
              final templates = _isEditing || _kind == EntryKind.transfer
                  ? const <QuickTemplate>[]
                  : buildQuickTemplates((recentSnap.data ?? const [])
                      .where((v) => v.isIncome == isIncome));

              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  SegmentedButton<EntryKind>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: EntryKind.expense,
                        label: const Text('支出'),
                        enabled: widget.existingTransfer == null,
                      ),
                      ButtonSegment(
                        value: EntryKind.income,
                        label: const Text('收入'),
                        enabled: widget.existingTransfer == null,
                      ),
                      ButtonSegment(
                        value: EntryKind.transfer,
                        label: const Text('轉帳'),
                        enabled: widget.existing == null,
                      ),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => setState(() {
                      _kind = s.first;
                      _categoryId = null;
                    }),
                  ),
                  if (templates.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text('常用', style: label),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final t in templates)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                avatar: Icon(iconFor(t.category.icon),
                                    color: Color(t.category.color), size: 18),
                                label: Text(
                                    '${t.label}  ${formatMoney(t.amount)}'),
                                onPressed: () => _applyTemplate(t),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  TextField(
                    controller: _amountCtrl,
                    autofocus: !_isEditing,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true, signed: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'[0-9+\-*/×÷x().]')),
                    ],
                    style: moneyStyle(34, FontWeight.w700, accent),
                    decoration: InputDecoration(
                      hintText: '0',
                      prefixText: '\$ ',
                      prefixStyle: moneyStyle(22, FontWeight.w600, accent),
                      helperText: showResult
                          ? (result == null
                              ? '算式不完整'
                              : '= ${formatMoney(result)}')
                          : '可以直接輸入算式，例如 120+45',
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_kind == EntryKind.transfer) ...[
                    Text('從', style: label),
                    const SizedBox(height: 10),
                    AccountPicker(
                      accounts: accounts,
                      selectedId: _accountId,
                      disabledId: _toAccountId,
                      onSelected: (id) => setState(() => _accountId = id),
                    ),
                    const SizedBox(height: 20),
                    Text('轉到', style: label),
                    const SizedBox(height: 10),
                    AccountPicker(
                      accounts: accounts,
                      selectedId: _toAccountId,
                      disabledId: _accountId,
                      onSelected: (id) => setState(() => _toAccountId = id),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '例如：用銀行繳信用卡費、從銀行領現金。轉帳不算收入也不算支出。',
                      style: TextStyle(
                          fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ] else ...[
                    Text('分類', style: label),
                    const SizedBox(height: 10),
                    CategoryPicker(
                      categories: cats,
                      selectedId: _categoryId,
                      onSelected: (id) => setState(() => _categoryId = id),
                    ),
                    if (accounts.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Text('帳戶', style: label),
                      const SizedBox(height: 10),
                      AccountPicker(
                        accounts: accounts,
                        selectedId: _accountId,
                        onSelected: (id) => setState(() => _accountId = id),
                      ),
                    ],
                  ],
                  const SizedBox(height: 24),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.calendar_today_rounded),
                      title: Text(formatDate(_date)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _pickDate,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _noteCtrl,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      hintText: '備註（選填）',
                      prefixIcon: Icon(Icons.notes_rounded),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _save, child: const Text('儲存')),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
