import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../app_state.dart';
import '../core/history.dart';
import '../core/model.dart';
import '../core/quick_parse.dart';
import '../core/rebuttal.dart';
import '../core/repeat.dart';
import '../core/util.dart';
import 'ai_ui.dart';
import 'common.dart';
import 'linkage_ui.dart';
import 'pages/daily_page.dart';
import 'pages/meeting_page.dart';
import 'pages/papers_page.dart';
import 'pages/person_page.dart';
import 'pages/projects_page.dart';
import 'pages/rebuttal_page.dart';
import 'theme.dart';
import 'widgets/attachments.dart';
import 'widgets/audio_ui.dart';
import 'widgets/entry_tile.dart';
import 'widgets/files.dart';
import 'widgets/pickers.dart';

/// 打开一条记录；每天的日志直接打开那天的日志页。
Future<void> openEntry(BuildContext context, String id) {
  if (id.startsWith('day-')) {
    final d = parseDay(id.substring(4));
    if (d != null) return openDaily(context, day: d);
  }
  appOf(context, listen: false).settings.touchRecent('entry:$id');
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EntryPage(entryId: id)));
}

/// 一条记录的详情：改类型、正文、状态、人物和项目、答案、附件；能回到原会议看上下文。
class EntryPage extends StatefulWidget {
  const EntryPage({super.key, required this.entryId});

  final String entryId;

  @override
  State<EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<EntryPage> {
  final _body = TextEditingController();
  final _rationale = TextEditingController();
  String _loadedBody = '';
  String _loadedRationale = '';
  bool _loaded = false;

  void _load(Entry e) {
    if (_loaded) return;
    _loaded = true;
    _body.text = _loadedBody = e.body;
    _rationale.text = _loadedRationale = e.rationale;
  }

  AppState? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = appOf(context, listen: false);
  }

  /// 离开页面或切换时保存正文和理由。
  void _saveText() {
    final app = _app;
    if (app == null || app.repo.entry(widget.entryId) == null) return;
    if (_body.text != _loadedBody) {
      app.notes.updateBody(widget.entryId, _body.text);
      _loadedBody = _body.text;
    }
    if (_rationale.text != _loadedRationale) {
      app.notes.updateEntry(widget.entryId, {'rationale': _rationale.text});
      _loadedRationale = _rationale.text;
    }
  }

