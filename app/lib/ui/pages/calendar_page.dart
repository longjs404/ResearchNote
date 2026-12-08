import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';
import '../entry_page.dart';
import '../theme.dart';
import '../../services/calendar_sync.dart';
import '../settings/more_settings.dart';
import '../widgets/files.dart';
import '../widgets/sync_badge.dart';
import 'daily_page.dart';
import 'gantt_page.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';

/// 日历：每天开了哪些会、哪些事到期、哪些成果节点、写没写日志；点日期看当天，计划未来的会；右上角切到甘特图。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late DateTime _day = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final first = _month;
    final gridStart = first.subtract(Duration(days: first.weekday - 1));
    final gridEnd = gridStart.add(const Duration(days: 42));
    final meetings = repo.meetings(from: gridStart, to: gridEnd, limit: 2000);
    final due = [
      for (final r in app.store.db.select(
        "SELECT * FROM entries WHERE deleted = 0 AND due != '' AND due >= ? AND due < ? AND kind IN ('action', 'milestone')",
        [fmtDate(gridStart), fmtDate(gridEnd)],
      ))
        Entry(Map.of(r)),
    ];
    final byDay = <String, List<Meeting>>{};
    for (final m in meetings) {
      byDay.putIfAbsent(fmtDate(m.startTime), () => []).add(m);
    }
    final dueByDay = <String, List<Entry>>{};
    for (final e in due) {
      dueByDay.putIfAbsent(e.due, () => []).add(e);
    }
    final daily = {for (final e in repo.dailyNotes(limit: 400)) e.id.replaceFirst('day-', '')};
    final scheme = Theme.of(context).colorScheme;
    final today = DateTime.now();
    final wide = isWide(context);

    Widget cell(DateTime d) {
      final key = fmtDate(d);
      final ms = byDay[key] ?? const [];
      final ds = dueByDay[key] ?? const [];
      final inMonth = d.month == _month.month;
      final selected = sameDay(d, _day);
      final isToday = sameDay(d, today);
      return InkWell(
        onTap: () => setState(() => _day = d),
        child: Container(
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : (inMonth ? scheme.surface : scheme.surfaceContainerLow),
            borderRadius: BorderRadius.circular(6),
            border: isToday ? Border.all(color: scheme.primary, width: 1.5) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${d.day}',
                    style: TextStyle(
                      fontWeight: isToday ? FontWeight.bold : null,
                      color: inMonth ? null : scheme.outline,
                      fontSize: 12,
                    ),
                  ),
                  if (daily.contains(key)) ...[
                    const Spacer(),
                    Icon(Icons.edit_note, size: 13, color: scheme.secondary),
                  ],
                ],
              ),
              if (wide)
                for (final m in ms.take(2))
                  Text(
                    firstLine(m.displayTitle, max: 10),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: m.planned ? scheme.tertiary : scheme.primary),
                  )
              else if (ms.isNotEmpty || ds.isNotEmpty)
                Wrap(
                  spacing: 2,
                  children: [
                    for (final _ in ms.take(3)) Icon(Icons.circle, size: 6, color: scheme.primary),
                    for (final e in ds.take(3))
                      Icon(
                        Icons.circle,
                        size: 6,
                        color: e.open ? kindColor(e.kind, Theme.of(context).brightness) : scheme.outline,
                      ),
                  ],
                ),
              if (wide && ds.isNotEmpty)
                Text(
                  '${ds.where((e) => e.open).length} 项到期',
                  style: TextStyle(
                    fontSize: 11,
                    color: ds.any((e) => e.open && isOverdue(e.due)) ? scheme.error : scheme.secondary,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final dayMeetings = byDay[fmtDate(_day)] ?? const <Meeting>[];
    final dayDue = dueByDay[fmtDate(_day)] ?? const <Entry>[];
    final dayList = ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            Text(
              '${_day.month}月${_day.day}日 周${weekdays[_day.weekday - 1]}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => startNewMeeting(context, start: DateTime(_day.year, _day.month, _day.day, 10)),
              icon: const Icon(Icons.add, size: 18),
              label: Text(_day.isAfter(today) ? '计划一场会' : '新建会议'),
            ),
          ],
        ),
        Builder(
          builder: (context) {
            final note = repo.dailyNote(_day);
            final (_, created, done) = repo.dayActivity(_day);
            final past = !_day.isAfter(today);
            if (note == null && !past) return const SizedBox.shrink();
            return ListTile(
              leading: Icon(note == null ? Icons.edit_note : Icons.event_note, color: scheme.secondary),
              title: Text(note == null ? '写当天日志' : firstLine(note.body, max: 60)),
              subtitle: Text(
                [
                  if (note != null) '科研日志',
                  if (created.isNotEmpty) '记下 ${created.length} 条',
                  if (done.isNotEmpty) '完成 ${done.length} 项',
                ].join(' · '),
              ),
              onTap: () => openDaily(context, day: _day),
            );
          },
        ),
        if (dayMeetings.isEmpty && dayDue.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('这天没有会议和到期事项', style: TextStyle(color: scheme.outline)),
          ),
        for (final m in dayMeetings)
          ListTile(
            leading: Icon(
              m.planned ? Icons.event : (m.live ? Icons.radio_button_checked : Icons.groups_outlined),
              color: m.planned ? scheme.tertiary : scheme.primary,
            ),
            title: Text(m.displayTitle),
            subtitle: Text('${fmtTime(m.startTime)} · ${m.mtype}${m.planned ? ' · 计划中' : ''}'),
            onTap: () => openMeeting(context, m.id),
          ),
        for (final e in dayDue)
          ListTile(
            leading: Icon(
              kindIcon(e.kind),
              color: e.open ? kindColor(e.kind, Theme.of(context).brightness) : scheme.outline,
            ),
            title: Text(
              e.body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: e.open ? null : TextStyle(color: scheme.outline, decoration: TextDecoration.lineThrough),
            ),
            subtitle: Text(
              '${e.kind == Kind.milestone ? '成果节点' : '截止'} · ${e.statusText}${e.owner.isEmpty ? '' : ' · ${repo.person(e.owner)?.name ?? ''}'}',
            ),
            onTap: () => openEntry(context, e.id),
          ),
      ],
    );

    final grid = Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${_month.year} 年 ${_month.month} 月', style: Theme.of(context).textTheme.titleMedium),
            IconButton(
              onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
              icon: const Icon(Icons.chevron_right),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() {
                _month = DateTime(today.year, today.month);
                _day = DateTime(today.year, today.month, today.day);
              }),
              child: const Text('今天'),
            ),
          ],
        ),
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(w, style: TextStyle(fontSize: 12, color: scheme.outline)),
                ),
              ),
          ],
        ),
        Expanded(
          child: GridView.count(
            crossAxisCount: 7,
            childAspectRatio: wide ? 1.25 : 0.9,
            physics: const NeverScrollableScrollPhysics(),
            children: [for (var i = 0; i < 42; i++) cell(gridStart.add(Duration(days: i)))],
          ),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('日历'),
        actions: [
          const SyncBadge(),
          IconButton(
            tooltip: '甘特图：课题起止、行动计划、成果节点',
            onPressed: () => openGantt(context),
            icon: const Icon(Icons.view_timeline_outlined),
          ),
          IconButton(
            tooltip: CalendarSync.supported ? '同步到手机日历' : '导出到系统日历（.ics）：未完成事项的截止日和今后的会议',
            onPressed: () => _toSystemCalendar(context),
            icon: Icon(CalendarSync.supported ? Icons.event_available : Icons.ios_share),
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Padding(padding: const EdgeInsets.all(8), child: grid),
                ),
                const VerticalDivider(width: 1),
                Expanded(flex: 2, child: dayList),
              ],
            )
          : Column(
              children: [
                SizedBox(
                  height: MediaQuery.sizeOf(context).width * 1.05,
                  child: Padding(padding: const EdgeInsets.all(4), child: grid),
                ),
                const Divider(height: 1),
                Expanded(child: dayList),
              ],
            ),
    );
  }
}

