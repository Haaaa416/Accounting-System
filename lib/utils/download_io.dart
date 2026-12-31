import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 手機／桌面版：把內容複製到剪貼簿，再由使用者貼到備忘錄或寄給自己。
/// （原生版目前不是主要使用方式，先用最不依賴套件的做法。）
Future<String?> saveTextFile(
  BuildContext context,
  String filename,
  String content, {
  String mime = 'text/plain',
}) async {
  await Clipboard.setData(ClipboardData(text: content));
  return '已複製到剪貼簿，請貼到備忘錄或檔案保存';
}
