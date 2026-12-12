import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../capture.dart';
import '../common.dart';
import '../entry_page.dart';
import '../widgets/entry_tile.dart';
import '../widgets/pickers.dart';
import '../widgets/qa_export.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';
import 'review_page.dart';
import 'wrapup_page.dart';

Future<void> openPerson(BuildContext context, String id, {int tab = 0}) {
  appOf(context, listen: false).settings.touchRecent('person:$id');
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PersonPage(personId: id, initialTab: tab),
    ),
  );
}

Future<void> openPersonEditor(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PersonEditPage(personId: id)));

/// 人物页：档案、和 TA 有关的全部记录（时间线）、要问 TA 的问题、行动、决定、一起开过的会。
class PersonPage extends StatelessWidget {
  const PersonPage({super.key, required this.personId, this.initialTab = 0});

  final String personId;
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.person(personId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('人物不存在'));
    final related = app.repo.entries(EntryFilter(personIds: {p.id}, limit: 2000));
    final questions = related.where((e) => e.kind == Kind.question).toList();
    final openQ = questions.where((e) => e.open).toList();
    final actions = related.where((e) => e.kind == Kind.action).toList()
      ..sort((a, b) => (b.open ? 1 : 0) - (a.open ? 1 : 0));
    final decisions = related.where((e) => e.kind == Kind.decision).toList();
    final meetings = app.repo.meetings(personId: p.id);

