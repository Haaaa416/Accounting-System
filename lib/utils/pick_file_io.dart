import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 手機／桌面版：請使用者貼上檔案內容（預先帶入剪貼簿裡的文字）
Future<String?> pickTextFile(
    BuildContext context, List<String> extensions) async {
  final clip = await Clipboard.getData(Clipboard.kTextPlain);
  if (!context.mounted) return null;
  final ctrl = TextEditingController(text: clip?.text ?? '');
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('貼上 ${extensions.join('/').toUpperCase()} 內容'),
      content: SizedBox(
        width: 480,
        child: TextField(
          controller: ctrl,
          maxLines: 10,
          decoration: const InputDecoration(hintText: '把檔案內容貼在這裡'),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(80, 44)),
          onPressed: () => Navigator.pop(ctx, ctrl.text),
          child: const Text('匯入'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return (result == null || result.trim().isEmpty) ? null : result;
}
