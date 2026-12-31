import 'package:supabase_flutter/supabase_flutter.dart';

import 'cloud_api.dart';
import 'cloud_config.dart';

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
  });

  factory UserProfile.fromRow(Map<String, dynamic> r) => UserProfile(
        id: r['id'] as String,
        email: r['email'] as String,
        displayName: r['display_name'] as String?,
        role: r['role'] as String? ?? 'user',
      );

  final String id;
  final String email;
  final String? displayName;
  final String role;

  bool get isAdmin => role == 'admin';
  String get label =>
      (displayName == null || displayName!.isEmpty) ? email : displayName!;
}

/// 管理員看到的帳號資料（沒有帳目內容）
class AdminUserRow {
  const AdminUserRow({
    required this.id,
    required this.email,
    required this.displayName,
    required this.role,
    required this.createdAt,
    required this.lastSeenAt,
    required this.entryCount,
    required this.sizeBytes,
    required this.syncedAt,
  });

  factory AdminUserRow.fromRow(Map<String, dynamic> r) => AdminUserRow(
        id: r['id'] as String,
        email: r['email'] as String,
        displayName: r['display_name'] as String?,
        role: r['role'] as String? ?? 'user',
        createdAt: DateTime.parse(r['created_at'] as String),
        lastSeenAt: _date(r['last_seen_at']),
        entryCount: (r['entry_count'] as num?)?.toInt(),
        sizeBytes: (r['size_bytes'] as num?)?.toInt(),
        syncedAt: _date(r['synced_at']),
      );

  final String id;
  final String email;
  final String? displayName;
  final String role;
  final DateTime createdAt;
  final DateTime? lastSeenAt;
  final int? entryCount;
  final int? sizeBytes;
  final DateTime? syncedAt;
}

class AllowedEmail {
  const AllowedEmail({
    required this.email,
    required this.note,
    required this.addedAt,
    required this.registered,
  });

  factory AllowedEmail.fromRow(Map<String, dynamic> r) => AllowedEmail(
        email: r['email'] as String,
        note: r['note'] as String?,
        addedAt: DateTime.parse(r['added_at'] as String),
        registered: r['registered'] as bool? ?? false,
      );

  final String email;
  final String? note;
  final DateTime addedAt;
  final bool registered;
}

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v) : null;

/// 把 Supabase 的錯誤轉成看得懂的中文
String friendlyCloudError(Object e) {
  final text = e is AuthException
      ? e.message
      : e is PostgrestException
          ? e.message
          : e.toString();
  if (text.contains('EMAIL_NOT_INVITED') ||
      text.contains('Database error saving new user')) {
    return '這個 Email 還沒有被邀請，請先請管理員把你加進名單';
  }
  if (text.contains('ADMIN_ONLY')) return '需要管理員權限';
  if (text.contains('SNAPSHOT_TOO_LARGE')) return '資料太大，無法同步（超過 5 MB）';
  if (text.toLowerCase().contains('expired') ||
      text.toLowerCase().contains('invalid')) {
    return '驗證碼錯誤或已過期，請重新取得';
  }
  if (text.toLowerCase().contains('rate limit') ||
      text.contains('security purposes')) {
    return '操作太頻繁，請稍等一下再試';
  }
  if (text.contains('Failed host lookup') ||
      text.contains('XMLHttpRequest') ||
      text.contains('ClientException')) {
    return '無法連線，請確認網路';
  }
  return text;
}

/// Supabase 的登入、個人資料、同步與管理員功能
class SupabaseCloud implements CloudApi {
  SupabaseCloud(this.client);

  final SupabaseClient client;

  /// 有設定雲端才會初始化；沒有設定回傳 null
  static Future<SupabaseCloud?> init() async {
    if (!CloudConfig.enabled) return null;
    await Supabase.initialize(
      url: CloudConfig.url,
      anonKey: CloudConfig.anonKey,
    );
    return SupabaseCloud(Supabase.instance.client);
  }

  User? get user => client.auth.currentUser;

  @override
  String? get userId => user?.id;

  Stream<AuthState> get authChanges => client.auth.onAuthStateChange;

  // ───────── 登入：寄驗證碼到信箱，再輸入驗證碼 ─────────

  Future<void> sendLoginCode(String email) => client.auth.signInWithOtp(
        email: email.trim().toLowerCase(),
        shouldCreateUser: true,
      );

  Future<void> verifyLoginCode(String email, String code) async {
    await client.auth.verifyOTP(
      email: email.trim().toLowerCase(),
      token: code.trim(),
      type: OtpType.email,
    );
  }

  Future<void> signOut() => client.auth.signOut();

  // ───────── 個人資料 ─────────

  Future<UserProfile?> fetchProfile() async {
    final uid = userId;
    if (uid == null) return null;
    final row =
        await client.from('profiles').select().eq('id', uid).maybeSingle();
    return row == null ? null : UserProfile.fromRow(row);
  }

  Future<void> updateDisplayName(String name) async {
    final uid = userId;
    if (uid == null) return;
    await client
        .from('profiles')
        .update({'display_name': name.trim().isEmpty ? null : name.trim()})
        .eq('id', uid);
  }

  Future<void> touchLastSeen() async {
    if (userId == null) return;
    await client.rpc('touch_last_seen');
  }

  // ───────── 同步 ─────────

  @override
  Future<RemoteSnapshot?> fetchSnapshot() async {
    final uid = userId;
    if (uid == null) return null;
    final row = await client
        .from('ledger_snapshots')
        .select('version, data, updated_at, device')
        .eq('user_id', uid)
        .maybeSingle();
    if (row == null) return null;
    return RemoteSnapshot(
      version: (row['version'] as num).toInt(),
      data: (row['data'] as Map).cast<String, dynamic>(),
      updatedAt: DateTime.parse(row['updated_at'] as String),
      device: row['device'] as String?,
    );
  }

  @override
  Future<SaveResult> saveSnapshot({
    required int expectedVersion,
    required Map<String, dynamic> data,
    required int schemaVersion,
    required int entryCount,
    String? device,
  }) async {
    final result = await client.rpc('save_snapshot', params: {
      'p_expected_version': expectedVersion,
      'p_data': data,
      'p_schema_version': schemaVersion,
      'p_entry_count': entryCount,
      'p_device': device,
    });
    final row = (result as List).first as Map<String, dynamic>;
    return SaveResult(
      ok: row['ok'] as bool,
      version: (row['new_version'] as num).toInt(),
    );
  }

  // ───────── 管理員（只有帳號資料，看不到帳目） ─────────

  Future<List<AdminUserRow>> adminListUsers() async {
    final rows = await client.rpc('admin_list_users') as List;
    return [
      for (final r in rows) AdminUserRow.fromRow(r as Map<String, dynamic>)
    ];
  }

  Future<List<AllowedEmail>> adminListAllowed() async {
    final rows = await client.rpc('admin_list_allowed') as List;
    return [
      for (final r in rows) AllowedEmail.fromRow(r as Map<String, dynamic>)
    ];
  }

  Future<void> adminAddAllowed(String email, {String? note}) async {
    await client.rpc('admin_add_allowed',
        params: {'p_email': email, 'p_note': note});
  }

  Future<void> adminRemoveAllowed(String email) async {
    await client.rpc('admin_remove_allowed', params: {'p_email': email});
  }
}
