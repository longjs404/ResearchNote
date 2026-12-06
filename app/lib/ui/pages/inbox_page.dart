import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../capture.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/pickers.dart';
import '../widgets/selection_bar.dart';
import 'import_page.dart';

/// 收件箱：随手记先放这里。补上类型、人物或项目就移出（原始记录时间不变，不用重抄）。
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  /// 多选模式下选中的记录（null = 不在多选）。
  Set<String>? _sel;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final items = app.repo.inbox();
    final sel = _sel;
    return Scaffold(
      appBar: AppBar(
        title: Text('收件箱（${items.length}）'),
        actions: [
          IconButton(tooltip: '粘贴导入', icon: const Icon(Icons.playlist_add), onPressed: () => openImport(context)),
          if (items.isNotEmpty)
            IconButton(
              tooltip: sel == null ? '多选，一起设置人物、项目、类型' : '退出多选',
              icon: Icon(sel == null ? Icons.checklist : Icons.close),
              onPressed: () => setState(() => _sel = sel == null ? {} : null),
            ),
          if (items.isNotEmpty)
            IconButton(
              tooltip: 'AI 整理建议',
              icon: const Icon(Icons.auto_awesome),
              onPressed: () => _aiTriage(context, items),
            ),
        ],
      ),
      floatingActionButton: sel != null
          ? null
          : FloatingActionButton(onPressed: () => quickCapture(context), child: const Icon(Icons.edit_note)),
      bottomNavigationBar: sel == null
          ? null
          : SelectionBar(
              selected: sel,
              onDone: () => setState(() => _sel = null),
              onSelectAll: () => setState(() => _sel = {for (final e in items) e.id}),
            ),
      body: MaxWidth(
        child: items.isEmpty
            ? const EmptyHint('收件箱是空的。随手记的想法和问题会先放在这里；从别的应用“分享”过来的文字、图片也在这里。', icon: Icons.inbox_outlined)
            : ListView(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 88),
                children: [
                  for (final e in items)
                    if (sel != null)
                      EntryTile(
                        e,
                        selected: sel.contains(e.id),
                        onTap: () => setState(() => sel.contains(e.id) ? sel.remove(e.id) : sel.add(e.id)),
                      )
                    else
                      Card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            EntryTile(e, onLongPress: () => setState(() => _sel = {e.id})),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                              child: Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  KindSelector(
                                    value: e.kind,
                                    dense: true,
                                    onChanged: (k) => app.notes.setKind(e.id, k),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.alternate_email, size: 16),
                                    label: const Text('人物'),
                                    onPressed: () async {
                                      final r = await pickPersons(
                                        context,
                                        selected: app.repo.entryPersons(e.id).toSet(),
                                      );
                                      if (r != null) app.notes.setEntryLinks(e.id, persons: r);
                                    },
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.tag, size: 16),
                                    label: const Text('项目'),
                                    onPressed: () async {
                                      final r = await pickProjects(
                                        context,
                                        selected: app.repo.entryProjects(e.id).toSet(),
                                      );
                                      if (r != null) app.notes.setEntryLinks(e.id, projects: r);
                                    },
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.check, size: 16),
                                    label: const Text('已整理'),
                                    onPressed: () => app.notes.markFiled(e.id),
                                  ),
                                  IconButton(
                                    tooltip: '删除',
                                    icon: const Icon(Icons.delete_outline, size: 20),
                                    onPressed: () {
                                      app.notes.deleteEntry(e.id);
                                      toast(
                                        context,
                                        '已删除',
                                        action: SnackBarAction(
                                          label: '撤销',
                                          onPressed: () => app.notes.restoreEntry(e.id),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
      ),
    );
  }

  Future<void> _aiTriage(BuildContext context, List<Entry> items) async {
    final app = appOf(context, listen: false);
    if (!await app.llm.available) {
      if (context.mounted) toast(context, '还没有可用的大模型：请在 设置 › 大模型 里启用一家');
      return;
    }
    if (!context.mounted) return;
    Object? r;
    await guarded(context, () async => r = await app.llm.chatJson(triagePrompt(app.notes, items.take(40).toList())));
    if (r == null || !context.mounted) return;
    final persons = {for (final p in app.repo.persons()) p.name.toLowerCase(): p.id};
    final projects = {for (final p in app.repo.projects()) p.name.toLowerCase(): p.id};
    final sugg = <(Entry, Kind, Set<String>, Set<String>)>[];
    for (final i in asList(asMap(r)['items'] ?? r)) {
      final m = asMap(i);
      final e = app.repo.entry(asStr(m['id']));
      if (e == null) continue;
      final ps = {for (final n in asList(m['persons'])) ?persons[asStr(n).toLowerCase()]};
      final pj = {for (final n in asList(m['projects'])) ?projects[asStr(n).toLowerCase()]};
      sugg.add((e, Kind.parse(asStr(m['kind'], e.kind.name)), ps, pj));
    }
    if (sugg.isEmpty) {
      toast(context, 'AI 没有给出建议');
      return;
    }
    final chosen = {for (final s in sugg) s.$1.id};
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text('整理建议（${app.llm.lastProvider}）'),
          content: SizedBox(
            width: 600,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final s in sugg)
                  CheckboxListTile(
                    value: chosen.contains(s.$1.id),
                    onChanged: (v) => setS(() => v == true ? chosen.add(s.$1.id) : chosen.remove(s.$1.id)),
                    title: Text(s.$1.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      [
                        s.$2.label,
                        ...s.$3.map((id) => '@${app.repo.person(id)?.name ?? ''}'),
                        ...s.$4.map((id) => '#${app.repo.project(id)?.name ?? ''}'),
                      ].join('  '),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                for (final s in sugg) {
                  if (!chosen.contains(s.$1.id)) continue;
                  app.notes.setKind(s.$1.id, s.$2);
                  if (s.$3.isNotEmpty || s.$4.isNotEmpty) {
                    app.notes.setEntryLinks(
                      s.$1.id,
                      persons: {...app.repo.entryPersons(s.$1.id), ...s.$3},
                      projects: {...app.repo.entryProjects(s.$1.id), ...s.$4},
                    );
                  }
                }
                Navigator.pop(c);
              },
              child: Text('应用 ${chosen.length} 条'),
            ),
          ],
        ),
      ),
    );
  }
}
