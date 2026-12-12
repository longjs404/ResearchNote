import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/qa.dart';
import '../../core/util.dart';
import '../common.dart';
import 'files.dart';

/// 导出问答集：某人的（问 TA 的、TA 答过的）或某个课题下的问题和答案，复制或保存成 Markdown、Word。
Future<void> exportQaFlow(BuildContext context, {String? personId, String? projectId, required String name}) async {
  final app = appOf(context, listen: false);
  var includeOpen = false;
  final how = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        final items = qaItems(app.notes, personId: personId, projectId: projectId, includeOpen: includeOpen);
        final answered = items.where((x) => x.answers.isNotEmpty).length;
        final empty = items.isEmpty;
        return AlertDialog(
          title: Text('$name 问答集'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  personId != null
                      ? '问 TA 的问题、TA 答过的问题，连同答案按提问时间排好，复习指导意见、整理常见问题时用。'
                      : '这个课题下问过的问题和答案，按提问时间排好，写论文的方法和讨论、带新同学时用。',
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('附上还没答案的问题'),
                  value: includeOpen,
                  onChanged: (v) => set(() => includeOpen = v),
                ),
                Text(
                  empty ? '还没有问答' : '共 ${items.length} 个问题，有答案的 $answered 个',
                  style: TextStyle(color: Theme.of(c).colorScheme.outline),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            TextButton(onPressed: empty ? null : () => Navigator.pop(c, 'copy'), child: const Text('复制 Markdown')),
            TextButton(onPressed: empty ? null : () => Navigator.pop(c, 'md'), child: const Text('保存 Markdown')),
            FilledButton(onPressed: empty ? null : () => Navigator.pop(c, 'docx'), child: const Text('保存 Word')),
          ],
        );
      },
    ),
  );
  if (how == null || !context.mounted) return;
  final title = '$name 问答集';
  final items = qaItems(app.notes, personId: personId, projectId: projectId, includeOpen: includeOpen);
  switch (how) {
    case 'copy':
      await Clipboard.setData(
        ClipboardData(text: qaMarkdown(app.notes, title: title, items: items, personId: personId, projectId: projectId)),
      );
      if (context.mounted) toast(context, '已复制 ${items.length} 个问答');
    case 'md':
      await saveBytes(
        context,
        '${safeFileName(title)}.md',
        utf8Bytes(qaMarkdown(app.notes, title: title, items: items, personId: personId, projectId: projectId)),
        'text/markdown',
      );
    case 'docx':
      await saveBytes(
        context,
        '${safeFileName(title)}.docx',
        qaDocx(app.notes, title: title, items: items, personId: personId, projectId: projectId),
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      );
  }
}