    return DefaultTabController(
      length: 6,
      initialIndex: initialTab.clamp(0, 5),
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              PersonAvatar(p, size: 28),
              const SizedBox(width: 10),
              Expanded(child: Text(p.archived ? '${p.name}（已归档）' : p.name, overflow: TextOverflow.ellipsis)),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '编辑档案',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => openPersonEditor(context, p.id),
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'archive':
                    app.notes.archivePerson(p.id, !p.archived);
                  case 'merge':
                    await _mergeInto(context, p);
                  case 'noai':
                    app.notes.updatePerson(p.id, {'noai': !p.noai});
                    if (context.mounted) toast(context, p.noai ? '已允许' : '与 TA 有关的记录都不会发给大模型');
                  case 'history':
                    await showEntityHistory(context, ET.person, p.id);
                  case 'review':
                    await Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => ReviewPage(persons: {p.id})));
                  case 'reports':
                    await Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => ReportsPage(personId: p.id)));
                  case 'qa':
                    await exportQaFlow(context, personId: p.id, name: p.name);
                  case 'export':
                    await Clipboard.setData(ClipboardData(text: app.exporter.person(p.id)));
                    if (context.mounted) toast(context, '已复制 TA 的档案和相关记录（Markdown）');
                  case 'delete':
                    if (await confirm(
                      context,
                      '删除人物',
                      '删除“${p.name}”？已有记录不会删除，但会失去与 TA 的关联显示。建议用“归档”。',
                      ok: '删除',
                      danger: true,
                    )) {
                      app.store.delete(ET.person, p.id);
                      if (context.mounted) Navigator.pop(context);
                    }
                }
              },
              itemBuilder: (c) => [
                PopupMenuItem(value: 'archive', child: Text(p.archived ? '取消归档' : '归档（离组、不常联系）')),
                if (!p.isMe) const PopupMenuItem(value: 'merge', child: Text('合并到另一个人物（同一个人建了两份）')),
                PopupMenuItem(value: 'noai', child: Text(p.noai ? '允许与 TA 有关的记录发给 AI' : '与 TA 有关的记录不发给 AI')),
                const PopupMenuItem(value: 'reports', child: Text('汇报记录（组会上按人记下的）')),
                const PopupMenuItem(value: 'review', child: Text('与 TA 有关的回顾（阶段总结、学生评价素材）')),
                const PopupMenuItem(value: 'qa', child: Text('导出问答集（问 TA 的问题和答案）')),
                const PopupMenuItem(value: 'history', child: Text('档案改动记录')),
                const PopupMenuItem(value: 'export', child: Text('复制为 Markdown')),
                if (!p.isMe) const PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: '档案'),
              Tab(text: '时间线（${related.length + meetings.length}）'),
              Tab(text: '待问（${openQ.length}）'),
              Tab(text: '行动（${actions.where((e) => e.open).length}）'),
              Tab(text: '决定（${decisions.length}）'),
              Tab(text: '会议（${meetings.length}）'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _Profile(person: p),
            _Timeline(entries: related, meetings: meetings),
            _EntryList(
              entries: [...openQ, ...questions.where((e) => !e.open)],
              empty: '没有要问 TA 的问题',
              header: OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: Text('记一个要问 ${p.name} 的问题'),
                onPressed: () => quickCapture(context, kind: Kind.question, initialText: '@${p.name} '),
              ),
            ),
            _EntryList(entries: actions, empty: '没有相关的行动'),
            _EntryList(entries: decisions, empty: '没有相关的决定'),
            ListView(
              children: [
                for (final m in meetings)
                  ListTile(
                    leading: const Icon(Icons.groups_outlined),
                    title: Text(m.displayTitle),
                    subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
                    onTap: () => openMeeting(context, m.id),
                  ),
                if (meetings.isEmpty) const EmptyHint('还没有一起开过会'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Profile extends StatelessWidget {
  const _Profile({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = person;
    final fields = [
      ('角色', p.role, Icons.badge_outlined),
      ('单位', p.org, Icons.apartment),
      ('职称', p.title, Icons.workspace_premium_outlined),
      ('研究方向', p.research, Icons.science_outlined),
      ('所在团队', p.groups, Icons.groups_2_outlined),
      ('认识场合', p.met, Icons.handshake_outlined),
      ('邮箱', p.email, Icons.email_outlined),
      ('电话', p.phone, Icons.phone_outlined),
      ('别名', p.aliases, Icons.alternate_email),
      ('联系频率', p.cadence > 0 ? '希望每 ${p.cadence} 天至少见一次' : '', Icons.event_repeat),
    ];
    final members = app.store.linkTargets(p.id, Rel.member);
    return MaxWidth(
      width: 760,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.auto_awesome),
                label: const Text('会前简报（AI）'),
                onPressed: () => _brief(context, p),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.groups_outlined),
                label: const Text('和 TA 开会'),
                onPressed: () => startNewMeeting(context, persons: {p.id}, mtype: '一对一'),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.help_outline),
                label: const Text('记要问的问题'),
                onPressed: () => quickCapture(context, kind: Kind.question, initialText: '@${p.name} '),
              ),
              if (!p.isMe)
                OutlinedButton.icon(
                  icon: const Icon(Icons.assignment_outlined),
                  label: const Text('汇报提纲（AI）'),
                  onPressed: () => _outline(context, p),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (!p.isMe) _Commitments(person: p),
          _Reports(person: p),
          _Mentoring(person: p),
          Card(
            child: Column(
              children: [
                for (final (label, value, icon) in fields)
                  if (value.isNotEmpty)
                    ListTile(
                      dense: true,
                      leading: Icon(icon, size: 20),
                      title: Text(value),
                      subtitle: Text(label),
                      onTap: label == '邮箱'
                          ? () => launchUrl(Uri(scheme: 'mailto', path: value))
                          : label == '电话'
                          ? () => launchUrl(Uri(scheme: 'tel', path: value))
                          : null,
                    ),
                for (final e in p.extra)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.label_outline, size: 20),
                    title: Text(e.value),
                    subtitle: Text(e.key),
                  ),
                if (fields.every((f) => f.$2.isEmpty) && p.extra.isEmpty)
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('补充档案：单位、职称、研究方向、联系方式…'),
                    onTap: () => openPersonEditor(context, p.id),
                  ),
              ],
            ),
          ),
          if (members.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: Text(members.map((id) => app.repo.project(id)?.name ?? '').where((s) => s.isNotEmpty).join('、')),
                subtitle: const Text('参与的项目'),
              ),
            ),
          if (p.notes.isNotEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.sticky_note_2_outlined),
                title: const Text('档案备注'),
                subtitle: Text(p.notes),
                onTap: () => openPersonEditor(context, p.id),
              ),
            ),
          if (p.conflict)
            Card(
              child: ListTile(
                leading: const Icon(Icons.call_split),
                title: const Text('档案备注有冲突版本'),
                onTap: () => showConflict(context, ET.person, p.id, 'notes'),
              ),
            ),
        ],
      ),
    );
  }

  /// 汇报提纲：上次见面以来完成了什么、还有什么没做、要请教什么。
  void _outline(BuildContext context, Person p) {
    final app = appOf(context, listen: false);
    if (p.noai) {
      toast(context, '与 ${p.name} 有关的记录设了不发给 AI');
      return;
    }
    final last = app.repo.meetings(personId: p.id, limit: 3).where((m) => !m.planned && !m.live).firstOrNull;
    final since = last?.startTime ?? DateTime.now().subtract(const Duration(days: 14));
    final done = app.repo.completedBetween(since, DateTime.now().add(const Duration(days: 1)));
    final me = app.notes.meId;
    final open = [
      ...app.repo.openActions(ownerId: me).take(20),
      ...app.repo.openQuestionsFor(personIds: {p.id}),
    ];
    final recent = app.repo.entries(EntryFilter(from: since, limit: 60)).where((e) => e.kind != Kind.answer).toList();
    runAi(
      context,
      title: '给 ${p.name} 的汇报提纲',
      build: () => progressOutlinePrompt(
        app.notes,
        '${p.name}${p.subtitle.isEmpty ? '' : '（${p.subtitle}）'}',
        done: done,
        open: open,
        recent: recent,
      ),
    );
  }

  void _brief(BuildContext context, Person p) {
    final app = appOf(context, listen: false);
    final recent = app.repo.entries(EntryFilter(personIds: {p.id}, limit: 40));
    final open = app.repo.entries(EntryFilter(personIds: {p.id}, onlyOpen: true, limit: 40));
    final meetings = app.repo.meetings(personId: p.id, limit: 5);
    final more = <Entry>[];
    for (final m in meetings.take(2)) {
      more.addAll(app.repo.entriesOfMeeting(m.id).where((e) => e.kind != Kind.idea || app.llm.includeIdeas));
    }
    runAi(
      context,
      title: '${p.name} 会前简报',
      build: () =>
          personBriefPrompt(app.notes, p, recent: {...recent, ...more}.toList(), open: open, meetings: meetings),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.entries, required this.meetings});

  final List<Entry> entries;
  final List<Meeting> meetings;

  @override
  Widget build(BuildContext context) {
    final items = <(int, Widget)>[
      for (final e in entries) (e.created, EntryTile(e, dense: true)),
      for (final m in meetings)
        (
          m.start,
          ListTile(
            dense: true,
            leading: const Icon(Icons.groups_outlined),
            title: Text('开会：${m.displayTitle}'),
            subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
            onTap: () => openMeeting(context, m.id),
          ),
        ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    if (items.isEmpty) return const EmptyHint('还没有和 TA 有关的记录');
    return MaxWidth(child: ListView(children: [for (final i in items) i.$2]));
  }
}

class _EntryList extends StatelessWidget {
  const _EntryList({required this.entries, required this.empty, this.header});

  final List<Entry> entries;
  final String empty;
  final Widget? header;

  @override
  Widget build(BuildContext context) => MaxWidth(
    child: ListView(
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Align(alignment: Alignment.centerLeft, child: header),
          ),
        if (entries.isEmpty) EmptyHint(empty),
        for (final e in entries) EntryTile(e, dense: true),
      ],
    ),
  );
}

