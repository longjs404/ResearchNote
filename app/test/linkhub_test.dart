import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/services/linkhub.dart';

/// 联动 LitDesk、HydroSpeak、ReviewMe（docs/LINKAGE.md）。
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
    expect(readJson('apps/researchnote.json')['accepts'], ['note', 'comparison']);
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
}