  @override
  void dispose() {
    _saveText();
    _body.dispose();
    _rationale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final e = app.repo.entry(widget.entryId);
    if (e == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('这条记录不存在'));
    _load(e);
    final lk = Lookup.of(app);
    final scheme = Theme.of(context).colorScheme;
    final persons = app.repo.entryPersons(e.id).toSet();
    final projects = app.repo.entryProjects(e.id).toSet();
    final meeting = lk.meeting(e.meeting);
    final parent = e.parent.isNotEmpty ? app.repo.entry(e.parent) : null;

    Widget row(String label, Widget child) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
          Expanded(child: child),
        ],
      ),
    );

    final statusList = statusDefs[e.kind];
    return Scaffold(
      appBar: AppBar(
        title: Text(e.deleted ? '${e.kind.label}（已删除）' : e.kind.label),
        actions: [
          IconButton(
            tooltip: e.pinned ? '取消置顶' : '置顶',
            icon: Icon(e.pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () => app.notes.updateEntry(e.id, {'pinned': !e.pinned}),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'move':
                  await _moveToMeeting(e);
                case 'history':
                  _saveText();
                  await showEntityHistory(context, ET.entry, e.id);
                case 'text_history':
                  _saveText();
                  await showHistory(context, ET.entry, e.id, 'body');
                case 'translate_en' || 'translate_zh':
                  _saveText();
                  await runAi(
                    context,
                    title: v == 'translate_en' ? '译成英文' : '译成中文',
                    build: () => translatePrompt(_body.text, toEnglish: v == 'translate_en'),
                    saveLabel: '存为这条的英文版',
                    onSave: (t) async => app.notes.updateEntry(e.id, {'en': t}),
                  );
                case 'noai':
                  app.notes.updateEntry(e.id, {'noai': !e.noai});
                case 'delete':
                  app.notes.deleteEntry(e.id);
                  if (context.mounted) {
                    Navigator.pop(context);
                    toast(
                      context,
                      '已删除',
                      action: SnackBarAction(label: '撤销', onPressed: () => app.notes.restoreEntry(e.id)),
                    );
                  }
                case 'restore':
                  app.notes.restoreEntry(e.id);
                default:
                  _saveText();
                  final fresh = app.repo.entry(e.id);
                  if (fresh != null) await handleEntryLinkMenu(context, v, fresh);
              }
            },
            itemBuilder: (c) => [
              const PopupMenuItem(value: 'move', child: Text('移到会议…')),
              const PopupMenuItem(value: 'history', child: Text('全部改动记录')),
              const PopupMenuItem(value: 'text_history', child: Text('正文的历史版本（可恢复）')),
              const PopupMenuItem(value: 'translate_en', child: Text('AI 译成英文')),
              const PopupMenuItem(value: 'translate_zh', child: Text('AI 译成中文')),
              PopupMenuItem(value: 'noai', child: Text(e.noai ? '允许发给 AI' : '不发给 AI（隐私）')),
              if (!e.deleted) const PopupMenuItem(value: 'delete', child: Text('删除')),
              if (e.deleted) const PopupMenuItem(value: 'restore', child: Text('恢复')),
              ...entryLinkMenu(app, e),
            ],
          ),
        ],
      ),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (e.conflict)
              Card(
                color: scheme.errorContainer,
                child: ListTile(
                  leading: Icon(Icons.call_split, color: scheme.onErrorContainer),
                  title: const Text('两台设备同时修改了这条记录'),
                  subtitle: const Text('两个版本都保留着，点这里比较并合并'),
                  onTap: () async {
                    _saveText();
                    await showConflict(
                      context,
                      ET.entry,
                      e.id,
                      e.rationale.isNotEmpty && app.store.conflictHeads(ET.entry, e.id, 'rationale').isNotEmpty
                          ? 'rationale'
                          : 'body',
                    );
                    _loaded = false;
                    setState(() {});
                  },
                ),
              ),
            if (parent != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: Text(parent.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: const Text('这是对这个问题的答复'),
                  onTap: () => openEntry(context, parent.id),
                ),
              ),
            if (e.kind != Kind.answer) ...[
              KindSelector(
                value: e.kind,
                kinds: Kind.selectable,
                onChanged: (k) {
                  _saveText();
                  app.notes.setKind(e.id, k);
                },
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _body,
              minLines: 3,
              maxLines: null,
              decoration: InputDecoration(
                labelText: e.kind == Kind.idea ? '我的想法' : '内容',
                helperText: '用 @名字 关联人物，#项目名 关联项目',
              ),
            ),
            if (e.en.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: '英文版',
                    suffixIcon: IconButton(
                      tooltip: '删掉英文版',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => app.notes.updateEntry(e.id, {'en': ''}),
                    ),
                  ),
                  child: SelectableText(e.en),
                ),
              ),
            if (e.audio.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => playAnchor(context, e),
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text('回听录音（${fmtClock(Duration(milliseconds: e.audioMs))} 处）'),
                ),
              ),
            if (e.kind == Kind.decision) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _rationale,
                minLines: 2,
                maxLines: null,
                decoration: const InputDecoration(labelText: '理由（为什么这样决定）'),
              ),
              _DecisionChain(entry: e, onRevise: () => _revise(e)),
            ],
            const SizedBox(height: 8),
            if (statusList != null)
              row(
                '状态',
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in statusList)
                      ChoiceChip(
                        label: Text(s.label),
                        selected: e.status == s.key,
                        onSelected: (_) => app.notes.setStatus(e.id, s.key),
                      ),
                  ],
                ),
              ),
            if (e.kind != Kind.idea)
              row(
                e.kind == Kind.answer ? '谁答的' : '谁说的',
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.record_voice_over_outlined, size: 18),
                    label: Text(e.speaker.isEmpty ? '未指定' : lk.personName(e.speaker)),
                    onPressed: () async {
                      final id = await pickPerson(context, current: e.speaker, title: '谁说的');
                      if (id != null) app.notes.updateEntry(e.id, {'speaker': id});
                    },
                  ),
                ),
              ),
            if (e.kind == Kind.milestone)
              row(
                '目标日期',
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.flag_outlined, size: 18),
                    label: Text(e.due.isEmpty ? '未设置' : '${e.due}（${dueLabel(e.due)}）'),
                    onPressed: () async {
                      final d = await pickDay(context, e.due);
                      if (d != null) app.notes.updateEntry(e.id, {'due': d});
                    },
                  ),
                ),
              ),
            if (e.kind == Kind.milestone || e.kind == Kind.action)
              row(
                '计划开始',
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.play_arrow_outlined, size: 18),
                      label: Text(e.start.isEmpty ? '未设置（甘特图上从记下的那天算）' : e.start),
                      onPressed: () async {
                        final d = await pickDay(context, e.start);
                        if (d != null) app.notes.updateEntry(e.id, {'start': d});
                      },
                    ),
                    if (e.start.isNotEmpty)
                      IconButton(
                        tooltip: '清除开始日期',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => app.notes.updateEntry(e.id, {'start': ''}),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                  ],
                ),
              ),
            if (e.kind == Kind.action) ...[
              row(
                '负责人',
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.person_outline, size: 18),
                    label: Text(e.owner.isEmpty ? '未指定' : lk.personName(e.owner)),
                    onPressed: () async {
                      final id = await pickPerson(context, current: e.owner, title: '负责人');
                      if (id != null) app.notes.updateEntry(e.id, {'owner': id});
                    },
                  ),
                ),
              ),
              row(
                '截止日期',
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.event, size: 18),
                    label: Text(e.due.isEmpty ? '未设置' : '${e.due}（${dueLabel(e.due)}）'),
                    onPressed: () async {
                      final d = await pickDay(context, e.due);
                      if (d != null) app.notes.updateEntry(e.id, {'due': d});
                    },
                  ),
                ),
              ),
              row(
                '重复',
                Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<String>(
                    tooltip: '周期行动：完成后自动排下一次',
                    initialValue: e.repeat,
                    onSelected: (v) => app.notes.updateEntry(e.id, {
                      'repeat': v,
                      if (v.isNotEmpty && e.due.isEmpty) 'due': todayKey(),
                    }),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: '', child: Text('不重复')),
                      for (final r in repeatRules.entries) PopupMenuItem(value: r.key, child: Text(r.value)),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.repeat, size: 18),
                      label: Text(e.repeat.isEmpty ? '不重复' : '${repeatLabel(e.repeat)}（完成后自动排下一次）'),
                    ),
                  ),
                ),
              ),
            ],
            if ((e.kind == Kind.action || e.kind == Kind.milestone) && e.due.isNotEmpty && e.open)
              Padding(
                padding: const EdgeInsets.only(left: 72),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => addDueToCalendar(context, e),
                    icon: const Icon(Icons.event_available, size: 18),
                    label: const Text('加入手机 / 电脑日历'),
                  ),
                ),
              ),
            row(
              '人物',
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final p in persons)
                    ActionChip(
                      label: Text('@${lk.personName(p)}'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _saveText();
                        openPerson(context, p);
                      },
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.edit, size: 16),
                    label: const Text('选择'),
                    onPressed: () async {
                      final r = await pickPersons(context, selected: persons);
                      if (r != null) app.notes.setEntryLinks(e.id, persons: r);
                    },
                  ),
                ],
              ),
            ),
            row(
              '项目',
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final p in projects)
                    ActionChip(
                      label: Text(app.repo.projectPath(p)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _saveText();
                        openProject(context, p);
                      },
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.edit, size: 16),
                    label: const Text('选择'),
                    onPressed: () async {
                      final r = await pickProjects(context, selected: projects);
                      if (r != null) app.notes.setEntryLinks(e.id, projects: r);
                    },
                  ),
                ],
              ),
            ),
            row(
              '文献',
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final pid in app.repo.entryPapers(e.id))
                    if (app.repo.paper(pid) case final Paper p)
                      InputChip(
                        avatar: const Icon(Icons.article_outlined, size: 16),
                        label: Text(p.short),
                        tooltip: p.title,
                        onPressed: () => openPaper(context, p.id),
                        onDeleted: () => app.notes.linkPaper(e.id, p.id, active: false),
                      ),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('关联文献'),
                    onPressed: () async {
                      final pid = await pickPaper(context);
                      if (pid != null) app.notes.linkPaper(e.id, pid);
                    },
                  ),
                ],
              ),
            ),
            if (e.tagList.isNotEmpty)
              row('标签', Wrap(spacing: 6, children: [for (final t in e.tagList) Chip(label: Text('#$t'))])),
            row(
              '来源',
              meeting != null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: ActionChip(
                        avatar: const Icon(Icons.groups_outlined, size: 18),
                        label: Text(
                          '${meeting.displayTitle}'
                          '${e.reporter.isEmpty ? '' : ' · ${lk.personName(e.reporter)}汇报'}'
                          '${_sectionName(meeting, e.section)}',
                        ),
                        onPressed: () {
                          _saveText();
                          openMeeting(context, meeting.id, highlight: e.id);
                        },
                      ),
                    )
                  : e.origin == reviewOrigin && e.kind == Kind.question
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: ActionChip(
                        avatar: const Icon(Icons.rate_review_outlined, size: 18),
                        label: Text(_reviewSource(e)),
                        onPressed: () {
                          final pid = app.repo.entryProjects(e.id).firstOrNull;
                          if (pid == null) return;
                          _saveText();
                          openRebuttal(context, pid);
                        },
                      ),
                    )
                  : Text(
                      e.origin == 'repeat' ? '周期行动自动排出的下一次' : '随手记（不属于会议）',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
            ),
            if (sourceLinkChips(context, e) case final chips when chips.isNotEmpty)
              row('出处', Wrap(spacing: 6, runSpacing: 4, children: chips)),
            row('记录于', Text(fmtDateTime(e.createdTime))),
            if (e.kind == Kind.question) ...[
              const Divider(height: 24),
              SectionHeader(
                '答案',
                padding: EdgeInsets.zero,
                trailing: TextButton.icon(
                  onPressed: () => addAnswerDialog(context, e.id),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('记录答案'),
                ),
              ),
              for (final a in app.repo.answersOf(e.id)) EntryTile(a, showContext: true, dense: true),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.translate, size: 18),
                  label: const Text('生成英文问法（AI）'),
                  onPressed: () {
                    _saveText();
                    final who = persons.map(lk.personName).join('、');
                    runAi(
                      context,
                      title: '英文问法',
                      build: () => englishPrompt(_body.text, toWhom: who),
                    );
                  },
                ),
              ),
            ],
            if (e.kind == Kind.idea) ...[
              const Divider(height: 24),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.task_alt, size: 18),
                    label: const Text('据此建一个行动'),
                    onPressed: () {
                      _saveText();
                      final id = app.notes.derive(e.id, Kind.action, _body.text, owner: app.notes.meId);
                      app.notes.setStatus(e.id, 'developing');
                      openEntry(context, id);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.account_tree_outlined, size: 18),
                    label: const Text('发展成项目'),
                    onPressed: () async {
                      final name = await promptText(context, '新项目名称', initial: firstLine(_body.text, max: 30));
                      if (name == null || name.trim().isEmpty) return;
                      final pid = app.notes.createProject(
                        name: name,
                        description: _body.text,
                        parent: projects.isEmpty ? '' : projects.first,
                      );
                      app.notes.setEntryLinks(e.id, projects: {...projects, pid});
                      app.notes.setStatus(e.id, 'adopted');
                      if (context.mounted) toast(context, '已建项目“$name”');
                    },
                  ),
                ],
              ),
            ],
            if (e.kind != Kind.answer && !e.id.startsWith('day-')) ...[
              const Divider(height: 24),
              Text('下一步', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final k in switch (e.kind) {
                    Kind.question => const [Kind.decision, Kind.action],
                    Kind.decision => const [Kind.action, Kind.milestone],
                    Kind.idea => const [Kind.question, Kind.decision],
                    Kind.action => const [Kind.milestone, Kind.action],
                    Kind.milestone => const [Kind.action],
                    _ => const [Kind.question, Kind.decision, Kind.action],
                  })
                    OutlinedButton.icon(
                      icon: Icon(kindIcon(k), size: 18, color: kindColor(k, Theme.of(context).brightness)),
                      label: Text(switch ((e.kind, k)) {
                        (Kind.action, Kind.action) => '后续行动',
                        (_, Kind.decision) => '形成决定',
                        (_, Kind.action) => '落实为行动',
                        (_, Kind.milestone) => '记为成果',
                        (_, Kind.question) => '引出问题',
                        _ => k.label,
                      }),
                      onPressed: () => _derive(e, k),
                    ),
                ],
              ),
            ],
            _Chain(entry: e),
            _Related(entry: e),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('不发给 AI'),
              subtitle: const Text('摘要、问笔记、语义检索都跳过这条（人物、项目、会议也可以整体设置）'),
              value: e.noai,
              onChanged: (v) => app.notes.updateEntry(e.id, {'noai': v}),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('可分享'),
              subtitle: const Text('导出对外纪要时默认勾选；默认只是个人笔记'),
              value: e.share,
              onChanged: (v) => app.notes.updateEntry(e.id, {'share': v}),
            ),
            if (e.meeting.isEmpty && e.kind != Kind.answer)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('已整理'),
                subtitle: const Text('关掉则留在收件箱'),
                value: e.filed,
                onChanged: (v) => app.notes.markFiled(e.id, filed: v),
              ),
            const SizedBox(height: 8),
            Text('附件', style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            AttachmentStrip(ownerId: e.id),
          ],
        ),
      ),
    );
  }

  Future<void> _revise(Entry e) async {
    final app = appOf(context, listen: false);
    _saveText();
    final body = await promptText(context, '调整这个决定', initial: e.body, hint: '新的决定', multiline: true, ok: '下一步');
    if (body == null || body.trim().isEmpty || !mounted) return;
    final why = await promptText(context, '为什么调整', hint: '例如：新数据表明…', multiline: true, ok: '保存');
    if (why == null || !mounted) return;
    final id = app.notes.reviseDecision(
      e.id,
      body: body.trim(),
      rationale: why.trim(),
      meeting: app.repo.liveMeetings().firstOrNull?.id ?? '',
    );
    toast(context, '已记下调整后的决定；原决定标为“已调整”，两条互相链接');
    await openEntry(context, id);
  }

  String _reviewSource(Entry e) {
    final k = ReviewKey.parse(e.section);
    return [
      '审稿意见',
      if (k.reviewer.isNotEmpty) k.reviewer,
      if (k.group.isNotEmpty) k.group,
      if (k.round > 1) '第 ${k.round} 轮',
    ].join(' · ');
  }

  String _sectionName(Meeting m, String sectionId) {
    for (final s in [...m.sections, ...m.reportBoxes]) {
      if (s.id == sectionId) return ' · ${s.name}';
    }
    return '';
  }

  /// 由这条转出下一步：问题 → 决定 / 行动，决定 → 行动 / 成果，想法 → 行动……两条互相链接，人物和课题沿用。
  Future<void> _derive(Entry e, Kind kind) async {
    _saveText();
    final app = appOf(context, listen: false);
    final title = switch ((e.kind, kind)) {
      (_, Kind.decision) => '形成决定',
      (_, Kind.action) => '落实为行动',
      (_, Kind.milestone) => '记为成果',
      (_, Kind.question) => '提出问题',
      _ => '转成${kind.label}',
    };
    final text = await promptText(
      context,
      title,
      initial: e.body,
      multiline: true,
      ok: '建立',
      hint: switch (kind) {
        Kind.decision => '决定了什么（理由可以在新的一条里补）',
        Kind.action => '要做什么；正文里写“周五前”会自动记截止日',
        Kind.milestone => '达成了什么成果',
        _ => '',
      },
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    final parsed = parseQuick(text, detectDue: kind == Kind.action || kind == Kind.milestone);
    final id = app.notes.derive(
      e.id,
      kind,
      parsed.body.isEmpty ? text.trim() : parsed.body,
      due: parsed.due,
      owner: kind == Kind.action && (e.kind == Kind.idea || e.owner == app.notes.meId) ? app.notes.meId : '',
      rationale: parsed.rationale,
    );
    var extra = '';
    if (e.kind == Kind.question && kind == Kind.decision && e.open) {
      app.notes.setStatus(e.id, 'resolved');
      extra = '，问题标为已解决';
    } else if (e.kind == Kind.idea && e.status == 'new') {
      app.notes.setStatus(e.id, 'developing');
      extra = '，想法标为推进中';
    } else if (e.kind == Kind.action && kind == Kind.milestone && e.open) {
      app.notes.setStatus(e.id, 'done');
      extra = '，行动标为完成';
    }
    if (!mounted) return;
    toast(
      context,
      '已建立${kind.label}$extra',
      action: SnackBarAction(label: '打开', onPressed: () => openEntry(context, id)),
    );
  }

  Future<void> _moveToMeeting(Entry e) async {
    final app = appOf(context, listen: false);
    final meetings = app.repo.meetings(limit: 40);
    final id = await showPanel<String>(
      context,
      title: '移到哪次会议',
      builder: (c) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.inbox_outlined),
            title: const Text('不属于任何会议（随手记）'),
            onTap: () => Navigator.pop(c, ''),
          ),
          for (final m in meetings)
            ListTile(
              leading: const Icon(Icons.groups_outlined),
              title: Text(m.displayTitle),
              subtitle: Text(fmtShort(m.startTime)),
              onTap: () => Navigator.pop(c, m.id),
            ),
        ],
      ),
    );
    if (id == null) return;
    app.notes.moveEntry(e.id, meeting: id, section: '');
  }
}