/// 编辑人物档案（含自定义字段）。
class PersonEditPage extends StatefulWidget {
  const PersonEditPage({super.key, required this.personId});

  final String personId;

  @override
  State<PersonEditPage> createState() => _PersonEditPageState();
}

class _PersonEditPageState extends State<PersonEditPage> {
  final _c = <String, TextEditingController>{};
  final _extra = <(TextEditingController, TextEditingController)>[];
  String _role = '';
  bool _loaded = false;
  int _cadence = 0;
  bool _noai = false;

  static const _fields = [
    ('name', '姓名'),
    ('aliases', '别名（逗号分隔，@ 时也认，如 林老师、Lin）'),
    ('org', '单位'),
    ('title', '职称 / 职位'),
    ('research', '研究方向'),
    ('groups', '所在团队 / 课题组'),
    ('met', '认识场合 / 来源'),
    ('email', '邮箱'),
    ('phone', '电话'),
    ('notes', '档案备注（背景、偏好、注意事项）'),
  ];

  void _load(Person p) {
    if (_loaded) return;
    _loaded = true;
    for (final (k, _) in _fields) {
      _c[k] = TextEditingController(text: asStr(p.raw[k]));
    }
    _role = p.role;
    _cadence = p.cadence;
    _noai = p.noai;
    for (final e in p.extra) {
      _extra.add((TextEditingController(text: e.key), TextEditingController(text: e.value)));
    }
  }

