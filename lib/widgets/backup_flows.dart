import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/backup.dart';
import '../data/crypto.dart';
import '../theme.dart';
import '../utils/download.dart';
import '../utils/format.dart';
import '../utils/pick_file.dart';
import 'common.dart';

/// 備份相關的操作流程（設定頁和首頁提醒共用）
class BackupFlows {
  static BackupService get _service => BackupService(db);

  static Future<void> _guard(
      BuildContext context, Future<void> Function() job) async {
    try {
      await job();
    } on BackupPasswordWrong {
      if (context.mounted) showSnack(context, '密碼錯誤，或備份檔已損毀');
    } on FormatException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    } catch (e) {
      if (context.mounted) showSnack(context, '失敗：$e');
    }
  }

  /// 完整備份（可加密）
  static Future<void> exportFull(BuildContext context) => _guard(context, () async {
        final password = await passwordDialog(
          context,
          title: '設定備份密碼',
          message: '建議加密：檔案弄丟時別人也打不開。\n'
              '密碼忘記就無法還原，請記好。',
          confirm: true,
          allowEmpty: true,
        );
        if (password == null || !context.mounted) return;

        final json = await withProgress(
          context,
          password.isEmpty ? '正在整理資料…' : '正在加密，約需幾秒…',
          () => _service.exportJson(password: password),
        );
        if (!context.mounted) return;
        final suffix = password.isEmpty ? '' : '_encrypted';
        final msg = await saveTextFile(
          context,
          'ledger_backup_${formatCompactDate(DateTime.now())}$suffix.json',
          json,
          mime: 'application/json',
        );
        if (msg == null) return;
        await _service.markBackedUp();
        if (context.mounted) showSnack(context, msg);
      });

  /// 從備份還原：先預覽內容，確認後才覆蓋
  static Future<void> restore(BuildContext context) => _guard(context, () async {
        final text = await pickTextFile(context, ['json']);
        if (text == null || !context.mounted) return;

        BackupData data;
        try {
          data = await _service.parseBackup(text);
        } on BackupPasswordRequired {
          if (!context.mounted) return;
          final password = await passwordDialog(context,
              title: '輸入備份密碼', message: '這個備份檔有加密。');
          if (password == null || !context.mounted) return;
          data = await withProgress(context, '正在解密…',
              () => _service.parseBackup(text, password: password));
        }
        if (!context.mounted) return;

        final when = data.exportedAt == null
            ? ''
            : '\n備份時間：${formatDate(data.exportedAt!.toLocal())}';
        final ok = await confirmDialog(
          context,
          '用這個備份覆蓋目前的資料？',
          message: '備份內容：${data.summary}$when\n\n'
              '目前 App 裡的所有資料都會被取代，無法復原。',
          confirmText: '覆蓋',
        );
        if (!ok || !context.mounted) return;
        await _service.restore(data);
        if (context.mounted) showSnack(context, '已從備份還原');
      });

  static Future<void> exportCsv(BuildContext context) => _guard(context, () async {
        final csv = await _service.exportCsv();
        if (!context.mounted) return;
        final msg = await saveTextFile(
          context,
          'ledger_${formatCompactDate(DateTime.now())}.csv',
          csv,
          mime: 'text/csv',
        );
        if (msg != null && context.mounted) showSnack(context, msg);
      });

  static Future<void> importCsv(BuildContext context) => _guard(context, () async {
        final text = await pickTextFile(context, ['csv']);
        if (text == null) return;
        final r = await _service.importCsv(text);
        if (!context.mounted) return;
        showSnack(
          context,
          r.skipped == 0
              ? '已匯入 ${r.imported} 筆'
              : '已匯入 ${r.imported} 筆，略過 ${r.skipped} 筆（重複或格式不正確）',
        );
      });
}

/// 首頁的備份提醒：超過 7 天沒備份（或從沒備份過）就出現
class BackupReminder extends StatefulWidget {
  const BackupReminder({super.key, required this.hasData});

  final bool hasData;

  static const remindAfter = Duration(days: 7);
  static const snoozeKey = 'backup_snooze_until';

  @override
  State<BackupReminder> createState() => _BackupReminderState();
}

class _BackupReminderState extends State<BackupReminder> {
  late final Stream<String?> _last = db.watchSetting(BackupService.lastBackupKey);
  late final Stream<String?> _snooze = db.watchSetting(BackupReminder.snoozeKey);

  @override
  Widget build(BuildContext context) {
    if (!widget.hasData) return const SizedBox.shrink();
    return StreamBuilder<String?>(
      stream: _last,
      builder: (context, lastSnap) => StreamBuilder<String?>(
        stream: _snooze,
        builder: (context, snoozeSnap) {
          if (lastSnap.connectionState == ConnectionState.waiting) {
            return const SizedBox.shrink();
          }
          final now = DateTime.now();
          final snoozeUntil = DateTime.tryParse(snoozeSnap.data ?? '');
          if (snoozeUntil != null && now.isBefore(snoozeUntil)) {
            return const SizedBox.shrink();
          }
          final last = DateTime.tryParse(lastSnap.data ?? '');
          if (last != null && now.difference(last) < BackupReminder.remindAfter) {
            return const SizedBox.shrink();
          }
          final text = last == null
              ? '還沒有備份過。資料只存在這個裝置上，建議現在備份一次。'
              : '已經 ${now.difference(last).inDays} 天沒有備份了。';
          return _banner(context, text);
        },
      ),
    );
  }

  Widget _banner(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.gold.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, color: scheme.primary, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(text)),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => db.setSetting(
                    BackupReminder.snoozeKey,
                    DateTime.now()
                        .add(const Duration(days: 1))
                        .toIso8601String(),
                  ),
                  child: const Text('明天再說'),
                ),
                TextButton(
                  onPressed: () => BackupFlows.exportFull(context),
                  child: const Text('立即備份'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
