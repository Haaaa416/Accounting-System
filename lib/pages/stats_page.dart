import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/database.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';

enum _Range { month, year, custom }

/// 統計：分類圓餅圖 + 月份趨勢。可以看單月、整年或自訂區間，也可以只看某個帳戶。
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  _Range _range = _Range.month;
  late DateTime _month;
  late int _year;
  DateTimeRange? _custom;
  bool _income = false;
  int? _accountId; // null = 全部帳戶

  late Stream<List<EntryView>> _periodStream;
  late Stream<List<EntryView>> _trendStream;
  late List<DateTime> _trendMonths;
  late final Stream<List<Account>> _accStream = db.watchAccounts();

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _year = now.year;
    _reload(notify: false);
  }

  /// 目前選的區間 [start, end)
  (DateTime, DateTime) get _period => switch (_range) {
        _Range.month => (_month, DateTime(_month.year, _month.month + 1)),
        _Range.year => (DateTime(_year), DateTime(_year + 1)),
        _Range.custom => (
            DateTime(_custom!.start.year, _custom!.start.month,
                _custom!.start.day),
            DateTime(
                _custom!.end.year, _custom!.end.month, _custom!.end.day + 1),
          ),
      };

  String get _periodLabel => switch (_range) {
        _Range.month => '${_month.year} 年 ${_month.month} 月',
        _Range.year => '$_year 年',
        _Range.custom =>
          '${formatDate(_custom!.start)} – ${formatDate(_custom!.end)}',
      };

  void _reload({bool notify = true}) {
    final (start, end) = _period;
    _periodStream = db.watchEntriesBetween(start, end);

    switch (_range) {
      case _Range.month:
        _trendMonths = [
          for (var i = 5; i >= 0; i--) DateTime(_month.year, _month.month - i),
        ];
      case _Range.year:
        _trendMonths = [for (var m = 1; m <= 12; m++) DateTime(_year, m)];
      case _Range.custom:
        final months = <DateTime>[];
        var m = DateTime(start.year, start.month);
        while (m.isBefore(end) && months.length < 24) {
          months.add(m);
          m = DateTime(m.year, m.month + 1);
        }
        _trendMonths = months;
    }
    final first = _trendMonths.first;
    final last = _trendMonths.last;
    _trendStream = db.watchEntriesBetween(
        first, DateTime(last.year, last.month + 1));
    if (notify) setState(() {});
  }

  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDateRange: _custom ??
          DateTimeRange(
              start: DateTime(now.year, now.month), end: DateTime.now()),
    );
    if (picked == null) return;
    _custom = picked;
    _range = _Range.custom;
    _reload();
  }

  List<EntryView> _filter(List<EntryView> items) => items
      .where((v) => _accountId == null || v.entry.accountId == _accountId)
      .toList();

  Widget _periodSwitcher() {
    switch (_range) {
      case _Range.month:
        return MonthSwitcher(
          month: _month,
          onChanged: (m) {
            _month = m;
            _reload();
          },
        );
      case _Range.year:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () {
                _year--;
                _reload();
              },
            ),
            Text('$_year 年',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () {
                _year++;
                _reload();
              },
            ),
          ],
        );
      case _Range.custom:
        return Center(
          child: TextButton.icon(
            onPressed: _pickCustom,
            icon: const Icon(Icons.date_range_rounded),
            label: Text(_periodLabel,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('統計')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: SegmentedButton<_Range>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Range.month, label: Text('月')),
                ButtonSegment(value: _Range.year, label: Text('年')),
                ButtonSegment(value: _Range.custom, label: Text('自訂')),
              ],
              selected: {_range},
              onSelectionChanged: (s) {
                if (s.first == _Range.custom) {
                  _pickCustom();
                } else {
                  _range = s.first;
                  _reload();
                }
              },
            ),
          ),
          _periodSwitcher(),
          // 帳戶篩選
          StreamBuilder<List<Account>>(
            stream: _accStream,
            builder: (context, snap) {
              final accounts = snap.data ?? const <Account>[];
              if (accounts.length < 2) return const SizedBox.shrink();
              return SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const Text('全部帳戶'),
                        selected: _accountId == null,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _accountId = null),
                      ),
                    ),
                    for (final a in accounts)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(a.name),
                          selected: _accountId == a.id,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _accountId = a.id),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('支出')),
                ButtonSegment(value: true, label: Text('收入')),
              ],
              selected: {_income},
              onSelectionChanged: (s) => setState(() => _income = s.first),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StreamBuilder<List<EntryView>>(
              stream: _periodStream,
              builder: (context, snap) => _BreakdownCard(
                income: _income,
                items: _filter(snap.data ?? const <EntryView>[])
                    .where((v) => v.isIncome == _income)
                    .toList(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StreamBuilder<List<EntryView>>(
              stream: _trendStream,
              builder: (context, snap) => _TrendCard(
                title: switch (_range) {
                  _Range.month => '近六個月',
                  _Range.year => '$_year 年每月',
                  _Range.custom => '區間內每月',
                },
                months: _trendMonths,
                items: _filter(snap.data ?? const <EntryView>[]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分類佔比
class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.income, required this.items});

  final bool income;
  final List<EntryView> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final totals = <int, (TxCategory, int)>{};
    for (final v in items) {
      final cur = totals[v.category.id];
      totals[v.category.id] = (v.category, (cur?.$2 ?? 0) + v.entry.amount);
    }
    final list = totals.values.toList()..sort((a, b) => b.$2.compareTo(a.$2));
    final sum = list.fold<int>(0, (s, e) => s + e.$2);

    if (sum == 0) {
      return const Card(
        child: EmptyHint('這個月沒有資料', icon: Icons.pie_chart_outline_rounded),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            SizedBox(
              height: 210,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    PieChartData(
                      sectionsSpace: 3,
                      centerSpaceRadius: 72,
                      startDegreeOffset: -90,
                      sections: [
                        for (final (c, amount) in list)
                          PieChartSectionData(
                            value: amount.toDouble(),
                            color: Color(c.color),
                            radius: 22,
                            showTitle: false,
                          ),
                      ],
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(income ? '總收入' : '總支出',
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      Text(formatMoney(sum),
                          style:
                              moneyStyle(24, FontWeight.w800, scheme.onSurface)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            for (final (c, amount) in list)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    CategoryAvatar(icon: c.icon, color: c.color, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(c.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                              ),
                              MoneyText(amount, fontSize: 14),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: amount / sum,
                              minHeight: 6,
                              color: Color(c.color),
                              backgroundColor: scheme.surfaceContainerHigh,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 48,
                      child: Text(
                        '${(amount * 100 / sum).toStringAsFixed(1)}%',
                        textAlign: TextAlign.end,
                        style: moneyStyle(
                            12, FontWeight.w500, scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 近六個月收入／支出長條圖
class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.title,
    required this.months,
    required this.items,
  });

  final String title;
  final List<DateTime> months;
  final List<EntryView> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inc = incomeColor(context);
    final exp = expenseColor(context);

    final n = months.length;
    final incomes = List<int>.filled(n, 0);
    final expenses = List<int>.filled(n, 0);
    for (final v in items) {
      final d = v.entry.date;
      final i = months.indexWhere((m) => m.year == d.year && m.month == d.month);
      if (i < 0) continue;
      if (v.isIncome) {
        incomes[i] += v.entry.amount;
      } else {
        expenses[i] += v.entry.amount;
      }
    }
    final maxValue =
        [...incomes, ...expenses].fold<int>(0, (a, b) => math.max(a, b));
    final maxY = maxValue == 0 ? 1.0 : maxValue * 1.15;

    final double rodWidth = n > 8 ? 6 : 10;
    final avgExpense = n == 0 ? 0 : expenses.fold<int>(0, (a, b) => a + b) ~/ n;

    Widget legend(Color c, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                  color: c, borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(width: 6),
            Text(text,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                legend(inc, '收入'),
                const SizedBox(width: 14),
                legend(exp, '支出'),
              ],
            ),
            const SizedBox(height: 4),
            Text('平均每月支出 ${formatMoney(avgExpense)}',
                style: moneyStyle(12, FontWeight.w500, scheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            SizedBox(
              height: 180,
              child: BarChart(
                BarChartData(
                  maxY: maxY,
                  alignment: BarChartAlignment.spaceAround,
                  barTouchData: BarTouchData(enabled: false),
                  gridData: FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    leftTitles:
                        AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles:
                        AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    topTitles:
                        AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (value, meta) {
                          final i = value.toInt();
                          if (i < 0 || i >= months.length) {
                            return const SizedBox.shrink();
                          }
                          final current = i == months.length - 1;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              '${months[i].month}月',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight:
                                    current ? FontWeight.w700 : FontWeight.w400,
                                color: current
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: [
                    for (var i = 0; i < n; i++)
                      BarChartGroupData(
                        x: i,
                        barsSpace: 4,
                        barRods: [
                          BarChartRodData(
                            toY: incomes[i].toDouble(),
                            color: inc,
                            width: rodWidth,
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4)),
                          ),
                          BarChartRodData(
                            toY: expenses[i].toDouble(),
                            color: exp,
                            width: rodWidth,
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4)),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
