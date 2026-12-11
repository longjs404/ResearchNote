import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/core/qa.dart';
import 'package:researchnote/core/quick_parse.dart';
import 'package:researchnote/core/rebuttal.dart';
import 'package:researchnote/core/repeat.dart';
import 'package:researchnote/core/util.dart';

/// 1.4 新功能：周期行动、审稿意见逐条回复、问答集导出。
void main() {
  late Directory tmp;
  late AppState app;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('rn_f14');
    app = AppState.forTest(tmp.path);
  });
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  String docxText(List<int> bytes) {
    final zip = ZipDecoder().decodeBytes(bytes);
    final doc = utf8.decode(zip.findFile('word/document.xml')!.content as List<int>);
    return doc.replaceAll(RegExp(r'<[^>]+>'), ' ');
  }

  group('周期行动', () {
    test('速记写法识别周期和第一次的日期', () {
      final fri = DateTime(2026, 12, 11); // 周五
      expect(findRepeat('每周五交周报', now: fri)?.$1, 'weekly');
      expect(fmtDate(findRepeat('每周五交周报', now: fri)!.$2), '2026-12-11');
      expect(fmtDate(findRepeat('每周一组会汇报', now: fri)!.$2), '2026-12-14');
      expect(findRepeat('每两周三和王老师讨论', now: fri)?.$1, 'biweekly');
      expect(fmtDate(findRepeat('每两周三和王老师讨论', now: fri)!.$2), '2026-12-16');
      expect(findRepeat('隔周交进展', now: fri)?.$1, 'biweekly');
      expect(findRepeat('每天背 20 个单词', now: fri)?.$1, 'daily');
      expect(fmtDate(findRepeat('每个工作日看两篇文献', now: DateTime(2026, 12, 12))!.$2), '2026-12-14');
      expect(fmtDate(findRepeat('每月5号报销', now: fri)!.$2), '2027-01-05');
      expect(fmtDate(findRepeat('每月十五日交考勤', now: fri)!.$2), '2026-12-15');
      expect(findRepeat('每月底交月报', now: fri)?.$1, 'monthend');
      expect(fmtDate(findRepeat('每月底交月报', now: fri)!.$2), '2026-12-31');
      expect(findRepeat('周五交周报', now: fri), isNull);
    });

    test('下一次的截止日：往后推一个周期，过期很久的推到今天以后', () {
      final now = DateTime(2026, 12, 11);
      expect(nextDue('weekly', '2026-12-11', now: now), '2026-12-18');
      expect(nextDue('weekly', '2026-11-20', now: now), '2026-12-11');
      expect(nextDue('weekdays', '2026-12-11', now: now), '2026-12-14');
      expect(nextDue('biweekly', '', now: now), '2026-12-25');
      expect(nextDue('monthly', '2026-01-31', now: DateTime(2026, 1, 31)), '2026-02-28');
      expect(nextDue('monthend', '2026-02-28', now: DateTime(2026, 2, 28)), '2026-03-31');
      expect(nextDue('monthend', '2026-03-31', now: DateTime(2026, 3, 31)), '2026-04-30');
      expect(repeatLabel('biweekly'), '每两周');
    });

    test('速记生成周期行动；完成后自动排下一次，重复完成不会排出两条', () {
      final p = parseQuick('行动：每周五交周报', now: DateTime(2026, 12, 11));
      expect(p.kind, Kind.action);
      expect(p.repeat, 'weekly');
      expect(p.due, '2026-12-11');
      expect(p.hint(), contains('每周重复'));

      final today = fmtDate(DateTime.now());
      final proj = app.notes.createProject(name: '博士论文');
      final id = app.notes.addQuick('行动：每周交周报给 #博士论文', now: DateTime.now());
      final e = app.repo.entry(id)!;
      expect(e.repeat, 'weekly');
      expect(e.due, today);
      expect(app.repo.entryProjects(id), [proj]);

      app.notes.setStatus(id, 'done');
      final next = app.repo.followUps(id).single;
      expect(next.kind, Kind.action);
      expect(next.open, isTrue);
      expect(next.repeat, 'weekly');
      expect(next.origin, 'repeat');
      expect(next.due, fmtDate(DateTime.now().add(const Duration(days: 7))));
      expect(app.repo.entryProjects(next.id), [proj], reason: '课题沿用');

      // 取消再完成：不会排出第二条
      app.notes.setStatus(id, 'todo');
      app.notes.setStatus(id, 'done');
      expect(app.repo.followUps(id).length, 1);
      // 下一次完成，接着往后排，ID 仍以第一次为根
      app.notes.setStatus(next.id, 'done');
      final third = app.repo.followUps(next.id).single;
      expect(third.id, startsWith('$id~'));
      expect(third.due, fmtDate(DateTime.now().add(const Duration(days: 14))));
    });
  });

  group('审稿意见逐条回复', () {
    const letter = '''Dear Dr. Long,

Thank you for submitting your manuscript. Please revise it according to the comments below.

Reviewer #1: The manuscript evaluates IMERG precipitation over the Tibetan Plateau.

1. The gauge network is sparse in the western Plateau. The authors should discuss
how this affects the evaluation.
2. Please clarify the temporal matching between IMERG and gauges.

Minor comments:
Line 45: "precipitation" is misspelled.
Line 120-125: the sentence is unclear.

Reviewer #2 (Remarks to the Author):
This is a well-written paper.
(1) The novelty is limited compared with Zhang et al. (2021).
(2) Figure 3 is hard to read.

Sincerely,
Editor''';

    test('按审稿人、分组、编号和行号拆分', () {
      final l = splitReviewComments(letter);
      expect(l.map((c) => c.reviewer).toList(), [
        'Editor',
        'Reviewer 1',
        'Reviewer 1',
        'Reviewer 1',
        'Reviewer 1',
        'Reviewer 1',
        'Reviewer 2',
        'Reviewer 2',
        'Reviewer 2',
      ]);
      expect(l[2].text, 'The gauge network is sparse in the western Plateau. The authors should discuss how this affects the evaluation.');
      expect(l[3].text, 'Please clarify the temporal matching between IMERG and gauges.');
      expect(l[4].group, 'Minor comments');
      expect(l[4].text, 'Line 45: "precipitation" is misspelled.');
      expect(l[7].text, 'The novelty is limited compared with Zhang et al. (2021).');
    });

    test('ScholarOne 格式、中文审稿意见、没有标题的意见', () {
      final s1 = splitReviewComments('''Associate Editor Comments to Author:
Please address all comments.

Reviewer(s)' Comments to Author:

Reviewer: 1

Comments to the Author
The authors present a downscaling method.

Major issues
1. The training period overlaps with the test period.
2. No comparison with BCSD.

Reviewer: 2

Comments to the Author
- The title is too long.
- Units in Table 2 are missing.
''');
      expect(s1.map((c) => '${c.reviewer}|${c.group}|${c.text}').toList(), [
        'Associate Editor||Please address all comments.',
        'Reviewer 1||The authors present a downscaling method.',
        'Reviewer 1|Major issues|The training period overlaps with the test period.',
        'Reviewer 1|Major issues|No comparison with BCSD.',
        'Reviewer 2||The title is too long.',
        'Reviewer 2||Units in Table 2 are missing.',
      ]);
      final s2 = splitReviewComments('审稿人一意见：\n1、研究区概况部分过长，建议压缩。\n2、图2的图例看不清。\n审稿人二：\n（1）方法部分缺少数据质量控制的说明。\n（2）结论应与已有研究对比。');
      expect(s2.map((c) => '${c.reviewer}|${c.text}').toList(), [
        '审稿人1|研究区概况部分过长，建议压缩。',
        '审稿人1|图2的图例看不清。',
        '审稿人2|方法部分缺少数据质量控制的说明。',
        '审稿人2|结论应与已有研究对比。',
      ]);
      final s3 = splitReviewComments('The paper is interesting.\n\nReviewer 2 raised a similar point, but the bias\ncorrection is not described.');
      expect(s3.map((c) => c.reviewer).toSet(), {'Reviewer 1'});
      expect(s3.length, 2);
      expect(s3.last.text, 'Reviewer 2 raised a similar point, but the bias correction is not described.');
      expect(reviewerHeader('Reviewer 2 raised a similar point'), isNull);
      expect(reviewerHeader('Referee #3 report:')?.number, '3');
      expect(reviewGroupHeader('Specific comments:'), 'Specific comments');
      expect(parseReviewJson({
        'items': [
          {'reviewer': 'Reviewer 1', 'group': '', 'text': 'Clarify.'},
          {'reviewer': '', 'text': ''},
        ],
      }).single.text, 'Clarify.');
    });

    test('存入、写回复、定稿、加修改任务、导出回复信；进度和第二轮', () {
      final paper = app.notes.createProject(name: 'IMERG evaluation over the Tibetan Plateau', kind: 'paper', status: 'review');
      final rb = Rebuttal(app.notes, paper);
      final ids = rb.importComments(splitReviewComments(letter), round: 1);
      expect(ids.length, 9);
      final items = rb.items(round: 1);
      expect(items.map((x) => x.label).toList(), ['E.1', '1.1', '1.2', '1.3', '1.4', '1.5', '2.1', '2.2', '2.3']);
      expect(items.first.key.reviewer, 'Editor');
      expect(items[4].key.group, 'Minor comments');
      final c = items[1].comment;
      expect(c.kind, Kind.question);
      expect(c.origin, reviewOrigin);
      expect(c.tags, contains(reviewTag));
      expect(app.repo.entryProjects(c.id), [paper]);
      expect(rb.progress(round: 1), (total: 9, done: 0, drafted: 0, open: 9));
      expect(openReviewCount(app.repo, paper), 9);

      rb.setResponse(items[3].comment.id, response: 'We added the matching rule.', changes: 'Section 2.2, lines 130-136.');
      rb.setStatus(items[3].comment.id, 'resolved');
      rb.setResponse(items[4].comment.id, response: '已改为 precipitation。');
      rb.setStatus(items[0].comment.id, 'dropped');
      final after = rb.items(round: 1);
      expect(after[3].finished, isTrue);
      expect(after[3].changes, 'Section 2.2, lines 130-136.');
      expect(after[4].statusLabel, '已起草');
      expect(after[0].skipped, isTrue);
      expect(rb.progress(round: 1), (total: 8, done: 1, drafted: 1, open: 6));

      // 改回复不新建答案；清空后退回待回复
      rb.setResponse(items[4].comment.id, response: 'Corrected.');
      expect(app.repo.answersOf(items[4].comment.id).length, 1);
      expect(app.repo.answersOf(items[4].comment.id).single.body, 'Corrected.');
      rb.setResponse(items[4].comment.id, response: '', changes: '');
      expect(app.repo.answersOf(items[4].comment.id), isEmpty);
      expect(app.repo.entry(items[4].comment.id)!.status, 'open');

      final task = rb.addTask(items[2].comment.id, '补西部站点稀疏的讨论', due: '2026-12-31');
      expect(rb.tasksOf(items[2].comment.id).single.id, task);
      expect(app.repo.entryProjects(task), [paper]);

      final md = rb.letterMarkdown(round: 1);
      expect(md, startsWith('# Response to Reviewers'));
      expect(md, contains('## Reviewer 1'));
      expect(md, contains('### Minor comments'));
      expect(md, contains('**Comment 1.3**'));
      expect(md, contains('> Please clarify the temporal matching between IMERG and gauges.'));
      expect(md, contains('We added the matching rule.'));
      expect(md, contains('Section 2.2, lines 130-136.'));
      expect(md, contains('[Response pending]'));
      expect(md, isNot(contains('Comment E.1')), reason: '不单独回复的不进回复信');
      final zh = rb.letterMarkdown(round: 1, chinese: true);
      expect(zh, startsWith('# 审稿意见回复'));
      expect(zh, contains('**意见 1.3**'));
      final docx = docxText(rb.letterDocx(round: 1));
      expect(docx, contains('Response to Reviewers'));
      expect(docx, contains('We added the matching rule.'));

      // 第二轮：编号从头开始，回复信只列这一轮
      rb.importComments(const [ReviewComment('Reviewer 1', 'The revision addresses my comments.')], round: 2);
      expect(rb.rounds(), [1, 2]);
      expect(rb.latestRound, 2);
      expect(rb.items(round: 2).single.label, '1.1');
      final md2 = rb.letterMarkdown();
      expect(md2, contains('Revision round 2'));
      expect(md2, isNot(contains('temporal matching')));
    });
  });

  group('问答集', () {
    test('问某人的和 TA 答过的问题，按时间排；可附上没答案的；审稿意见不收', () {
      final wang = app.notes.createPerson(name: '王老师');
      final li = app.notes.createPerson(name: '李师兄');
      final proj = app.notes.createProject(name: '冬季基流');
      final m = app.notes.createMeeting(title: '第 12 次组会', mtype: '组会');
      final q1 = app.notes.addEntry(kind: Kind.question, body: '基流分割用哪种滤波？', persons: {wang}, projects: {proj}, meeting: m);
      app.notes.addAnswer(q1, '用 Lyne-Hollick 数字滤波，参数 0.925', speaker: wang, meeting: m);
      final q2 = app.notes.addEntry(kind: Kind.question, body: '冻土数据从哪里下载？', persons: {li});
      app.notes.addAnswer(q2, '国家青藏高原数据中心', speaker: wang);
      app.notes.addEntry(kind: Kind.question, body: '要不要加同位素数据？', persons: {wang}, projects: {proj});
      final dropped = app.notes.addEntry(kind: Kind.question, body: '已经不用问的', persons: {wang});
      app.notes.setStatus(dropped, 'dropped');
      Rebuttal(app.notes, proj).importComments(const [ReviewComment('Reviewer 1', 'Why this filter?')], round: 1);

      final mine = qaItems(app.notes, personId: wang);
      expect(mine.map((x) => x.question.body).toList(), ['基流分割用哪种滤波？', '冻土数据从哪里下载？']);
      final withOpen = qaItems(app.notes, personId: wang, includeOpen: true);
      expect(withOpen.length, 3);
      expect(withOpen.last.answers, isEmpty);
      final byProject = qaItems(app.notes, projectId: proj, includeOpen: true);
      expect(byProject.map((x) => x.question.body).toList(), ['基流分割用哪种滤波？', '要不要加同位素数据？']);

      final md = qaMarkdown(app.notes, title: '王老师 问答集', items: withOpen, personId: wang);
      expect(md, startsWith('# 王老师 问答集'));
      expect(md, contains('### 1. 基流分割用哪种滤波？'));
      expect(md, contains('**答（王老师 · '));
      expect(md, contains('第 12 次组会'));
      expect(md, contains('用 Lyne-Hollick 数字滤波，参数 0.925'));
      expect(md, contains('（还没有答案）'));
      expect(md, contains('问李师兄'), reason: '个人问答集里写出问的是谁（别人问、TA 答的）');
      final docx = docxText(qaDocx(app.notes, title: '冬季基流 问答集', items: byProject, projectId: proj));
      expect(docx, contains('冬季基流 问答集'));
      expect(docx, contains('Lyne-Hollick'));
    });
  });
}
