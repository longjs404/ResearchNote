import 'package:material_ui/material_ui.dart';

import '../core/model.dart';
import 'common.dart';
import 'widgets/composer.dart';

/// 随手记：不用先选会议或项目，写一句就保存；没有 @人物 或 #项目 的进收件箱，以后再整理。
Future<void> quickCapture(BuildContext context, {Kind kind = Kind.idea, String initialText = ''}) async {
  final app = appOf(context, listen: false);
  String? savedId;
  var savedFiled = false;
  await showPanel<void>(
    context,
    title: '随手记',
    builder: (c) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text('写一句就能保存。用 @名字 关联人物、#项目名 关联项目；都不写就先放进收件箱。'),
        ),
        Composer(
          initialKind: kind,
          initialText: initialText,
          autofocus: true,
          showSpeaker: false,
          onSubmit: (r) {
            savedId = app.notes.addEntry(
              kind: r.kind,
              body: r.text,
              owner: r.kind == Kind.action ? (r.owner.isEmpty ? app.notes.meId : r.owner) : '',
              due: r.due,
            );
            savedFiled = app.repo.entry(savedId!)?.filed ?? false;
            Navigator.pop(c);
          },
        ),
      ]),
    ),
  );
  final id = savedId;
  if (id != null && context.mounted) {
    toast(context, savedFiled ? '已保存' : '已存入收件箱',
        action: SnackBarAction(label: '撤销', onPressed: () => app.notes.deleteEntry(id)));
  }
}
