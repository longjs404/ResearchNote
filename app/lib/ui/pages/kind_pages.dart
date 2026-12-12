import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/rebuttal.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../capture.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/sync_badge.dart';
import 'person_page.dart';
import 'rebuttal_page.dart';

/// 临时提问区：待问 → 已问待答 → 已解决。可按人分组，下次见到谁就看谁的。
class QuestionsPage extends StatefulWidget {
  const QuestionsPage({super.key, this.embedded = false});

  /// 放在“事项”页的标签里时不显示自己的标题栏。
  final bool embedded;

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
        if (e.origin == reviewOrigin) {
          // 审稿意见按论文归成一组，到回复页里逐条处理
          groups.putIfAbsent('review:${app.repo.entryProjects(e.id).firstOrNull ?? ''}', () => []).add(e);
          continue;
        }
        final ps = app.repo.entryPersons(e.id);
        if (ps.isEmpty) groups.putIfAbsent('', () => []).add(e);
        for (final p in ps) {
          groups.putIfAbsent(p, () => []).add(e);
        }
      }
      final keys = groups.keys.toList()
        ..sort((a, b) {
          final ra = a.startsWith('review:'), rb = b.startsWith('review:');
          if (ra != rb) return ra ? 1 : -1;
          return groups[b]!.length.compareTo(groups[a]!.length);
        });
      for (final k in keys) {
        if (k.startsWith('review:')) {
          final pid = k.substring('review:'.length);
          children.add(
            SectionHeader(
              '审稿意见 · ${app.repo.project(pid)?.name ?? '未关联论文'}（${groups[k]!.length}）',
              trailing: pid.isEmpty
                  ? null
                  : TextButton(onPressed: () => openRebuttal(context, pid), child: const Text('逐条回复')),
            ),
          );
          continue;
        }
        children.add(
          SectionHeader(
            k.isEmpty ? '没指定问谁（${groups[k]!.length}）' : '问 ${lk.personName(k)}（${groups[k]!.length}）',
            trailing: k.isEmpty
                ? null
                : TextButton(onPressed: () => openPerson(context, k, tab: 2), child: const Text('看 TA 的页面')),
          ),
        );
        children.addAll(groups[k]!.map((e) => EntryTile(e, dense: true)));
      }
    } else {
      children.addAll(list.map((e) => EntryTile(e, dense: true)));
    }
    final groupToggle = IconButton(
      tooltip: _byPerson ? '不分组' : '按人分组',
      icon: Icon(_byPerson ? Icons.view_list : Icons.people_outline),
      onPressed: () => setState(() => _byPerson = !_byPerson),
    );
    if (widget.embedded) children.insert(0, Align(alignment: Alignment.centerRight, child: groupToggle));
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('问题'), actions: [groupToggle, const SyncBadge()]),
      floatingActionButton: FloatingActionButton(
        tooltip: '记问题',
        onPressed: () => quickCapture(context, kind: Kind.question),
        child: const Icon(Icons.add),
      ),
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final s in statusDefs[Kind.question]!.take(3))
                    ButtonSegment(
                      value: s.key,
                      label: Text('${s.label} ${all.where((e) => e.status == s.key).length}'),
                    ),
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
          ],
        ),
      ),
    );
  }
}

/// 个人想法区：只放自己的想法，不与别人的发言和会议决定混在一起。
class IdeasPage extends StatefulWidget {
  const IdeasPage({super.key, this.embedded = false});

  /// 放在“事项”页的标签里时不显示自己的标题栏。
  final bool embedded;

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
      appBar: widget.embedded ? null : AppBar(title: const Text('我的想法'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(onPressed: () => quickCapture(context), child: const Icon(Icons.add)),
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: Text('全部 ${all.length}'),
                    selected: _status == null,
                    onSelected: (_) => setState(() => _status = null),
                  ),
                  for (final s in statusDefs[Kind.idea]!)
                    ChoiceChip(
                      label: Text('${s.label} ${all.where((e) => e.status == s.key).length}'),
                      selected: _status == s.key,
                      onSelected: (_) => setState(() => _status = s.key),
                    ),
                ],
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const EmptyHint('还没有想法。走路时想到什么，点首页的“记想法”。', icon: Icons.lightbulb_outline)
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 88),
                      children: [for (final e in list) EntryTile(e)],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 行动：负责人、截止日、完成状态。
