import 'dart:convert';

import 'model.dart';
import 'notes.dart';
import 'util.dart';

/// 日历事件：有 [allDay]（yyyy-MM-dd）的是全天事件（截止日），否则用 [start]～[end]（会议）。
class IcsEvent {
  const IcsEvent({
    required this.uid,
    required this.title,
    this.description = '',
    this.location = '',
    this.start,
    this.end,
    this.allDay = '',
    this.alarmMinutes = 0,
  });

  final String uid;
  final String title;
  final String description;
  final String location;
  final DateTime? start;
  final DateTime? end;
  final String allDay;

  /// 提前多少分钟提醒（全天事件：当天 9 点提醒）；0 = 不提醒。
  final int alarmMinutes;
}

String _esc(String s) =>
    s.replaceAll(r'\', r'\\').replaceAll(';', r'\;').replaceAll(',', r'\,').replaceAll(RegExp(r'\r?\n'), r'\n');

String _utc(DateTime d) {
  final u = d.toUtc();
  return '${u.year.toString().padLeft(4, '0')}${two(u.month)}${two(u.day)}T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

String _date(String key) => key.replaceAll('-', '');

/// 按 RFC 5545 每行不超过 75 字节折行（不截断多字节字符）。
String _fold(String line) {
  final bytes = utf8.encode(line);
  if (bytes.length <= 75) return line;
  final out = StringBuffer();
  var cur = StringBuffer();
  var curLen = 0;
  var limit = 75;
  for (final r in line.runes) {
    final ch = String.fromCharCode(r);
    final n = utf8.encode(ch).length;
    if (curLen + n > limit) {
      out.write('$cur\r\n ');
      cur = StringBuffer();
      curLen = 0;
      limit = 74; // 续行开头有一个空格
    }
    cur.write(ch);
    curLen += n;
  }
  out.write(cur);
  return out.toString();
}

String buildIcs(List<IcsEvent> events, {String name = 'ResearchNote', DateTime? now}) {
  final stamp = _utc(now ?? DateTime.now());
  final lines = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//longjs//ResearchNote//ZH',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${_esc(name)}',
  ];
  for (final e in events) {
    lines.addAll([
      'BEGIN:VEVENT',
      'UID:${e.uid}@researchnote',
      'DTSTAMP:$stamp',
      if (e.allDay.isNotEmpty) ...[
        'DTSTART;VALUE=DATE:${_date(e.allDay)}',
        'DTEND;VALUE=DATE:${_date(fmtDate((parseDay(e.allDay) ?? DateTime.now()).add(const Duration(days: 1))))}',
      ] else ...[
        'DTSTART:${_utc(e.start ?? DateTime.now())}',
        'DTEND:${_utc(e.end ?? (e.start ?? DateTime.now()).add(const Duration(hours: 1)))}',
      ],
      'SUMMARY:${_esc(e.title)}',
      if (e.description.isNotEmpty) 'DESCRIPTION:${_esc(e.description)}',
      if (e.location.isNotEmpty) 'LOCATION:${_esc(e.location)}',
      if (e.alarmMinutes > 0 || e.allDay.isNotEmpty) ...[
        'BEGIN:VALARM',
        'ACTION:DISPLAY',
        'DESCRIPTION:${_esc(e.title)}',
        e.allDay.isNotEmpty ? 'TRIGGER:PT9H' : 'TRIGGER:-PT${e.alarmMinutes}M',
        'END:VALARM',
      ],
      'END:VEVENT',
    ]);
  }
  lines.add('END:VCALENDAR');
  return '${lines.map(_fold).join('\r\n')}\r\n';
}

/// 未完成行动、计划中的成果（有截止日的）和计划中、今后的会议 → 日历事件。
List<IcsEvent> calendarEvents(Notes notes, {DateTime? now, bool includePast = false}) {
  final repo = notes.repo;
  final t = now ?? DateTime.now();
  final persons = {for (final p in repo.persons()) p.id: p.name};
  final out = <IcsEvent>[];
  for (final e in repo.dueBetween(
    includePast ? DateTime(2000) : t.subtract(const Duration(days: 30)),
    DateTime(t.year + 5),
  )) {
    final who = e.owner.isEmpty ? '' : '（${persons[e.owner] ?? ''}）';
    out.add(
      IcsEvent(
        uid: 'due-${e.id}',
        title: '${e.kind == Kind.milestone ? '成果' : '截止'}：${firstLine(e.body, max: 60)}$who',
        description: e.body,
        allDay: e.due,
      ),
    );
  }
  final meetings = [...repo.plannedMeetings(), ...repo.meetings(from: t, limit: 200).where((m) => !m.planned)];
  final seen = <String>{};
  for (final m in meetings) {
    if (seen.add(m.id)) out.add(meetingEvent(notes, m, persons: persons));
  }
  return out;
}

IcsEvent meetingEvent(Notes notes, Meeting m, {Map<String, String>? persons}) {
  final repo = notes.repo;
  final names = persons ?? {for (final p in repo.persons()) p.id: p.name};
  final att = repo.attendees(m.id).map((id) => names[id] ?? '').where((s) => s.isNotEmpty).join('、');
  final agenda = repo
      .agenda(m.id)
      .map((id) => repo.entry(id))
      .whereType<Entry>()
      .map((e) => '· ${firstLine(e.body, max: 80)}')
      .join('\n');
  return IcsEvent(
    uid: 'meeting-${m.id}',
    title: m.displayTitle,
    description: [if (att.isNotEmpty) '参会：$att', if (agenda.isNotEmpty) '议程：\n$agenda'].join('\n'),
    location: m.location,
    start: m.startTime,
    end: m.ends > m.start ? fromMs(m.ends) : m.startTime.add(const Duration(hours: 1)),
    alarmMinutes: 15,
  );
}

/// 单个会议 → .ics（加入系统日历）。
String meetingIcs(Notes notes, Meeting m) => buildIcs([meetingEvent(notes, m)], name: m.displayTitle);