/// 在问题下记录答案。
Future<void> addAnswerDialog(BuildContext context, String questionId, {String meetingId = ''}) async {
  final app = appOf(context, listen: false);
  final q = app.repo.entry(questionId);
  if (q == null) return;
  final ctl = TextEditingController();
  var speaker = app.repo.entryPersons(questionId).firstOrNull ?? '';
  var resolve = true;
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('记录答案'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(q.body, style: Theme.of(c).textTheme.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 8),
              TextField(
                controller: ctl,
                autofocus: true,
                minLines: 2,
                maxLines: 6,
                decoration: const InputDecoration(labelText: '答案'),
              ),
              const SizedBox(height: 8),
              ActionChip(
                avatar: const Icon(Icons.record_voice_over_outlined, size: 18),
                label: Text(speaker.isEmpty ? '谁答的：未指定' : '谁答的：${app.repo.person(speaker)?.name ?? ''}'),
                onPressed: () async {
                  final id = await pickPerson(c, current: speaker, title: '谁答的');
                  if (id != null) setS(() => speaker = id);
                },
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: resolve,
                onChanged: (v) => setS(() => resolve = v ?? true),
                title: const Text('问题已解决'),
                subtitle: const Text('不勾选则标为“已问待答”'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (ctl.text.trim().isEmpty) {
                app.notes.setStatus(questionId, resolve ? 'resolved' : 'asked');
              } else {
                app.notes.addAnswer(questionId, ctl.text, meeting: meetingId, speaker: speaker, resolve: resolve);
              }
              Navigator.pop(c);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

/// 比较冲突版本并合并。
Future<void> showConflict(BuildContext context, String etype, String id, String field) async {
  final app = appOf(context, listen: false);
  final row = app.store.rawRow(etype, id);
  final current = asStr(row?[field]);
  final heads = app.store.conflictHeads(etype, id, field);
  if (heads.isEmpty) {
    toast(context, '没有冲突了');
    return;
  }
  final merged = TextEditingController(text: [current, ...heads.map((h) => h.value)].join('\n\n——另一个版本——\n\n'));
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('合并两个版本'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('两台设备在离线时修改了同一段内容。选一个版本，或在下面合并后保存。'),
              const SizedBox(height: 12),
              _VersionCard(
                title: '当前显示的版本',
                text: current,
                onUse: () {
                  app.store.resolveText(etype, id, field, current);
                  Navigator.pop(c);
                },
              ),
              for (final h in heads)
                _VersionCard(
                  title: '另一台设备的版本（${fmtDateTime(h.time)}，设备 ${h.device.substring(0, h.device.length.clamp(0, 6))}）',
                  text: h.value,
                  onUse: () {
                    app.store.resolveText(etype, id, field, h.value);
                    Navigator.pop(c);
                  },
                ),
              const SizedBox(height: 12),
              TextField(
                controller: merged,
                minLines: 4,
                maxLines: 14,
                decoration: const InputDecoration(labelText: '手动合并'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('以后再说')),
        FilledButton(
          onPressed: () {
            app.store.resolveText(etype, id, field, merged.text);
            Navigator.pop(c);
          },
          child: const Text('保存合并结果'),
        ),
      ],
    ),
  );
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.title, required this.text, required this.onUse});

  final String title;
  final String text;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.labelLarge)),
              TextButton(onPressed: onUse, child: const Text('用这个')),
            ],
          ),
          SelectableText(text.isEmpty ? '（空）' : text),
        ],
      ),
    ),
  );
}

