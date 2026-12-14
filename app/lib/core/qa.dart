import 'dart:typed_data';

import 'docx.dart';
import 'model.dart';
import 'notes.dart';
import 'rebuttal.dart' show reviewOrigin;
import 'repo.dart';
import 'util.dart';

/// 问答集里的一问：问题和它下面的答案（按时间）。
class QaItem {
  QaItem(this.question, this.answers);

  final Entry question;
  final List<Entry> answers;
}

/// 问答集：问过某人（或某个课题下）的问题和得到的答案，按提问时间排。复习导师的指导、写论文的方法和讨论部分、
/// 给新同学整理常见问题时用。[personId] 时也收那人答过的问题；[includeOpen] 时附上还没答案的问题。
/// 审稿意见有自己的回复信，不收进来；不再需要的问题也不收。
List<QaItem> qaItems(Notes notes, {String? personId, String? projectId, bool includeOpen = false}) {
  final repo = notes.repo;
  final questions = <String, Entry>{
    for (final q in repo.entries(
      EntryFilter(
        kinds: const {Kind.question},
        personIds: personId == null ? const {} : {personId},
        projectIds: projectId == null ? const {} : {projectId},
        limit: 100000,
      ),
    ))
      q.id: q,
  };
  if (personId != null) {
    for (final r in notes.store.db.select(
      "SELECT DISTINCT parent FROM entries WHERE kind = 'answer' AND speaker = ? AND deleted = 0 AND parent != ''",
      [personId],
    )) {
      final q = repo.entry(asStr(r['parent']));
      if (q == null || q.deleted || q.kind != Kind.question) continue;
      if (projectId != null && !repo.entryProjects(q.id).contains(projectId)) continue;
      questions.putIfAbsent(q.id, () => q);
    }
  }
  final out = <QaItem>[];
  for (final q in questions.values) {
    if (q.origin == reviewOrigin || q.status == 'dropped') continue;
    final answers = repo.answersOf(q.id);
    if (answers.isEmpty && !(includeOpen && q.open)) continue;
    out.add(QaItem(q, answers));
  }
  out.sort((a, b) => a.question.created.compareTo(b.question.created));
  return out;
}

String _context(Notes notes, Entry q, {String? personId, String? projectId}) {
  final repo = notes.repo;
  final parts = <String>[fmtDate(q.createdTime)];
  if (q.meeting.isNotEmpty) {
    final m = repo.meeting(q.meeting);
    if (m != null) parts.add(m.displayTitle);
  }
  // 个人问答集里只写别的人（别人问、TA 答的那些）
  final names = [
    for (final id in repo.entryPersons(q.id))
      if (id != personId) ?repo.person(id)?.name,
  ];
  if (names.isNotEmpty) parts.add('问${names.join('、')}');
  if (projectId == null) {
    final names = [for (final id in repo.entryProjects(q.id)) ?repo.project(id)?.name];
    if (names.isNotEmpty) parts.add(names.join('、'));
  }
  return parts.join(' · ');
}

String _answerHead(Notes notes, Entry a) {
  final repo = notes.repo;
  final parts = <String>[
    if (a.speaker.isNotEmpty) ?repo.person(a.speaker)?.name,
    fmtDate(a.createdTime),
    if (a.meeting.isNotEmpty) ?repo.meeting(a.meeting)?.displayTitle,
  ];
  return '答（${parts.join(' · ')}）';
}

String _month(Entry e) => '${e.createdTime.year} 年 ${e.createdTime.month} 月';

String _summary(List<QaItem> items, DateTime now) =>
    '导出于 ${fmtDate(now)} · 共 ${items.length} 个问题，有答案的 ${items.where((x) => x.answers.isNotEmpty).length} 个';

/// 问答集（Markdown）：按月分节，每问附时间、会议、问谁，下面是各次答案。
String qaMarkdown(
  Notes notes, {
  required String title,
  required List<QaItem> items,
  String? personId,
  String? projectId,
  DateTime? now,
}) {
  final b = StringBuffer('# $title\n\n${_summary(items, now ?? DateTime.now())}\n\n');
  String? month;
  for (final (i, x) in items.indexed) {
    final mo = _month(x.question);
    if (mo != month) {
      b.writeln('## $mo\n');
      month = mo;
    }
    final q = x.question.body.trim();
    final head = firstLine(q, max: 80);
    b.writeln('### ${i + 1}. $head\n');
    if (q != head) b.writeln('$q\n');
    b.writeln('*${_context(notes, x.question, personId: personId, projectId: projectId)}*\n');
    if (x.answers.isEmpty) b.writeln('（还没有答案）\n');
    for (final a in x.answers) {
      b.writeln('**${_answerHead(notes, a)}**\n');
      if (a.body.trim().isNotEmpty) b.writeln('${a.body.trim()}\n');
    }
  }
  if (items.isEmpty) b.writeln('（还没有问答）');
  return b.toString();
}

/// 问答集（Word）。
Uint8List qaDocx(
  Notes notes, {
  required String title,
  required List<QaItem> items,
  String? personId,
  String? projectId,
  DateTime? now,
}) {
  final blocks = <DocBlock>[DocHeading(title, level: 0), DocPara(_summary(items, now ?? DateTime.now()), small: true, color: '666666')];
  String? month;
  for (final (i, x) in items.indexed) {
    final mo = _month(x.question);
    if (mo != month) {
      blocks.add(DocHeading(mo));
      month = mo;
    }
    final q = x.question.body.trim();
    final head = firstLine(q, max: 80);
    blocks.add(DocHeading('${i + 1}. $head', level: 2));
    if (q != head) blocks.add(DocPara(q));
    blocks.add(DocPara(_context(notes, x.question, personId: personId, projectId: projectId), small: true, color: '666666'));
    if (x.answers.isEmpty) blocks.add(const DocPara('（还没有答案）', color: '999999'));
    for (final a in x.answers) {
      blocks.add(DocPara(_answerHead(notes, a), bold: true, color: '1F4E79'));
      if (a.body.trim().isNotEmpty) blocks.add(DocPara(a.body.trim()));
    }
  }
  if (items.isEmpty) blocks.add(const DocPara('（还没有问答）'));
  return buildDocx(blocks, title: title);
}
