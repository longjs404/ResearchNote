import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;

import '../../core/util.dart';
import '../common.dart';

/// 另存为（电脑上弹保存对话框，手机上用系统的“保存到”）。
Future<void> saveBytes(BuildContext context, String fileName, List<int> bytes, String mime) async {
  await guarded(context, () async {
    final uri = await FilePicker.saveFile(
      fileName: safeFileName(fileName, max: 120),
      bytes: Uint8List.fromList(bytes),
      mimeType: mime,
    );
    if (uri != null && context.mounted) toast(context, '已保存（${humanBytes(bytes.length)}）');
  });
}

/// 用系统默认程序打开（.ics 交给日历、.docx 交给 Word）。
Future<void> openBytes(BuildContext context, String fileName, List<int> bytes) async {
  final app = appOf(context, listen: false);
  await guarded(context, () async {
    final dir = Directory(app.paths.exportsDir)..createSync(recursive: true);
    final f = File(p.join(dir.path, safeFileName(fileName, max: 120)));
    await f.writeAsBytes(bytes, flush: true);
    final r = await OpenFilex.open(f.path);
    if (r.type != ResultType.done && context.mounted) {
      toast(context, '没有能打开 ${p.extension(fileName)} 的程序：文件在 ${f.path}');
    }
  });
}
