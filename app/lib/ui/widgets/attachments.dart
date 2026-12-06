import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';

/// 附件一栏：照片（白板、幻灯片）、PDF、录音等。附件加密后经同步传到其他设备，手机上按需下载。
class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip({super.key, required this.ownerId});

  final String ownerId;

  static Future<void> addFile(BuildContext context, String ownerId) async {
    final app = appOf(context, listen: false);
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    for (final f in files) {
      await app.attachBytes(ownerId, await f.readAsBytes(), f.name);
    }
    if (context.mounted) toast(context, '已添加 ${files.length} 个附件');
  }

  static Future<void> addPhoto(BuildContext context, String ownerId) async {
    final app = appOf(context, listen: false);
    final x = await ImagePicker().pickImage(
      source: Platform.isAndroid ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 85,
    );
    if (x == null) return;
    final bytes = await x.readAsBytes();
    final name = x.name.isNotEmpty ? x.name : '照片_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await app.attachBytes(ownerId, bytes, name);
    if (context.mounted) toast(context, '已添加照片');
  }

  static Future<void> open(BuildContext context, Attachment a) async {
    final app = appOf(context, listen: false);
    final f = await app.attachmentFile(a);
    if (!context.mounted) return;
    if (f == null) {
      toast(context, '附件还没同步到这台设备，请稍后再试（需要能连上 OSS 或 Hub）');
      return;
    }
    if (a.isImage) {
      await showDialog<void>(
        context: context,
        builder: (c) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: InteractiveViewer(maxScale: 6, child: Image.file(f))),
              OverflowBar(
                children: [
                  TextButton(
                    onPressed: () => OpenFilex.open(f.path, type: a.mime),
                    child: const Text('用其他应用打开'),
                  ),
                  TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
                ],
              ),
            ],
          ),
        ),
      );
      return;
    }
    // 用原文件名的副本打开，方便系统识别类型
    final copy = File(
      '${app.paths.cacheDir}${Platform.pathSeparator}${a.sha.substring(0, 8)}-${safeFileName(a.name, max: 80)}',
    );
    if (!copy.existsSync()) await f.copy(copy.path);
    final r = await OpenFilex.open(copy.path, type: a.mime);
    if (r.type != ResultType.done && context.mounted) toast(context, '无法打开：${r.message}');
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.attachments(ownerId);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final a in list)
          InputChip(
            avatar: Icon(
              a.isImage
                  ? Icons.image_outlined
                  : a.mime.startsWith('audio/')
                  ? Icons.audiotrack
                  : a.mime == 'application/pdf'
                  ? Icons.picture_as_pdf_outlined
                  : Icons.attach_file,
              size: 18,
            ),
            label: Text(
              '${a.name}  ${humanBytes(a.size)}${app.blobs.has(a.sha) ? '' : '（未下载）'}',
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => open(context, a),
            onDeleted: () async {
              if (await confirm(context, '删除附件', '删除“${a.name}”？', ok: '删除', danger: true)) {
                app.store.delete(ET.attachment, a.id);
              }
            },
          ),
        ActionChip(
          avatar: const Icon(Icons.photo_camera_outlined, size: 18),
          label: Text(Platform.isAndroid ? '拍照' : '图片'),
          onPressed: () => guarded(context, () => addPhoto(context, ownerId)),
        ),
        ActionChip(
          avatar: const Icon(Icons.attach_file, size: 18),
          label: const Text('文件'),
          onPressed: () => guarded(context, () => addFile(context, ownerId)),
        ),
      ],
    );
  }
}
