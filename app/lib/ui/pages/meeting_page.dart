import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../app_state.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../../services/reminders.dart';
import '../ai_ui.dart';
import '../capture.dart';
import '../linkage_ui.dart';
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
import 'wrapup_page.dart';

Future<void> openMeeting(BuildContext context, String id, {String? highlight}) {
  appOf(context, listen: false).settings.touchRecent('meeting:$id');
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MeetingPage(meetingId: id, highlight: highlight),
    ),
  );
}

/// 一场会议一页：标题、时间、参会人、项目、议程，按主题框、汇报人或时间顺序排列的记录，底部速记框。
/// 组会上可以“按人汇报”：选定汇报人后，记下的每条都归到他名下的栏目（进展、问题讨论、疑惑、建议、下一步），
/// 换下一位再接着记；旁边随时能看他上次汇报说的下一步。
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

  /// 正在汇报的人（空 = 不在按人汇报）和当前栏目。
  String _reporter = '';
  String _box = '';
  bool _showLast = true;
  bool _reporterInit = false;

  /// 换到这些栏目时顺手换类型：疑惑多半是问题，下一步多半是行动。
  static const _boxKinds = {
    'rb_progress': Kind.note,
    'rb_problem': Kind.note,
    'rb_doubt': Kind.question,
    'rb_advice': Kind.note,
    'rb_next': Kind.action,
  };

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
    final reporter = _reporter;
    final id = addFromComposer(
      app.notes,
      r,
      meeting: m.id,
      extra: {...app.recorder.anchorFields(m.id), if (reporter.isNotEmpty) 'reporter': reporter},
    );
    final mentions = app.repo.entryPersons(id);
    if (r.text.contains('@') && mentions.isEmpty) toast(context, '提示：@ 后面的名字没有对应的人物，可以在联想栏里新建');
    if (reporter.isNotEmpty) {
      // 汇报里记的事归到汇报人：人物页、“与他有关”的筛选都能看到；下一步里的行动默认由他负责
      if (!mentions.contains(reporter)) app.notes.setEntryLinks(id, persons: {...mentions, reporter});
      final e = app.repo.entry(id);
      if (e != null && e.kind == Kind.action && e.owner.isEmpty) app.notes.updateEntry(id, {'owner': reporter});
    }
  }

  /// 开始 / 换汇报人；空 = 结束按人汇报。
  void _setReporter(Meeting m, String id) {
    final app = appOf(context, listen: false);
    if (id.isNotEmpty) app.notes.addReporter(m.id, id);
    final box = id.isEmpty ? '' : (m.reportBoxes.firstOrNull?.id ?? '');
    setState(() {
      _reporter = id;
      _showLast = true;
      _box = box;
    });
    final c = _composer.currentState;
    if (c != null) {
      c.setSection(id.isEmpty ? _section : box);
      if (id.isNotEmpty) c.setKind(_boxKinds[box] ?? Kind.note);
      c.focus.requestFocus();
    }
    if (id.isNotEmpty && app.settings.meetingView != 'reporters') app.settings.meetingView = 'reporters';
  }

  Future<void> _pickReporter(Meeting m) async {
    final app = appOf(context, listen: false);
    final repo = app.repo;
    final me = app.notes.meId;
    final reported = {for (final e in repo.entriesOfMeeting(m.id)) e.reporter}..remove('');
    final candidates = [...m.reporters, ...repo.attendees(m.id).where((p) => p != me && !m.reporters.contains(p))];
    final picked = await showPanel<String>(
      context,
      title: '谁来汇报',
      maxWidth: 440,
      builder: (c) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final id in candidates)
            ListTile(
              leading: repo.person(id) == null ? const Icon(Icons.person_outline) : PersonAvatar(repo.person(id)!),
              title: Text(repo.person(id)?.name ?? '（已删除）'),
              subtitle: Text(
                id == _reporter
                    ? '正在汇报'
                    : reported.contains(id)
                    ? '本次已汇报 · 点选接着记'
                    : (m.reporters.contains(id) ? '在本次汇报名单里' : '参会人'),
              ),
              trailing: reported.contains(id) ? const Icon(Icons.check, color: Colors.green) : null,
              onTap: () => Navigator.pop(c, id),
            ),
          ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: const Text('其他人…'),
            onTap: () async {
              final p = await pickPerson(c, title: '谁来汇报');
              if (p != null && p.isNotEmpty && c.mounted) Navigator.pop(c, p);
            },
          ),
        ],
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    _setReporter(m, picked);
  }

  Future<void> _nextReporter(Meeting m) async {
    final app = appOf(context, listen: false);
    final next = app.notes.nextReporter(m.id, _reporter);
    if (next == null) {
      await _pickReporter(m);
      return;
    }
    _setReporter(m, next);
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
    if (!_reporterInit) {
      // 回到正在开的会：接着上一条的汇报人和栏目
      _reporterInit = true;
      final last = entries.lastOrNull;
      if (m.live && last != null && last.reporter.isNotEmpty) {
        _reporter = last.reporter;
        _box = last.section;
      }
    }
    final reporting = _reporter.isNotEmpty;
    final hasReports = m.reporters.isNotEmpty || entries.any((e) => e.reporter.isNotEmpty);
    final views = [if (m.sections.isNotEmpty) 'sections', if (hasReports) 'reporters', 'timeline'];
    var view = app.settings.meetingView;
    if (!views.contains(view)) view = m.sections.isNotEmpty ? 'sections' : 'timeline';
    final bySection = view == 'sections';
    final scheme = Theme.of(context).colorScheme;
    bool isBox(String section) => m.reportBoxes.any((b) => b.id == section);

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
            if (views.length > 1)
              SegmentedButton<String>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final v in views)
                    ButtonSegment(
                      value: v,
                      label: Text(switch (v) {
                        'sections' => isWide(context) ? '按主题框' : '主题框',
                        'reporters' => isWide(context) ? '按汇报人' : '汇报人',
                        _ => isWide(context) ? '按时间' : '时间',
                      }),
                    ),
                ],
                selected: {view},
                onSelectionChanged: (s) => setState(() => app.settings.meetingView = s.first),
              ),
          ],
        ),
      ),
      if (entries.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '还没有记录。在下面的输入框里记：先选类型（记录、想法、问题、决定、行动），回车保存。'
            '${m.mtype == '组会' || m.reporters.isNotEmpty ? '\n组会上轮流汇报时，点输入框上方的“按人汇报”，每个人的进展、问题、疑惑分开记。' : ''}',
            textAlign: TextAlign.center,
          ),
        ),
      if (view == 'reporters') ...[
        for (final pid in [
          ...m.reporters,
          ...{
            for (final e in entries)
              if (e.reporter.isNotEmpty && !m.reporters.contains(e.reporter)) e.reporter,
          },
        ]) ...[
          _ReporterHeader(
            name: lk.personName(pid),
            count: entries.where((e) => e.reporter == pid).length,
            active: _reporter == pid,
            onContinue: () => _setReporter(m, pid),
            onLast: () => showLastReport(context, pid, exceptMeeting: m.id),
          ),
          for (final box in m.reportBoxes)
            if (entries.any((e) => e.reporter == pid && e.section == box.id)) ...[
              _BoxLabel(box.name),
              for (final e in entries.where((e) => e.reporter == pid && e.section == box.id)) tile(e),
            ],
          if (entries.any((e) => e.reporter == pid && !isBox(e.section))) ...[
            const _BoxLabel('其他'),
            for (final e in entries.where((e) => e.reporter == pid && !isBox(e.section))) tile(e),
          ],
        ],
        if (entries.any((e) => e.reporter.isEmpty)) ...[
          _SectionHeader(name: '不在汇报里的记录', count: entries.where((e) => e.reporter.isEmpty).length),
          for (final e in entries.where((e) => e.reporter.isEmpty)) tile(e),
        ],
      ] else if (bySection) ...[
        for (final s in m.sections) ...[
          _SectionHeader(
            name: s.name,
            count: entries.where((e) => e.section == s.id && e.reporter.isEmpty).length,
            active: _section == s.id,
            onAdd: () {
              setState(() => _section = s.id);
              _composer.currentState?.setSection(s.id);
              _composer.currentState?.focus.requestFocus();
            },
          ),
          for (final e in entries.where((e) => e.section == s.id && e.reporter.isEmpty)) tile(e),
        ],
        if (entries.any((e) => e.reporter.isEmpty && !m.sections.any((s) => s.id == e.section))) ...[
          const _SectionHeader(name: '未分主题框', count: 0),
          for (final e in entries.where((e) => e.reporter.isEmpty && !m.sections.any((s) => s.id == e.section)))
            tile(e),
        ],
        if (entries.any((e) => e.reporter.isNotEmpty)) ...[
          _SectionHeader(name: '汇报（切到“按汇报人”分人看）', count: entries.where((e) => e.reporter.isNotEmpty).length),
          for (final e in entries.where((e) => e.reporter.isNotEmpty)) tile(e),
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

    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyN, control: true, shift: true): () =>
          reporting ? _nextReporter(m) : _pickReporter(m),
      const SingleActivator(LogicalKeyboardKey.keyR, control: true, shift: true): () => _pickReporter(m),
      const SingleActivator(LogicalKeyboardKey.keyE, control: true, shift: true): () {
        if (reporting) _setReporter(m, '');
      },
      const SingleActivator(LogicalKeyboardKey.keyL, control: true, shift: true): () {
        if (reporting) showLastReport(context, _reporter, exceptMeeting: m.id);
      },
    };

    final scaffold = Scaffold(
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
              const PopupMenuItem(value: 'wrapup', child: Text('会后整理（补负责人和截止日、问题状态、约下次）')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'reporters', child: Text('汇报人名单（本次谁汇报）')),
              const PopupMenuItem(value: 'report_boxes', child: Text('汇报栏目（进展、问题讨论、疑惑……）')),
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
              ...meetingLinkMenu(app, m),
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
          else ...[
            if (reporting) MaxWidth(child: _reporterBar(context, m, entries)),
            MaxWidth(
              child: Composer(
                key: _composer,
                sections: reporting ? m.reportBoxes : m.sections,
                sectionLabel: reporting ? '汇报栏目' : '主题框',
                sectionChips: reporting,
                initialSection: reporting ? _box : _section,
                autofocus: isWide(context) && entries.isEmpty,
                onSectionChanged: (id) {
                  // 用当前状态判断（这个回调可能在切换汇报人时、界面重建之前被调用）
                  final nowReporting = _reporter.isNotEmpty;
                  setState(() => nowReporting ? _box = id : _section = id);
                  final k = _boxKinds[id];
                  if (nowReporting && k != null) _composer.currentState?.setKind(k);
                },
                onSubmit: (r) => _submit(m, r),
                onMic: () => voiceMemo(context, kind: Kind.note, meeting: m.id, section: reporting ? _box : _section),
                onCamera: () => capturePhoto(context, meeting: m.id),
                leading: [
                  if (!reporting)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        avatar: const Icon(Icons.co_present_outlined, size: 16),
                        label: const Text('按人汇报', style: TextStyle(fontSize: 12)),
                        tooltip: '选汇报人，分人分栏目记（Ctrl+Shift+R）',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _pickReporter(m),
                      ),
                    ),
                ],
                extraHints: [
                  if (reporting) ('Ctrl+Shift+N', '下一位汇报人') else ('Ctrl+Shift+R', '按人汇报'),
                  if (reporting) ('Ctrl+Shift+L', '看他上次汇报'),
                  if (reporting) ('Ctrl+Shift+E', '结束按人汇报'),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: shortcuts,
      child: Focus(autofocus: !(isWide(context) && entries.isEmpty), child: scaffold),
    );
  }

  /// 汇报人条：谁在汇报、记了几条、上次说的下一步和名下没做完的行动，换下一位 / 结束。
  Widget _reporterBar(BuildContext context, Meeting m, List<Entry> entries) {
    final app = appOf(context, listen: false);
    final repo = app.repo;
    final scheme = Theme.of(context).colorScheme;
    final wide = isWide(context);
    final name = repo.person(_reporter)?.name ?? '';
    final count = entries.where((e) => e.reporter == _reporter).length;
    final nextId = app.notes.nextReporter(m.id, _reporter);
    final nextName = nextId == null ? '' : (repo.person(nextId)?.name ?? '');
    final last = repo.lastReport(_reporter, exceptMeeting: m.id);
    final lastNext = last == null
        ? const <Entry>[]
        : last.$2.where((e) => e.section == 'rb_next' || (e.kind == Kind.action && e.open)).toList();
    final thisMeeting = {for (final e in entries) e.id};
    final openActions = repo.openActions(ownerId: _reporter).where((e) => !thisMeeting.contains(e.id)).toList();
    final hasMemo = lastNext.isNotEmpty || openActions.isNotEmpty;
    return Material(
      color: scheme.secondaryContainer.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.co_present, size: 18, color: scheme.onSecondaryContainer),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$name 汇报中${count > 0 ? ' · 已记 $count 条' : ''}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSecondaryContainer),
                  ),
                ),
                if (hasMemo)
                  IconButton(
                    tooltip: _showLast ? '收起上次的下一步' : '展开上次的下一步',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _showLast = !_showLast),
                    icon: Icon(_showLast ? Icons.expand_less : Icons.expand_more),
                  ),
                if (last != null)
                  wide
                      ? TextButton.icon(
                          onPressed: () => showLastReport(context, _reporter, exceptMeeting: m.id),
                          icon: const Icon(Icons.history, size: 18),
                          label: Text('上次 ${fmtShort(last.$1.startTime, withTime: false)}'),
                        )
                      : IconButton(
                          tooltip: '上次汇报',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => showLastReport(context, _reporter, exceptMeeting: m.id),
                          icon: const Icon(Icons.history),
                        ),
                FilledButton.tonal(
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  onPressed: () => _nextReporter(m),
                  child: Text(nextName.isEmpty ? '下一位…' : (wide ? '下一位：$nextName' : nextName)),
                ),
                IconButton(
                  tooltip: '结束按人汇报（Ctrl+Shift+E）',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _setReporter(m, ''),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (hasMemo && _showLast)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(left: 24, right: 8, bottom: 4),
                  children: [
                    if (lastNext.isNotEmpty)
                      Text(
                        '上次（${fmtShort(last!.$1.startTime, withTime: false)}）说的下一步',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    for (final e in lastNext.take(5)) _MemoLine(e),
                    if (openActions.isNotEmpty)
                      Text(
                        '名下还没做完的行动（${openActions.length}）',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    for (final e in openActions.take(5)) _MemoLine(e),
                  ],
                ),
              ),
          ],
        ),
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
            if (m.reporters.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('本次汇报：${m.reporters.map((id) => app.repo.person(id)?.name ?? '').join('、')}'),
              ),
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
                  onPressed: () => addMeetingToCalendar(context, m),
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
      case 'wrapup':
        await openWrapUp(context, m.id);
      case 'reporters':
        final r = await pickPersons(context, selected: m.reporters.toSet(), title: '本次谁汇报（按轮到的顺序选）');
        if (r != null) {
          app.notes.setReporters(m.id, [
            ...m.reporters.where(r.contains),
            ...r.where((id) => !m.reporters.contains(id)),
          ]);
          for (final id in r) {
            app.notes.addReporter(m.id, id);
          }
        }
      case 'report_boxes':
        await _editSections(
          m,
          title: '汇报栏目',
          initial: m.reportBoxes,
          hint: '例如：数据进展',
          onSave: (list) => app.notes.setReportBoxes(m.id, list),
        );
      case 'english':
        final agenda = [for (final id in app.repo.agenda(m.id)) ?app.repo.entry(id)];
        final persons = app.repo.attendees(m.id).toSet()..remove(app.notes.meId);
        final open = app.repo.openQuestionsFor(personIds: persons, projectIds: app.repo.meetingProjects(m.id).toSet());
        final toHydro = app.linkhub.canSend('hydrospeak', 'sentence');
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
          saveLabel: '英文句子发到 HydroSpeak',
          onSave: !toHydro
              ? null
              : (t) async {
                  final n = sendEnglishPrep(app, m, t);
                  if (mounted) toast(context, n == 0 ? '没有找到英文句子' : '已发 $n 句到 HydroSpeak 句子本，会前可以先练');
                },
        );
      case 'photo':
        await capturePhoto(context, meeting: m.id);
      case 'import':
        await openImport(context, meeting: m.id);
      case 'select':
        setState(() => _sel = {});
      case 'ics':
        await addMeetingToCalendar(context, m);
      case 'noai':
        app.notes.updateMeeting(m.id, {'noai': !m.noai});
        if (mounted) toast(context, m.noai ? '已允许发给 AI' : '这场会的记录不会发给大模型（摘要、问笔记、语义检索都会跳过）');
      case 'start':
        app.notes.startPlannedMeeting(m.id);
      case 'info':
        await editMeetingInfo(context, m);
      case 'sections':
        await _editSections(
          m,
          title: '主题框',
          initial: m.sections,
          hint: '例如：数据问题',
          onSave: (list) => app.notes.setSections(m.id, list),
        );
      case 'toggle':
        app.notes.endMeeting(m.id, ended: m.live);
        if (m.live && mounted) {
          if (_reporter.isNotEmpty) setState(() => _reporter = '');
          toast(
            context,
            '会议已结束。顺着“会后整理”补齐行动的负责人和截止日、问题状态，再约下次',
            action: SnackBarAction(label: '会后整理', onPressed: () => openWrapUp(context, m.id)),
          );
        }
      case 'copy':
        await Clipboard.setData(ClipboardData(text: app.exporter.meeting(m.id)));
        if (mounted) toast(context, '已复制整页 Markdown（含个人想法）');
      case 'delete':
        if (await confirm(context, '删除会议', '删除“${m.displayTitle}”？其中的记录仍可在回收站找回。', ok: '删除', danger: true)) {
          app.notes.deleteMeeting(m.id);
          if (mounted) Navigator.pop(context);
        }
      default:
        await handleMeetingLinkMenu(context, v, m);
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

  Future<void> _editSections(
    Meeting m, {
    required String title,
    required List<Section> initial,
    required String hint,
    required void Function(List<Section>) onSave,
  }) async {
    final app = appOf(context, listen: false);
    var list = List<Section>.of(initial);
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text(title),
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
                  label: Text('添加$title'),
                  onPressed: () async {
                    final n = await promptText(c, '$title名称', hint: hint);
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
                onSave(list);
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

/// 按汇报人视图里每个人的标题行：接着记、看上次。
class _ReporterHeader extends StatelessWidget {
  const _ReporterHeader({
    required this.name,
    required this.count,
    required this.active,
    required this.onContinue,
    required this.onLast,
  });

  final String name;
  final int count;
  final bool active;
  final VoidCallback onContinue;
  final VoidCallback onLast;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 12, bottom: 2),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: active ? scheme.primary : scheme.secondary, width: 3)),
      ),
      child: Row(
        children: [
          Icon(Icons.co_present_outlined, size: 18, color: active ? scheme.primary : scheme.secondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$name 汇报${count > 0 ? '（$count）' : ''}${active ? ' · 正在记' : ''}',
              style: TextStyle(fontWeight: FontWeight.w600, color: active ? scheme.primary : null),
            ),
          ),
          IconButton(
            tooltip: '上次汇报',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.history, size: 20),
            onPressed: onLast,
          ),
          if (!active) TextButton(onPressed: onContinue, child: const Text('接着记')),
        ],
      ),
    );
  }
}

