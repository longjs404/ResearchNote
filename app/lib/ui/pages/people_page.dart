import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/repo.dart';
import '../common.dart';
import '../widgets/sync_badge.dart';
import 'person_page.dart';

/// 人物档案库：按角色分组；已归档（离组、不常联系）的默认隐藏，记录和关联都还在。
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key});

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _q = TextEditingController();
  bool _archived = false;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final q = _q.text.trim().toLowerCase();
    final all = app.repo.persons(includeArchived: _archived).where((p) {
      if (q.isEmpty) return true;
      return [p.name, p.aliases, p.org, p.role, p.research, p.groups].any((s) => s.toLowerCase().contains(q));
    }).toList();
    final roles = app.notes.personRoles();
    final groups = <String, List<Person>>{};
    for (final p in all) {
      final key = p.isMe ? '我' : (p.role.isEmpty ? '未分类' : p.role);
      groups.putIfAbsent(key, () => []).add(p);
    }
    final order = ['我', ...roles, ...groups.keys.where((k) => k != '我' && !roles.contains(k) && k != '未分类'), '未分类'];
    final openQ = <String, int>{};
    for (final e in app.repo.entries(const EntryFilter(kinds: {Kind.question}, onlyOpen: true))) {
      for (final p in app.repo.entryPersons(e.id)) {
        openQ[p] = (openQ[p] ?? 0) + 1;
      }
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('人物'),
        actions: [
          IconButton(
            tooltip: _archived ? '隐藏已归档' : '显示已归档',
            icon: Icon(_archived ? Icons.archive : Icons.archive_outlined),
            onPressed: () => setState(() => _archived = !_archived),
          ),
          const SyncBadge(),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建人物',
        onPressed: () async {
          final name = await promptText(context, '新建人物', hint: '姓名');
          if (name == null || name.trim().isEmpty || !context.mounted) return;
          final id = app.notes.createPerson(name: name);
          openPersonEditor(context, id);
        },
        child: const Icon(Icons.person_add_alt),
      ),
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _q,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜索姓名、单位、研究方向'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: all.isEmpty
                  ? const EmptyHint('还没有人物。会上用 @名字 提到某人时也可以顺手新建。', icon: Icons.people_outline)
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 88),
                      children: [
                        for (final g in order)
                          if (groups[g] != null) ...[
                            SectionHeader('$g（${groups[g]!.length}）'),
                            for (final p in groups[g]!)
                              ListTile(
                                leading: PersonAvatar(p),
                                title: Text(p.archived ? '${p.name}（已归档）' : p.name),
                                subtitle: Text(
                                  [p.org, p.title, p.research].where((s) => s.isNotEmpty).join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: (openQ[p.id] ?? 0) > 0
                                    ? Badge(label: Text('${openQ[p.id]}'), child: const Icon(Icons.help_outline))
                                    : null,
                                onTap: () => openPerson(context, p.id),
                              ),
                          ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
