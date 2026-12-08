import 'package:material_ui/material_ui.dart';

import '../../core/gantt.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';
import '../entry_page.dart';
import '../theme.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';
import 'projects_page.dart';

Future<void> openGantt(BuildContext context, {Set<String> projectIds = const {}, String title = '甘特图'}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GanttPage(projectIds: projectIds, title: title),
      ),
    );

/// 甘特图：课题的起止、名下行动的计划（开始 → 截止）、成果节点、开过的会；点任何一项可以改日期或打开。
class GanttPage extends StatefulWidget {
  const GanttPage({super.key, this.projectIds = const {}, this.title = '甘特图', this.embedded = false});

  final Set<String> projectIds;
  final String title;
  final bool embedded;

  @override
  State<GanttPage> createState() => _GanttPageState();
}

class _GanttPageState extends State<GanttPage> {
  double _dayWidth = 8; // 周视图 28、月视图 8、季视图 3
  bool _done = false;
  bool _actions = true;
  final _h = ScrollController();
  final _hHeader = ScrollController();
  bool _jumped = false;

  static const _rowH = 30.0;
  static const _labelW = 200.0;

  @override
  void initState() {
    super.initState();
    _h.addListener(() {
      if (_hHeader.hasClients && _hHeader.offset != _h.offset) _hHeader.jumpTo(_h.offset);
    });
  }

  @override
  void dispose() {
    _h.dispose();
    _hHeader.dispose();
    super.dispose();
  }

