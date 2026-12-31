import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import 'accounts_page.dart';
import 'debts_page.dart';
import 'home_page.dart';
import 'settings_page.dart';
import 'stats_page.dart';

/// 底部導覽列：明細／統計／帳戶／欠款／設定
class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  int _index = 0;
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // 固定收支：回到 App 時和每小時檢查一次，不用重開 App 也會補記
    _lifecycle = AppLifecycleListener(onResume: _runRecurring);
    _timer = Timer.periodic(const Duration(hours: 1), (_) => _runRecurring());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _timer.cancel();
    super.dispose();
  }

  Future<void> _runRecurring() async {
    try {
      // 先拿其他裝置的修改，再補記固定收支，避免兩台裝置各補一次
      await syncService?.sync();
      await db.runRecurring();
    } catch (e) {
      debugPrint('固定收支補記失敗：$e');
    }
  }

  static const _pages = [
    HomePage(),
    StatsPage(),
    AccountsPage(),
    DebtsPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: '明細',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded),
            label: '統計',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: '帳戶',
          ),
          NavigationDestination(
            icon: Icon(Icons.handshake_outlined),
            selectedIcon: Icon(Icons.handshake_rounded),
            label: '欠款',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: '設定',
          ),
        ],
      ),
    );
  }
}