  void _save() {
    final app = appOf(context, listen: false);
    final fields = <String, Object?>{for (final (k, _) in _fields) k: _c[k]!.text.trim()};
    if (asStr(fields['name']).isEmpty) fields.remove('name');
    fields['role'] = _role;
    fields['cadence'] = _cadence;
    fields['noai'] = _noai;
    fields['extra'] = [
      for (final (k, v) in _extra)
        if (k.text.trim().isNotEmpty) {'k': k.text.trim(), 'v': v.text.trim()},
    ];
    app.notes.updatePerson(widget.personId, fields);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.person(widget.personId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('人物不存在'));
    _load(p);
    final roles = {...app.notes.personRoles(), if (_role.isNotEmpty) _role}.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('编辑档案'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: _save, child: const Text('保存')),
          ),
        ],
      ),
      body: MaxWidth(
        width: 640,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('角色', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final r in roles)
                  ChoiceChip(
                    label: Text(r),
                    selected: _role == r,
                    onSelected: (_) => setState(() => _role = _role == r ? '' : r),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('联系频率（超过天数没见，首页提醒“该约见了”）', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final (d, label) in const [(0, '不提醒'), (7, '每周'), (14, '每两周'), (30, '每月'), (90, '每季度')])
                  ChoiceChip(
                    label: Text(label),
                    selected: _cadence == d,
                    onSelected: (_) => setState(() => _cadence = d),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('与 TA 有关的记录不发给 AI'),
              subtitle: const Text('涉及评价、隐私的人可以打开'),
              value: _noai,
              onChanged: (v) => setState(() => _noai = v),
            ),
            const SizedBox(height: 4),
            for (final (k, label) in _fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _c[k],
                  minLines: k == 'notes' ? 3 : 1,
                  maxLines: k == 'notes' ? 10 : 1,
                  decoration: InputDecoration(labelText: label),
                ),
              ),
            Text('自定义字段', style: Theme.of(context).textTheme.labelLarge),
            for (var i = 0; i < _extra.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _extra[i].$1,
                        decoration: const InputDecoration(labelText: '名称'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _extra[i].$2,
                        decoration: const InputDecoration(labelText: '内容'),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _extra.removeAt(i)),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('添加字段（如 ORCID、个人主页、学生入学年份）'),
                onPressed: () => setState(() => _extra.add((TextEditingController(), TextEditingController()))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 合并到另一个人物：关联、发言、负责都改过去，名字变成别名。
Future<void> _mergeInto(BuildContext context, Person p) async {
  final app = appOf(context, listen: false);
  final target = await pickPerson(context, title: '把 ${p.name} 合并到…');
  if (target == null || target == p.id || !context.mounted) return;
  final t = app.repo.person(target);
  if (t == null) return;
  if (!await confirm(context, '合并人物', '把“${p.name}”的所有记录、会议、项目关联并到“${t.name}”，“${p.name}”记为别名。', ok: '合并')) return;
  app.notes.mergePersons(target, p.id);
  if (context.mounted) {
    Navigator.pop(context);
    toast(context, '已合并到 ${t.name}');
  }
}

/// 我答应 TA 的、TA 答应我的：见面前一眼看到彼此欠着的事。
class _Commitments extends StatelessWidget {
  const _Commitments({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final me = app.notes.meId;
    final open = app.repo.openActions();
    final mine = open.where((e) => e.owner == me && app.repo.entryPersons(e.id).contains(person.id)).toList();
    final theirs = open.where((e) => e.owner == person.id).toList();
    if (mine.isEmpty && theirs.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mine.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text('我答应 ${person.name} 的（${mine.length}）'),
            ),
            for (final e in mine) EntryTile(e, dense: true, showContext: false),
          ],
          if (theirs.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Text('${person.name} 答应我的（${theirs.length}）'),
            ),
            for (final e in theirs) EntryTile(e, dense: true, showContext: false),
          ],
        ],
      ),
    );
  }
}