  Future<void> _tapItem(GanttItem it) async {
    final app = appOf(context, listen: false);
    switch (it.kind) {
      case GanttKind.project:
        await openProject(context, it.id);
      case GanttKind.meeting:
        await openMeeting(context, it.id);
      case GanttKind.action || GanttKind.milestone:
        final e = app.repo.entry(it.id);
        if (e == null) return;
        await showPanel<void>(
          context,
          title: firstLine(e.body, max: 40),
          builder: (c) => StatefulBuilder(
            builder: (c, setPanel) {
              final cur = app.repo.entry(e.id) ?? e;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.play_arrow_outlined),
                    title: Text('开始：${cur.start.isEmpty ? '（按记下的日期 ${fmtDate(cur.createdTime)}）' : cur.start}'),
                    onTap: () async {
                      final d = await pickDay(c, cur.start);
                      if (d != null) {
                        app.notes.updateEntry(cur.id, {'start': d});
                        setPanel(() {});
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.flag_outlined),
                    title: Text('${cur.kind == Kind.milestone ? '目标日期' : '截止'}：${cur.due.isEmpty ? '未设置' : cur.due}'),
                    onTap: () async {
                      final d = await pickDay(c, cur.due);
                      if (d != null) {
                        app.notes.updateEntry(cur.id, {'due': d});
                        setPanel(() {});
                      }
                    },
                  ),
                  ListTile(
                    leading: Icon(cur.open ? Icons.check_circle_outline : Icons.replay),
                    title: Text(cur.open ? (cur.kind == Kind.milestone ? '标为已达成' : '标为完成') : '重新打开'),
                    onTap: () {
                      app.notes.setStatus(
                        cur.id,
                        cur.open
                            ? (cur.kind == Kind.milestone ? 'achieved' : 'done')
                            : (cur.kind == Kind.milestone ? 'planned' : 'todo'),
                      );
                      Navigator.pop(c);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.open_in_new),
                    title: const Text('打开这条'),
                    onTap: () {
                      Navigator.pop(c);
                      openEntry(context, cur.id);
                    },
                  ),
                ],
              );
            },
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final rows = buildGantt(app.notes, projectIds: widget.projectIds, includeDone: _done, includeActions: _actions);
    final (from, to) = ganttRange(rows);
    final days = to.difference(from).inDays;
    final width = days * _dayWidth;
    final scheme = Theme.of(context).colorScheme;
    final b = Theme.of(context).brightness;
    final today = DateTime.now();
    final todayX = DateTime(today.year, today.month, today.day).difference(from).inDays * _dayWidth;
    double x(DateTime d) => d.difference(from).inDays * _dayWidth;

    if (!_jumped) {
      _jumped = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_h.hasClients) _h.jumpTo((todayX - 120).clamp(0, _h.position.maxScrollExtent));
      });
    }

    // 表头：月份（周视图再标日期）
    final months = <Widget>[];
    for (var m = DateTime(from.year, from.month); m.isBefore(to); m = DateTime(m.year, m.month + 1)) {
      final next = DateTime(m.year, m.month + 1);
      final w = next.difference(m).inDays * _dayWidth;
      months.add(
        Container(
          width: w,
          height: 26,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 4),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Text(
            w < 40 ? '${m.month}' : (m.month == 1 || w > 90 ? '${m.year}年${m.month}月' : '${m.month}月'),
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            overflow: TextOverflow.clip,
            maxLines: 1,
          ),
        ),
      );
    }

    Widget bar(GanttItem it) {
      final left = x(it.start);
      final color = switch (it.kind) {
        GanttKind.project =>
          it.inferred ? scheme.primary.withValues(alpha: 0.35) : scheme.primary.withValues(alpha: 0.75),
        GanttKind.action => it.overdue ? scheme.error : (it.open ? kindColor(Kind.action, b) : scheme.outline),
        GanttKind.milestone => it.open ? kindColor(Kind.milestone, b) : scheme.outline,
        GanttKind.meeting => scheme.tertiary,
      };
      final tooltip =
          '${it.label}\n${fmtDate(it.start)}${it.end != it.start ? ' ～ ${fmtDate(it.end)}' : ''}'
          '${it.status.isEmpty ? '' : ' · ${it.status}'}${it.inferred ? '（按会议和记录推算）' : ''}';
      if (it.kind == GanttKind.milestone) {
        return Positioned(
          left: left + _dayWidth / 2 - 8,
          top: 7,
          child: Tooltip(
            message: tooltip,
            child: GestureDetector(
              onTap: () => _tapItem(it),
              child: Transform.rotate(angle: 0.785398, child: Container(width: 14, height: 14, color: color)),
            ),
          ),
        );
      }
      if (it.kind == GanttKind.meeting) {
        return Positioned(
          left: left + _dayWidth / 2 - 1.5,
          top: 4,
          child: Tooltip(
            message: tooltip,
            child: GestureDetector(
              onTap: () => _tapItem(it),
              child: Container(width: 3, height: _rowH - 8, color: color),
            ),
          ),
        );
      }
      final w = ((it.end.difference(it.start).inDays + 1) * _dayWidth).clamp(4.0, double.infinity);
      return Positioned(
        left: left,
        top: it.kind == GanttKind.project ? 8 : 9,
        child: Tooltip(
          message: tooltip,
          child: GestureDetector(
            onTap: () => _tapItem(it),
            child: Container(
              width: w,
              height: it.kind == GanttKind.project ? 14 : 12,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
                border: it.inferred ? Border.all(color: scheme.primary, width: 1) : null,
              ),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: w > 70
                  ? Text(
                      it.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: Colors.white),
                    )
                  : null,
            ),
          ),
        ),
      );
    }

    final labels = Column(
      children: [
        for (final r in rows)
          SizedBox(
            height: _rowH,
            width: _labelW,
            child: InkWell(
              onTap: r.isProject
                  ? () => openProject(context, r.projectId)
                  : (r.entryId.isNotEmpty ? () => openEntry(context, r.entryId) : null),
              child: Padding(
                padding: EdgeInsets.only(left: 8.0 + r.depth * 14, right: 4),
                child: Row(
                  children: [
                    Icon(
                      r.isProject
                          ? Icons.folder_outlined
                          : (r.entryId.isNotEmpty ? kindIcon(Kind.action) : Icons.more_horiz),
                      size: 15,
                      color: r.isProject ? scheme.primary : scheme.outline,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        r.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: r.isProject ? FontWeight.w600 : null),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    final chart = SizedBox(
      width: width,
      child: Stack(
        children: [
          // 月份分隔线
          for (var m = DateTime(from.year, from.month); m.isBefore(to); m = DateTime(m.year, m.month + 1))
            Positioned(
              left: x(m),
              top: 0,
              bottom: 0,
              child: Container(width: 1, color: scheme.outlineVariant.withValues(alpha: 0.6)),
            ),
          Positioned(
            left: todayX,
            top: 0,
            bottom: 0,
            child: Container(width: 2, color: scheme.error.withValues(alpha: 0.7)),
          ),
          Column(
            children: [
              for (final r in rows)
                Container(
                  height: _rowH,
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.3))),
                  ),
                  child: Stack(clipBehavior: Clip.none, children: [for (final it in r.items) bar(it)]),
                ),
            ],
          ),
        ],
      ),
    );

    final controls = Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<double>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: 28, label: Text('周')),
              ButtonSegment(value: 8, label: Text('月')),
              ButtonSegment(value: 3, label: Text('季')),
              ButtonSegment(value: 1.2, label: Text('年')),
            ],
            selected: {_dayWidth},
            onSelectionChanged: (v) => setState(() {
              _dayWidth = v.first;
              _jumped = false;
            }),
          ),
          FilterChip(label: const Text('行动'), selected: _actions, onSelected: (v) => setState(() => _actions = v)),
          FilterChip(label: const Text('含已完成'), selected: _done, onSelected: (v) => setState(() => _done = v)),
          TextButton.icon(
            onPressed: rows.isEmpty
                ? null
                : () {
                    if (!_h.hasClients) return;
                    _h.animateTo(
                      (todayX - 120).clamp(0, _h.position.maxScrollExtent),
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOut,
                    );
                  },
            icon: const Icon(Icons.today, size: 18),
            label: const Text('今天'),
          ),
        ],
      ),
    );

    final legend = Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Text(
        '课题条：写了起止日期的实色，按会议和记录推算的浅色 · 行动：开始 → 截止（在记录页设“开始”） · ◆ 成果节点 · | 会议 · 红线是今天',
        style: TextStyle(fontSize: 11.5, color: scheme.outline),
      ),
    );

    final content = rows.isEmpty
        ? const EmptyHint('还没有能画的内容。给课题填起止日期，给行动和成果设截止日，就会出现在这里。')
        : Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: _labelW),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _hHeader,
                      scrollDirection: Axis.horizontal,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Row(children: months),
                    ),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      labels,
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: SingleChildScrollView(controller: _h, scrollDirection: Axis.horizontal, child: chart),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );

    final body = Column(
      children: [
        controls,
        legend,
        Expanded(child: content),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: const [SyncBadge()]),
      body: body,
    );
  }
}
