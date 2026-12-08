import 'model.dart';
import 'notes.dart';
import 'repo.dart';
import 'util.dart';

/// 一段时间（一周、一年、一个职业阶段）的汇总：开了哪些会、做成了什么、决定了什么。年度总结、阶段总结、周回顾共用。
class PeriodReport {
  PeriodReport({
    required this.from,
    required this.to,
    required this.title,
    required this.meetings,
    required this.entries,
    required this.decisions,
    required this.actionsDone,
    required this.questionsResolved,
    required this.ideas,
    required this.milestonesAchieved,
    required this.milestonesPlanned,
    required this.people,
    required this.projects,
    this.stage,
  });

  /// [from] 当天 0 点起，到 [to] 0 点止（不含）。
  final DateTime from;
  final DateTime to;
  final String title;
  final CareerStage? stage;
  final List<Meeting> meetings;
  final List<Entry> entries;
  final List<Entry> decisions;
  final List<Entry> actionsDone;
  final List<Entry> questionsResolved;
  final List<Entry> ideas;
  final List<Entry> milestonesAchieved;
  final List<Entry> milestonesPlanned;
  final List<(Person, int)> people;
  final List<(String, int)> projects;

  Map<String, int> get meetingTypes {
    final out = <String, int>{};
    for (final m in meetings) {
      final t = m.mtype.isEmpty ? '其他' : m.mtype;
      out[t] = (out[t] ?? 0) + 1;
    }
    return out;
  }

  List<Entry> get ideasAdopted => ideas.where((e) => e.status == 'adopted').toList();

  String get range => '${fmtDate(from)} ～ ${fmtDate(to.subtract(const Duration(days: 1)))}';

  /// 一行概况：会议 12 场 · 决定 8 条 · 完成行动 20 项 …
  String get overview => [
    '会议 ${meetings.length} 场',
    '记录 ${entries.length} 条',
    '决定 ${decisions.length} 条',
    '完成行动 ${actionsDone.length} 项',
    '解决问题 ${questionsResolved.length} 个',
    '新想法 ${ideas.length} 个',
    if (milestonesAchieved.isNotEmpty) '成果 ${milestonesAchieved.length} 项',
  ].join(' · ');

