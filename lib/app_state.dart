import 'package:flutter/material.dart';

import 'cloud/supabase_cloud.dart';
import 'cloud/sync_service.dart';
import 'data/database.dart';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
/// 整個 App 共用的資料庫（在 main() 裡建立）
late final AppDatabase db;

/// 目前的主題模式，改變時整個 App 會跟著切換
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.dark);

/// 雲端（沒有設定 Supabase 時是 null，App 只用本機資料）
SupabaseCloud? cloud;

/// 雲端同步（沒有設定 Supabase 時是 null）
SyncService? syncService;

/// 目前登入的使用者；沒登入是 null
final currentProfile = ValueNotifier<UserProfile?>(null);

/// 這台裝置的名稱，同步時記錄是哪台裝置改的
String get deviceName => kIsWeb ? 'web' : defaultTargetPlatform.name;

/// 登入狀態改變時呼叫：更新個人資料、開始或停止同步
Future<void> refreshSession() async {
  final c = cloud;
  final s = syncService;
  if (c == null || s == null) return;
  if (c.user == null) {
    currentProfile.value = null;
    await s.stop();
    return;
  }
  try {
    currentProfile.value = await c.fetchProfile();
    await c.touchLastSeen();
  } catch (e) {
    debugPrint('讀取個人資料失敗：$e');
  }
  await s.start();
}