class _BoxLabel extends StatelessWidget {
  const _BoxLabel(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 8, 0),
    child: Text(name, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.outline)),
  );
}

class _MemoLine extends StatelessWidget {
  const _MemoLine(this.e);

  final Entry e;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => openEntry(context, e.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          children: [
            Icon(
              e.open ? Icons.radio_button_unchecked : Icons.check_circle,
              size: 14,
              color: e.open ? scheme.outline : Colors.green,
            ),
            const SizedBox(width: 6),
            Expanded(child: Text(firstLine(e.body, max: 80), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (e.due.isNotEmpty)
              Text(
                ' ${dueLabel(e.due)}',
                style: TextStyle(fontSize: 12, color: e.open && isOverdue(e.due) ? scheme.error : scheme.outline),
              ),
          ],
        ),
      ),
    );
  }
}

/// 某人上次汇报的内容（按栏目），可以打开那次会议或看全部汇报记录。
Future<void> showLastReport(BuildContext context, String personId, {String exceptMeeting = ''}) async {
  final app = appOf(context, listen: false);
  final repo = app.repo;
  final name = repo.person(personId)?.name ?? '';
  final last = repo.lastReport(personId, exceptMeeting: exceptMeeting);
  if (last == null) {
    toast(context, '$name 之前没有汇报记录');
    return;
  }
  final (m, list) = last;
  bool isBox(String s) => m.reportBoxes.any((b) => b.id == s);
  await showPanel<void>(
    context,
    title: '$name 上次汇报 · ${fmtShort(m.startTime, withTime: false)} ${m.displayTitle}',
    maxWidth: 640,
    builder: (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final b in m.reportBoxes)
          if (list.any((e) => e.section == b.id)) ...[
            _BoxLabel(b.name),
            for (final e in list.where((e) => e.section == b.id)) EntryTile(e, dense: true, showContext: false),
          ],
        if (list.any((e) => !isBox(e.section))) ...[
          const _BoxLabel('其他'),
          for (final e in list.where((e) => !isBox(e.section))) EntryTile(e, dense: true, showContext: false),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                openMeeting(context, m.id);
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('打开那次会议'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(c);
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportsPage(personId: personId)));
              },
              icon: const Icon(Icons.timeline),
              label: const Text('全部汇报记录'),
            ),
          ],
        ),
      ],
    ),
  );
}
