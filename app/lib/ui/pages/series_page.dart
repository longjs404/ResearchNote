import 'package:material_ui/material_ui.dart';

import '../../core/notes.dart';
import '../../core/util.dart';
import '../common.dart';
import '../widgets/pickers.dart';
import 'meeting_page.dart';

Future<void> openSeriesList(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SeriesListPage()));

/// 会议系列：每周组会、每两周一对一……固定时间、参会人、项目；组会可以排汇报轮值表，自动排好接下来几次会议和每次谁汇报。
class SeriesListPage extends StatelessWidget {
  const SeriesListPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.notes.meetingSeries();
    return Scaffold(
      appBar: AppBar(title: const Text('会议系列')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SeriesEditPage(seriesId: ''))),
        icon: const Icon(Icons.add),
        label: const Text('新建系列'),
      ),
      body: MaxWidth(
        child: list.isEmpty
            ? const EmptyHint(
                '还没有会议系列。\n例如“课题组组会：每周二 14:30，五个人轮流汇报，每次两人”，'
                '建好后一键排出接下来几次会议，每次谁汇报、参会人和项目都填好，到时提醒。',
              )
            : ListView(
                padding: const EdgeInsets.only(bottom: 88),
                children: [for (final s in list) _SeriesTile(series: s)],
              ),
      ),
    );
  }
}

class _SeriesTile extends StatelessWidget {
  const _SeriesTile({required this.series});