/// 长文本的历史版本，可以恢复。
Future<void> showHistory(BuildContext context, String etype, String id, String field) async {
  final app = appOf(context, listen: false);
  final versions = app.store.textVersions(etype, id, field).reversed.toList();
  await showPanel<void>(
    context,
    title: '历史版本（${versions.length}）',
    builder: (c) => ListView(
      shrinkWrap: true,
      children: [
        for (final v in versions)
          ListTile(
            title: Text(v.value.isEmpty ? '（空）' : v.value, maxLines: 4, overflow: TextOverflow.ellipsis),
            subtitle: Text('${fmtDateTime(v.time)} · 设备 ${v.device.substring(0, v.device.length.clamp(0, 6))}'),
            trailing: TextButton(
              onPressed: () {
                app.store.update(etype, id, {field: v.value});
                Navigator.pop(c);
                toast(context, '已恢复这个版本');
              },
              child: const Text('恢复'),
            ),
          ),
      ],
    ),
  );
}

/// 记录类型的颜色条（会议页按类型着色用）。
Color entryColor(BuildContext context, Kind k) => kindColor(k, Theme.of(context).brightness);

/// 决定的来龙去脉：取代了哪条、后来被哪条取代；按钮“调整这个决定”。
class _DecisionChain extends StatelessWidget {
  const _DecisionChain({required this.entry, required this.onRevise});

