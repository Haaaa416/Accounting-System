/// 雲端上的一份完整資料
class RemoteSnapshot {
  const RemoteSnapshot({
    required this.version,
    required this.data,
    required this.updatedAt,
    this.device,
  });

  final int version;
  final Map<String, dynamic> data;
  final DateTime updatedAt;
  final String? device;
}

/// 上傳結果：ok = false 代表雲端已經被別的裝置更新過，[version] 是雲端目前的版本
class SaveResult {
  const SaveResult({required this.ok, required this.version});
  final bool ok;
  final int version;
}

/// 同步需要的雲端功能。正式版是 Supabase，測試時用假的實作。
abstract class CloudApi {
  /// 目前登入的使用者 id；沒登入是 null
  String? get userId;

  Future<RemoteSnapshot?> fetchSnapshot();

  Future<SaveResult> saveSnapshot({
    required int expectedVersion,
    required Map<String, dynamic> data,
    required int schemaVersion,
    required int entryCount,
    String? device,
  });
}
