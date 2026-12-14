import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/rebuttal.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../capture.dart';
import '../common.dart';
import '../entry_page.dart';
import '../widgets/entry_tile.dart';
import '../widgets/files.dart';
import '../widgets/pickers.dart';
import '../widgets/qa_export.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';
import 'review_page.dart';
import 'gantt_page.dart';
import 'items_page.dart';
import 'manuscripts_page.dart';
import 'rebuttal_page.dart';

Future<void> openProject(BuildContext context, String id) {
  appOf(context, listen: false).settings.touchRecent('project:$id');
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProjectPage(projectId: id)));
}

Future<void> openProjectEditor(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProjectEditPage(projectId: id)));

Future<void> createProjectFlow(BuildContext context, {String parent = '', String kind = 'project'}) async {
  final app = appOf(context, listen: false);
  final name = await promptText(
    context,
    parent.isEmpty ? '新建${projectKinds[kind]}' : '新建下级${projectKinds[kind]}',
    hint: kind == 'paper' ? '论文题目（可以先写暂定题目）' : '名称',
  );
  if (name == null || name.trim().isEmpty || !context.mounted) return;
  final id = app.notes.createProject(name: name, parent: parent, kind: kind);
  openProject(context, id);
}

/// 课题层级：研究方向 → 项目 → 子课题。归档的（结题、改方向）默认隐藏，关联不会断。
class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  bool _archived = false;
  final Set<String> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final all = app.repo.projects(includeArchived: _archived);
    final ids = {for (final p in all) p.id};
    final byParent = <String, List<Project>>{};
    for (final p in all) {
      byParent.putIfAbsent(ids.contains(p.parent) ? p.parent : '', () => []).add(p);
    }
    final openCount = <String, int>{};
    for (final e in app.repo.entries(const EntryFilter(onlyOpen: true, limit: 5000))) {
      for (final p in app.repo.entryProjects(e.id)) {
        openCount[p] = (openCount[p] ?? 0) + 1;
      }
    }
    final rows = <Widget>[];
    void walk(String parent, int depth) {
      for (final p in byParent[parent] ?? const <Project>[]) {
        final kids = byParent[p.id] ?? const <Project>[];
        final collapsed = _collapsed.contains(p.id);
        rows.add(
          ListTile(
            contentPadding: EdgeInsets.only(left: 8.0 + depth * 22, right: 8),
            leading: kids.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: CircleAvatar(radius: 6, backgroundColor: Color(p.color)),
                  )
                : IconButton(
                    icon: Icon(collapsed ? Icons.chevron_right : Icons.expand_more),
                    onPressed: () => setState(() => collapsed ? _collapsed.remove(p.id) : _collapsed.add(p.id)),
                  ),
            title: Text(
              p.archived ? '${p.name}（已归档）' : p.name,
              style: TextStyle(
                fontWeight: depth == 0 ? FontWeight.w600 : null,
                color: p.archived ? Theme.of(context).colorScheme.outline : null,
              ),
            ),
            subtitle: Text([p.kindLabel, if (p.status != 'active') p.statusLabel].join(' · ')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((openCount[p.id] ?? 0) > 0)
                  Badge(label: Text('${openCount[p.id]}'), child: const Icon(Icons.pending_actions_outlined)),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    switch (v) {
                      case 'sub':
                        createProjectFlow(context, parent: p.id);
                      case 'edit':
                        openProjectEditor(context, p.id);
                      case 'archive':
                        app.notes.archiveProject(p.id, !p.archived);
                    }
                  },
                  itemBuilder: (c) => [
                    const PopupMenuItem(value: 'sub', child: Text('新建下级')),
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    PopupMenuItem(value: 'archive', child: Text(p.archived ? '取消归档' : '归档')),
                  ],
                ),
              ],
            ),
            onTap: () => openProject(context, p.id),
          ),
        );
        if (!collapsed) walk(p.id, depth + 1);
      }
    }

    walk('', 0);
    return Scaffold(
      appBar: AppBar(
        title: const Text('课题'),
        actions: [
          IconButton(
            tooltip: '甘特图',
            icon: const Icon(Icons.view_timeline_outlined),
            onPressed: () => openGantt(context),
          ),
          IconButton(
            tooltip: '稿件看板（论文进度）',
            icon: const Icon(Icons.description_outlined),
            onPressed: () => openManuscripts(context),
          ),
          IconButton(
            tooltip: _archived ? '隐藏已归档' : '显示已归档',
            icon: Icon(_archived ? Icons.archive : Icons.archive_outlined),
            onPressed: () => setState(() => _archived = !_archived),
          ),
          const SyncBadge(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final kind = await showDialog<String>(
            context: context,
            builder: (c) => SimpleDialog(
              title: const Text('新建'),
              children: [
                SimpleDialogOption(onPressed: () => Navigator.pop(c, 'area'), child: const Text('研究方向（最上层）')),
                SimpleDialogOption(onPressed: () => Navigator.pop(c, 'project'), child: const Text('项目')),
                SimpleDialogOption(onPressed: () => Navigator.pop(c, 'paper'), child: const Text('论文（跟踪写作、投稿、审稿、返修）')),
              ],
            ),
          );
          if (kind != null && context.mounted) createProjectFlow(context, kind: kind);
        },
        icon: const Icon(Icons.add),
        label: const Text('新建'),
      ),
      body: MaxWidth(
        child: rows.isEmpty
            ? const EmptyHint('还没有课题。建议按 研究方向 → 具体项目 组织；会上用 #项目名 关联。', icon: Icons.account_tree_outlined)
            : ListView(padding: const EdgeInsets.only(bottom: 88), children: rows),
      ),
    );
  }
}

