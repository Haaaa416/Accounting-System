/// 雲端設定，在建置時用 --dart-define 傳入（見 docs/cloud-setup.md）。
/// 沒有設定時，App 照樣可以用，只是沒有登入和同步功能。
class CloudConfig {
  static const url = String.fromEnvironment('SUPABASE_URL');

  /// Supabase 的 anon（或 publishable）key。
  /// 這把 key 本來就會出現在網頁裡，安全靠的是資料庫的 RLS 權限，不是保密這把 key。
  /// 絕對不要把 service_role（或 secret）key 放進 App。
  static const anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static bool get enabled => url.isNotEmpty && anonKey.isNotEmpty;
}
