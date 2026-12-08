import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/notes.dart';
import '../../core/templates.dart';
import '../../core/util.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/pickers.dart';
import 'meeting_page.dart';

Future<void> startNewMeeting(
  BuildContext context, {
  Set<String> persons = const {},
  Set<String> projects = const {},
  String? mtype,
  DateTime? start,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => NewMeetingPage(persons: persons, projects: projects, mtype: mtype, start: start),
  ),
);

/// 新建会议：选类型和建议的主题框；选了参会人和项目后，列出与他们有关的未决问题，勾选的带入本次议程。
/// 组会可以先定好本次谁汇报；属于某个会议系列时，参会人、项目、时间和轮到谁汇报都按系列填好。
class NewMeetingPage extends StatefulWidget {
  const NewMeetingPage({super.key, this.persons = const {}, this.projects = const {}, this.mtype, this.start});

  final Set<String> persons;
  final Set<String> projects;
  final String? mtype;

  /// 开始时间；在未来的话建成“计划中的会议”（到时提醒、带会前简报）。
  final DateTime? start;

  @override
  State<NewMeetingPage> createState() => _NewMeetingPageState();
}

class _NewMeetingPageState extends State<NewMeetingPage> {
  final _title = TextEditingController();
  final _location = TextEditingController();
  late String _mtype;
  late Template _template;
  late List<String> _sections;
  late DateTime _start = widget.start ?? DateTime.now();

  bool get _planned => _start.isAfter(DateTime.now().add(const Duration(minutes: 15)));
  late Set<String> _persons = {...widget.persons};
  late Set<String> _projects = {...widget.projects};
  final Set<String> _agenda = {};
  final Set<String> _seenQuestions = {};
  List<String> _reporters = [];
  String _series = '';

  @override
  void initState() {
    super.initState();
    final app = appOf(context, listen: false);
    final types = app.notes.meetingTypes();
    _mtype = widget.mtype ?? (types.isNotEmpty ? types.first : '组会');
    _template = defaultTemplateFor(_mtype, app.notes.templates());
    _sections = List.of(_template.sections);
    final me = app.repo.me();
    if (me != null) _persons.add(me.id);
  }

  void _setType(String t) {
    final app = appOf(context, listen: false);
    setState(() {
      _mtype = t;
      _template = defaultTemplateFor(t, app.notes.templates());
      _sections = List.of(_template.sections);
    });
  }