/// 手机：已开日历同步就立刻同步一次；没开就去设置里打开（荣耀等手机的日历不认 .ics 文件），也可以只分享 .ics。
/// 电脑：导出 .ics 交给 Outlook / 系统日历。
Future<void> _toSystemCalendar(BuildContext context) async {
  final app = appOf(context, listen: false);
  if (!CalendarSync.supported) {
    await exportCalendar(context);
    return;
  }
  if (app.calendar.enabled) {
    final msg = await app.calendar.sync(app.notes, meetingReminder: app.reminders.config.meetingMinutes);
    if (context.mounted) toast(context, msg);
    return;
  }
  final v = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('放进手机日历'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, 'sync'),
          child: const ListTile(
            leading: Icon(Icons.sync),
            title: Text('同步到手机日历（推荐）'),
            subtitle: Text('会议和截止日自动写进系统日历，改了会跟着改；需要日历权限'),
          ),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, 'ics'),
          child: const ListTile(
            leading: Icon(Icons.ios_share),
            title: Text('分享 .ics 文件'),
            subtitle: Text('发到邮箱、电脑上导入；有的手机日历打不开这种文件'),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (v == 'sync') {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemindersSettingsPage()));
  } else if (v == 'ics') {
    await exportCalendar(context);
  }
}
