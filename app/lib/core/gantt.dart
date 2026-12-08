import 'model.dart';
import 'notes.dart';
import 'repo.dart';
import 'util.dart';

/// 甘特图上的一个东西：课题的起止条、行动的计划条、成果节点（菱形）、会议（竖线）。
enum GanttKind { project, action, milestone, meeting }

class GanttItem {
  GanttItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.start,
    required this.end,
    this.open = true,
    this.overdue = false,
    this.status = '',
    this.inferred = false,
  });

  final String id;
  final GanttKind kind;
  final String label;
  final DateTime start;

  /// 含当天；节点和会议的 start == end。
  final DateTime end;
  final bool open;
  final bool overdue;
  final String status;

  /// 课题没写起止日期，按会议和记录推算出来的。
  final bool inferred;
}

/// 一行：课题行（带它的会议和成果节点），或它名下的一条行动。
class GanttRow {
  GanttRow({required this.label, required this.depth, required this.items, this.projectId = '', this.entryId = ''});

  final String label;
  final int depth;
  final List<GanttItem> items;
  final String projectId;
  final String entryId;

  bool get isProject => projectId.isNotEmpty && entryId.isEmpty;
}

DateTime _d(DateTime t) => DateTime(t.year, t.month, t.day);

/// 甘特图：课题按层级排，每个课题一行（起止条 + 会议 + 成果节点），下面是它的行动（开始 → 截止）。
/// [projectIds] 为空时显示所有没归档、没结题的课题，外加“未归入课题”的行动。
List<GanttRow> buildGantt(
  Notes notes, {
  Set<String> projectIds = const {},
  bool includeDone = false,
  bool includeActions = true,
  DateTime? now,
}) {
  final repo = notes.repo;
  final today = _d(now ?? DateTime.now());
  final all = repo.projects(includeArchived: false);
  final scope = projectIds.isEmpty ? null : repo.withDescendants(projectIds);
  final byParent = <String, List<Project>>{};
  for (final p in all) {
    byParent.putIfAbsent(p.parent, () => []).add(p);
  }
  final rows = <GanttRow>[];
  final usedEntries = <String>{};

  GanttItem? entryItem(Entry e) {
    final due = parseDay(e.due);
    final start = parseDay(e.start) ?? (e.kind == Kind.milestone ? due : _d(e.createdTime));
    if (due == null && parseDay(e.start) == null) return null;
    final s = start ?? due!;
    final end = due ?? s;
    final open = e.open;
    if (!open && !includeDone) return null;
    return GanttItem(
      id: e.id,
      kind: e.kind == Kind.milestone ? GanttKind.milestone : GanttKind.action,
      label: firstLine(e.body, max: 40),
      start: s.isAfter(end) ? end : s,
      end: end,
      open: open,
      overdue: open && due != null && due.isBefore(today),
      status: e.statusText,
    );
  }

  void addProject(Project p, int depth) {
    final inScope = scope == null || scope.contains(p.id);
    final visible = inScope && (scope != null || p.status != 'done');
    if (visible) {
      final f = EntryFilter(
        projectIds: {p.id},
        includeSubprojects: false,
        kinds: const {Kind.action, Kind.milestone},
        limit: 2000,
      );
      final entries = repo.entries(f);
      final meetings = repo.meetings(projectIds: {p.id}, limit: 500);
      final items = <GanttItem>[];
      var s = parseDay(p.startDate);
      var e = parseDay(p.endDate);
      var inferred = false;
      if (s == null || e == null) {
        // 没写起止日期：从第一次会议或记录到最后的截止日或会议推算
        final dates = <DateTime>[
          for (final m in meetings) _d(m.startTime),
          for (final x in entries) ?parseDay(x.due),
          for (final x in entries) _d(x.createdTime),
          if (p.created > 0) _d(fromMs(p.created)),
        ];
        if (dates.isNotEmpty) {
          dates.sort();
          s ??= dates.first;
          e ??= dates.last.isBefore(today) && p.status != 'done' ? today : dates.last;
          inferred = true;
        }
      }
      if (s != null && e != null) {
        items.add(
          GanttItem(
            id: p.id,
            kind: GanttKind.project,
            label: p.name,
            start: s.isAfter(e) ? e : s,
            end: e,
            open: p.status != 'done',
            status: p.statusLabel,
            inferred: inferred,
          ),
        );
      }
      for (final m in meetings) {
        items.add(
          GanttItem(
            id: m.id,
            kind: GanttKind.meeting,
            label: m.displayTitle,
            start: _d(m.startTime),
            end: _d(m.startTime),
          ),
        );
      }
      final actionRows = <GanttRow>[];
      for (final x in entries) {
        final it = entryItem(x);
        if (it == null) continue;
        usedEntries.add(x.id);
        if (x.kind == Kind.milestone) {
          items.add(it);
        } else if (includeActions) {
          actionRows.add(GanttRow(label: it.label, depth: depth + 1, items: [it], projectId: p.id, entryId: x.id));
        }
      }
      actionRows.sort((a, b) => a.items.first.end.compareTo(b.items.first.end));
      rows.add(
        GanttRow(
          label: '${p.name}${p.isManuscript ? '（${p.statusLabel}）' : ''}',
          depth: depth,
          items: items,
          projectId: p.id,
        ),
      );
      rows.addAll(actionRows);
    }
    final kids = byParent[p.id] ?? const [];
    for (final c in kids) {
      addProject(c, visible ? depth + 1 : depth);
    }
  }

  for (final p in byParent[''] ?? const <Project>[]) {
    addProject(p, 0);
  }
  // 父课题被归档了的孤儿
  for (final p in all.where((p) => p.parent.isNotEmpty && !all.any((q) => q.id == p.parent))) {
    addProject(p, 0);
  }
  if (scope == null && includeActions) {
    final loose = <GanttRow>[];
    for (final e in repo.entries(const EntryFilter(kinds: {Kind.action, Kind.milestone}, limit: 3000))) {
      if (usedEntries.contains(e.id) || repo.entryProjects(e.id).isNotEmpty) continue;
      if (e.meeting.isNotEmpty && repo.meetingProjects(e.meeting).isNotEmpty) continue;
      final it = entryItem(e);
      if (it != null) loose.add(GanttRow(label: it.label, depth: 1, items: [it], entryId: e.id));
    }
    if (loose.isNotEmpty) {
      loose.sort((a, b) => a.items.first.end.compareTo(b.items.first.end));
      rows.add(GanttRow(label: '未归入课题', depth: 0, items: const []));
      rows.addAll(loose);
    }
  }
  return rows;
}

/// 图上要显示的时间范围（前后各留一点）。
(DateTime, DateTime) ganttRange(List<GanttRow> rows, {DateTime? now}) {
  final today = _d(now ?? DateTime.now());
  var a = today.subtract(const Duration(days: 30)), b = today.add(const Duration(days: 60));
  for (final r in rows) {
    for (final it in r.items) {
      if (it.start.isBefore(a)) a = it.start;
      if (it.end.isAfter(b)) b = it.end;
    }
  }
  return (DateTime(a.year, a.month, 1), DateTime(b.year, b.month + 1, 1));
}