  final Entry entry;
  final VoidCallback onRevise;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final chain = app.repo.decisionChain(entry.id);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (chain.length > 1) ...[
            Text('这个决定的演变', style: TextStyle(color: scheme.onSurfaceVariant)),
            for (final d in chain)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  d.id == entry.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  size: 18,
                  color: d.status == 'revised' ? scheme.outline : scheme.primary,
                ),
                title: Text(
                  d.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: d.status == 'revised' ? TextStyle(color: scheme.outline) : null,
                ),
                subtitle: Text(
                  '${fmtDate(d.createdTime)}${d.rationale.isEmpty ? '' : ' · 理由：${firstLine(d.rationale, max: 40)}'}',
                ),
                onTap: d.id == entry.id ? null : () => openEntry(context, d.id),
              ),
          ],
          if (entry.status != 'revised')
            OutlinedButton.icon(
              onPressed: onRevise,
              icon: const Icon(Icons.edit_road, size: 18),
              label: const Text('调整这个决定（保留原决定和理由）'),
            ),
        ],
      ),
    );
  }
}

/// 相关记录：意思相近的（语义检索，需要先设置向量模型）和字面相近的（重复的问题）。
class _Related extends StatelessWidget {
  const _Related({required this.entry});

  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final semantic = app.semantic.similarTo(entry.id, k: 5);
    final textual = entry.kind == Kind.question
        ? app.notes.similarOpenQuestions(entry.body, exclude: entry.id)
        : const <(Entry, double)>[];
    final seen = <String>{};
    final items = [
      for (final (e, s) in [...textual, ...semantic])
        if (seen.add(e.id)) (e, s),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        SectionHeader('相关记录', padding: EdgeInsets.zero),
        for (final (e, _) in items)
          Row(
            children: [
              Expanded(child: EntryTile(e, dense: true)),
              if (e.kind == entry.kind && textual.any((t) => t.$1.id == e.id))
                TextButton(
                  onPressed: () async {
                    if (!await confirm(context, '合并重复的问题', '把那条并到这条里？那条的人物、项目、答案会并过来，然后删除那条。', ok: '合并')) return;
                    app.notes.mergeEntries(entry.id, e.id);
                    if (context.mounted) toast(context, '已合并');
                  },
                  child: const Text('合并'),
                ),
            ],
          ),
      ],
    );
  }
}

