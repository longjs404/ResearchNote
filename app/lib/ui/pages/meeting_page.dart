import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../app_state.dart';
import '../../core/ics.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../../services/reminders.dart';
import '../ai_ui.dart';
import '../capture.dart';
import '../common.dart';
import '../entry_page.dart';
import '../widgets/attachments.dart';
import '../widgets/audio_ui.dart';
import '../widgets/composer.dart';
import '../widgets/entry_tile.dart';
import '../widgets/files.dart';
import '../widgets/pickers.dart';
import '../widgets/selection_bar.dart';
import '../widgets/sync_badge.dart';
import 'import_page.dart';
import 'minutes_page.dart';
import 'transcript_page.dart';

Future<void> openMeeting(BuildContext context, String id, {String? highlight}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MeetingPage(meetingId: id, highlight: highlight),
  ),
);

/// 一场会议一页：标题、时间、参会人、项目、议程，按主题框或时间顺序排列的记录，底部速记框。
class MeetingPage extends StatefulWidget {
  const MeetingPage({super.key, required this.meetingId, this.highlight});

  final String meetingId;
  final String? highlight;

  @override
  State<MeetingPage> createState() => _MeetingPageState();
}

class _MeetingPageState extends State<MeetingPage> {
  /// 多选模式下选中的记录（null = 不在多选）。
  Set<String>? _sel;

  final _composer = GlobalKey<ComposerState>();
  final _highlightKey = GlobalKey();
  String _section = '';
  bool _scrolled = false;
  late AppState _app;

