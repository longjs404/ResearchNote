import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/repo.dart';
import '../capture.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/sync_badge.dart';
import 'person_page.dart';

/// 临时提问区：待问 → 已问待答 → 已解决。可按人分组，下次见到谁就看谁的。
class QuestionsPage extends StatefulWidget {
  const QuestionsPage({super.key});

  @override
  State<QuestionsPage> createState() => _QuestionsPageState();
}

class _QuestionsPageState extends State<QuestionsPage> {
  String _status = 'open';
  bool _byPerson = true;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lk = Lookup.of(app);
    final all = app.repo.entries(const EntryFilter(kinds: {Kind.question}, limit: 3000));
    final list = switch (_status) {
      'all' => all,
      _ => all.where((e) => e.status == _status).toList(),
    };
    final children = <Widget>[];
    if (_byPerson) {
      final groups = <String, List<Entry>>{};
      for (final e in list) {
        final ps = app.repo.entryPersons(e.id);
        if (ps.isEmpty) groups.putIfAbsent('', () => []).add(e);
        for (final p in ps) {
          groups.putIfAbsent(p, () => []).add(e);
        }
      }
      final keys = groups.keys.toList()..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));
      for (final k in keys) {
        children.add(SectionHeader(
          k.isEmpty ? '没指定问谁（${groups[k]!.length}）' : '问 ${lk.personName(k)}（${groups[k]!.length}）',
          trailing: k.isEmpty
              ? null
              : TextButton(onPressed: () => openPerson(context, k, tab: 2), child: const Text('看 TA 的页面')),
        ));
        children.addAll(groups[k]!.map((e) => EntryTile(e, dense: true)));
      }
    } else {
      children.addAll(list.map((e) => EntryTile(e, dense: true)));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('问题'), actions: [
        IconButton(
          tooltip: _byPerson ? '不分组' : '按人分组',
          icon: Icon(_byPerson ? Icons.view_list : Icons.people_outline),
          onPressed: () => setState(() => _byPerson = !_byPerson),
        ),
        const SyncBadge(),
      ]),
      floatingActionButton: FloatingActionButton(
        tooltip: '记问题',
        onPressed: () => quickCapture(context, kind: Kind.question),
        child: const Icon(Icons.add),
      ),
      body: MaxWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                for (final s in statusDefs[Kind.question]!.take(3))
                  ButtonSegment(value: s.key, label: Text('${s.label} ${all.where((e) => e.status == s.key).length}')),
                const ButtonSegment(value: 'all', label: Text('全部')),
              ],
              selected: {_status},
              onSelectionChanged: (s) => setState(() => _status = s.first),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const EmptyHint('这里是空的。想到要问的，写一句“@某人 ……？”就会出现在 TA 的页面。', icon: Icons.help_outline)
                : ListView(padding: const EdgeInsets.only(bottom: 88), children: children),
          ),
        ]),
      ),
    );
  }
}

/// 个人想法区：只放自己的想法，不与别人的发言和会议决定混在一起。
class IdeasPage extends StatefulWidget {
  const IdeasPage({super.key});

  @override
  State<IdeasPage> createState() => _IdeasPageState();
}

class _IdeasPageState extends State<IdeasPage> {
  String? _status;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final all = app.repo.entries(const EntryFilter(kinds: {Kind.idea}, limit: 3000));
    final list = _status == null ? all : all.where((e) => e.status == _status).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('我的想法'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(onPressed: () => quickCapture(context), child: const Icon(Icons.add)),
      body: MaxWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(spacing: 6, children: [
              ChoiceChip(label: Text('全部 ${all.length}'), selected: _status == null, onSelected: (_) => setState(() => _status = null)),
              for (final s in statusDefs[Kind.idea]!)
                ChoiceChip(
                  label: Text('${s.label} ${all.where((e) => e.status == s.key).length}'),
                  selected: _status == s.key,
                  onSelected: (_) => setState(() => _status = s.key),
                ),
            ]),
          ),
          Expanded(
            child: list.isEmpty
                ? const EmptyHint('还没有想法。走路时想到什么，点首页的“记想法”。', icon: Icons.lightbulb_outline)
                : ListView(padding: const EdgeInsets.only(bottom: 88), children: [for (final e in list) EntryTile(e)]),
          ),
        ]),
      ),
    );
  }
}

/// 行动：负责人、截止日、完成状态。
class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key});

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  String _scope = 'mine';

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final me = app.repo.me()?.id;
    final List<Entry> list;
    switch (_scope) {
      case 'mine':
        list = app.repo.openActions(ownerId: me);
      case 'others':
        list = app.repo.openActions().where((e) => e.owner != me).toList();
      default:
        list = app.repo.entries(const EntryFilter(kinds: {Kind.action}, statuses: {'done', 'cancelled'}, limit: 1000));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('行动'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(onPressed: () => quickCapture(context, kind: Kind.action), child: const Icon(Icons.add)),
      body: MaxWidth(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'mine', label: Text('我的')),
                ButtonSegment(value: 'others', label: Text('别人的')),
                ButtonSegment(value: 'done', label: Text('已完成')),
              ],
              selected: {_scope},
              onSelectionChanged: (s) => setState(() => _scope = s.first),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const EmptyHint('没有行动', icon: Icons.task_alt)
                : ListView(padding: const EdgeInsets.only(bottom: 88), children: [
                    for (final e in list)
                      EntryTile(
                        e,
                        dense: true,
                        leading: Checkbox(
                          value: !e.open,
                          onChanged: (v) => app.notes.setStatus(e.id, v == true ? 'done' : 'todo'),
                        ),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// 决定：保留理由，可按项目查看（项目页里有决策日志）。
class DecisionsPage extends StatelessWidget {
  const DecisionsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.entries(const EntryFilter(kinds: {Kind.decision}, limit: 3000));
    return Scaffold(
      appBar: AppBar(title: const Text('决定'), actions: const [SyncBadge()]),
      body: MaxWidth(
        child: list.isEmpty
            ? const EmptyHint('还没有决定。会上把“决定”单独标出来，并写下理由，以后才知道当初为什么这么定。', icon: Icons.gavel)
            : ListView(children: [for (final e in list) EntryTile(e)]),
      ),
    );
  }
}
