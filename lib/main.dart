import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_state.dart';
import 'cloud/supabase_cloud.dart';
import 'cloud/sync_service.dart';
import 'data/database.dart';
import 'pages/shell_page.dart';
import 'theme.dart';

const _zhTW =
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = AppDatabase();

  try {
    themeMode.value = switch (await db.getSetting('theme')) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };
  } catch (e, st) {
    debugPrint('讀取設定失敗：$e\n$st');
  }

  // 雲端（有設定才會啟用）。連不上網路也不影響本機使用。
  try {
    final c = await SupabaseCloud.init();
    if (c != null) {
      cloud = c;
      syncService = SyncService(db: db, api: c, deviceName: deviceName);
      c.authChanges.listen((_) => refreshSession());
      await refreshSession();
      // 先拿其他裝置的修改（最多等 5 秒，沒網路就先用本機資料）
      if (c.user != null) {
        await syncService!.sync().timeout(const Duration(seconds: 5),
            onTimeout: () => SyncOutcome.failed);
      }
    }
  } catch (e, st) {
    debugPrint('雲端初始化失敗：$e\n$st');
  }

  // 補記到期的固定收支（在同步之後，避免兩台裝置各補一次）
  try {
    await db.runRecurring();
  } catch (e, st) {
    debugPrint('固定收支補記失敗：$e\n$st');
  }

  runApp(const LedgerApp());
}

class LedgerApp extends StatelessWidget {
  const LedgerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (context, mode, child) => MaterialApp(
        title: '記帳本',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        locale: _zhTW,
        supportedLocales: const [_zhTW, Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const ShellPage(),
      ),
    );
  }
}