class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key, this.waiting = false, this.embedded = false});

  /// 打开时直接看“等别人做的事”。
  final bool waiting;

  /// 放在“事项”页的标签里时不显示自己的标题栏。
  final bool embedded;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  late String _scope = widget.waiting ? 'others' : 'mine';

  Future<void> _followUp(String owner, List<Entry> items) async {
    final app = appOf(context, listen: false);
    final name = app.repo.person(owner)?.name ?? '对方';
    final english = await showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('给 $name 写跟进消息'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(c, false), child: const Text('中文微信消息')),
          SimpleDialogOption(onPressed: () => Navigator.pop(c, true), child: const Text('英文邮件')),
        ],
      ),
    );
    if (english == null || !mounted) return;
    await runAi(
      context,
      title: '跟进 $name',
      build: () => followUpPrompt(app.notes, name, items, english: english),
    );
  }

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
      appBar: widget.embedded ? null : AppBar(title: const Text('行动'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(
        onPressed: () => quickCapture(context, kind: Kind.action),
        child: const Icon(Icons.add),
      ),
      body: MaxWidth(
        child: Column(
          children: [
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
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 88),
                      children: [
                        if (_scope == 'others')
                          for (final owner in {for (final e in list) e.owner}) ...[
                            SectionHeader(
                              owner.isEmpty ? '没指定负责人' : '${app.repo.person(owner)?.name ?? ''} 负责',
                              trailing: owner.isEmpty
                                  ? null
                                  : TextButton.icon(
                                      onPressed: () => _followUp(owner, list.where((e) => e.owner == owner).toList()),
                                      icon: const Icon(Icons.chat_outlined, size: 16),
                                      label: const Text('写跟进消息'),
                                    ),
                            ),
                            for (final e in list.where((e) => e.owner == owner))
                              EntryTile(
                                e,
                                dense: true,
                                leading: Checkbox(
                                  value: !e.open,
                                  onChanged: (v) => app.notes.setStatus(e.id, v == true ? 'done' : 'todo'),
                                ),
                              ),
                          ]
                        else
                          for (final e in list)
                            EntryTile(
                              e,
                              dense: true,
                              leading: Checkbox(
                                value: !e.open,
                                onChanged: (v) => app.notes.setStatus(e.id, v == true ? 'done' : 'todo'),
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
}

/// 决定：保留理由，可按项目查看（项目页里有决策日志）。
class DecisionsPage extends StatelessWidget {
  const DecisionsPage({super.key, this.embedded = false});

  /// 放在“事项”页的标签里时不显示自己的标题栏。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.entries(const EntryFilter(kinds: {Kind.decision}, limit: 3000));
    return Scaffold(
      appBar: embedded ? null : AppBar(title: const Text('决定'), actions: const [SyncBadge()]),
      body: MaxWidth(
        child: list.isEmpty
            ? const EmptyHint('还没有决定。会上把“决定”单独标出来，并写下理由，以后才知道当初为什么这么定。', icon: Icons.gavel)
            : ListView(children: [for (final e in list) EntryTile(e)]),
      ),
    );
  }
}

/// 成果与里程碑：论文投稿和录用、基金、开题、中期、答辩……写年度总结、学生培养档案时一目了然。
class MilestonesPage extends StatelessWidget {
  const MilestonesPage({super.key, this.embedded = false});

  /// 放在“事项”页的标签里时不显示自己的标题栏。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final all = app.repo.entries(const EntryFilter(kinds: {Kind.milestone}, limit: 3000));
    final planned = all.where((e) => e.open).toList()
      ..sort((a, b) => (a.due.isEmpty ? '9' : a.due).compareTo(b.due.isEmpty ? '9' : b.due));
    final done = all.where((e) => e.status == 'achieved').toList()..sort((a, b) => b.doneAt.compareTo(a.doneAt));
    final byYear = <int, List<Entry>>{};
    for (final e in done) {
      byYear.putIfAbsent(fromMs(e.doneAt == 0 ? e.created : e.doneAt).year, () => []).add(e);
    }
    return Scaffold(
      appBar: embedded ? null : AppBar(title: const Text('成果与里程碑'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(
        tooltip: '记一个成果或节点',
        onPressed: () => quickCapture(context, kind: Kind.milestone),
        child: const Icon(Icons.add),
      ),
      body: MaxWidth(
        child: all.isEmpty
            ? const EmptyHint(
                '还没有成果。论文投稿、录用、基金获批、开题、答辩……记成“成果”类型，设目标日期；'
                '达成后点“已达成”，年度总结和阶段汇总会自动列出。\n速记时写“成果：…”也行。',
                icon: Icons.emoji_events_outlined,
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 88),
                children: [
                  if (planned.isNotEmpty) ...[
                    SectionHeader('计划中（${planned.length}）'),
                    for (final e in planned) EntryTile(e, dense: true),
                  ],
                  for (final y in byYear.keys.toList()..sort((a, b) => b.compareTo(a))) ...[
                    SectionHeader('$y 年达成（${byYear[y]!.length}）'),
                    for (final e in byYear[y]!) EntryTile(e, dense: true),
                  ],
                ],
              ),
      ),
    );
  }
}
