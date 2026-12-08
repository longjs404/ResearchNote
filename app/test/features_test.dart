import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:researchnote/core/db.dart';
import 'package:researchnote/core/docx.dart';
import 'package:researchnote/core/gantt.dart';
import 'package:researchnote/core/health.dart';
import 'package:researchnote/core/history.dart';
import 'package:researchnote/core/ics.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/core/notes.dart';
import 'package:researchnote/core/papers.dart';
import 'package:researchnote/core/quick_parse.dart';
import 'package:researchnote/core/report.dart';
import 'package:researchnote/core/repo.dart';
import 'package:researchnote/core/store.dart';
import 'package:researchnote/core/util.dart';

class Dev {
  Dev({DateTime? at}) : clock = ManualClock(at ?? DateTime(2026, 12, 7, 9)) {
    // 2026-12-07 是周一
    store = NoteStore(AppDatabase.memory(), deviceId: 'dev1', clock: clock);
    notes = Notes(store)..ensureMe();
  }

  final ManualClock clock;
  late final NoteStore store;
  late final Notes notes;

  Repo get repo => notes.repo;
}

void main() {
  final mon = DateTime(2026, 12, 7, 10); // 周一

  group('速记约定写法', () {
    test('前缀定类型', () {
      expect(parseQuick('? 雨量站日累计用哪个时区').kind, Kind.question);
      expect(parseQuick('？雨量站日累计用哪个时区').body, '雨量站日累计用哪个时区');
      expect(parseQuick('问：日界怎么定').kind, Kind.question);
      expect(parseQuick('！暂不调整模型参数').kind, Kind.decision);
      expect(parseQuick('> 周五前确认观测日界').kind, Kind.action);
      expect(parseQuick('[ ] 补跑实验').kind, Kind.action);
      expect(parseQuick('TODO 整理数据').body, '整理数据');
      expect(parseQuick('* 用可微分模型做冻土').kind, Kind.idea);
      expect(parseQuick('成果：论文投稿 Nature Water').kind, Kind.milestone);
      expect(parseQuick('普通一句话').kind, isNull);
      expect(parseQuick('?').kind, isNull); // 只有符号不算
    });

    test('决定的理由分开', () {
      final p = parseQuick('决定：暂不调整模型参数，因为验证期太短');
      expect(p.kind, Kind.decision);
      expect(p.body, '暂不调整模型参数');
      expect(p.rationale, '验证期太短');
      final q = parseQuick('! 改用 ERA5-Land 理由：分辨率更高');
      expect(q.body, '改用 ERA5-Land');
      expect(q.rationale, '分辨率更高');
    });

    test('中文截止日', () {
      String due(String s) => parseQuick(s, now: mon).due;
      expect(due('周五前确认观测日界'), '2026-12-11');
      expect(due('下周三交初稿'), '2026-12-16');
      expect(due('本周日前'), '2026-12-13');
      expect(due('明天发邮件'), '2026-12-08');
      expect(due('后天'), '2026-12-09');
      expect(due('12月20日提交'), '2026-12-20');
      expect(due('1月10日前'), '2027-01-10'); // 已过两个月以上算明年
      expect(due('2027-03-01 截止'), '2027-03-01');
      expect(due('3天后回复'), '2026-12-10');
      expect(due('两周内完成'), '2026-12-21');
      expect(due('月底前'), '2026-12-31');
      expect(due('15号前'), '2026-12-15');
      expect(due('去3号楼开会'), ''); // “3号楼”不是日期
      expect(due('完成 1/2 的数据'), '');
      expect(due('12/18前交'), '2026-12-18');
      expect(due('年底'), '2026-12-31');
      expect(parseQuick('周五前确认', now: mon).dueText, '周五前');
      expect(cnNumber('十五'), 15);
      expect(cnNumber('二十'), 20);
      expect(cnNumber('三'), 3);
    });

    test('批量粘贴', () {
      final lines = parseBatch('- ? 日界用北京时间吗\n答：用 UTC+8\n2. > @林老师 周五前给数据\n\n普通记录', now: mon);
      expect(lines.length, 3);
      expect(lines[0].parse.kind, Kind.question);
      expect(lines[0].answers, ['用 UTC+8']);
      expect(lines[1].parse.kind, Kind.action);
      expect(lines[1].parse.due, '2026-12-11');
      expect(lines[2].parse.kind, isNull);
    });

    test('相似度', () {
      expect(textSimilarity('雨量站日累计采用哪个时区', '雨量站日累计用哪个时区？'), greaterThan(0.5));
      expect(textSimilarity('雨量站日累计采用哪个时区', '下周组会讲什么'), lessThan(0.2));
    });
  });

  group('业务操作', () {
    test('addQuick：类型、截止、负责人、理由', () {
      final d = Dev(at: mon);
      final lin = d.notes.createPerson(name: '林老师');
      final a = d.repo.entry(d.notes.addQuick('> @林老师 周五前给观测数据'))!;
      expect(a.kind, Kind.action);
      expect(a.owner, lin);
      expect(a.due, '2026-12-11');
      expect(a.filed, isTrue);
      final dec = d.repo.entry(d.notes.addQuick('! 暂不调参，因为样本太少'))!;
      expect(dec.rationale, '样本太少');
      final idea = d.repo.entry(d.notes.addQuick('普通一句', kind: Kind.idea))!;
      expect(idea.kind, Kind.idea);
      expect(idea.filed, isFalse); // 进收件箱
    });

    test('决定调整链', () {
      final d = Dev();
      final p = d.notes.createProject(name: '降水');
      final old = d.notes.addEntry(kind: Kind.decision, body: '用 CMFD', projects: {p});
      d.clock.advance(const Duration(days: 30));
      final v2 = d.notes.reviseDecision(old, body: '改用 ERA5-Land', rationale: '覆盖青藏高原西部');
      expect(d.repo.entry(old)!.status, 'revised');
      expect(d.repo.entry(v2)!.supersedes, old);
      expect(d.repo.entryProjects(v2), [p]);
      expect(d.repo.supersededBy(old)!.id, v2);
      expect(d.repo.decisionChain(old).map((e) => e.id), [old, v2]);
      expect(d.repo.decisionChain(v2).map((e) => e.id), [old, v2]);
    });

    test('合并重复问题、合并人物、标签改名', () {
      final d = Dev();
      final a = d.notes.createPerson(name: '林老师');
      final b = d.notes.createPerson(name: '林XX', role: '合作者');
      final q1 = d.notes.addEntry(kind: Kind.question, body: '日界用哪个时区', persons: {a}, tags: '时区');
      final q2 = d.notes.addEntry(kind: Kind.question, body: '日累计用哪个时区', persons: {b}, tags: '观测');
      d.notes.addAnswer(q2, '北京时间', resolve: false);
      expect(d.notes.similarOpenQuestions('日界用哪个时区呢', exclude: q1).first.$1.id, q2);
      d.notes.mergeEntries(q1, q2);
      expect(d.repo.entry(q2)!.deleted, isTrue);
      expect(d.repo.answersOf(q1).length, 1);
      expect(d.repo.entryPersons(q1).toSet(), {a, b});
      expect(d.repo.entry(q1)!.tagList.toSet(), {'时区', '观测'});

      final m = d.notes.createMeeting(attendees: {b});
      final act = d.notes.addEntry(kind: Kind.action, body: '给数据', owner: b);
      d.notes.mergePersons(a, b);
      expect(d.repo.person(b)!.raw['deleted'], 1);
      expect(d.repo.attendees(m), [a]);
      expect(d.repo.entry(act)!.owner, a);
      expect(d.repo.person(a)!.aliasList, contains('林XX'));
      expect(d.repo.person(a)!.role, '合作者');

      expect(d.notes.tagCounts()['时区'], 1);
      expect(d.notes.renameTag('时区', '日界'), 1);
      expect(d.repo.entry(q1)!.tagList, contains('日界'));
    });

    test('文献：DOI 去重、自动关联、讨论列表', () {
      final d = Dev();
      final p1 = d.notes.addPaper({'doi': 'https://doi.org/10.1029/2023EF003000', 'title': 'Runoff post-processing'});
      final p2 = d.notes.addPaper({'doi': '10.1029/2023ef003000', 'year': 2024, 'authors': 'Junshui Long; Lei Wang'});
      expect(p2, p1);
      expect(d.repo.paper(p1)!.year, 2024);
      expect(d.repo.paper(p1)!.short, 'Long 等 2024');
      final e = d.notes.addEntry(kind: Kind.note, body: '讨论 10.1029/2023EF003000 的方法。');
      expect(d.notes.linkDoisIn(e, d.repo.entry(e)!.body), [p1]); // 已有的文献直接关联，不新建
      expect(d.notes.linkDoisIn(e, d.repo.entry(e)!.body), isEmpty); // 不重复关联
      expect(d.repo.papers().length, 1);
      final e2 = d.notes.addEntry(kind: Kind.idea, body: '另一篇 10.5194/hess-27-1-2023');
      final linked = d.notes.linkDoisIn(e2, d.repo.entry(e2)!.body);
      expect(linked.length, 1);
      expect(d.repo.paper(linked.first)!.doi, '10.5194/hess-27-1-2023');
      expect(d.repo.entriesOfPaper(p1).map((x) => x.id), [e]);
      final json = jsonDecode(litDeskExport(d.notes)) as Map;
      expect((json['papers'] as List).length, 2);
    });

    test('大模型隐私：人物设了不发给 AI，相关记录都排除', () {
      final d = Dev();
      final p = d.notes.createPerson(name: '评审');
      final e1 = d.notes.addEntry(kind: Kind.note, body: '@评审 的意见很尖锐');
      final e2 = d.notes.addEntry(kind: Kind.note, body: '普通记录');
      d.notes.updatePerson(p, {'noai': true});
      final ok = d.notes.aiFilter([d.repo.entry(e1)!, d.repo.entry(e2)!]).map((e) => e.id);
      expect(ok, [e2]);
    });

    test('录音与转写搜索', () {
      final d = Dev();
      final m = d.notes.createMeeting(title: '组会');
      final r = d.notes.createRecording(meeting: m);
      expect(d.repo.untranscribed(), isEmpty); // 还没音频
      d.notes.finishRecording(r, att: 'att1', durationMs: 60000);
      expect(d.repo.untranscribed().map((x) => x.id), [r]);
      d.notes.setTranscript(r, const [TranscriptLine(0, 3000, '日界用北京时间', speaker: '说话人1')], asr: 'test');
      expect(d.repo.recording(r)!.transcript.first.speaker, '说话人1');
      expect(d.repo.searchTranscripts('北京时间').length, 1);
      expect(d.repo.untranscribed(), isEmpty);
    });

    test('职业阶段与报告', () {
      final d = Dev(at: DateTime(2026, 3, 1, 9));
      d.notes.setCareerStages(const [
        CareerStage(id: 's1', name: '博士', org: '青藏所', from: '2022-09-01', to: '2027-06-30'),
        CareerStage(id: 's2', name: '博后', org: 'Utrecht', from: '2027-09-01'),
      ]);
      expect(d.notes.stageAt(DateTime(2026, 5, 1))!.name, '博士');
      expect(d.notes.stageAt(DateTime(2028, 1, 1))!.name, '博后');
      expect(d.notes.stageAt(DateTime(2027, 8, 1)), isNull);
      final lin = d.notes.createPerson(name: '王老师');
      final proj = d.notes.createProject(name: '冻土');
      final m = d.notes.createMeeting(title: '一对一', mtype: '一对一', attendees: {lin}, projects: {proj});
      d.notes.addEntry(kind: Kind.decision, body: '先做黄河源', meeting: m, rationale: '数据最全');
      final a = d.notes.addEntry(kind: Kind.action, body: '跑模型', meeting: m);
      final ms = d.notes.addEntry(kind: Kind.milestone, body: '论文投稿', projects: {proj});
      d.clock.advance(const Duration(days: 10));
      d.notes.setStatus(a, 'done');
      d.notes.setStatus(ms, 'achieved');
      final r = buildReport(d.notes, DateTime(2026, 1, 1), DateTime(2027, 1, 1), title: '2026 年度');
      expect(r.meetings.length, 1);
      expect(r.decisions.length, 1);
      expect(r.actionsDone.length, 1);
      expect(r.milestonesAchieved.length, 1);
      expect(r.people.first.$1.name, '王老师');
      expect(r.projects.first.$1, '冻土');
      final md = r.toMarkdown(d.notes);
      expect(md, contains('先做黄河源 —— 理由：数据最全'));
      expect(md, contains('论文投稿'));
      expect(r.stage!.name, '博士');
      final other = buildReport(d.notes, DateTime(2026, 1, 1), DateTime(2027, 1, 1), projectIds: {'nope'});
      expect(other.entries, isEmpty);
    });

    test('跟进：逾期、到期、等别人、联系频率、沉睡想法、计划中的会议', () {
      final d = Dev(at: mon);
      final me = d.notes.meId;
      final lin = d.notes.createPerson(name: '林老师');
      d.notes.updatePerson(lin, {'cadence': 14});
      d.notes.addEntry(kind: Kind.action, body: '逾期的', due: '2026-12-01', owner: me);
      d.notes.addEntry(kind: Kind.action, body: '周五的', due: '2026-12-11', owner: lin);
      d.notes.addEntry(kind: Kind.idea, body: '老想法');
      final planned = d.notes.createMeeting(
        title: '下周一对一',
        start: DateTime(2026, 12, 14, 10),
        attendees: {lin},
        planned: true,
      );
      expect(d.repo.overdue(now: mon).length, 1);
      expect(d.repo.dueBetween(mon, mon.add(const Duration(days: 7))).length, 1);
      expect(d.repo.waitingOnOthers(me).length, 1);
      expect(d.repo.cadenceDue(now: mon).map((x) => x.$1.id), [lin]); // 计划中的会议不算见过
      expect(d.repo.plannedMeetings().map((m) => m.id), [planned]);
      expect(d.repo.dormantIdeas(now: mon.add(const Duration(days: 40))).length, 1);
      d.notes.startPlannedMeeting(planned);
      expect(d.repo.meeting(planned)!.live, isTrue);
      expect(d.repo.cadenceDue(now: mon), isEmpty);
      final ics = buildIcs(calendarEvents(d.notes, now: mon), now: mon);
      expect(ics, contains('BEGIN:VCALENDAR'));
      expect(ics, contains('DTSTART;VALUE=DATE:20261211'));
      expect(ics.split('\r\n').every((l) => utf8.encode(l).length <= 75), isTrue);
    });
  });

  group('导入导出与维护', () {
    test('RIS、BibTeX、EndNote XML、Crossref', () {
      final ris = parseRis(
        'TY  - JOUR\nAU  - Immerzeel, W. W.\nAU  - Lutz, A.\nTI  - Importance and vulnerability\n  of the world water towers\n'
        'PY  - 2020\nJO  - Nature\nDO  - 10.1038/s41586-019-1822-y\nID  - 42\nKW  - water towers\nER  - \n',
      );
      expect(ris.single['title'], 'Importance and vulnerability of the world water towers');
      expect(ris.single['authors'], 'Immerzeel, W. W.; Lutz, A.');
      expect(ris.single['year'], 2020);
      expect(ris.single['endnote'], '42');
      expect(ris.single['tags'], 'water_towers');
      final bib = parseBibtex(
        '@article{long2024,\n  title={Machine learning {post-processing}},\n  author={Long, Junshui and Wang, Lei},\n'
        '  journal={Earth\'s Future}, year=2024, doi={10.1029/2023EF003000}\n}',
      );
      expect(bib.single['citekey'], 'long2024');
      expect(bib.single['title'], 'Machine learning post-processing');
      expect(bib.single['authors'], 'Long, Junshui; Wang, Lei');
      final xml = parseEndNoteXml(
        '<xml><records><record><rec-number>7</rec-number><contributors><authors><author><style>Yao, T.</style></author>'
        '</authors></contributors><titles><title><style>Third Pole</style></title><secondary-title>Nature Climate Change</secondary-title></titles>'
        '<dates><year><style>2012</style></year></dates><electronic-resource-num><style>10.1038/nclimate1580</style></electronic-resource-num>'
        '</record></records></xml>',
      );
      expect(xml.single['endnote'], '7');
      expect(xml.single['venue'], 'Nature Climate Change');
      expect(parsePapers('10.1038/nclimate1580\n10.5194/hess-27-1-2023').length, 2);
      final cr = parseCrossref({
        'message': {
          'title': ['A title'],
          'author': [
            {'given': 'Walter', 'family': 'Immerzeel'},
          ],
          'container-title': ['Science'],
          'issued': {
            'date-parts': [
              [2010, 6],
            ],
          },
          'DOI': '10.1126/science.1183188',
          'abstract': '<jats:p>Water towers</jats:p>',
        },
      });
      expect(cr['year'], 2010);
      expect(cr['authors'], 'Walter Immerzeel');
      expect(cr['abstract'], 'Water towers');
    });

    test('Word 文档是合法的压缩包', () {
      final bytes = buildDocx(const [
        DocHeading('组会纪要', level: 0),
        DocPara('时间：2026-12-07'),
        DocPara('决定 & 理由 <重要>', bullet: true),
        DocTable([
          ['负责人', '事项'],
          ['我', '跑模型'],
        ]),
      ]);
      final a = ZipDecoder().decodeBytes(bytes);
      final doc = utf8.decode(a.findFile('word/document.xml')!.content as List<int>);
      expect(doc, contains('组会纪要'));
      expect(doc, contains('&amp; 理由 &lt;重要&gt;'));
      expect(a.findFile('word/styles.xml'), isNotNull);
    });

    test('历史版本与数据体检', () {
      final d = Dev();
      final p = d.notes.createPerson(name: '林老师');
      final e = d.notes.addEntry(kind: Kind.question, body: '原文');
      d.clock.advance(const Duration(minutes: 5));
      d.notes.updateBody(e, '改过的 @林老师');
      d.notes.setStatus(e, 'asked');
      final h = entityHistory(d.notes, ET.entry, e);
      expect(h.first.changes.any((c) => c.$1 == '状态' && c.$2 == '已问待答'), isTrue);
      expect(h.any((i) => i.changes.any((c) => c.$1 == '关联人物' && c.$2 == '林老师')), isTrue);
      expect(h.last.changes.any((c) => c.$1 == '正文' && c.$2 == '原文'), isTrue);

      final m = d.notes.createMeeting(title: '要删的会');
      d.notes.addEntry(kind: Kind.note, body: '会上记的', meeting: m, persons: {p});
      d.notes.deleteMeeting(m);
      final report = checkHealth(d.notes, hasBlob: (_) => true);
      expect(report.issues.any((i) => i.title == '所在会议已删除的记录'), isTrue);
      expect(fixHealth(d.notes), greaterThan(0));
      expect(checkHealth(d.notes, hasBlob: (_) => true).issues.where((i) => i.fixable), isEmpty);
    });
  });

  group('1.2：按人汇报、系列、转来、日志、甘特', () {
    test('按人汇报：顺序、下一位、上次汇报、汇报记录、报告按人筛选', () {
      final d = Dev(at: mon);
      final li = d.notes.createPerson(name: '小李', role: '学生');
      final wang = d.notes.createPerson(name: '小王', role: '学生');
      final m1 = d.notes.createMeeting(title: '组会', attendees: {li, wang});
      d.notes.addReporter(m1, li);
      d.notes.addEntry(
        kind: Kind.note,
        body: '跑完了 ERA5 对比',
        meeting: m1,
        section: 'rb_progress',
        extra: {'reporter': li},
      );
      d.notes.addEntry(kind: Kind.question, body: '日界怎么统一', meeting: m1, section: 'rb_doubt', extra: {'reporter': li});
      expect(d.notes.nextReporter(m1, li), wang); // 名单走完，从没汇报的参会人里取
      d.notes.addReporter(m1, wang);
      expect(d.repo.meeting(m1)!.reporters, [li, wang]);
      expect(d.notes.nextReporter(m1, wang), isNull);
      d.clock.advance(const Duration(days: 7));
      final m2 = d.notes.createMeeting(title: '组会', attendees: {li});
      final last = d.repo.lastReport(li, exceptMeeting: m2)!;
      expect(last.$1.id, m1);
      expect(last.$2.length, 2);
      expect(d.repo.reportsOf(li).length, 2);
      expect(d.repo.meeting(m1)!.reportBoxes.first.name, '进展');
      final r = buildReport(d.notes, DateTime(2026, 12, 1), DateTime(2027, 1, 1), personIds: {wang});
      expect(r.entries, isEmpty);
      expect(buildReport(d.notes, DateTime(2026, 12, 1), DateTime(2027, 1, 1), personIds: {li}).entries.length, 2);
    });

    test('由…转来：问题 → 决定 → 行动，两头都能看到', () {
      final d = Dev();
      final p = d.notes.createProject(name: '降水');
      final q = d.notes.addEntry(kind: Kind.question, body: '用哪套再分析', projects: {p});
      final dec = d.notes.derive(q, Kind.decision, '用 ERA5-Land', rationale: '分辨率高');
      final act = d.notes.derive(dec, Kind.action, '下载 2000-2020 数据', due: '2026-12-20');
      expect(d.repo.derivedFrom(dec).single.id, q);
      expect(d.repo.followUps(q).single.id, dec);
      expect(d.repo.followUps(dec).single.id, act);
      expect(d.repo.entryProjects(act), [p]);
    });

    test('每日日志：每天一条，两台设备写同一条', () {
      final d = Dev(at: mon);
      d.notes.setDailyNote(mon, '跑了三组实验');
      d.notes.setDailyNote(mon, '跑了三组实验，第二组发散');
      expect(d.repo.dailyNote(mon)!.body, '跑了三组实验，第二组发散');
      expect(d.repo.dailyNotes().length, 1);
      d.notes.setDailyNote(mon.subtract(const Duration(days: 3)), '补记：读了两篇文献');
      expect(d.repo.dailyNote(mon.subtract(const Duration(days: 3)))!.createdTime.day, 4);
      final (ms, created, _) = d.repo.dayActivity(mon);
      expect(ms, isEmpty);
      expect(created.where((e) => e.origin == 'daily'), isEmpty); // 日志本身不算在“记下的”里
    });

    test('会议系列：每两周一次，轮流汇报接着上次往下排', () {
      final d = Dev(at: mon); // 2026-12-07 周一
      final a = d.notes.createPerson(name: 'A'),
          b = d.notes.createPerson(name: 'B'),
          c = d.notes.createPerson(name: 'C');
      const s0 = MeetingSeries(id: 's1', name: '课题组组会', weekday: 2, time: '14:30', everyWeeks: 2, anchor: '2026-12-08');
      d.notes.saveSeries(s0.copyWith(rotation: [a, b, c], perMeeting: 2, attendees: [a, b, c]));
      final s = d.notes.seriesById('s1')!;
      expect(s.nextAfter(mon), DateTime(2026, 12, 8, 14, 30));
      expect(s.nextAfter(DateTime(2026, 12, 8, 15)), DateTime(2026, 12, 22, 14, 30));
      final ids = d.notes.planSeries('s1', count: 3);
      expect(ids.length, 3);
      final ms = ids.map(d.repo.meeting).whereType<Meeting>().toList();
      expect(ms.map((m) => fmtDate(m.startTime)), ['2026-12-08', '2026-12-22', '2027-01-05']);
      expect(ms.every((m) => m.planned && m.series == 's1'), isTrue);
      expect(ms[0].reporters, [a, b]);
      expect(ms[1].reporters, [c, a]);
      expect(ms[2].reporters, [b, c]);
      expect(d.notes.planSeries('s1', count: 3), isEmpty); // 已经排够了
      expect(d.repo.attendees(ms[0].id).toSet(), {a, b, c});
    });

    test('论文进度、甘特图数据', () {
      final d = Dev(at: mon);
      final proj = d.notes.createProject(name: '冻土模型');
      d.notes.updateProject(proj, {'start_date': '2026-09-01', 'end_date': '2027-06-30'});
      final ms = d.notes.createProject(name: '冻土论文', kind: 'paper', parent: proj);
      expect(d.repo.project(ms)!.statusLabel, '写作中');
      d.notes.addEntry(kind: Kind.milestone, body: '投稿', due: '2027-03-01', projects: {ms});
      final act = d.notes.addEntry(
        kind: Kind.action,
        body: '补实验',
        due: '2026-12-20',
        projects: {proj},
        extra: {'start': '2026-12-08'},
      );
      d.notes.addEntry(kind: Kind.action, body: '没截止日的', projects: {proj});
      d.notes.addEntry(kind: Kind.action, body: '散的待办', due: '2026-12-10');
      final rows = buildGantt(d.notes, now: mon);
      final projRow = rows.firstWhere((r) => r.projectId == proj && r.isProject);
      expect(projRow.items.firstWhere((i) => i.kind == GanttKind.project).start, DateTime(2026, 9, 1));
      final actRow = rows.firstWhere((r) => r.entryId == act);
      expect(actRow.items.single.start, DateTime(2026, 12, 8));
      expect(actRow.depth, 1);
      final paperRow = rows.firstWhere((r) => r.projectId == ms && r.isProject);
      expect(paperRow.label, contains('写作中'));
      expect(paperRow.items.any((i) => i.kind == GanttKind.milestone), isTrue);
      expect(paperRow.depth, 1);
      expect(rows.any((r) => r.label == '未归入课题'), isTrue);
      expect(rows.any((r) => r.label == '没截止日的'), isFalse);
      final only = buildGantt(d.notes, projectIds: {ms}, now: mon);
      expect(only.any((r) => r.projectId == proj && r.isProject), isFalse);
      final (from, to) = ganttRange(rows, now: mon);
      expect(from, DateTime(2026, 9, 1));
      expect(to, DateTime(2027, 7, 1));
    });
  });
}
