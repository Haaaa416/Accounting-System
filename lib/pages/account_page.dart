import 'package:flutter/material.dart';

import '../app_state.dart';
import '../cloud/cloud_config.dart';
import '../cloud/supabase_cloud.dart';
import '../cloud/sync_service.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import 'admin_page.dart';

/// 帳號與同步：登入（Email 驗證碼）、同步狀態、處理衝突、登出
class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = cloud;
    return Scaffold(
      appBar: AppBar(title: const Text('帳號與同步')),
      body: (!CloudConfig.enabled || c == null)
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Text('這個版本沒有設定雲端功能，資料只存在這台裝置上。'),
            )
          : ValueListenableBuilder<UserProfile?>(
              valueListenable: currentProfile,
              builder: (context, profile, _) => c.user == null
                  ? _LoginForm(cloud: c)
                  : _AccountView(cloud: c, profile: profile),
            ),
    );
  }
}

// ───────────────────────── 登入 ─────────────────────────

class _LoginForm extends StatefulWidget {
  const _LoginForm({required this.cloud});
  final SupabaseCloud cloud;

  @override
  State<_LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<_LoginForm> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _emailValid =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyCloudError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(() async {
        await widget.cloud.sendLoginCode(_email.text);
        if (mounted) setState(() => _codeSent = true);
      });

  Future<void> _verify() {
    // 登入成功後這個表單會被換成帳號畫面（自己會被移除），
    // 所以用最上層 Navigator 的 context 來顯示同步的對話框
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    return _run(() async {
      await widget.cloud.verifyLoginCode(_email.text, _code.text);
      await refreshSession();
      if (rootContext.mounted) await firstSync(rootContext);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Icon(Icons.cloud_outlined, size: 56, color: scheme.primary),
        const SizedBox(height: 12),
        const Text(
          '登入後，資料會同步到雲端，換手機或換電腦都能看到。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15),
        ),
        const SizedBox(height: 4),
        Text(
          '不用設定密碼：每次登入會寄一組驗證碼到你的信箱。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _email,
          enabled: !_codeSent && !_busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Email',
            prefixIcon: Icon(Icons.mail_outline_rounded),
          ),
        ),
        if (_codeSent) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: 10,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _verify(),
            decoration: const InputDecoration(
              labelText: '信箱收到的驗證碼',
              prefixIcon: Icon(Icons.pin_outlined),
              counterText: '',
            ),
          ),
          const SizedBox(height: 4),
          Text('驗證碼有效時間有限，沒收到的話請看看垃圾郵件匣。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: scheme.error)),
        ],
        const SizedBox(height: 20),
        if (!_codeSent)
          FilledButton(
            onPressed: _busy || !_emailValid ? null : _send,
            child: _busy
                ? const SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator())
                : const Text('寄送驗證碼'),
          )
        else ...[
          FilledButton(
            onPressed: _busy || _code.text.trim().length < 6 ? null : _verify,
            child: _busy
                ? const SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator())
                : const Text('登入'),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                      _codeSent = false;
                      _code.clear();
                    }),
            child: const Text('換一個 Email／重新寄送'),
          ),
        ],
        const SizedBox(height: 24),
        Text(
          '目前只開放受邀請的朋友使用。管理員看不到你的帳目內容。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// 登入後第一次同步：兩邊都有資料時，讓使用者選要留哪一份
Future<void> firstSync(BuildContext context) async {
  final s = syncService;
  if (s == null) return;
  final outcome = await withProgress(context, '正在同步…', s.sync);
  if (!context.mounted) return;
  switch (outcome) {
    case SyncOutcome.conflict:
      await resolveConflictDialog(context);
    case SyncOutcome.uploaded:
      showSnack(context, '已把這台裝置的資料上傳到雲端');
    case SyncOutcome.downloaded:
      showSnack(context, '已下載雲端的資料');
    case SyncOutcome.failed:
      showSnack(context, '同步失敗：${s.error ?? ''}');
    case SyncOutcome.nothingToDo:
      break;
  }
}

/// 衝突時讓使用者選擇
Future<void> resolveConflictDialog(BuildContext context) async {
  final s = syncService;
  if (s == null) return;
  final remote = s.conflictRemote;
  final when = remote == null
      ? ''
      : '雲端的資料最後在 ${formatDate(remote.updatedAt.toLocal())} '
          '${remote.updatedAt.toLocal().hour.toString().padLeft(2, '0')}:'
          '${remote.updatedAt.toLocal().minute.toString().padLeft(2, '0')}'
          '${remote.device == null ? '' : '（${remote.device}）'}更新。\n\n';
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('雲端和這台裝置的資料不一樣'),
      content: Text(
        '$when'
        '請選擇要保留哪一份。另一份會被取代，無法復原。\n\n'
        '不確定的話，可以先按「取消」，到設定裡做一次完整備份再回來選。',
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'local'),
          child: const Text('用這台裝置的'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(80, 44)),
          onPressed: () => Navigator.pop(ctx, 'cloud'),
          child: const Text('用雲端的'),
        ),
      ],
    ),
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'cloud') {
    await withProgress(context, '正在下載…', s.resolveUseCloud);
  } else {
    await withProgress(context, '正在上傳…', s.resolveKeepLocal);
  }
  if (context.mounted && s.status == SyncStatus.idle) {
    showSnack(context, '已同步');
  }
}

// ───────────────────────── 已登入 ─────────────────────────