  String toMarkdown(Notes notes) {
    final persons = {for (final p in notes.repo.persons()) p.id: p.name};
    final meetingTitle = <String, String>{};
    String src(Entry e) {
      if (e.meeting.isEmpty) return '随手记';
      return meetingTitle.putIfAbsent(e.meeting, () {
        final m = notes.repo.meeting(e.meeting);
        return m == null ? '会议' : '${fmtDate(m.startTime)} ${m.displayTitle}';
      });
    }

    String line(Entry e, {bool rationale = false, bool owner = false}) {
      final b = StringBuffer('- ${fmtDate(e.createdTime)} ${e.body.replaceAll('\n', ' ')}');
      if (owner && e.owner.isNotEmpty) b.write('（${persons[e.owner] ?? '?'}）');
      if (rationale && e.rationale.isNotEmpty) b.write(' —— 理由：${e.rationale.replaceAll('\n', ' ')}');
      b.write('　〔${src(e)}〕');
      return b.toString();
    }

    final b = StringBuffer()
      ..writeln('# $title')
      ..writeln()
      ..writeln('时间：$range${stage == null ? '' : '　阶段：${stage!.label}'}')
      ..writeln()
      ..writeln('## 概况')
      ..writeln()
      ..writeln('- $overview');
    if (meetingTypes.isNotEmpty) {
      b.writeln('- 会议类型：${meetingTypes.entries.map((e) => '${e.key} ${e.value}').join('，')}');
    }
    void section(String name, List<String> lines) {
      if (lines.isEmpty) return;
      b
        ..writeln()
        ..writeln('## $name')
        ..writeln();
      for (final l in lines) {
        b.writeln(l);
      }
    }

    section('成果与里程碑', [
      for (final e in milestonesAchieved)
        '- ${e.doneAt > 0 ? fmtDate(fromMs(e.doneAt)) : fmtDate(e.createdTime)} ${e.body.replaceAll('\n', ' ')}',
    ]);
    section('计划中的里程碑', [
      for (final e in milestonesPlanned) '- ${e.due.isEmpty ? '未定日期' : e.due} ${e.body.replaceAll('\n', ' ')}',
    ]);
    section('主要决定（附理由）', [for (final e in decisions) line(e, rationale: true)]);
    section('完成的行动', [for (final e in actionsDone) line(e, owner: true)]);
    section('解决的问题', [
      for (final e in questionsResolved)
        '${line(e)}${notes.repo.answersOf(e.id).map((a) => '\n  - 答：${a.body.replaceAll('\n', ' ')}').join()}',
    ]);
    section('新想法', [for (final e in ideas) '${line(e)}${e.status == 'adopted' ? '（已采纳）' : ''}']);
    section('交流最多的人', [
      for (final (p, n) in people.take(15)) '- ${p.name}${p.subtitle.isEmpty ? '' : '（${p.subtitle}）'}：$n 场会',
    ]);
    section('各项目的记录', [for (final (name, n) in projects.take(20)) '- $name：$n 条']);
    section('会议列表', [
      for (final m in meetings) '- ${fmtDate(m.startTime)} ${m.displayTitle}${m.mtype.isEmpty ? '' : '（${m.mtype}）'}',
    ]);
    return b.toString();
  }
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// 汇总 [from]（含）到 [to]（不含）之间的内容；[projectIds] 非空时只算这些项目（含下级）。
PeriodReport buildReport(
  Notes notes,
  DateTime from,
  DateTime to, {
  Set<String> projectIds = const {},
  Set<String> personIds = const {},
  String title = '',
}) {
  final repo = notes.repo;
  final f = _day(from), t = _day(to);
  final scope = projectIds.isEmpty ? null : repo.withDescendants(projectIds);
  final projCache = <String, Set<String>>{};
  Set<String> projectsOf(Entry e) => projCache.putIfAbsent(
    e.id,
    () => {...repo.entryProjects(e.id), if (e.meeting.isNotEmpty) ...repo.meetingProjects(e.meeting)},
  );
  bool inProjects(Entry e) => scope == null || projectsOf(e).any(scope.contains);
  bool inPersons(Entry e) =>
      personIds.isEmpty ||
      personIds.contains(e.reporter) ||
      personIds.contains(e.speaker) ||
      personIds.contains(e.owner) ||
      repo.entryPersons(e.id).any(personIds.contains);
  bool inScope(Entry e) => inProjects(e) && inPersons(e);

  final entries = repo.entriesBetween(f, t).where((e) => e.kind != Kind.answer).where(inScope).toList();
  final completed = repo.completedBetween(f, t).where(inScope).toList();
  final meetings =
      repo
          .meetings(from: f, to: t.subtract(const Duration(days: 1)), projectIds: projectIds, limit: 5000)
          .where((m) => !m.planned)
          .where((m) => personIds.isEmpty || repo.attendees(m.id).any(personIds.contains))
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  final me = repo.me()?.id;
  final metCount = <String, int>{};
  for (final m in meetings) {
    for (final p in repo.attendees(m.id)) {
      if (p != me) metCount[p] = (metCount[p] ?? 0) + 1;
    }
  }
  final people = [
    for (final e in metCount.entries)
      if (repo.person(e.key) case final Person p) (p, e.value),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final projCount = <String, int>{};
  for (final e in entries) {
    for (final p in projectsOf(e)) {
      projCount[p] = (projCount[p] ?? 0) + 1;
    }
  }
  final projects = [for (final e in projCount.entries) (repo.projectPath(e.key), e.value)]
    ..sort((a, b) => b.$2.compareTo(a.$2));
  final planned =
      repo
          .entries(const EntryFilter(kinds: {Kind.milestone}, statuses: {'planned'}, limit: 1000))
          .where(inScope)
          .where((e) => e.due.isEmpty || (e.due.compareTo(fmtDate(f)) >= 0))
          .toList()
        ..sort((a, b) => (a.due.isEmpty ? '9' : a.due).compareTo(b.due.isEmpty ? '9' : b.due));
  final stage = notes.stageAt(t.subtract(const Duration(days: 1)));
  return PeriodReport(
    from: f,
    to: t,
    title: title.isEmpty ? '工作汇总 ${fmtDate(f)} ～ ${fmtDate(t.subtract(const Duration(days: 1)))}' : title,
    meetings: meetings,
    entries: entries,
    decisions: entries.where((e) => e.kind == Kind.decision).toList(),
    actionsDone: completed.where((e) => e.kind == Kind.action && e.status == 'done').toList(),
    questionsResolved: completed.where((e) => e.kind == Kind.question && e.status == 'resolved').toList(),
    ideas: entries.where((e) => e.kind == Kind.idea).toList(),
    milestonesAchieved: completed.where((e) => e.kind == Kind.milestone && e.status == 'achieved').toList(),
    milestonesPlanned: planned,
    people: people,
    projects: projects,
    stage: stage,
  );
}

/// 周回顾额外看的：逾期、久未回复、沉睡的想法、下周要到期的和要开的会。
class WeeklyExtras {
  WeeklyExtras({
    required this.overdue,
    required this.staleAsked,
    required this.dormantIdeas,
    required this.upcoming,
    required this.planned,
  });

  final List<Entry> overdue;
  final List<Entry> staleAsked;
  final List<Entry> dormantIdeas;
  final List<Entry> upcoming;
  final List<Meeting> planned;
}

WeeklyExtras weeklyExtras(Notes notes, {DateTime? now}) {
  final t = _day(now ?? DateTime.now());
  final repo = notes.repo;
  final next = t.add(const Duration(days: 7));
  return WeeklyExtras(
    overdue: repo.overdue(now: t),
    staleAsked: repo.staleAsked(now: t),
    dormantIdeas: repo.dormantIdeas(now: t).take(5).toList(),
    upcoming: repo.dueBetween(t, next),
    planned: repo.plannedMeetings().where((m) => m.startTime.isBefore(next.add(const Duration(days: 1)))).toList(),
  );
}

/// 常用的时间段：本周、上周、本月、今年、去年、每个职业阶段。
List<(String, DateTime, DateTime)> reportPeriods(Notes notes, {DateTime? now}) {
  final t = _day(now ?? DateTime.now());
  final monday = t.subtract(Duration(days: t.weekday - 1));
  final out = <(String, DateTime, DateTime)>[
    ('最近 7 天', t.subtract(const Duration(days: 6)), t.add(const Duration(days: 1))),
    ('本周', monday, monday.add(const Duration(days: 7))),
    ('上周', monday.subtract(const Duration(days: 7)), monday),
    ('本月', DateTime(t.year, t.month), DateTime(t.year, t.month + 1)),
    ('上个月', DateTime(t.year, t.month - 1), DateTime(t.year, t.month)),
    ('${t.year} 年', DateTime(t.year), DateTime(t.year + 1)),
    ('${t.year - 1} 年', DateTime(t.year - 1), DateTime(t.year)),
  ];
  for (final s in notes.careerStages()) {
    final from = parseDay(s.from) ?? DateTime(2000);
    final to = s.to.isEmpty ? t.add(const Duration(days: 1)) : (parseDay(s.to) ?? t).add(const Duration(days: 1));
    out.add((s.label, from, to));
  }
  return out;
}
