import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/core/rebuttal.dart';
import 'package:researchnote/core/repo.dart';
import 'package:researchnote/core/util.dart';
import 'package:researchnote/services/linkhub.dart';

/// 联动 LitDesk、HydroSpeak、ReviewMe、InterviewMate（docs/LINKAGE.md）。
void main() {
  late Directory tmp;
  late AppState app;
  late String hubDir;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('rn_link');
    app = AppState.forTest(tmp.path);
    hubDir = p.join(tmp.path, 'LinkHub');
    app.settings.set('linkage_enabled', true);
    app.settings.set('linkage_dir', hubDir);
  });
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Map<String, dynamic> readJson(String rel) => jsonDecode(File(p.joinAll([hubDir, ...rel.split('/')])).readAsStringSync()) as Map<String, dynamic>;

  test('登记、写出文献讨论记录（LitDesk 读的格式），没变化不重写', () {
    final hub = app.linkhub;
    final paper = app.notes.addPaper({'title': 'Evaluation of IMERG over the Tibetan Plateau', 'doi': '10.1000/ABC', 'endnote': '12', 'year': 2021});
    final m = app.notes.createMeeting(title: '第 12 次组会', mtype: '组会');
    final e = app.notes.addEntry(kind: Kind.idea, body: 'IMERG 在高海拔低估明显', meeting: m);
    app.notes.linkPaper(e, paper);
    hub.tick();
    expect(readJson('apps/researchnote.json')['accepts'], ['note', 'comparison', 'question', 'action', 'transcript']);
    final papers = readJson('researchnote/papers.json');
    expect(papers['format'], 'researchnote-papers');
    final d = (papers['papers'] as List).single as Map;
    expect(d['doi'], '10.1000/abc');
    expect(d['endnote_record'], '12');
    expect((d['discussions'] as List).single['text'], 'IMERG 在高海拔低估明显');
    expect((d['discussions'] as List).single['meeting'], '第 12 次组会');
    expect(hub.exportPapers(), isFalse, reason: '内容没变不重写');
    app.notes.addEntry(kind: Kind.question, body: '换 ERA5-Land 会不会好些', parent: '', persons: const {});
    expect(hub.exportPapers(), isFalse, reason: '和文献无关的记录不影响');
  });

  test('活动记录：会议、文献讨论、完成的行动，按 id 去重', () {
    final hub = app.linkhub;
    final paper = app.notes.addPaper({'title': 'Permafrost degradation increases winter baseflow', 'doi': '10.1000/pf'});
    final m = app.notes.createMeeting(title: '组会', mtype: '组会');
    final e = app.notes.addEntry(kind: Kind.note, body: '冬季基流的归因方法', meeting: m);
    app.notes.linkPaper(e, paper);
    final a = app.notes.addEntry(kind: Kind.action, body: '补 ERA5-Land 对比');
    app.notes.setStatus(a, 'done');
    expect(hub.writeActivity(), 1);
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final f = readJson('activity/researchnote/$month.json');
    expect(f['format'], 'linkhub-activity');
    final items = [for (final list in (f['days'] as Map).values) ...(list as List).cast<Map>()];
    expect(items.map((x) => x['kind']).toSet(), {'meeting', 'discussion', 'todo_done'});
    final disc = items.firstWhere((x) => x['kind'] == 'discussion');
    expect((disc['refs'] as List).single['doi'], '10.1000/pf');
    expect(disc['link'], startsWith('researchnote://paper?doi=10.1000%2Fpf'));
    expect(items.firstWhere((x) => x['kind'] == 'meeting')['link'], 'researchnote://meeting?id=$m');
    expect(hub.writeActivity(), 0, reason: '没变化不重写');
  });

  test('收件箱：LitDesk 发来的对比结论进收件箱并关联文献；坏文件移到 failed', () {
    final hub = app.linkhub;
    final known = app.notes.addPaper({'title': 'Known paper about glaciers', 'doi': '10.1000/known'});
    final inbox = Directory(p.join(hubDir, 'inbox', 'researchnote'))..createSync(recursive: true);
    File(p.join(inbox.path, '20261211-120000-litdesk-abcdef.json')).writeAsStringSync(jsonEncode({
      'format': 'linkhub-item',
      'version': 1,
      'id': 'abcdef123456',
      'from': 'litdesk',
      'to': 'researchnote',
      'created': '2026-12-11T12:00:00+08:00',
      'kind': 'comparison',
      'title': '对比：青藏高原降水',
      'text': '| 文献 | 研究区 |\n|---|---|\n| Zhang 2021 | 青藏高原 |',
      'refs': [
        {'doi': 'https://doi.org/10.1000/KNOWN', 'title': 'Known paper about glaciers'},
        {'enl_id': 77, 'title': 'A new paper only in LitDesk', 'first_author': 'Ma', 'year': 2019},
      ],
      'link': 'litdesk://compare?id=3',
    }));
    File(p.join(inbox.path, '20261211-120001-litdesk-bad000.json')).writeAsStringSync('{"format": "something-else"}');
    expect(hub.importInbox(), 1);
    final e = app.repo.inbox().single;
    expect(e.body, allOf(contains('对比：青藏高原降水'), contains('litdesk://compare?id=3')));
    expect(e.origin, 'litdesk');
    expect(e.tags, contains('文献对比'));
    final linked = app.repo.entryPapers(e.id);
    expect(linked, contains(known), reason: 'DOI 大小写和前缀不同也能对上');
    expect(linked.length, 2, reason: '没有的文献新建');
    expect(app.repo.papers().firstWhere((x) => x.title.startsWith('A new paper')).endnote, '77');
    expect(File(p.join(inbox.path, 'done', '20261211-120000-litdesk-abcdef.json')).existsSync(), isTrue);
    expect(File(p.join(inbox.path, 'failed', '20261211-120001-litdesk-bad000.error.txt')).existsSync(), isTrue);
    // 发来的条目不再导出回 LitDesk
    hub.exportPapers(force: true);
    final papers = readJson('researchnote/papers.json')['papers'] as List;
    expect(papers.every((x) => (x['discussions'] as List).isEmpty), isTrue);
  });

  test('链接：researchnote://paper 按 DOI、记录号、标题找文献；LitDesk 目录里有的给出 LitDesk 链接', () {
    final hub = app.linkhub;
    final a = app.notes.addPaper({'title': 'Deep learning downscaling of precipitation', 'doi': '10.1000/dl', 'endnote': '5'});
    expect(hub.resolveLink('researchnote://paper?doi=10.1000%2FDL'), (kind: 'paper', id: a));
    expect(hub.resolveLink('researchnote://paper?enl=5'), (kind: 'paper', id: a));
    expect(hub.resolveLink('researchnote://paper?title=Deep%20Learning%20downscaling%20of%20precipitation.'), (kind: 'paper', id: a));
    final m = app.notes.createMeeting(title: 'x');
    expect(hub.resolveLink('researchnote://meeting?id=$m'), (kind: 'meeting', id: m));
    expect(hub.resolveLink('litdesk://paper?doi=1'), isNull);
    final created = hub.resolveLink('researchnote://paper?title=Brand%20new%20paper%20title&enl=99');
    expect(app.repo.paper(created!.id)!.endnote, '99', reason: '还没讨论过的文献先建一条');

    final paper = app.repo.paper(a)!;
    expect(hub.litDeskLink(paper), isNull, reason: 'LitDesk 没登记');
    Directory(p.join(hubDir, 'litdesk')).createSync(recursive: true);
    File(p.join(hubDir, 'litdesk', 'library.json')).writeAsStringSync(jsonEncode({
      'format': 'litdesk-library',
      'version': 1,
      'updated': '2026-12-11T12:00:00+08:00',
      'papers': [
        {'uid': 'p_1', 'enl_id': 5, 'doi': '10.1000/dl', 'title': 'Deep learning downscaling of precipitation', 'link': 'litdesk://paper?enl=5'},
      ],
    }));
    expect(hub.litDeskLink(paper), 'litdesk://paper?enl=5');
    expect(hub.library!.papers.length, 1);
  });

  test('被链接启动：外壳还没监听时收到的链接先存着，外壳启动后取走', () async {
    final hub = app.linkhub;
    final a = app.notes.addPaper({'title': 'Snow cover over the Tibetan Plateau', 'doi': '10.1000/snow'});
    hub.handleLink('researchnote://paper?doi=10.1000/snow');
    expect(hub.takePending(), (kind: 'paper', id: a));
    expect(hub.takePending(), isNull);
    final got = <LinkTarget>[];
    final sub = hub.opens.listen(got.add);
    hub.handleLink('researchnote://paper?doi=10.1000/snow');
    await Future<void>.delayed(Duration.zero);
    expect(got, [(kind: 'paper', id: a)]);
    expect(hub.takePending(), isNull);
    await sub.cancel();
  });

  void registerApp(String id, List<String> accepts) {
    final d = Directory(p.join(hubDir, 'apps'))..createSync(recursive: true);
    File(p.join(d.path, '$id.json')).writeAsStringSync(
      jsonEncode({'format': 'linkhub-app', 'version': 1, 'app': id, 'enabled': true, 'accepts': accepts}),
    );
  }

  Map<String, dynamic> readItem(String path) => jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

  test('1.4 发给别的软件：对方登记了、收这种条目才发；行动进 ReviewMe，句子进 HydroSpeak', () {
    final hub = app.linkhub;
    final a = app.notes.addEntry(kind: Kind.action, body: '补 ERA5-Land 对比\n先下载 2000 到 2020 年的数据', due: '2026-12-20');
    expect(hub.canSend('reviewme', 'task'), isFalse, reason: 'ReviewMe 还没登记');
    registerApp('reviewme', ['review_note', 'signal', 'decision', 'task']);
    registerApp('hydrospeak', ['sentence', 'vocab']);
    expect(hub.canSend('reviewme', 'task'), isTrue);
    expect(hub.canSend('hydrospeak', 'task'), isFalse);
    expect(hub.canSend('hydrospeak', 'sentence'), isTrue);

    final task = readItem(hub.sendTask(app.repo.entry(a)!, period: 'week'));
    expect(task['format'], 'linkhub-item');
    expect(task['from'], 'researchnote');
    expect(task['to'], 'reviewme');
    expect(task['kind'], 'task');
    expect(task['title'], '补 ERA5-Land 对比');
    expect(task['text'], contains('先下载 2000 到 2020 年的数据'));
    expect(task['extra'], {'due': '2026-12-20', 'period': 'week', 'goal': ''});
    expect(task['link'], 'researchnote://entry?id=$a');
    expect(Directory(p.join(hubDir, 'inbox', 'reviewme')).listSync().whereType<File>().length, 1);

    final d = app.notes.addEntry(kind: Kind.decision, body: '背景场改用 ERA5-Land', rationale: '分辨率更高，积雪过程更好');
    final dec = readItem(hub.sendDecision(app.repo.entry(d)!, confidence: 0.8, reviewDate: '2027-03-01'));
    expect(dec['kind'], 'decision');
    expect(dec['text'], startsWith('分辨率更高，积雪过程更好'));
    expect(dec['extra'], {'confidence': 0.8, 'review_date': '2027-03-01'});

    final en = app.notes.addEntry(kind: Kind.note, body: 'IMERG underestimates heavy precipitation at high elevations.');
    final s1 = readItem(hub.sendEntrySentence(app.repo.entry(en)!));
    expect(s1['kind'], 'sentence');
    expect(s1['to'], 'hydrospeak');
    expect(s1['text'], 'IMERG underestimates heavy precipitation at high elevations.');
    final zh = app.notes.addEntry(
      kind: Kind.note,
      body: '高海拔地区 IMERG 低估强降水',
      extra: {'en': 'IMERG underestimates heavy rain at high elevations.'},
    );
    final s2 = readItem(hub.sendEntrySentence(app.repo.entry(zh)!));
    expect(s2['text'], 'IMERG underestimates heavy rain at high elevations.');
    expect((s2['extra'] as Map)['translation'], '高海拔地区 IMERG 低估强降水');
    expect(hub.sent, 4);
  });

  test('1.4 收件箱：别的软件发来的问题、行动和同传逐句记录', () {
    final hub = app.linkhub;
    final wang = app.notes.createPerson(name: '王老师');
    final inbox = Directory(p.join(hubDir, 'inbox', 'researchnote'))..createSync(recursive: true);
    void put(String name, Map<String, Object?> m) => File(p.join(inbox.path, name)).writeAsStringSync(
      jsonEncode({'format': 'linkhub-item', 'version': 1, 'to': 'researchnote', 'created': '2026-12-11T12:00:00+08:00', ...m}),
    );
    put('20261211-120000-litdesk-aaaaaa.json', {
      'id': 'a1',
      'from': 'litdesk',
      'kind': 'question',
      'title': '这篇的偏差校正用的什么方法？',
      'text': '',
      'refs': [
        {'doi': '10.1000/q', 'title': 'Bias correction of satellite rainfall estimates'},
      ],
      'link': 'litdesk://paper?doi=10.1000%2Fq',
      'extra': {'person': '王老师'},
    });
    put('20261211-120001-reviewme-bbbbbb.json', {
      'id': 'b1',
      'from': 'reviewme',
      'kind': 'action',
      'title': '整理第三章图表',
      'text': '',
      'link': 'reviewme://plan?period=week',
      'extra': {'due': '2026-12-18', 'owner': ''},
    });
    put('20261211-120002-interviewmate-cccccc.json', {
      'id': 'c1',
      'from': 'interviewmate',
      'kind': 'transcript',
      'title': 'Weekly meeting with Prof. Smith',
      'text': '**Smith**: Let us look at the snow results.\n> 我们看看积雪的结果。',
      'extra': {'started': '2026-12-10T09:00:00+08:00', 'ended': '2026-12-10T10:00:00+08:00', 'lang': 'en>zh'},
    });
    expect(hub.importInbox(), 3);

    final q = app.repo.entries(const EntryFilter(kinds: {Kind.question})).single;
    expect(q.body, '这篇的偏差校正用的什么方法？');
    expect(app.repo.entryPersons(q.id), [wang], reason: '按名字找到要问的人');
    expect(q.ext, 'litdesk://paper?doi=10.1000%2Fq');
    expect(q.origin, 'litdesk');
    expect(app.repo.entryPapers(q.id).length, 1);

    final a = app.repo.entries(const EntryFilter(kinds: {Kind.action})).single;
    expect(a.body, '整理第三章图表');
    expect(a.due, '2026-12-18');
    expect(a.owner, app.notes.meId, reason: '没写负责人就是自己');
    expect(a.ext, 'reviewme://plan?period=week');
    expect(app.repo.inbox().map((e) => e.id), contains(a.id), reason: '先进收件箱等整理');

    final t = app.repo.entries(const EntryFilter(kinds: {Kind.note})).single;
    final m = app.repo.meeting(t.meeting)!;
    expect(m.displayTitle, 'Weekly meeting with Prof. Smith');
    expect(m.status, 'done', reason: '没有时间重叠的会议就新建一场已结束的');
    expect(t.body, contains('Let us look at the snow results.'));
    expect(t.tags, contains('逐句记录'));

    // 同一段时间的第二份记录放进同一场会议
    put('20261211-130000-interviewmate-dddddd.json', {
      'id': 'd1',
      'from': 'interviewmate',
      'kind': 'transcript',
      'title': 'Weekly meeting (part 2)',
      'text': 'Second half.',
      'extra': {'started': '2026-12-10T09:40:00+08:00', 'ended': '2026-12-10T10:05:00+08:00'},
    });
    expect(hub.importInbox(), 1);
    expect(app.repo.meetings().length, 1);
    expect(app.repo.entriesOfMeeting(m.id).length, 2);
    // 别的软件发来的问题和行动会写回给 LitDesk 看（文献讨论），收到的笔记不会
    hub.exportPapers(force: true);
    final papers = readJson('researchnote/papers.json')['papers'] as List;
    expect((papers.single['discussions'] as List).single['text'], '这篇的偏差校正用的什么方法？');
  });

  test('1.4 链接：researchnote://entry 和 search；科研日志没写也能打开那天', () {
    final hub = app.linkhub;
    final e = app.notes.addEntry(kind: Kind.idea, body: '用积雪深度做约束');
    expect(hub.resolveLink('researchnote://entry?id=$e'), (kind: 'entry', id: e));
    expect(hub.resolveLink('researchnote://entry?id=nope'), isNull);
    expect(hub.resolveLink('researchnote://entry?id=day-2026-12-11'), (kind: 'entry', id: 'day-2026-12-11'));
    expect(hub.resolveLink('researchnote://search?q=ERA5%20Land'), (kind: 'search', id: 'ERA5 Land'));
    expect(entryLink(e), 'researchnote://entry?id=$e');
    expect(appLinksIn('见 litdesk://compare?id=3，以及 reviewme://plan?period=week。'), [
      'litdesk://compare?id=3',
      'reviewme://plan?period=week',
    ]);
  });

  test('1.4 活动记录：科研日志、得到解答的问题；审稿意见定稿不逐条报', () {
    final hub = app.linkhub;
    final now = DateTime.now();
    app.notes.setDailyNote(now, '跑完了 2000 到 2020 年的模拟\n下一步看冬季');
    final q = app.notes.addEntry(kind: Kind.question, body: '冬季基流用什么方法分割？');
    app.notes.addAnswer(q, '用数字滤波法，参数 0.925');
    final paper = app.notes.createProject(name: '冬季基流论文', kind: 'paper');
    final rb = Rebuttal(app.notes, paper);
    final ids = rb.importComments([const ReviewComment('Reviewer 1', 'Clarify the filter parameter.')], round: 1);
    rb.setResponse(ids.single, response: 'We now give the parameter in Section 2.3.');
    rb.setStatus(ids.single, 'resolved');
    hub.writeActivity();
    final f = readJson('activity/researchnote/${now.year}-${two(now.month)}.json');
    final items = [for (final list in (f['days'] as Map).values) ...(list as List).cast<Map>()];
    final daily = items.singleWhere((x) => x['kind'] == 'daily_log');
    expect(daily['title'], '跑完了 2000 到 2020 年的模拟');
    expect(daily['link'], 'researchnote://entry?id=day-${fmtDate(now)}');
    final solved = items.where((x) => x['kind'] == 'question_resolved').toList();
    expect(solved.single['title'], '冬季基流用什么方法分割？');
    expect(solved.single['detail'], '用数字滤波法，参数 0.925');
    expect(solved.single['link'], 'researchnote://entry?id=$q');
  });

  test('1.4 读 LitDesk 的对比和 ReviewMe 的本周计划', () {
    final hub = app.linkhub;
    final paper = app.notes.addPaper({'title': 'Snow cover over the Tibetan Plateau', 'doi': '10.1000/snow'});
    expect(hub.comparisons, isEmpty);
    expect(hub.plan, isNull);
    Directory(p.join(hubDir, 'litdesk')).createSync(recursive: true);
    File(p.join(hubDir, 'litdesk', 'comparisons.json')).writeAsStringSync(
      jsonEncode({
        'format': 'litdesk-comparisons',
        'version': 1,
        'items': [
          {
            'id': 3,
            'name': '积雪产品对比',
            'papers': [
              {'doi': 'https://doi.org/10.1000/SNOW', 'title': 'Snow cover over the Tibetan Plateau'},
            ],
            'summary_md': 'MODIS 在林区高估积雪',
          },
          {
            'id': 4,
            'name': '别的对比',
            'papers': [
              {'doi': '10.1000/other'},
            ],
          },
        ],
      }),
    );
    final hits = hub.comparisonsOf(app.repo.paper(paper)!);
    expect(hits.single.name, '积雪产品对比');
    expect(hits.single.link, 'litdesk://compare?id=3');
    Directory(p.join(hubDir, 'reviewme')).createSync(recursive: true);
    File(p.join(hubDir, 'reviewme', 'plan.json')).writeAsStringSync(
      jsonEncode({
        'format': 'reviewme-plan',
        'version': 1,
        'today': '2026-12-11',
        'goals': [
          {'id': 'g', 'title': '博士论文第三章', 'progress': 0.4},
        ],
        'week': {
          'period': '2026-W50',
          'done': 1,
          'total': 3,
          'items': [
            {'id': 'a', 'title': '写第三章方法', 'done': false, 'today': true},
            {'id': 'b', 'title': '组会汇报', 'done': true, 'today': true},
            {'id': 'c', 'title': '投稿', 'done': false, 'today': false},
          ],
        },
        'habits': [],
      }),
    );
    final plan = hub.plan!;
    expect(plan.weekTotal, 3);
    expect(plan.todayOpen.map((x) => x['title']), ['写第三章方法']);
    expect(plan.weekOpen.length, 2);
    expect(plan.goals.single['title'], '博士论文第三章');
    app.settings.set('linkage_enabled', false);
    expect(hub.plan, isNull, reason: '关了联动就不读');
  });

  test('1.4 登记：内容没变不重写文件', () {
    final hub = app.linkhub;
    hub.register();
    final f = File(p.join(hubDir, 'apps', 'researchnote.json'));
    final first = f.readAsStringSync();
    expect(jsonDecode(first)['scheme'], 'researchnote');
    f.writeAsStringSync(first.replaceFirst('"updated"', '"updated_marker":1,"updated"'));
    hub.register();
    expect(f.readAsStringSync(), contains('updated_marker'), reason: '一小时内内容没变不重写');
    hub.register(force: true);
    expect(f.readAsStringSync(), isNot(contains('updated_marker')));
  });

  test('1.4 InterviewMate：同传链接带会议 id；会前背景进它的知识库，同一场会 id 不变；逐句记录回到这场会', () {
    final hub = app.linkhub;
    final wang = app.notes.createPerson(name: '王老师');
    final secret = app.notes.createPerson(name: '保密的人');
    app.notes.updatePerson(secret, {'noai': true});
    final proj = app.notes.createProject(name: '山地降水');
    final m = app.notes.createMeeting(title: 'Meeting with Prof. Smith', mtype: '一对一', attendees: {wang, secret}, projects: {proj});
    final q = app.notes.addEntry(
      kind: Kind.question,
      body: '雨量站日累计用哪个时区？',
      extra: {'en': 'Which time zone do the gauge daily totals use?'},
    );
    final hidden = app.notes.addEntry(kind: Kind.question, body: '不发给 AI 的问题', extra: {'noai': true});
    app.notes.addAgenda(m, [q, hidden]);
    app.notes.addEntry(kind: Kind.decision, body: '背景场用 ERA5-Land', rationale: '分辨率更高', projects: {proj});
    final meeting = app.repo.meeting(m)!;
    expect(
      interviewMateStartLink(meeting),
      'interviewmate://start?mode=meeting&title=Meeting%20with%20Prof.%20Smith&meeting=${Uri.encodeComponent(m)}',
    );

    registerApp('interviewmate', ['vocab', 'note', 'comparison']);
    expect(hub.canSend('interviewmate', 'note'), isTrue);
    final item = readItem(hub.sendMeetingBrief(meeting));
    expect(item['to'], 'interviewmate');
    expect(item['kind'], 'note');
    expect(item['id'], 'researchnote-meeting-$m');
    expect(item['link'], 'researchnote://meeting?id=$m');
    final text = item['text'] as String;
    expect(text, contains('王老师'));
    expect(text, contains('山地降水'));
    expect(text, contains('Which time zone do the gauge daily totals use?'));
    expect(text, contains('背景场用 ERA5-Land（分辨率更高）'));
    expect(text, isNot(contains('保密的人')));
    expect(text, isNot(contains('不发给 AI 的问题')));
    expect(readItem(hub.sendMeetingBrief(meeting))['id'], item['id'], reason: '再发一次覆盖知识库里的同一份');

    // InterviewMate 结束同传后发回：带着会议 id，时间是本地时间
    final inbox = Directory(p.join(hubDir, 'inbox', 'researchnote'))..createSync(recursive: true);
    File(p.join(inbox.path, '20261212-100500-interviewmate-eeeeee.json')).writeAsStringSync(
      jsonEncode({
        'format': 'linkhub-item',
        'version': 1,
        'id': 'e1',
        'from': 'interviewmate',
        'to': 'researchnote',
        'created': '2026-12-12T10:05:00',
        'kind': 'transcript',
        'title': 'Meeting with Prof. Smith',
        'text': '**[00:05] Smith**：Shall we start with the gauges?\n> 我们先从雨量站开始？\n\n---\n\n纪要：确认用北京时间日界。',
        'link': 'interviewmate://session?id=20261212_090000_meeting',
        'extra': {'started': '2026-12-12T09:00:00', 'ended': '2026-12-12T10:00:00', 'lang': 'en>zh', 'meeting': m},
      }),
    );
    expect(hub.importInbox(), 1);
    final t = app.repo.entriesOfMeeting(m).single;
    expect(t.origin, 'interviewmate');
    expect(t.ext, 'interviewmate://session?id=20261212_090000_meeting');
    expect(t.body, contains('Shall we start with the gauges?'));
    expect(appOfLink(t.ext), 'InterviewMate');
  });
}