class _AccountView extends StatelessWidget {
  const _AccountView({required this.cloud, required this.profile});

  final SupabaseCloud cloud;
  final UserProfile? profile;

  Future<void> _editName(BuildContext context) async {
    final ctrl = TextEditingController(text: profile?.displayName ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('暱稱'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          decoration: const InputDecoration(hintText: '朋友會看到這個名字'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(80, 44)),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('儲存'),
          ),
        ],
      ),
    );
    if (name == null) return;
    try {
      await cloud.updateDisplayName(name);
      await refreshSession();
    } catch (e) {
      if (context.mounted) showSnack(context, friendlyCloudError(e));
    }
  }

  Future<void> _signOut(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('登出'),
        content: const Text('要把這台裝置上的資料一起清除嗎？\n\n'
            '如果這是別人的裝置或公用電腦，請選「清除」。'
            '資料在雲端還有一份，之後登入就會下載回來。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: const Text('保留資料'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(80, 44)),
            onPressed: () => Navigator.pop(ctx, 'wipe'),
            child: const Text('清除並登出'),
          ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;

    final s = syncService;
    // 登出前先把最後的修改上傳
    if (s != null && s.status != SyncStatus.conflict) await s.sync();
    await s?.stop();
    await s?.forget();
    if (choice == 'wipe') await db.resetToDefaults();
    await cloud.signOut();
    await refreshSession();
    if (context.mounted) {
      showSnack(context, choice == 'wipe' ? '已登出，並清除這台裝置的資料' : '已登出');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = profile;
    final s = syncService;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        const SectionHeader('帳號'),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: scheme.primary.withValues(alpha: 0.18),
                  foregroundColor: scheme.primary,
                  child: Text(
                    (p?.label ?? cloud.user?.email ?? '?').characters.first
                        .toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                title: Text(p?.label ?? cloud.user?.email ?? '',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(cloud.user?.email ?? ''),
                trailing: p?.isAdmin == true
                    ? Chip(
                        label: const Text('管理員'),
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(color: scheme.primary),
                      )
                    : null,
              ),
              const Divider(indent: 72),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('暱稱'),
                trailing: Text(p?.displayName ?? '未設定',
                    style: TextStyle(color: scheme.onSurfaceVariant)),
                onTap: () => _editName(context),
              ),
              if (p?.isAdmin == true) ...[
                const Divider(indent: 72),
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: const Text('管理員後台'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AdminPage()),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SectionHeader('同步'),
        if (s != null)
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => Card(
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(_statusIcon(s.status),
                        color: s.status == SyncStatus.conflict ||
                                s.status == SyncStatus.error
                            ? scheme.error
                            : scheme.primary),
                    title: Text(_statusText(s.status)),
                    subtitle: Text(s.lastSyncedAt == null
                        ? '還沒同步過'
                        : '上次同步：${formatDate(s.lastSyncedAt!)} '
                            '${s.lastSyncedAt!.hour.toString().padLeft(2, '0')}:'
                            '${s.lastSyncedAt!.minute.toString().padLeft(2, '0')}'),
                  ),
                  if (s.status == SyncStatus.error && s.error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(friendlyCloudError(s.error!),
                          style: TextStyle(fontSize: 12, color: scheme.error)),
                    ),
                  const Divider(indent: 72),
                  if (s.status == SyncStatus.conflict)
                    ListTile(
                      leading: Icon(Icons.call_split_rounded,
                          color: scheme.error),
                      title: const Text('處理衝突'),
                      subtitle: const Text('選擇要保留雲端還是這台裝置的資料'),
                      onTap: () => resolveConflictDialog(context),
                    )
                  else
                    ListTile(
                      leading: const Icon(Icons.sync_rounded),
                      title: const Text('立即同步'),
                      enabled: s.status != SyncStatus.syncing,
                      onTap: () => firstSync(context),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          '資料會自動同步：修改後幾秒內上傳，打開 App 時下載其他裝置的修改。'
          '管理員看不到你的帳目內容，只看得到 Email、暱稱、註冊時間和紀錄筆數。',
          style: TextStyle(
              fontSize: 12, height: 1.6, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        OutlinedButton.icon(
          onPressed: () => _signOut(context),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('登出'),
        ),
      ],
    );
  }

  static IconData _statusIcon(SyncStatus s) => switch (s) {
        SyncStatus.off => Icons.cloud_off_outlined,
        SyncStatus.idle => Icons.cloud_done_outlined,
        SyncStatus.syncing => Icons.cloud_sync_outlined,
        SyncStatus.conflict => Icons.report_problem_outlined,
        SyncStatus.error => Icons.cloud_off_outlined,
      };

  static String _statusText(SyncStatus s) => switch (s) {
        SyncStatus.off => '沒有同步',
        SyncStatus.idle => '已同步',
        SyncStatus.syncing => '同步中…',
        SyncStatus.conflict => '雲端和這台裝置的資料不一樣',
        SyncStatus.error => '同步失敗，稍後會再試',
      };
}

/// 首頁上的同步提醒（只有衝突或錯誤時出現）
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final s = syncService;
    if (s == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (s.status != SyncStatus.conflict) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Material(
            color: scheme.error.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              leading: Icon(Icons.call_split_rounded, color: scheme.error),
              title: const Text('雲端和這台裝置的資料不一樣'),
              subtitle: const Text('點這裡選擇要保留哪一份'),
              onTap: () => resolveConflictDialog(context),
            ),
          ),
        );
      },
    );
  }
}
