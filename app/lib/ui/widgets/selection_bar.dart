import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';
import 'pickers.dart';

/// 选一场会议（最近的在前）。
Future<String?> pickMeeting(BuildContext context, {String title = '移到哪次会议', bool allowNone = true}) {
  final app = appOf(context, listen: false);
  final meetings = app.repo.meetings(limit: 200);
  return showPanel<String>(
    context,
    title: title,
    builder: (c) => ListView(
      shrinkWrap: true,
      children: [
        if (allowNone)
          ListTile(
            leading: const Icon(Icons.inbox_outlined),
            title: const Text('不属于任何会议（随手记）'),
            onTap: () => Navigator.pop(c, ''),
          ),
        for (final m in meetings)
          ListTile(
            leading: Icon(m.live ? Icons.radio_button_checked : (m.planned ? Icons.event : Icons.groups_outlined)),
            title: Text(m.displayTitle),
            subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
            onTap: () => Navigator.pop(c, m.id),
          ),
      ],
    ),
  );
}

/// 多选后的批量操作：改类型、关联人物和项目、加标签、移到会议、可分享、不发给 AI、合并、删除。
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.selected, required this.onDone, required this.onSelectAll});

  final Set<String> selected;
  final VoidCallback onDone;
  final VoidCallback onSelectAll;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final notes = app.notes;
    final entries = selected.map(app.repo.entry).whereType<Entry>().toList();
    final n = entries.length;
    final scheme = Theme.of(context).colorScheme;

    Future<void> each(void Function(Entry e) f, String done) async {
      notes.store.db.tx(() {
        for (final e in entries) {
          f(e);
        }
      });
      toast(context, done);
      onDone();
    }

    final actions = <Widget>[
      PopupMenuButton<Kind>(
        tooltip: '改类型',
        enabled: n > 0,
        onSelected: (k) => each((e) => notes.setKind(e.id, k), '已改为${k.label}'),
        itemBuilder: (_) => [for (final k in Kind.selectable) PopupMenuItem(value: k, child: Text(k.label))],
        child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.category_outlined)),
      ),
      IconButton(
        tooltip: '关联人物',
        onPressed: n == 0
            ? null
            : () async {
                final r = await pickPersons(context, selected: const {}, title: '给选中的 $n 条加上人物');
                if (r == null || r.isEmpty || !context.mounted) return;
                await each((e) => notes.setEntryLinks(e.id, persons: {...app.repo.entryPersons(e.id), ...r}), '已关联人物');
              },
        icon: const Icon(Icons.person_add_alt),
      ),
      IconButton(
        tooltip: '关联项目',
        onPressed: n == 0
            ? null
            : () async {
                final r = await pickProjects(context, selected: const {});
                if (r == null || r.isEmpty || !context.mounted) return;
                await each(
                  (e) => notes.setEntryLinks(e.id, projects: {...app.repo.entryProjects(e.id), ...r}),
                  '已关联项目',
                );
              },
        icon: const Icon(Icons.account_tree_outlined),
      ),
      PopupMenuButton<String>(
        tooltip: '更多',
        enabled: n > 0,
        onSelected: (v) async {
          switch (v) {
            case 'tag':
              final t = await promptText(context, '加标签', hint: '例如 方法 或 写论文用');
              final tag = (t ?? '').trim().replaceAll('#', '').replaceAll(RegExp(r'\s+'), '_');
              if (tag.isEmpty || !context.mounted) return;
              await each(
                (e) => notes.updateEntry(e.id, {
                  'tags': {...e.tagList, tag}.join(' '),
                }),
                '已加标签 #$tag',
              );
            case 'move':
              final m = await pickMeeting(context);
              if (m == null || !context.mounted) return;
              await each((e) => notes.moveEntry(e.id, meeting: m, section: ''), m.isEmpty ? '已移出会议' : '已移到会议');
            case 'share':
              final on = !entries.every((e) => e.share);
              await each((e) => notes.updateEntry(e.id, {'share': on}), on ? '已设为可分享（导出纪要时默认勾选）' : '已取消可分享');
            case 'noai':
              final on = !entries.every((e) => e.noai);
              await each((e) => notes.updateEntry(e.id, {'noai': on}), on ? '这些记录不会再发给大模型' : '已允许发给大模型');
            case 'filed':
              await each((e) => notes.markFiled(e.id), '已标为整理好');
            case 'merge':
              final sorted = [...entries]..sort((a, b) => a.created.compareTo(b.created));
              if (!await confirm(context, '合并 $n 条', '保留最早的一条，其余的内容、关联和答案并进来。', ok: '合并')) return;
              notes.store.db.tx(() {
                for (final e in sorted.skip(1)) {
                  notes.mergeEntries(sorted.first.id, e.id);
                }
              });
              if (context.mounted) toast(context, '已合并');
              onDone();
            case 'delete':
              final ids = entries.map((e) => e.id).toList();
              notes.store.db.tx(() {
                for (final id in ids) {
                  notes.deleteEntry(id);
                }
              });
              toast(
                context,
                '已删除 $n 条',
                action: SnackBarAction(
                  label: '撤销',
                  onPressed: () {
                    for (final id in ids) {
                      notes.restoreEntry(id);
                    }
                  },
                ),
              );
              onDone();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'tag', child: Text('加标签')),
          const PopupMenuItem(value: 'move', child: Text('移到某次会议…')),
          const PopupMenuItem(value: 'share', child: Text('设为可分享 / 取消')),
          const PopupMenuItem(value: 'noai', child: Text('不发给 AI / 取消')),
          const PopupMenuItem(value: 'filed', child: Text('标为已整理（移出收件箱）')),
          if (n >= 2) const PopupMenuItem(value: 'merge', child: Text('合并为一条（重复的问题）')),
          const PopupMenuDivider(),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
        child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.more_vert)),
      ),
    ];
    return Material(
      elevation: 3,
      color: scheme.secondaryContainer,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(tooltip: '退出多选', onPressed: onDone, icon: const Icon(Icons.close)),
            Text('已选 $n 条'),
            TextButton(onPressed: onSelectAll, child: const Text('全选')),
            const Spacer(),
            ...actions,
          ],
        ),
      ),
    );
  }
}