/// 项目页：概览、全部记录、待解决、决策日志、想法、会议。默认包含下级项目的内容。
class ProjectPage extends StatefulWidget {
  const ProjectPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<ProjectPage> createState() => _ProjectPageState();
}

class _ProjectPageState extends State<ProjectPage> {
  bool _withSub = true;
  Kind? _kind;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.project(widget.projectId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('项目不存在'));
    final filter = EntryFilter(projectIds: {p.id}, includeSubprojects: _withSub, limit: 3000);
    final entries = app.repo.entries(filter);
    final open = entries.where((e) => e.open && (e.kind == Kind.question || e.kind == Kind.action)).toList();
    final decisions = entries.where((e) => e.kind == Kind.decision).toList();
    final ideas = entries.where((e) => e.kind == Kind.idea).toList();
    final meetings = app.repo.meetings(projectIds: _withSub ? app.repo.withDescendants({p.id}) : {p.id});
    final children = app.repo.projects().where((x) => x.parent == p.id).toList();
    final members = app.store.linkSources(p.id, Rel.member);
    final lk = Lookup.of(app);

    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.name, overflow: TextOverflow.ellipsis),
              Text(
                app.repo.projectPath(p.id),
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '编辑',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => openProjectEditor(context, p.id),
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'sub':
                    await createProjectFlow(context, parent: p.id);
                  case 'archive':
                    app.notes.archiveProject(p.id, !p.archived);
                  case 'export':
                    await Clipboard.setData(ClipboardData(text: app.exporter.project(p.id)));
                    if (context.mounted) toast(context, '已复制项目记录（Markdown）');
                  case 'decisions':
                    await saveBytes(
                      context,
                      '${safeFileName(p.name)} 决策日志.md',
                      utf8Bytes(app.exporter.decisionLog(p.id)),
                      'text/markdown',
                    );
                  case 'report':
                    await Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => ReviewPage(projects: {p.id})));
                  case 'rebuttal':
                    await openRebuttal(context, p.id);
                  case 'qa':
                    await exportQaFlow(context, projectId: p.id, name: p.name);
                  case 'noai':
                    app.notes.updateProject(p.id, {'noai': !p.noai});
                    if (context.mounted) toast(context, p.noai ? '已允许' : '这个项目的记录都不会发给大模型');
                }
              },
              itemBuilder: (c) => [
                const PopupMenuItem(value: 'sub', child: Text('新建下级')),
                PopupMenuItem(value: 'archive', child: Text(p.archived ? '取消归档' : '归档（结题、改方向）')),
                const PopupMenuItem(value: 'export', child: Text('复制为 Markdown')),
                const PopupMenuItem(value: 'decisions', child: Text('导出决策日志（写论文方法、回复审稿人用）')),
                const PopupMenuItem(value: 'report', child: Text('项目汇报（按时间段汇总、AI 起草进展报告）')),
                const PopupMenuItem(value: 'rebuttal', child: Text('审稿意见逐条回复（导出回复信）')),
                const PopupMenuItem(value: 'qa', child: Text('导出问答集（问题和答案）')),
                PopupMenuItem(value: 'noai', child: Text(p.noai ? '允许发给 AI' : '这个项目不发给 AI')),
              ],
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: '概览'),
              Tab(text: '记录（${entries.length}）'),
              Tab(text: '待解决（${open.length}）'),
              Tab(text: '决策日志（${decisions.length}）'),
              Tab(text: '想法（${ideas.length}）'),
              Tab(text: '会议（${meetings.length}）'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            MaxWidth(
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
                        label: const Text('进展摘要（AI）'),
                        onPressed: () => runAi(
                          context,
                          title: '${p.name} 进展摘要',
                          build: () => projectDigestPrompt(app.notes, p, entries.take(120).toList()),
                        ),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.groups_outlined),
                        label: const Text('开项目会'),
                        onPressed: () => startNewMeeting(context, projects: {p.id}, mtype: '项目会'),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.view_timeline_outlined),
                        label: const Text('甘特图'),
                        onPressed: () => openGantt(
                          context,
                          projectIds: _withSub ? app.repo.withDescendants({p.id}) : {p.id},
                          title: '${p.name} · 甘特图',
                        ),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.view_kanban_outlined),
                        label: const Text('行动看板'),
                        onPressed: () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => KanbanPage(projectId: p.id))),
                      ),
                      FilterChip(
                        label: const Text('包含下级项目'),
                        selected: _withSub,
                        onSelected: (v) => setState(() => _withSub = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(
                            '${p.kindLabel} · ${p.statusLabel}${p.archived ? ' · 已归档' : ''}${p.noai ? ' · 不发给 AI' : ''}',
                          ),
                          subtitle: p.aliases.isEmpty ? null : Text('别名：${p.aliases}'),
                        ),
                        if (p.startDate.isNotEmpty || p.endDate.isNotEmpty)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.date_range, size: 20),
                            title: Text(
                              '${p.startDate.isEmpty ? '…' : p.startDate} ～ ${p.endDate.isEmpty ? '…' : p.endDate}',
                            ),
                            subtitle: p.endDate.isEmpty ? null : Text(dueLabel(p.endDate).replaceAll('到期', '结题')),
                          ),
                        if (p.funding.isNotEmpty)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.account_balance_outlined, size: 20),
                            title: Text(p.funding),
                            subtitle: const Text('经费来源'),
                          ),
                        if (p.description.isNotEmpty) ListTile(title: const Text('简介'), subtitle: Text(p.description)),
                      ],
                    ),
                  ),
                  if (p.conflict)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.call_split),
                        title: const Text('简介有冲突版本'),
                        onTap: () => showConflict(context, ET.project, p.id, 'description'),
                      ),
                    ),
                  if (p.isManuscript) _ManuscriptProgress(project: p),
                  _ProjectMilestones(projectId: p.id),
                  SectionHeader(
                    '下级（${children.length}）',
                    trailing: PopupMenuButton<String>(
                      tooltip: '新建下级',
                      onSelected: (k) => createProjectFlow(context, parent: p.id, kind: k),
                      itemBuilder: (c) => const [
                        PopupMenuItem(value: 'sub', child: Text('子课题')),
                        PopupMenuItem(value: 'project', child: Text('项目')),
                        PopupMenuItem(value: 'paper', child: Text('论文')),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Text('新建'),
                      ),
                    ),
                  ),
                  for (final c in children)
                    ListTile(
                      leading: CircleAvatar(radius: 6, backgroundColor: Color(c.color)),
                      title: Text(c.archived ? '${c.name}（已归档）' : c.name),
                      subtitle: Text(c.kindLabel),
                      onTap: () => openProject(context, c.id),
                    ),
                  SectionHeader(
                    '参与成员（${members.length}）',
                    trailing: TextButton(
                      onPressed: () async {
                        final r = await pickPersons(context, selected: members.toSet(), title: '参与成员');
                        if (r == null) return;
                        for (final id in r.difference(members.toSet())) {
                          app.store.setLink(id, Rel.member, p.id);
                        }
                        for (final id in members.toSet().difference(r)) {
                          app.store.setLink(id, Rel.member, p.id, active: false);
                        }
                      },
                      child: const Text('编辑'),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final m in members)
                        if (lk.persons[m] != null)
                          Chip(avatar: PersonAvatar(lk.persons[m]!, size: 22), label: Text(lk.personName(m))),
                    ],
                  ),
                ],
              ),
            ),
            MaxWidth(
              child: ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('全部'),
                          selected: _kind == null,
                          onSelected: (_) => setState(() => _kind = null),
                        ),
                        for (final k in Kind.capture)
                          ChoiceChip(
                            label: Text(k.label),
                            selected: _kind == k,
                            onSelected: (_) => setState(() => _kind = k),
                          ),
                      ],
                    ),
                  ),
                  for (final e in entries.where((e) => _kind == null || e.kind == _kind)) EntryTile(e, dense: true),
                  if (entries.isEmpty) const EmptyHint('还没有记录。会上用 #项目名，或在会议里关联这个项目。'),
                ],
              ),
            ),
            MaxWidth(
              child: ListView(
                children: [
                  if (open.isEmpty) const EmptyHint('没有未解决的问题和行动'),
                  for (final e in open) EntryTile(e, dense: true),
                ],
              ),
            ),
            MaxWidth(
              child: ListView(
                children: [
                  if (decisions.isEmpty) const EmptyHint('还没有决定。会上把“决定”单独标出来，并写下理由。'),
                  for (final e in decisions) EntryTile(e),
                ],
              ),
            ),
            MaxWidth(
              child: ListView(
                children: [
                  if (ideas.isEmpty) const EmptyHint('还没有想法'),
                  for (final e in ideas) EntryTile(e, dense: true),
                ],
              ),
            ),
            MaxWidth(
              child: ListView(
                children: [
                  if (meetings.isEmpty) const EmptyHint('还没有关联的会议'),
                  for (final m in meetings)
                    ListTile(
                      leading: const Icon(Icons.groups_outlined),
                      title: Text(m.displayTitle),
                      subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
                      onTap: () => openMeeting(context, m.id),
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

/// 编辑项目：名称、类型、上级、状态、别名、简介。
class ProjectEditPage extends StatefulWidget {
  const ProjectEditPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<ProjectEditPage> createState() => _ProjectEditPageState();
}

class _ProjectEditPageState extends State<ProjectEditPage> {
  final _name = TextEditingController();
  final _aliases = TextEditingController();
  final _desc = TextEditingController();
  String _kind = 'project';
  String _status = 'active';
  String _parent = '';
  bool _loaded = false;
  String _startDate = '';
  String _endDate = '';
  bool _noai = false;
  final _funding = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.project(widget.projectId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('项目不存在'));
    if (!_loaded) {
      _loaded = true;
      _name.text = p.name;
      _aliases.text = p.aliases;
      _desc.text = p.description;
      _kind = p.kind;
      _status = p.status;
      _parent = p.parent;
      _startDate = p.startDate;
      _endDate = p.endDate;
      _noai = p.noai;
      _funding.text = p.funding;
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('编辑课题'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: () {
                app.notes.updateProject(p.id, {
                  if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(),
                  'aliases': _aliases.text.trim(),
                  'description': _desc.text,
                  'kind': _kind,
                  'status': _status,
                  'parent': _parent,
                  'start_date': _startDate,
                  'end_date': _endDate,
                  'funding': _funding.text.trim(),
                  'noai': _noai,
                });
                Navigator.pop(context);
              },
              child: const Text('保存'),
            ),
          ),
        ],
      ),
      body: MaxWidth(
        width: 640,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final e in projectKinds.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _kind == e.key,
                    onSelected: (_) => setState(() {
                      _kind = e.key;
                      final allowed = statusesForProjectKind(_kind);
                      if (!allowed.containsKey(_status)) {
                        _status = allowed.keys.first == 'idea' ? 'writing' : allowed.keys.first;
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(_parent.isEmpty ? '没有上级（最上层）' : app.repo.projectPath(_parent)),
              subtitle: const Text('上级（改了以后，原有记录和会议的关联不变）'),
              trailing: const Icon(Icons.edit),
              onTap: () async {
                final r = await pickProjects(
                  context,
                  selected: {if (_parent.isNotEmpty) _parent},
                  single: true,
                  title: '选择上级',
                  exclude: app.repo.withDescendants({p.id}),
                );
                if (r != null) setState(() => _parent = r.isEmpty ? '' : r.first);
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final e in statusesForProjectKind(_kind).entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _status == e.key,
                    onSelected: (_) => setState(() => _status = e.key),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _aliases,
              decoration: const InputDecoration(labelText: '别名（逗号分隔，# 时也认）'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _desc,
              minLines: 3,
              maxLines: 12,
              decoration: const InputDecoration(labelText: '简介'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _funding,
              decoration: const InputDecoration(labelText: '经费来源 / 基金号（可不填）', hintText: '例如 国家自然科学基金 42XXXXXX'),
            ),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('开始：${_startDate.isEmpty ? '未设置' : _startDate}'),
                    onTap: () async {
                      final d = await pickDay(context, _startDate);
                      if (d != null) setState(() => _startDate = d);
                    },
                  ),
                ),
                Expanded(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('结题：${_endDate.isEmpty ? '未设置' : _endDate}'),
                    onTap: () async {
                      final d = await pickDay(context, _endDate);
                      if (d != null) setState(() => _endDate = d);
                    },
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('这个项目的记录不发给 AI'),
              subtitle: const Text('未公开的数据、合作方保密的内容可以打开'),
              value: _noai,
              onChanged: (v) => setState(() => _noai = v),
            ),
            const SizedBox(height: 12),
            Text('记录于 ${fmtDate(fromMs(p.created))}', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// 项目的里程碑：投稿、中期检查、结题……按时间排。
class _ProjectMilestones extends StatelessWidget {
  const _ProjectMilestones({required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.milestonesFor(projectId: projectId);
    final p = app.repo.project(projectId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          '里程碑与成果（${list.length}）',
          trailing: TextButton.icon(
            onPressed: () => quickCapture(context, kind: Kind.milestone, initialText: p == null ? '' : '#${p.name} '),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('加一个'),
          ),
        ),
        for (final e in list) EntryTile(e, dense: true, showContext: false),
      ],
    );
  }
}

/// 论文的进度条：构思 → 写作中 → … → 已发表，点一下改进度。
class _ManuscriptProgress extends StatelessWidget {
  const _ManuscriptProgress({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context, listen: false);
    final keys = manuscriptStatuses.keys.where((k) => k != 'dropped').toList();
    final reviews = Rebuttal(app.notes, project.id).progress();
    final cur = keys.indexOf(project.status);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.description_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('稿件进度：${project.statusLabel}', style: Theme.of(context).textTheme.titleSmall)),
                TextButton(onPressed: () => openManuscripts(context), child: const Text('全部稿件')),
              ],
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, k) in keys.indexed) ...[
                    if (i > 0) Icon(Icons.chevron_right, size: 16, color: scheme.outline),
                    ChoiceChip(
                      label: Text(manuscriptStatuses[k]!),
                      selected: k == project.status,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      avatar: cur > i ? Icon(Icons.check, size: 14, color: scheme.primary) : null,
                      onSelected: (_) => app.notes.updateProject(project.id, {'status': k}),
                    ),
                  ],
                ],
              ),
            ),
            if (reviews.total > 0 || project.status == 'review' || project.status == 'revision')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.rate_review_outlined, size: 18),
                      label: Text(
                        reviews.total == 0
                            ? '审稿意见逐条回复'
                            : '审稿意见回复 ${reviews.done}/${reviews.total} 已定稿',
                      ),
                      onPressed: () => openRebuttal(context, project.id),
                    ),
                    if (reviews.total == 0)
                      Text(
                        '收到审稿意见后整段粘贴进来，逐条写回复和修改，导出回复信。',
                        style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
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
