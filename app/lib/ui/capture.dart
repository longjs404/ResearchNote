import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model.dart';
import '../core/notes.dart';
import 'common.dart';
import 'widgets/ai_tools.dart';
import 'widgets/audio_ui.dart';
import 'widgets/composer.dart';

/// 随手记：不用先选会议或项目，写一句就保存；没有 @人物 或 #项目 的进收件箱，以后再整理。
/// 支持速记写法：“? 问题”“! 决定”“> 待办 周五前”，也可以按麦克风说一句。
Future<void> quickCapture(BuildContext context, {Kind kind = Kind.idea, String initialText = ''}) async {
  final app = appOf(context, listen: false);
  String? savedId;
  var savedFiled = false;
  var next = '';
  await showPanel<void>(
    context,
    title: '随手记',
    builder: (c) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              '写一句就能保存。@名字 关联人物、#项目名 关联项目，都不写就先放进收件箱。'
              '开头写 ? 是问题、! 是决定、> 是待办；“周五前”“12月10日”会自动设成截止日。',
            ),
          ),
          Composer(
            initialKind: kind,
            initialText: initialText,
            autofocus: true,
            showSpeaker: false,
            onMic: () {
              next = 'voice';
              Navigator.pop(c);
            },
            onCamera: () {
              next = 'camera';
              Navigator.pop(c);
            },
            onSubmit: (r) {
              savedId = addFromComposer(app.notes, r, defaultOwnerMe: true);
              savedFiled = app.repo.entry(savedId!)?.filed ?? false;
              Navigator.pop(c);
            },
          ),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  if (next == 'voice') {
    await voiceMemo(context, kind: kind == Kind.note ? Kind.idea : kind);
    return;
  }
  if (next == 'camera') {
    await capturePhoto(context);
    return;
  }
  final id = savedId;
  if (id != null) {
    toast(
      context,
      savedFiled ? '已保存' : '已存入收件箱',
      action: SnackBarAction(label: '撤销', onPressed: () => app.notes.deleteEntry(id)),
    );
  }
}

/// 输入框的结果 → 记录（识别速记写法、截止日、负责人、理由；正文里的 DOI 自动关联文献）。
String addFromComposer(
  Notes notes,
  ComposerResult r, {
  String meeting = '',
  Map<String, Object?> extra = const {},
  bool defaultOwnerMe = false,
}) {
  final id = notes.addQuick(
    r.text,
    kind: r.kind,
    meeting: meeting,
    section: r.section,
    speaker: r.speaker,
    owner: r.owner,
    due: r.due,
    extra: extra,
  );
  final e = notes.repo.entry(id);
  if (e != null) {
    if (defaultOwnerMe && e.kind == Kind.action && e.owner.isEmpty) notes.updateEntry(id, {'owner': notes.meId});
    notes.linkDoisIn(id, e.body);
  }
  return id;
}

/// 拍照（或选图）识别：白板、幻灯片、手写笔记 → 文字和条目。
Future<void> capturePhoto(BuildContext context, {String meeting = ''}) async {
  final src = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('拍照'),
            onTap: () => Navigator.pop(c, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('从相册选'),
            onTap: () => Navigator.pop(c, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (src == null || !context.mounted) return;
  final x = await guarded(
    context,
    () => ImagePicker().pickImage(source: src, maxWidth: 2400, maxHeight: 2400, imageQuality: 88),
  );
  if (x == null || !context.mounted) return;
  final bytes = await x.readAsBytes();
  if (!context.mounted) return;
  await extractFromImage(context, bytes, x.mimeType ?? 'image/jpeg', meeting: meeting);
}
