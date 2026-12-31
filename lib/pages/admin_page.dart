import 'package:flutter/material.dart';

import '../app_state.dart';
import '../cloud/supabase_cloud.dart';
import '../utils/format.dart';
import '../widgets/common.dart';

/// 管理員後台：使用者列表（沒有帳目內容）與邀請名單
class AdminPage extends StatelessWidget {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = cloud;
    if (c == null || currentProfile.value?.isAdmin != true) {
      return Scaffold(
        appBar: AppBar(title: const Text('管理員後台')),
        body: const Center(child: Text('需要管理員權限')),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('管理員後台'),
          bottom: const TabBar(tabs: [Tab(text: '使用者'), Tab(text: '邀請名單')]),
        ),
        body: TabBarView(
          children: [_UsersTab(cloud: c), _InvitesTab(cloud: c)],
        ),
      ),
    );
  }
}

String _dateTime(DateTime? d) {
  if (d == null) return '—';
  final l = d.toLocal();
  return '${formatDate(l)} ${l.hour.toString().padLeft(2, '0')}:'
      '${l.minute.toString().padLeft(2, '0')}';
}

String _size(int? bytes) {
  if (bytes == null) return '—';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class _UsersTab extends StatefulWidget {
  const _UsersTab({required this.cloud});
  final SupabaseCloud cloud;

  @override
  State<_UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<_UsersTab> {
  late Future<List<AdminUserRow>> _future = widget.cloud.adminListUsers();

  Future<void> _reload() async {
    setState(() => _future = widget.cloud.adminListUsers());
    await _future;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<List<AdminUserRow>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(child: Text(friendlyCloudError(snap.error!)));
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final users = snap.data!;
        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Text(
                '共 ${users.length} 位使用者。這裡只有帳號資料，看不到任何人的帳目內容。',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              for (final u in users)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  u.displayName?.isNotEmpty == true
                                      ? '${u.displayName}（${u.email}）'
                                      : u.email,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (u.role == 'admin')
                                Text('管理員',
                                    style: TextStyle(
                                        fontSize: 12, color: scheme.primary)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _kv(context, '註冊', _dateTime(u.createdAt)),
                          _kv(context, '最後上線', _dateTime(u.lastSeenAt)),
                          _kv(context, '最後同步', _dateTime(u.syncedAt)),
                          _kv(context, '收支筆數',
                              u.entryCount == null ? '還沒同步' : '${u.entryCount}'),
                          _kv(context, '資料大小', _size(u.sizeBytes)),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                '要刪除某個帳號：到 Supabase Dashboard → Authentication → Users 刪除，'
                '他的雲端資料會一起刪掉。',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _kv(BuildContext context, String k, String v) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          children: [
            SizedBox(
              width: 72,
              child: Text(k,
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
            Expanded(child: Text(v, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );
}

class _InvitesTab extends StatefulWidget {
  const _InvitesTab({required this.cloud});
  final SupabaseCloud cloud;

  @override
  State<_InvitesTab> createState() => _InvitesTabState();
}

class _InvitesTabState extends State<_InvitesTab> {
  late Future<List<AllowedEmail>> _future = widget.cloud.adminListAllowed();

  void _reload() =>
      setState(() => _future = widget.cloud.adminListAllowed());

  Future<void> _add() async {
    final email = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('邀請朋友'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: email,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: note,
              maxLength: 60,
              decoration: const InputDecoration(labelText: '備註（例如名字）'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(80, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('加入名單'),
          ),
        ],
      ),
    );
    final e = email.text.trim();
    final n = note.text.trim();
    email.dispose();
    note.dispose();
    if (ok != true || e.isEmpty) return;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      if (mounted) showSnack(context, 'Email 格式不正確');
      return;
    }
    try {
      await widget.cloud.adminAddAllowed(e, note: n.isEmpty ? null : n);
      if (!mounted) return;
      showSnack(context, '已加入。請朋友打開 App → 設定 → 帳號與同步，用這個 Email 登入。');
      _reload();
    } catch (err) {
      if (mounted) showSnack(context, friendlyCloudError(err));
    }
  }

  Future<void> _remove(AllowedEmail a) async {
    final ok = await confirmDialog(
      context,
      '把 ${a.email} 移出名單？',
      message: a.registered
          ? '他已經註冊的帳號和資料不會被刪除，只是之後不能再用這個 Email 註冊新帳號。'
          : '他就不能用這個 Email 註冊了。',
      confirmText: '移除',
    );
    if (!ok) return;
    try {
      await widget.cloud.adminRemoveAllowed(a.email);
      _reload();
    } catch (err) {
      if (mounted) showSnack(context, friendlyCloudError(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: FutureBuilder<List<AllowedEmail>>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text(friendlyCloudError(snap.error!)));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final list = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
            children: [
              Text('只有名單裡的 Email 能註冊。',
                  style:
                      TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    for (var i = 0; i < list.length; i++) ...[
                      if (i > 0) const Divider(indent: 16),
                      ListTile(
                        title: Text(list[i].email),
                        subtitle: Text([
                          if (list[i].note != null) list[i].note!,
                          list[i].registered ? '已註冊' : '尚未註冊',
                        ].join(' · ')),
                        trailing: IconButton(
                          icon: const Icon(Icons.person_remove_outlined),
                          tooltip: '移出名單',
                          onPressed: () => _remove(list[i]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab-invite',
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('邀請朋友'),
      ),
    );
  }
}