  final MeetingSeries series;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final s = series;
    final meetings = app.repo.seriesMeetings(s.id);
    final upcoming = meetings.where((m) => m.planned && m.startTime.isAfter(DateTime.now())).toList();
    final names = {for (final p in app.repo.persons()) p.id: p.name};
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: const Icon(Icons.event_repeat),
              title: Text(s.name),
              subtitle: Text('${s.mtype} · ${s.describe}${meetings.isEmpty ? '' : ' · 已有 ${meetings.length} 次'}'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SeriesEditPage(seriesId: s.id))),
            ),
            for (final m in upcoming.take(4))
              ListTile(
                dense: true,
                leading: const Icon(Icons.event, size: 18),
                title: Text(
                  '${fmtShort(m.startTime)}${m.reporters.isEmpty ? '' : ' · 汇报：${m.reporters.map((id) => names[id] ?? '').join('、')}'}',
                ),
                onTap: () => openMeeting(context, m.id),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () {
                      final ids = app.notes.planSeries(s.id, count: 4);
                      toast(context, ids.isEmpty ? '接下来 4 次已经排好了' : '已排好 ${ids.length} 次会议（到时提醒，会前简报里有谁汇报）');
                    },
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('排接下来 4 次'),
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

class SeriesEditPage extends StatefulWidget {
  const SeriesEditPage({super.key, required this.seriesId});

  final String seriesId;

  @override
  State<SeriesEditPage> createState() => _SeriesEditPageState();
}

class _SeriesEditPageState extends State<SeriesEditPage> {
  late MeetingSeries _s;
  final _name = TextEditingController();
  final _loc = TextEditingController();
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final app = appOf(context, listen: false);
    _s =
        app.notes.seriesById(widget.seriesId) ??
        MeetingSeries(id: app.store.newId(), name: '', anchor: fmtDate(DateTime.now()));
    _name.text = _s.name;
    _loc.text = _s.location;
  }

  @override
  void dispose() {
    _name.dispose();
    _loc.dispose();
    super.dispose();
  }

  void _save() {
    final app = appOf(context, listen: false);
    if (_name.text.trim().isEmpty) {
      toast(context, '起个名字，例如“课题组组会”');
      return;
    }
    _s = _s.copyWith(
      name: _name.text.trim(),
      location: _loc.text.trim(),
      rotation: [
        for (final r in _s.rotation)
          if (r.isNotEmpty) r,
      ],
    );
    app.notes.saveSeries(_s);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final names = {for (final p in app.repo.persons()) p.id: p.name};
    final types = app.notes.meetingTypes();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.seriesId.isEmpty ? '新建会议系列' : '编辑会议系列'),
        actions: [
          if (widget.seriesId.isNotEmpty)
            IconButton(
              tooltip: '删除系列（已有会议保留）',
              onPressed: () async {
                if (!await confirm(context, '删除系列', '只删除系列设置，已经排好的和开过的会议都保留。', ok: '删除', danger: true)) return;
                app.notes.deleteSeries(_s.id);
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline),
            ),
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: MaxWidth(
        width: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: '名称', hintText: '课题组组会'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in types)
                  ChoiceChip(
                    label: Text(t),
                    selected: _s.mtype == t,
                    onSelected: (_) => setState(() => _s = _s.copyWith(mtype: t)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('时间', style: Theme.of(context).textTheme.labelLarge),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (n, label) in const [(1, '每周'), (2, '每两周'), (4, '每四周')])
                  ChoiceChip(
                    label: Text(label),
                    selected: _s.everyWeeks == n,
                    onSelected: (_) => setState(() => _s = _s.copyWith(everyWeeks: n)),
                  ),
                const SizedBox(width: 8),
                for (var w = 1; w <= 7; w++)
                  ChoiceChip(
                    label: Text('周${weekdays[w - 1]}'),
                    selected: _s.weekday == w,
                    onSelected: (_) => setState(() => _s = _s.copyWith(weekday: w)),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.schedule, size: 16),
                  label: Text(_s.time),
                  onPressed: () async {
                    final (h, m) = _s.hm;
                    final t = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(hour: h, minute: m),
                    );
                    if (t != null) setState(() => _s = _s.copyWith(time: '${two(t.hour)}:${two(t.minute)}'));
                  },
                ),
              ],
            ),
            if (_s.everyWeeks > 1)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('从哪一周算起：${_s.anchor.isEmpty ? '本周' : _s.anchor}'),
                subtitle: const Text('隔周开会时，选一次开会那周的任意一天'),
                onTap: () async {
                  final d = await pickDay(context, _s.anchor);
                  if (d != null) setState(() => _s = _s.copyWith(anchor: d));
                },
              ),
            TextField(
              controller: _loc,
              decoration: const InputDecoration(labelText: '地点（可不填）'),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.people_outline),
              title: const Text('参会人'),
              subtitle: Text(_s.attendees.isEmpty ? '未选' : _s.attendees.map((id) => names[id] ?? '').join('、')),
              onTap: () async {
                final r = await pickPersons(context, selected: _s.attendees.toSet(), title: '参会人');
                if (r != null) setState(() => _s = _s.copyWith(attendees: r.toList()));
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined),
              title: const Text('关联课题'),
              subtitle: Text(
                _s.projects.isEmpty ? '未选' : _s.projects.map((id) => app.repo.project(id)?.name ?? '').join('、'),
              ),
              onTap: () async {
                final r = await pickProjects(context, selected: _s.projects.toSet());
                if (r != null) setState(() => _s = _s.copyWith(projects: r.toList()));
              },
            ),
            const Divider(height: 24),
            Text('汇报轮值', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '按顺序轮流汇报；每次会议接着上一次往下排。按住左边的把手拖动调整顺序。',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('每次'),
                for (final (n, label) in const [(0, '全部'), (1, '1 人'), (2, '2 人'), (3, '3 人'), (4, '4 人')])
                  ChoiceChip(
                    label: Text(label),
                    selected: _s.perMeeting == n,
                    onSelected: (_) => setState(() => _s = _s.copyWith(perMeeting: n)),
                  ),
              ],
            ),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorderItem: (a, b) => setState(() {
                final list = [..._s.rotation];
                final item = list.removeAt(a);
                list.insert(b, item);
                _s = _s.copyWith(rotation: list);
              }),
              children: [
                for (final (i, id) in _s.rotation.indexed)
                  ListTile(
                    key: ValueKey('rot-$id-$i'),
                    leading: ReorderableDragStartListener(
                      index: i,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.drag_indicator),
                          const SizedBox(width: 4),
                          CircleAvatar(radius: 13, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                        ],
                      ),
                    ),
                    title: Text(names[id] ?? '（已删除）'),
                    trailing: IconButton(
                      tooltip: '移出轮值',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _s = _s.copyWith(rotation: [..._s.rotation]..removeAt(i))),
                    ),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final r = await pickPersons(context, selected: const {}, title: '加入轮值');
                    if (r == null) return;
                    setState(
                      () => _s = _s.copyWith(rotation: [..._s.rotation, ...r.where((id) => !_s.rotation.contains(id))]),
                    );
                  },
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('加人'),
                ),
                if (_s.attendees.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => setState(
                      () => _s = _s.copyWith(
                        rotation: [
                          ..._s.rotation,
                          ..._s.attendees.where((id) => !_s.rotation.contains(id) && id != app.notes.meId),
                        ],
                      ),
                    ),
                    icon: const Icon(Icons.group_add_outlined),
                    label: const Text('把参会人都加进来'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
