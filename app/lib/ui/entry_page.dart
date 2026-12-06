import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../app_state.dart';
import '../core/model.dart';
import '../core/util.dart';
import 'ai_ui.dart';
import 'common.dart';
import 'pages/meeting_page.dart';
import 'theme.dart';
import 'widgets/attachments.dart';
import 'widgets/entry_tile.dart';
import 'widgets/pickers.dart';

Future<void> openEntry(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EntryPage(entryId: id)));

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
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            SizedBox(width: 72, child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant))),
            Expanded(child: child),
          ]),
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
                  await showHistory(context, ET.entry, e.id, 'body');
                case 'delete':
                  app.notes.deleteEntry(e.id);
                  if (context.mounted) {
                    Navigator.pop(context);
                    toast(context, '已删除', action: SnackBarAction(label: '撤销', onPressed: () => app.notes.restoreEntry(e.id)));
                  }
                case 'restore':
                  app.notes.restoreEntry(e.id);
              }
            },
            itemBuilder: (c) => [
              const PopupMenuItem(value: 'move', child: Text('移到会议…')),
              const PopupMenuItem(value: 'history', child: Text('历史版本')),
              if (!e.deleted) const PopupMenuItem(value: 'delete', child: Text('删除')),
              if (e.deleted) const PopupMenuItem(value: 'restore', child: Text('恢复')),
            ],
          ),
        ],
      ),
      body: MaxWidth(
        width: 760,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          if (e.conflict)
            Card(
              color: scheme.errorContainer,
              child: ListTile(
                leading: Icon(Icons.call_split, color: scheme.onErrorContainer),
                title: const Text('两台设备同时修改了这条记录'),
                subtitle: const Text('两个版本都保留着，点这里比较并合并'),
                onTap: () async {
                  _saveText();
                  await showConflict(context, ET.entry, e.id, e.rationale.isNotEmpty && app.store.conflictHeads(ET.entry, e.id, 'rationale').isNotEmpty ? 'rationale' : 'body');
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
          if (e.kind == Kind.decision) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _rationale,
              minLines: 2,
              maxLines: null,
              decoration: const InputDecoration(labelText: '理由（为什么这样决定）'),
            ),
          ],
          const SizedBox(height: 8),
          if (statusList != null)
            row(
              '状态',
              Wrap(spacing: 6, children: [
                for (final s in statusList)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: e.status == s.key,
                    onSelected: (_) => app.notes.setStatus(e.id, s.key),
                  ),
              ]),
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
          ],
          row(
            '人物',
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final p in persons) Chip(label: Text('@${lk.personName(p)}'), visualDensity: VisualDensity.compact),
              ActionChip(
                avatar: const Icon(Icons.edit, size: 16),
                label: const Text('选择'),
                onPressed: () async {
                  final r = await pickPersons(context, selected: persons);
                  if (r != null) app.notes.setEntryLinks(e.id, persons: r);
                },
              ),
            ]),
          ),
          row(
            '项目',
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final p in projects) Chip(label: Text(app.repo.projectPath(p)), visualDensity: VisualDensity.compact),
              ActionChip(
                avatar: const Icon(Icons.edit, size: 16),
                label: const Text('选择'),
                onPressed: () async {
                  final r = await pickProjects(context, selected: projects);
                  if (r != null) app.notes.setEntryLinks(e.id, projects: r);
                },
              ),
            ]),
          ),
          if (e.tagList.isNotEmpty) row('标签', Wrap(spacing: 6, children: [for (final t in e.tagList) Chip(label: Text('#$t'))])),
          row(
            '来源',
            meeting != null
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: ActionChip(
                      avatar: const Icon(Icons.groups_outlined, size: 18),
                      label: Text('${meeting.displayTitle}${_sectionName(meeting, e.section)}'),
                      onPressed: () {
                        _saveText();
                        openMeeting(context, meeting.id, highlight: e.id);
                      },
                    ),
                  )
                : Text('随手记（不属于会议）', style: TextStyle(color: scheme.onSurfaceVariant)),
          ),
          row('记录于', Text(fmtDateTime(e.createdTime))),
          if (e.kind == Kind.question) ...[
            const Divider(height: 24),
            SectionHeader('答案', padding: EdgeInsets.zero, trailing: TextButton.icon(
              onPressed: () => addAnswerDialog(context, e.id),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('记录答案'),
            )),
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
                  runAi(context, title: '英文问法', build: () => englishPrompt(_body.text, toWhom: who));
                },
              ),
            ),
          ],
          if (e.kind == Kind.idea) ...[
            const Divider(height: 24),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.task_alt, size: 18),
                label: const Text('据此建一个行动'),
                onPressed: () {
                  _saveText();
                  final id = app.notes.addEntry(kind: Kind.action, body: _body.text, owner: app.notes.meId, projects: projects, persons: persons);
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
                  final pid = app.notes.createProject(name: name, description: _body.text, parent: projects.isEmpty ? '' : projects.first);
                  app.notes.setEntryLinks(e.id, projects: {...projects, pid});
                  app.notes.setStatus(e.id, 'adopted');
                  if (context.mounted) toast(context, '已建项目“$name”');
                },
              ),
            ]),
          ],
          const Divider(height: 24),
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
        ]),
      ),
    );
  }

  String _sectionName(Meeting m, String sectionId) {
    for (final s in m.sections) {
      if (s.id == sectionId) return ' · ${s.name}';
    }
    return '';
  }

  Future<void> _moveToMeeting(Entry e) async {
    final app = appOf(context, listen: false);
    final meetings = app.repo.meetings(limit: 40);
    final id = await showPanel<String>(
      context,
      title: '移到哪次会议',
      builder: (c) => ListView(shrinkWrap: true, children: [
        ListTile(leading: const Icon(Icons.inbox_outlined), title: const Text('不属于任何会议（随手记）'), onTap: () => Navigator.pop(c, '')),
        for (final m in meetings)
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text(m.displayTitle),
            subtitle: Text(fmtShort(m.startTime)),
            onTap: () => Navigator.pop(c, m.id),
          ),
      ]),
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
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(q.body, style: Theme.of(c).textTheme.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            TextField(controller: ctl, autofocus: true, minLines: 2, maxLines: 6, decoration: const InputDecoration(labelText: '答案')),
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
          ]),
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
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('两台设备在离线时修改了同一段内容。选一个版本，或在下面合并后保存。'),
            const SizedBox(height: 12),
            _VersionCard(title: '当前显示的版本', text: current, onUse: () {
              app.store.resolveText(etype, id, field, current);
              Navigator.pop(c);
            }),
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
            TextField(controller: merged, minLines: 4, maxLines: 14, decoration: const InputDecoration(labelText: '手动合并')),
          ]),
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
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.labelLarge)),
              TextButton(onPressed: onUse, child: const Text('用这个')),
            ]),
            SelectableText(text.isEmpty ? '（空）' : text),
          ]),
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
    builder: (c) => ListView(shrinkWrap: true, children: [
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
    ]),
  );
}

/// 记录类型的颜色条（会议页按类型着色用）。
Color entryColor(BuildContext context, Kind k) => kindColor(k, Theme.of(context).brightness);
