import 'package:flutter/material.dart';

import '../app_state.dart';
import '../cloud/supabase_cloud.dart';
import '../data/backup.dart';
import '../utils/format.dart';
import '../widgets/backup_flows.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'admin_page.dart';
import 'budget_page.dart';
import 'categories_page.dart';
import 'recurring_page.dart';

/// 設定：外觀、管理、資料備份、資料安全說明
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Stream<String?> _lastBackup =
      db.watchSetting(BackupService.lastBackupKey);

  void _push(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget tile(IconData icon, String title, VoidCallback onTap,
            {String? subtitle, bool chevron = true}) =>
        ListTile(
          leading: Icon(icon),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: chevron ? const Icon(Icons.chevron_right_rounded) : null,
          onTap: onTap,
        );

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          if (cloud != null) ...[
            const SectionHeader('帳號'),
            Card(
              child: ValueListenableBuilder<UserProfile?>(
                valueListenable: currentProfile,
                builder: (context, profile, _) => Column(
                  children: [
                    tile(
                      profile == null
                          ? Icons.cloud_outlined
                          : Icons.cloud_done_outlined,
                      profile == null ? '登入並同步到雲端' : profile.label,
                      () => _push(const AccountPage()),
                      subtitle: profile == null
                          ? '換手機或換電腦也能看到自己的帳'
                          : '帳號與同步',
                    ),
                    if (profile?.isAdmin == true) ...[
                      const Divider(indent: 56),
                      tile(Icons.admin_panel_settings_outlined, '管理員後台',
                          () => _push(const AdminPage())),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SectionHeader('外觀'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ValueListenableBuilder<ThemeMode>(
                valueListenable: themeMode,
                builder: (context, mode, child) => SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_rounded),
                        label: Text('深色')),
                    ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_rounded),
                        label: Text('淺色')),
                    ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_rounded),
                        label: Text('跟隨系統')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) {
                    themeMode.value = s.first;
                    db.setSetting('theme', s.first.name);
                  },
                ),
              ),
            ),
          ),
          const SectionHeader('管理'),
          Card(
            child: Column(
              children: [
                tile(Icons.category_rounded, '分類與圖示',
                    () => _push(const CategoriesPage()),
                    subtitle: '新增、修改、拖曳排序'),
                const Divider(indent: 56),
                tile(Icons.savings_rounded, '預算',
                    () => _push(const BudgetPage())),
                const Divider(indent: 56),
                tile(Icons.event_repeat_rounded, '固定收支',
                    () => _push(const RecurringPage())),
              ],
            ),
          ),
          SectionHeader(
            '資料備份',
            trailing: StreamBuilder<String?>(
              stream: _lastBackup,
              builder: (context, snap) {
                final last = DateTime.tryParse(snap.data ?? '');
                return Text(
                  last == null ? '還沒備份過' : '上次：${formatDate(last)}',
                  style:
                      TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                );
              },
            ),
          ),
          Card(
            child: Column(
              children: [
                tile(Icons.backup_rounded, '完整備份',
                    () => BackupFlows.exportFull(context),
                    subtitle: '所有資料存成一個檔案，可以設密碼加密',
                    chevron: false),
                const Divider(indent: 56),
                tile(Icons.restore_rounded, '從備份還原',
                    () => BackupFlows.restore(context),
                    subtitle: '會先顯示備份內容，確認後才覆蓋',
                    chevron: false),
                const Divider(indent: 56),
                tile(Icons.file_download_rounded, '匯出 CSV',
                    () => BackupFlows.exportCsv(context),
                    subtitle: '收支和轉帳，可以用 Excel 開啟（不加密）',
                    chevron: false),
                const Divider(indent: 56),
                tile(Icons.file_upload_rounded, '匯入 CSV',
                    () => BackupFlows.importCsv(context),
                    subtitle: '格式同匯出檔，重複的紀錄會自動略過',
                    chevron: false),
              ],
            ),
          ),
          const SectionHeader('資料安全'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '${cloud?.user == null ? '• 目前沒有登入，所有資料只存在這台裝置上。\n' : '• 已登入：資料會同步到雲端（Supabase，東京機房），只有你自己讀得到；管理員看不到帳目內容。\n'}'
                '• 加密備份使用 AES-256-GCM，金鑰由你的密碼經 PBKDF2（60 萬次）產生；'
                '密碼忘記就無法還原。\n'
                '• CSV 是明文，含有你的收支紀錄，請小心保管。\n'
                '• 在 iPhone 上請從主畫面圖示開啟；沒有登入的話，換瀏覽器或清除網站資料，資料就會消失。',
                style: TextStyle(
                    fontSize: 13, height: 1.6, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