  @override
  void initState() {
    super.initState();
    _app = appOf(context, listen: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.sync.fast = true;
      final ctx = _highlightKey.currentContext;
      if (ctx != null && !_scrolled) {
        _scrolled = true;
        Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: 0.3);
      }
    });
  }

  @override
  void dispose() {
    _app.sync.fast = false;
    super.dispose();
  }

  void _submit(Meeting m, ComposerResult r) {
    final app = appOf(context, listen: false);
    final id = addFromComposer(app.notes, r, meeting: m.id, extra: app.recorder.anchorFields(m.id));
    final mentions = app.repo.entryPersons(id);
    if (r.text.contains('@') && mentions.isEmpty) toast(context, '提示：@ 后面的名字没有对应的人物，可以在联想栏里新建');
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final m = app.repo.meeting(widget.meetingId);
    if (m == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('会议不存在'));
    final lk = Lookup.of(app);
    final entries = app.repo.entriesOfMeeting(m.id);
    final answers = app.repo.answersInMeeting(m.id);
    final agenda = [for (final id in app.repo.agenda(m.id)) ?app.repo.entry(id)].where((e) => !e.deleted).toList();
    final attendees = app.repo.attendees(m.id);
    final projects = app.repo.meetingProjects(m.id);
    final bySection = app.settings.meetingView == 'sections' && m.sections.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;

    Widget tile(Entry e) {
      final hl = e.id == widget.highlight;
      final sel = _sel;
      return Container(
        key: hl ? _highlightKey : null,
        child: sel != null
            ? EntryTile(
                e,
                showContext: false,
                dense: true,
                selected: sel.contains(e.id),
                onTap: () => setState(() => sel.contains(e.id) ? sel.remove(e.id) : sel.add(e.id)),
              )
            : EntryTile(
                e,
                showContext: false,
                highlight: hl,
                dense: true,
                onLongPress: () => setState(() => _sel = {e.id}),
              ),
      );
    }

    final recordings = app.repo.recordings(m.id);

    final body = <Widget>[
      _header(context, m, attendees, projects, lk),
      if (m.planned) _plannedCard(context, m),
      if (agenda.isNotEmpty) _agenda(context, m, agenda),
      if (m.summary.trim().isNotEmpty)
        Card(
          child: ListTile(
            leading: const Icon(Icons.summarize_outlined),
            title: const Text('会议摘要'),
            subtitle: Text(m.summary, maxLines: 12, overflow: TextOverflow.ellipsis),
            onTap: () => _editSummary(m),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
        child: Row(
          children: [
            Text('记录（${entries.length}）', style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            if (m.sections.isNotEmpty)
              SegmentedButton<String>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: 'sections', label: Text('按主题框')),
                  ButtonSegment(value: 'timeline', label: Text('按时间')),
                ],
                selected: {bySection ? 'sections' : 'timeline'},
                onSelectionChanged: (s) => setState(() => app.settings.meetingView = s.first),
              ),
          ],
        ),
      ),
      if (entries.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('还没有记录。在下面的输入框里记：先选类型（记录、想法、问题、决定、行动），回车保存。', textAlign: TextAlign.center),
        ),
      if (bySection) ...[
        for (final s in m.sections) ...[
          _SectionHeader(
            name: s.name,
            count: entries.where((e) => e.section == s.id).length,
            active: _section == s.id,
            onAdd: () {
              setState(() => _section = s.id);
              _composer.currentState?.setSection(s.id);
              _composer.currentState?.focus.requestFocus();
            },
          ),
          for (final e in entries.where((e) => e.section == s.id)) tile(e),
        ],
        if (entries.any((e) => !m.sections.any((s) => s.id == e.section))) ...[
          const _SectionHeader(name: '未分主题框', count: 0),
          for (final e in entries.where((e) => !m.sections.any((s) => s.id == e.section))) tile(e),
        ],
      ] else
        for (final e in entries) tile(e),
      if (answers.isNotEmpty) ...[
        const _SectionHeader(name: '本次解答的问题', count: 0),
        for (final a in answers) EntryTile(a, dense: true),
      ],
      if (recordings.isNotEmpty) ...[
        _SectionHeader(name: '录音', count: recordings.length),
        for (final r in recordings)
          ListTile(
            dense: true,
            leading: Icon(r.status == 'done' ? Icons.subtitles_outlined : Icons.graphic_eq, color: scheme.primary),
            title: Text('录音 ${fmtTime(fromMs(r.started))} · ${fmtClock(Duration(milliseconds: r.duration))}'),
            subtitle: Text(
              app.recorder.progress[r.id] ??
                  switch (r.status) {
                    'done' => '已转写 ${r.transcript.length} 句 · 点开看文字、回听',
                    'running' => '正在转写…',
                    'failed' => '转写失败：${r.error}',
                    _ => r.att.isEmpty ? (app.recorder.recordingId == r.id ? '正在录…' : '没有保存成功') : '未转写 · 点开转写',
                  },
            ),
            trailing: IconButton(
              tooltip: '播放',
              onPressed: () => playRecording(context, r.id),
              icon: const Icon(Icons.play_arrow),
            ),
            onTap: () => openTranscript(context, r.id),
          ),
      ],
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text('会议附件（白板、幻灯片照片等）', style: TextStyle(color: scheme.onSurfaceVariant)),
      ),
      Padding(
        padding: const EdgeInsets.all(4),
        child: AttachmentStrip(ownerId: m.id),
      ),
      const SizedBox(height: 24),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(m.displayTitle, overflow: TextOverflow.ellipsis),
            Text(
              '${m.mtype} · ${fmtShort(m.startTime)}${m.live ? ' · 进行中' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          const SyncBadge(),
          IconButton(
            tooltip: app.recorder.active && app.recorder.meetingId == m.id ? '停止录音' : '录音（记下的每条都对上录音时间）',
            onPressed: () => toggleMeetingRecording(context, m.id),
            icon: Icon(
              app.recorder.active && app.recorder.meetingId == m.id ? Icons.stop_circle : Icons.mic_none,
              color: app.recorder.active && app.recorder.meetingId == m.id ? scheme.error : null,
            ),
          ),
          IconButton(
            tooltip: '导出纪要',
            icon: const Icon(Icons.ios_share),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MinutesPage(meetingId: m.id))),
          ),
          PopupMenuButton<String>(
            onSelected: (v) => _menu(v, m, entries),
            itemBuilder: (c) => [
              const PopupMenuItem(value: 'ai_summary', child: Text('AI 生成会议摘要')),
              const PopupMenuItem(value: 'ai_classify', child: Text('AI 检查类型（找出决定、行动、问题）')),
              const PopupMenuItem(value: 'english', child: Text('AI 会前英语准备')),
              const PopupMenuItem(value: 'summary', child: Text('手写摘要')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'photo', child: Text('拍照识别（白板、幻灯片）')),
              const PopupMenuItem(value: 'import', child: Text('粘贴导入 / AI 整理聊天记录 / 导入录音')),
              const PopupMenuItem(value: 'select', child: Text('多选整理')),
              const PopupMenuItem(value: 'ics', child: Text('加入系统日历')),
              PopupMenuItem(value: 'noai', child: Text(m.noai ? '允许发给 AI' : '这场会不发给 AI')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'info', child: Text('编辑会议信息')),
              const PopupMenuItem(value: 'sections', child: Text('管理主题框')),
              if (m.planned)
                const PopupMenuItem(value: 'start', child: Text('开始会议'))
              else
                PopupMenuItem(value: 'toggle', child: Text(m.live ? '结束会议' : '重新开始记录')),
              const PopupMenuItem(value: 'copy', child: Text('复制为 Markdown')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'delete', child: Text('删除会议')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          RecordingBanner(meetingId: m.id),
          Expanded(
            child: MaxWidth(
              child: ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 8), children: body),
            ),
          ),
          const PlayerBar(),
          if (_sel != null)
            SelectionBar(
              selected: _sel!,
              onDone: () => setState(() => _sel = null),
              onSelectAll: () => setState(() => _sel = {for (final e in entries) e.id}),
            )
          else
            MaxWidth(
              child: Composer(
                key: _composer,
                sections: m.sections,
                initialSection: _section,
                autofocus: isWide(context) && entries.isEmpty,
                onSectionChanged: (id) => setState(() => _section = id),
                onSubmit: (r) => _submit(m, r),
                onMic: () => voiceMemo(context, kind: Kind.note, meeting: m.id, section: _section),
                onCamera: () => capturePhoto(context, meeting: m.id),
              ),
            ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, Meeting m, List<String> attendees, List<String> projects, Lookup lk) {
    final app = appOf(context, listen: false);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 18),
              label: Text(fmtDateTime(m.startTime)),
              onPressed: () async {
                final d = await pickDateTime(context, m.startTime);
                if (d != null) app.notes.updateMeeting(m.id, {'start': d.millisecondsSinceEpoch});
              },
            ),
            if (m.location.isNotEmpty)
              Chip(avatar: const Icon(Icons.place_outlined, size: 18), label: Text(m.location)),
            ActionChip(
              avatar: const Icon(Icons.people_outline, size: 18),
              label: Text(
                attendees.isEmpty ? '参会人' : attendees.map(lk.personName).join('、'),
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () async {
                final r = await pickPersons(context, selected: attendees.toSet(), title: '参会人');
                if (r != null) app.notes.setAttendees(m.id, r);
              },
            ),
            ActionChip(
              avatar: const Icon(Icons.account_tree_outlined, size: 18),
              label: Text(
                projects.isEmpty ? '关联项目' : projects.map(lk.projectName).join('、'),
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () async {
                final r = await pickProjects(context, selected: projects.toSet());
                if (r != null) app.notes.setMeetingProjects(m.id, r);
              },
            ),
            _PreviousHint(meeting: m, attendees: attendees, projects: projects),
          ],
        ),
      ),
    );
  }

  Widget _agenda(BuildContext context, Meeting m, List<Entry> agenda) {
    final app = appOf(context, listen: false);
    final open = agenda.where((e) => e.open).length;
    return Card(
      child: ExpansionTile(
        initiallyExpanded: open > 0,
        leading: const Icon(Icons.checklist),
        title: Text('议程：带入的问题（$open 个待问）'),
        children: [
          for (final q in agenda)
            ListTile(
              dense: true,
              title: Text(q.body, style: q.open ? null : const TextStyle(decoration: TextDecoration.lineThrough)),
              subtitle: Text(q.statusText),
              onTap: () => openEntry(context, q.id),
              trailing: Wrap(
                children: [
                  if (q.status == 'open')
                    TextButton(onPressed: () => app.notes.setStatus(q.id, 'asked'), child: const Text('已问')),
                  if (q.open)
                    TextButton(
                      onPressed: () => addAnswerDialog(context, q.id, meetingId: m.id),
                      child: const Text('记答案'),
                    ),
                  IconButton(
                    tooltip: '移出议程',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => app.notes.removeAgenda(m.id, q.id),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _plannedCard(BuildContext context, Meeting m) {
    final app = appOf(context, listen: false);
    final brief = meetingBrief(app.notes, m);
    return Card(
      color: Theme.of(context).colorScheme.tertiaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('计划于 ${fmtShort(m.startTime)} 开始', style: Theme.of(context).textTheme.titleSmall),
            if (brief.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(brief)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => app.notes.startPlannedMeeting(m.id),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('现在开始'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      openBytes(context, '${safeFileName(m.displayTitle)}.ics', utf8Bytes(meetingIcs(app.notes, m))),
                  icon: const Icon(Icons.event_available),
                  label: const Text('加入日历'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _menu('english', m, const []),
                  icon: const Icon(Icons.translate),
                  label: const Text('英语准备'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editSummary(Meeting m) async {
    final app = appOf(context, listen: false);
    final t = await promptText(context, '会议摘要', initial: m.summary, multiline: true, ok: '保存');
    if (t != null) app.notes.updateMeeting(m.id, {'summary': t});
  }

  Future<void> _menu(String v, Meeting m, List<Entry> entries) async {
    final app = appOf(context, listen: false);
    switch (v) {
      case 'ai_summary':
        await runAi(
          context,
          title: 'AI 会议摘要',
          build: () => meetingSummaryPrompt(app.notes, m, entries, includeIdeas: app.llm.includeIdeas),
          saveLabel: '存为会议摘要',
          onSave: (t) async => app.notes.updateMeeting(m.id, {'summary': t}),
        );
      case 'ai_classify':
        await _aiClassify(m, entries);
      case 'summary':
        await _editSummary(m);
      case 'english':
        final agenda = [for (final id in app.repo.agenda(m.id)) ?app.repo.entry(id)];
        final persons = app.repo.attendees(m.id).toSet()..remove(app.notes.meId);
        final open = app.repo.openQuestionsFor(personIds: persons, projectIds: app.repo.meetingProjects(m.id).toSet());
        await runAi(
          context,
          title: '会前英语准备',
          maxTokens: 3000,
          build: () => englishPrepPrompt(
            app.notes,
            m,
            {...agenda, ...open}.take(15).toList(),
            recent: entries.take(20).toList(),
          ),
        );
      case 'photo':
        await capturePhoto(context, meeting: m.id);
      case 'import':
        await openImport(context, meeting: m.id);
      case 'select':
        setState(() => _sel = {});
      case 'ics':
        await openBytes(context, '${safeFileName(m.displayTitle)}.ics', utf8Bytes(meetingIcs(app.notes, m)));
      case 'noai':
        app.notes.updateMeeting(m.id, {'noai': !m.noai});
        if (mounted) toast(context, m.noai ? '已允许发给 AI' : '这场会的记录不会发给大模型（摘要、问笔记、语义检索都会跳过）');
      case 'start':
        app.notes.startPlannedMeeting(m.id);
      case 'info':
        await editMeetingInfo(context, m);
      case 'sections':
        await _manageSections(m);
      case 'toggle':
        app.notes.endMeeting(m.id, ended: m.live);
        if (m.live && mounted) toast(context, '会议已结束。可以在右上角导出纪要或让 AI 生成摘要');
      case 'copy':
        await Clipboard.setData(ClipboardData(text: app.exporter.meeting(m.id)));
        if (mounted) toast(context, '已复制整页 Markdown（含个人想法）');
      case 'delete':
        if (await confirm(context, '删除会议', '删除“${m.displayTitle}”？其中的记录仍可在回收站找回。', ok: '删除', danger: true)) {
          app.notes.deleteMeeting(m.id);
          if (mounted) Navigator.pop(context);
        }
    }
  }

  Future<void> _aiClassify(Meeting m, List<Entry> entries) async {
    final app = appOf(context, listen: false);
    if (entries.isEmpty) return;
    if (!await app.llm.available) {
      if (mounted) toast(context, '还没有可用的大模型：请在 设置 › 大模型 里启用一家');
      return;
    }
    Object? r;
    if (!mounted) return;
    await guarded(context, () async => r = await app.llm.chatJson(classifyPrompt(app.notes, entries)));
    if (r == null || !mounted) return;
    final items = [
      for (final i in asList(asMap(r)['items'] ?? r))
        if (app.repo.entry(asStr(asMap(i)['id'])) != null) asMap(i),
    ];
    if (items.isEmpty) {
      toast(context, 'AI 认为类型都标对了');
      return;
    }
    final chosen = {for (final i in items) asStr(i['id'])};
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text('AI 建议改类型（${app.llm.lastProvider}）'),
          content: SizedBox(
            width: 560,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final i in items)
                  CheckboxListTile(
                    value: chosen.contains(asStr(i['id'])),
                    onChanged: (v) =>
                        setS(() => v == true ? chosen.add(asStr(i['id'])) : chosen.remove(asStr(i['id']))),
                    title: Text(app.repo.entry(asStr(i['id']))!.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('改为「${Kind.parse(asStr(i['kind'])).label}」：${asStr(i['reason'])}'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                for (final i in items) {
                  if (chosen.contains(asStr(i['id']))) app.notes.setKind(asStr(i['id']), Kind.parse(asStr(i['kind'])));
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

  Future<void> _manageSections(Meeting m) async {
    final app = appOf(context, listen: false);
    var list = List<Section>.of(m.sections);
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('主题框'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < list.length; i++)
                  ListTile(
                    dense: true,
                    title: Text(list[i].name),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_upward, size: 18),
                          onPressed: i == 0 ? null : () => setS(() => list.insert(i - 1, list.removeAt(i))),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18),
                          onPressed: () async {
                            final n = await promptText(c, '改名', initial: list[i].name);
                            if (n != null && n.trim().isNotEmpty) setS(() => list[i] = Section(list[i].id, n.trim()));
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => setS(() => list.removeAt(i)),
                        ),
                      ],
                    ),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('添加主题框'),
                  onPressed: () async {
                    final n = await promptText(c, '主题框名称', hint: '例如：数据问题');
                    if (n != null && n.trim().isNotEmpty) {
                      setS(() => list = [...list, Section(app.store.newId(), n.trim())]);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                app.notes.setSections(m.id, list);
                Navigator.pop(c);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 编辑会议标题、类型、时间、地点。
Future<void> editMeetingInfo(BuildContext context, Meeting m) async {
  final app = appOf(context, listen: false);
  final title = TextEditingController(text: m.title);
  final location = TextEditingController(text: m.location);
  var mtype = m.mtype;
  final types = {...app.notes.meetingTypes(), if (mtype.isNotEmpty) mtype}.toList();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('会议信息'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                decoration: InputDecoration(labelText: '标题', hintText: m.displayTitle),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: types.contains(mtype) ? mtype : null,
                decoration: const InputDecoration(labelText: '类型'),
                items: [for (final t in types) DropdownMenuItem(value: t, child: Text(t))],
                onChanged: (v) => setS(() => mtype = v ?? mtype),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: location,
                decoration: const InputDecoration(labelText: '地点 / 线上会议'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              app.notes.updateMeeting(m.id, {
                'title': title.text.trim(),
                'mtype': mtype,
                'location': location.text.trim(),
              });
              Navigator.pop(c);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.name, required this.count, this.onAdd, this.active = false});

  final String name;
  final int count;
  final VoidCallback? onAdd;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 2),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: active ? scheme.primary : scheme.outlineVariant, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              count > 0 ? '$name（$count）' : name,
              style: TextStyle(fontWeight: FontWeight.w600, color: active ? scheme.primary : scheme.onSurfaceVariant),
            ),
          ),
          if (onAdd != null)
            IconButton(
              tooltip: '在“$name”下记录',
              visualDensity: VisualDensity.compact,
              icon: Icon(active ? Icons.edit_note : Icons.add, size: 20),
              onPressed: onAdd,
            ),
        ],
      ),
    );
  }
}

/// 上次与同一人或同一项目的会议：一键打开，看看还有什么没解决。
class _PreviousHint extends StatelessWidget {
  const _PreviousHint({required this.meeting, required this.attendees, required this.projects});

  final Meeting meeting;
  final List<String> attendees;
  final List<String> projects;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final me = app.repo.me()?.id;
    Meeting? prev;
    for (final p in attendees.where((a) => a != me)) {
      final m = app.repo.lastMeetingWith(personId: p, exclude: meeting.id);
      if (m != null && m.start < meeting.start && (prev == null || m.start > prev.start)) prev = m;
    }
    for (final p in projects) {
      final m = app.repo.lastMeetingWith(projectId: p, exclude: meeting.id);
      if (m != null && m.start < meeting.start && (prev == null || m.start > prev.start)) prev = m;
    }
    if (prev == null) return const SizedBox.shrink();
    final open = app.repo
        .entriesOfMeeting(prev.id)
        .where((e) => e.open && (e.kind == Kind.action || e.kind == Kind.question))
        .length;
    final p = prev;
    return ActionChip(
      avatar: const Icon(Icons.history, size: 18),
      label: Text('上次：${fmtShort(p.startTime, withTime: false)} ${p.displayTitle}${open > 0 ? '（$open 项未完）' : ''}'),
      onPressed: () => openMeeting(context, p.id),
    );
  }
}
