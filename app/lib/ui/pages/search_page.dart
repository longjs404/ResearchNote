import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/pickers.dart';
import 'meeting_page.dart';
import 'person_page.dart';
import 'projects_page.dart';

/// 搜索和组合筛选：关键词 + 人物 + 项目 + 日期 + 类型 + 只看未解决；常用的筛选可以存成视图。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initial});

  final EntryFilter? initial;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late EntryFilter _f = widget.initial ?? const EntryFilter();
  late final _q = TextEditingController(text: _f.text);

  void _set(EntryFilter f) => setState(() => _f = f);

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lk = Lookup.of(app);
    final f = _f.copyWith(text: _q.text);
    final active = !f.isEmpty;
    final results = active ? app.repo.entries(f) : const <Entry>[];
    final text = _q.text.trim().toLowerCase();
    final meetings = text.isEmpty ? const <Meeting>[] : app.repo.meetings(text: _q.text, limit: 20);
    final persons = text.isEmpty
        ? const <Person>[]
        : lk.persons.values.where((p) => '${p.name} ${p.aliases} ${p.org} ${p.research} ${p.notes}'.toLowerCase().contains(text)).toList();
    final projects = text.isEmpty
        ? const <Project>[]
        : lk.projects.values.where((p) => '${p.name} ${p.aliases} ${p.description}'.toLowerCase().contains(text)).toList();
    final views = app.repo.views();

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          decoration: const InputDecoration(hintText: '搜索记录、会议、人物、项目', border: InputBorder.none),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          if (_q.text.isNotEmpty) IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(_q.clear)),
        ],
      ),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          if (views.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Wrap(spacing: 6, runSpacing: 4, children: [
                for (final v in views)
                  InputChip(
                    avatar: const Icon(Icons.bookmark_outline, size: 16),
                    label: Text(v.name),
                    onPressed: () {
                      final nf = EntryFilter.fromJson(v.query);
                      _q.text = nf.text;
                      _set(nf);
                    },
                    onDeleted: () => app.notes.deleteView(v.id),
                  ),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final k in Kind.capture)
                FilterChip(
                  label: Text(k.label),
                  selected: f.kinds.contains(k),
                  onSelected: (v) => _set(f.copyWith(kinds: v ? {...f.kinds, k} : ({...f.kinds}..remove(k)))),
                ),
              FilterChip(
                label: const Text('只看未解决'),
                selected: f.onlyOpen,
                onSelected: (v) => _set(f.copyWith(onlyOpen: v)),
              ),
              ActionChip(
                avatar: const Icon(Icons.alternate_email, size: 16),
                label: Text(f.personIds.isEmpty ? '人物' : f.personIds.map(lk.personName).join('、')),
                onPressed: () async {
                  final r = await pickPersons(context, selected: f.personIds, title: '筛选人物');
                  if (r != null) _set(f.copyWith(personIds: r));
                },
              ),
              ActionChip(
                avatar: const Icon(Icons.tag, size: 16),
                label: Text(f.projectIds.isEmpty ? '项目' : f.projectIds.map(lk.projectName).join('、')),
                onPressed: () async {
                  final r = await pickProjects(context, selected: f.projectIds, title: '筛选项目（含下级）');
                  if (r != null) _set(f.copyWith(projectIds: r));
                },
              ),
              ActionChip(
                avatar: const Icon(Icons.date_range, size: 16),
                label: Text(f.from == null && f.to == null
                    ? '日期'
                    : '${f.from == null ? '…' : fmtDate(f.from!)} ~ ${f.to == null ? '…' : fmtDate(f.to!)}'),
                onPressed: () async {
                  final r = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                    initialDateRange: f.from != null && f.to != null ? DateTimeRange(start: f.from!, end: f.to!) : null,
                  );
                  _set(r == null ? f.copyWith(clearDates: true) : f.copyWith(from: r.start, to: r.end));
                },
              ),
              if (active)
                TextButton.icon(
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: const Text('存为视图'),
                  onPressed: () async {
                    final name = await promptText(context, '视图名称', hint: '例如：降水项目未解决的问题');
                    if (name != null && name.trim().isNotEmpty) app.notes.saveView(name, f);
                  },
                ),
              if (active)
                TextButton(
                  onPressed: () {
                    _q.clear();
                    _set(const EntryFilter());
                  },
                  child: const Text('清除'),
                ),
            ]),
          ),
          if (_q.text.trim().length >= 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: const Text('问笔记（AI 根据相关记录回答）'),
                  onPressed: () => _ask(context, _q.text),
                ),
              ),
            ),
          if (!active) const EmptyHint('输入关键词，或选类型、人物、项目、日期组合筛选。\n例如：选项目 + 问题 + 只看未解决。', icon: Icons.search),
          if (persons.isNotEmpty) ...[
            const SectionHeader('人物'),
            for (final p in persons.take(8))
              ListTile(leading: PersonAvatar(p), title: Text(p.name), subtitle: Text(p.subtitle), onTap: () => openPerson(context, p.id)),
          ],
          if (projects.isNotEmpty) ...[
            const SectionHeader('项目'),
            for (final p in projects.take(8))
              ListTile(
                leading: CircleAvatar(radius: 6, backgroundColor: Color(p.color)),
                title: Text(app.repo.projectPath(p.id)),
                onTap: () => openProject(context, p.id),
              ),
          ],
          if (meetings.isNotEmpty) ...[
            const SectionHeader('会议'),
            for (final m in meetings.take(10))
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text(m.displayTitle),
                subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
                onTap: () => openMeeting(context, m.id),
              ),
          ],
          if (active) ...[
            SectionHeader('记录（${results.length}${results.length >= f.limit ? '+' : ''}）'),
            for (final e in results) EntryTile(e),
          ],
        ]),
      ),
    );
  }

  void _ask(BuildContext context, String question) {
    final app = appOf(context, listen: false);
    final found = <String, Entry>{};
    for (final k in keywordsOf(question)) {
      for (final e in app.repo.entries(EntryFilter(text: k, limit: 30))) {
        found[e.id] = e;
      }
    }
    final list = found.values.toList()..sort((a, b) => b.created.compareTo(a.created));
    if (list.isEmpty) {
      toast(context, '笔记里没有找到相关的记录');
      return;
    }
    runAi(context, title: '问笔记', build: () => askPrompt(app.notes, question, list.take(40).toList()));
  }
}