/// 全部改动记录：每次改了哪些字段、关联了谁（从改动日志里还原）。
Future<void> showEntityHistory(BuildContext context, String etype, String id) {
  final app = appOf(context, listen: false);
  final items = entityHistory(app.notes, etype, id);
  final me = app.store.deviceId;
  return showPanel<void>(
    context,
    title: '改动记录（${items.length}）',
    builder: (c) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      children: [
        for (final h in items)
          ListTile(
            dense: true,
            title: Text(h.changes.map((x) => '${x.$1}：${firstLine(x.$2, max: 80)}').join('\n')),
            subtitle: Text('${fmtDateTime(h.time)} · ${h.device == me ? '本机' : '其他设备'}'),
          ),
      ],
    ),
  );
}

/// 由…转来 / 后续：问题 → 决定 → 行动 → 成果，这条记录在链条上的前后。
class _Chain extends StatelessWidget {
  const _Chain({required this.entry});

  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final from = app.repo.derivedFrom(entry.id);
    final next = app.repo.followUps(entry.id);
    if (from.isEmpty && next.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (from.isNotEmpty) ...[
          const SectionHeader('由这些转来', padding: EdgeInsets.only(top: 12)),
          for (final e in from) EntryTile(e, dense: true),
        ],
        if (next.isNotEmpty) ...[
          SectionHeader('后续（${next.length}）', padding: const EdgeInsets.only(top: 12)),
          for (final e in next) EntryTile(e, dense: true),
        ],
      ],
    );
  }
}