/// 培养档案：学生（或任何有里程碑的人）的开题、中期、论文、答辩等节点，指导会议次数，TA 的待办完成情况。
class _Mentoring extends StatelessWidget {
  const _Mentoring({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = person;
    final milestones = app.repo.milestonesFor(personId: p.id);
    final isStudent = p.role.contains('学生');
    if (!isStudent && milestones.isEmpty) return const SizedBox.shrink();
    final meetings = app.repo.meetings(personId: p.id, limit: 1000).where((m) => !m.planned).toList();
    final guidance = meetings.where((m) => m.mtype == '学生指导' || m.mtype == '一对一').toList();
    final theirs = app.repo.entries(EntryFilter(kinds: const {Kind.action}, ownerIds: {p.id}, limit: 1000));
    final done = theirs.where((e) => e.status == 'done').length;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              dense: true,
              leading: const Icon(Icons.school_outlined),
              title: Text(isStudent ? '培养档案' : '里程碑'),
              subtitle: Text(
                [
                  '指导/一对一 ${guidance.length} 次',
                  if (guidance.isNotEmpty) '最近 ${fmtDate(guidance.first.startTime)}',
                  if (theirs.isNotEmpty) '布置的任务完成 $done/${theirs.length}',
                ].join(' · '),
              ),
              trailing: TextButton.icon(
                onPressed: () => quickCapture(context, kind: Kind.milestone, initialText: '@${p.name} '),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('加节点'),
              ),
            ),
            if (milestones.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '开题、中期考核、论文投稿、答辩……记成“成果”并 @${p.name}，设目标日期，就会按时间排在这里。',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            for (final e in milestones)
              ListTile(
                dense: true,
                leading: Icon(
                  e.status == 'achieved' ? Icons.check_circle : Icons.flag_outlined,
                  color: e.status == 'achieved'
                      ? Colors.green
                      : (e.open && isOverdue(e.due) ? scheme.error : scheme.primary),
                ),
                title: Text(e.body),
                subtitle: Text(
                  e.status == 'achieved'
                      ? '达成于 ${fmtDate(fromMs(e.doneAt == 0 ? e.created : e.doneAt))}'
                      : (e.due.isEmpty ? e.statusText : '目标 ${e.due}（${dueLabel(e.due)}）'),
                ),
                onTap: () => openEntry(context, e.id),
              ),
          ],
        ),
      ),
    );
  }
}

/// 汇报记录：组会上按人汇报记下的进展、问题、疑惑……有就显示次数、最近一次和“上次说的下一步”。
class _Reports extends StatelessWidget {
  const _Reports({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.reportsOf(person.id, limit: 500);
    if (list.isEmpty) return const SizedBox.shrink();
    final meetings = {for (final e in list) e.meeting}..remove('');
    final last = app.repo.lastReport(person.id);
    final nextSteps = last == null ? const <Entry>[] : last.$2.where((e) => e.section == 'rb_next').toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              dense: true,
              leading: const Icon(Icons.co_present_outlined),
              title: const Text('汇报记录'),
              subtitle: Text(
                '${meetings.length} 次会议上汇报过 · ${list.length} 条'
                '${last == null ? '' : ' · 最近 ${fmtDate(last.$1.startTime)}'}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportsPage(personId: person.id))),
            ),
            if (nextSteps.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
                child: Text('上次说的下一步', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.outline)),
              ),
              for (final e in nextSteps.take(5)) EntryTile(e, dense: true, showContext: false),
            ],
          ],
        ),
      ),
    );
  }
}