  void _create() {
    final app = appOf(context, listen: false);
    final id = app.notes.createMeeting(
      title: _title.text,
      mtype: _mtype,
      start: _start,
      location: _location.text.trim(),
      sections: _sections,
      template: _template.id,
      attendees: _persons,
      projects: _projects,
      agenda: _agenda,
      planned: _planned,
    );
    if (_reporters.isNotEmpty) app.notes.setReporters(id, _reporters);
    if (_series.isNotEmpty) app.notes.updateMeeting(id, {'series': _series});
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => MeetingPage(meetingId: id)));
  }

  /// 按会议系列填好：参会人、项目、地点、下一次的时间、轮到谁汇报。
  void _useSeries(MeetingSeries? s) {
    final app = appOf(context, listen: false);
    if (s == null) {
      setState(() => _series = '');
      return;
    }
    final past = app.repo.seriesMeetings(s.id).where((m) => !m.planned).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final now = DateTime.now();
    final soon = s.nextAfter(now.subtract(Duration(minutes: s.minutes)));
    setState(() {
      _series = s.id;
      if (s.mtype.isNotEmpty && s.mtype != _mtype) {
        _mtype = s.mtype;
        _template = defaultTemplateFor(s.mtype, app.notes.templates());
        _sections = List.of(_template.sections);
      }
      _persons = {..._persons, ...s.attendees};
      _projects = {..._projects, ...s.projects};
      if (s.location.isNotEmpty && _location.text.isEmpty) _location.text = s.location;
      if (widget.start == null) _start = soon.isBefore(now) ? now : soon;
      _reporters = app.notes.nextPresenters(s, previous: past.isEmpty ? const [] : past.last.reporters);
      _persons.addAll(_reporters);
    });
  }

  /// 沿用上一次同类会议的参会人和项目（每周组会不用每次重选）。
  void _copyLast() {
    final app = appOf(context, listen: false);
    final last = app.repo.meetings(mtype: _mtype, limit: 5).where((m) => !m.planned).firstOrNull;
    if (last == null) {
      toast(context, '还没有“$_mtype”的会议');
      return;
    }
    setState(() {
      _persons = {..._persons, ...app.repo.attendees(last.id)};
      _projects = {..._projects, ...app.repo.meetingProjects(last.id)};
      if (last.location.isNotEmpty && _location.text.isEmpty) _location.text = last.location;
    });
    toast(context, '已沿用 ${fmtDate(last.startTime)} ${last.displayTitle} 的参会人和项目');
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lk = Lookup.of(app);
    final types = {...app.notes.meetingTypes(), _mtype}.toList();
    final templates = app.notes.templates();
    final me = app.repo.me()?.id;
    final others = _persons.where((p) => p != me).toSet();
    final questions = app.repo.openQuestionsFor(personIds: others, projectIds: _projects);
    for (final q in questions) {
      if (_seenQuestions.add(q.id)) _agenda.add(q.id); // 新出现的默认勾选
    }
    Meeting? prev;
    for (final p in others) {
      final m = app.repo.lastMeetingWith(personId: p);
      if (m != null && (prev == null || m.start > prev.start)) prev = m;
    }
    for (final p in _projects) {
      final m = app.repo.lastMeetingWith(projectId: p);
      if (m != null && (prev == null || m.start > prev.start)) prev = m;
    }
    final prevOpen = prev == null
        ? const <Entry>[]
        : app.repo
              .entriesOfMeeting(prev.id)
              .where((e) => e.open && (e.kind == Kind.action || e.kind == Kind.question))
              .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('新会议'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: _create,
              icon: Icon(_planned ? Icons.event : Icons.play_arrow),
              label: Text(_planned ? '计划这场会' : '开始记录'),
            ),
          ),
        ],
      ),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text('类型', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in types)
                  ChoiceChip(label: Text(t), selected: t == _mtype, onSelected: (_) => _setType(t)),
                ActionChip(
                  avatar: const Icon(Icons.history, size: 16),
                  label: Text('沿用上次$_mtype的参会人'),
                  onPressed: _copyLast,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text('主题框', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: templates.any((t) => t.id == _template.id) ? _template.id : null,
                    hint: const Text('选模板'),
                    items: [for (final t in templates) DropdownMenuItem(value: t.id, child: Text(t.name))],
                    onChanged: (id) {
                      final t = templates.firstWhere((t) => t.id == id);
                      setState(() {
                        _template = t;
                        _sections = List.of(t.sections);
                      });
                    },
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (var i = 0; i < _sections.length; i++)
                  InputChip(label: Text(_sections[i]), onDeleted: () => setState(() => _sections.removeAt(i))),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('自定义主题框'),
                  onPressed: () async {
                    final n = await promptText(context, '主题框名称', hint: '例如：数据问题');
                    if (n != null && n.trim().isNotEmpty) setState(() => _sections.add(n.trim()));
                  },
                ),
              ],
            ),
            if (app.notes.meetingSeries().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('会议系列', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('不属于系列'),
                    selected: _series.isEmpty,
                    onSelected: (_) => _useSeries(null),
                  ),
                  for (final s in app.notes.meetingSeries())
                    ChoiceChip(
                      label: Text(s.name),
                      tooltip: s.describe,
                      selected: _series == s.id,
                      onSelected: (_) => _useSeries(s),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              decoration: InputDecoration(labelText: '标题（可不填）', hintText: '$_mtype ${fmtDate(_start)}'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.schedule, size: 18),
                  label: Text(fmtDateTime(_start)),
                  onPressed: () async {
                    final d = await pickDateTime(context, _start);
                    if (d != null) setState(() => _start = d);
                  },
                ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _location,
                    decoration: const InputDecoration(labelText: '地点 / 线上会议（可不填）'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('参会人', style: Theme.of(context).textTheme.labelLarge),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final p in _persons)
                  if (lk.persons[p] != null)
                    InputChip(
                      avatar: PersonAvatar(lk.persons[p]!, size: 22),
                      label: Text(lk.personName(p)),
                      onDeleted: () => setState(() => _persons.remove(p)),
                    ),
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt, size: 16),
                  label: const Text('选择'),
                  onPressed: () async {
                    final r = await pickPersons(context, selected: _persons, title: '参会人');
                    if (r != null) setState(() => _persons = r);
                  },
                ),
              ],
            ),
            if (_mtype == '组会' || _reporters.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('本次汇报（按顺序；开会时“下一位”就按这个顺序换人）', style: Theme.of(context).textTheme.labelLarge),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final (i, p) in _reporters.indexed)
                    if (lk.persons[p] != null)
                      InputChip(
                        avatar: CircleAvatar(child: Text('${i + 1}', style: const TextStyle(fontSize: 11))),
                        label: Text(lk.personName(p)),
                        onDeleted: () => setState(() => _reporters.removeAt(i)),
                      ),
                  ActionChip(
                    avatar: const Icon(Icons.co_present_outlined, size: 16),
                    label: Text(_reporters.isEmpty ? '选汇报人' : '加人'),
                    onPressed: () async {
                      final r = await pickPersons(context, selected: const {}, title: '谁汇报（可多选）');
                      if (r == null) return;
                      setState(() {
                        _reporters = [..._reporters, ...r.where((id) => !_reporters.contains(id))];
                        _persons.addAll(r);
                      });
                    },
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Text('关联项目', style: Theme.of(context).textTheme.labelLarge),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final p in _projects)
                  InputChip(label: Text(app.repo.projectPath(p)), onDeleted: () => setState(() => _projects.remove(p))),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('选择'),
                  onPressed: () async {
                    final r = await pickProjects(context, selected: _projects);
                    if (r != null) setState(() => _projects = r);
                  },
                ),
              ],
            ),
            if (questions.isNotEmpty) ...[
              const SizedBox(height: 16),
              SectionHeader('与他们有关的未决问题（勾选的带入议程）', padding: EdgeInsets.zero),
              for (final q in questions)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _agenda.contains(q.id),
                  onChanged: (v) => setState(() => v == true ? _agenda.add(q.id) : _agenda.remove(q.id)),
                  title: Text(q.body),
                  subtitle: Text(
                    [
                      q.statusText,
                      ...app.repo.entryPersons(q.id).map((p) => '@${lk.personName(p)}'),
                      fmtShort(q.createdTime, withTime: false),
                    ].join('  '),
                  ),
                ),
            ],
            if (prev != null) ...[
              const SizedBox(height: 16),
              SectionHeader(
                '上次：${prev.displayTitle}（${fmtShort(prev.startTime, withTime: false)}）',
                padding: EdgeInsets.zero,
              ),
              if (prevOpen.isEmpty) const Text('上次的行动和问题都已完成。'),
              for (final e in prevOpen) EntryTile(e, dense: true, showContext: false),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(onPressed: _create, icon: const Icon(Icons.play_arrow), label: const Text('开始记录')),
          ],
        ),
      ),
    );
  }
}
