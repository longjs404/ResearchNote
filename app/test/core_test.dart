import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:researchnote/core/db.dart';
import 'package:researchnote/core/hlc.dart';
import 'package:researchnote/core/mentions.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/core/notes.dart';
import 'package:researchnote/core/repo.dart';
import 'package:researchnote/core/store.dart';
import 'package:researchnote/core/util.dart';

/// 一台模拟设备：内存数据库 + 可控时钟。
class Device {
  Device(this.id, {DateTime? at}) : clock = ManualClock(at ?? DateTime(2026, 12, 6, 9)) {
    store = NoteStore(AppDatabase.memory(), deviceId: id, clock: clock);
    notes = Notes(store);
  }

  final String id;
  final ManualClock clock;
  late final NoteStore store;
  late final Notes notes;

  Repo get repo => notes.repo;

  List<Op> allOps() => store.allOps().toList();

  /// 把对方的全部改动导入进来（模拟同步）。
  int pull(Device other) => store.importOps(other.allOps());

  String snapshot() {
    final b = StringBuffer();
    for (final spec in specs.values) {
      for (final r in store.db.select('SELECT * FROM ${spec.table} ORDER BY id')) {
        final m = Map.of(r)..remove('fv');
        b.writeln('${spec.table} $m');
      }
    }
    return b.toString();
  }
}

void main() {
  test('HLC：本机单调递增；看过对方的改动后，自己的改动一定更晚', () {
    final c = ManualClock(DateTime(2026, 1, 1));
    final h = HlcClock('aaa', clock: c);
    final a = h.now(), b = h.now();
    expect(b.compareTo(a), greaterThan(0));
    final remote = HlcClock.pack(c.nowMs() + 60000, 3, 'zzz'); // 对方时钟快一分钟
    h.observe(remote);
    expect(h.now().compareTo(remote), greaterThan(0));
    h.observe(HlcClock.pack(c.nowMs() + const Duration(days: 30).inMilliseconds, 0, 'bad'));
    expect(h.skewWarning, isTrue);
  });

  test('一场会议多条记录：按顺序读、分类型、主题框、答案挂在问题下', () {
    final d = Device('dev1');
    final me = d.notes.ensureMe(name: '龙');
    final lin = d.notes.createPerson(name: '林老师', role: '合作者', aliases: '林, Lin');
    final area = d.notes.createProject(name: '降水', kind: 'area');
    final proj = d.notes.createProject(name: '山地降水订正', parent: area, aliases: '订正');
    final mid = d.notes.createMeeting(mtype: '组会', sections: ['进展汇报', '问题讨论'], attendees: {me, lin}, projects: {proj});
    final m = d.repo.meeting(mid)!;
    expect(m.sections.map((s) => s.name), ['进展汇报', '问题讨论']);
    expect(m.displayTitle, startsWith('组会 2026-12-06'));

    final e1 = d.notes.addEntry(kind: Kind.note, body: '雨量站数据已整理', meeting: mid, section: m.sections[0].id, speaker: me);
    d.clock.advance(const Duration(minutes: 1));
    final e2 = d.notes.addEntry(kind: Kind.idea, body: '可以试试分位数映射', meeting: mid);
    d.clock.advance(const Duration(minutes: 1));
    final q = d.notes.addEntry(kind: Kind.question, body: '下次问 @林老师：雨量站日累计采用哪个时区？', meeting: mid);
    final dec = d.notes.addEntry(kind: Kind.decision, body: '暂不调整模型参数', rationale: '先看订正后的误差', meeting: mid);
    final act = d.notes.addEntry(kind: Kind.action, body: '周五前确认观测日界', owner: me, due: '2026-12-11', meeting: mid);
    expect(d.repo.entriesOfMeeting(mid).map((e) => e.id), [e1, e2, q, dec, act]);
    expect(d.repo.entry(q)!.status, 'open');
    expect(d.repo.entryPersons(q), [lin], reason: '@林老师 自动关联');
    expect(d.repo.entry(dec)!.rationale, '先看订正后的误差');

    // 同一条问题从人物页、项目页、问题区都能找到
    expect(d.repo.entries(EntryFilter(personIds: {lin}, kinds: {Kind.question})).map((e) => e.id), [q]);
    expect(d.repo.entries(EntryFilter(projectIds: {area}, onlyOpen: true, kinds: {Kind.question})).map((e) => e.id), [q],
        reason: '会议关联了子项目，筛选上级方向也能找到');
    expect(d.repo.openQuestionsFor(personIds: {lin}).map((e) => e.id), [q]);

    // 在下一次会议上记答案：问题移出待问，答案的来源是新会议
    final mid2 = d.notes.createMeeting(mtype: '一对一', attendees: {lin}, agenda: {q});
    expect(d.repo.agenda(mid2), [q]);
    final ans = d.notes.addAnswer(q, '用北京时间 08:00 日界', meeting: mid2, speaker: lin);
    expect(d.repo.entry(q)!.status, 'resolved');
    expect(d.repo.entry(q)!.resolvedAt, greaterThan(0));
    expect(d.repo.answersOf(q).single.id, ans);
    expect(d.repo.answersInMeeting(mid2).single.id, ans);
    expect(d.repo.openQuestionsFor(personIds: {lin}), isEmpty);
    expect(d.repo.entries(EntryFilter(kinds: {Kind.question})).single.id, q, reason: '历史还在');

    // 行动：我的未完成行动按截止日排序
    expect(d.repo.openActions(ownerId: me).single.id, act);
    d.notes.setStatus(act, 'done');
    expect(d.repo.openActions(ownerId: me), isEmpty);
    expect(d.repo.entry(act)!.doneAt, greaterThan(0));
  });

  test('收件箱：随手记先进收件箱；补上人物或项目后移出，原始时间不变', () {
    final d = Device('dev1');
    final p = d.notes.createPerson(name: 'Walter Immerzeel', aliases: 'Walter');
    final idea = d.notes.addEntry(kind: Kind.idea, body: '冰川融水的季节贡献可以单独画一张图');
    final created = d.repo.entry(idea)!.created;
    expect(d.repo.inbox().map((e) => e.id), [idea]);
    d.clock.advance(const Duration(days: 2));
    d.notes.setEntryLinks(idea, persons: {p});
    expect(d.repo.inbox(), isEmpty);
    expect(d.repo.entry(idea)!.created, created);
    final withMention = d.notes.addEntry(kind: Kind.question, body: '问 @Walter 博后起始时间');
    expect(d.repo.entry(withMention)!.filed, isTrue, reason: '带 @ 的直接归档');
    d.notes.setKind(idea, Kind.action);
    expect(d.repo.entry(idea)!.status, 'todo');
  });

  test('@ 和 # 解析：别名、紧跟文字、未知人物、标签', () {
    final d = Device('dev1');
    final lin = d.notes.createPerson(name: '林明', aliases: '林老师');
    final proj = d.notes.createProject(name: 'DPL', aliases: '可微分模型');
    final m = parseMentions('问@林老师下次 #可微分模型 的损失函数，@张三 #数据 #dpl', d.repo.persons(), d.repo.projects());
    expect(m.personIds, {lin});
    expect(m.projectIds, {proj});
    expect(m.unknownPersons, ['张三']);
    expect(m.tags, {'数据'});
    expect(mentionAtCursor('下次问 @林', 6), ('@', '林', 4));
    expect(mentionAtCursor('普通文字', 4), isNull);
  });

  test('多台设备离线修改不同记录：同步后两边一致，都保留', () {
    final a = Device('aaaa'), b = Device('bbbb');
    final mid = a.notes.createMeeting(mtype: '组会');
    b.pull(a);
    a.notes.addEntry(kind: Kind.note, body: '电脑上记的', meeting: mid);
    b.clock.advance(const Duration(seconds: 3));
    b.notes.addEntry(kind: Kind.idea, body: '手机上记的想法', meeting: mid);
    b.pull(a);
    a.pull(b);
    expect(a.repo.entriesOfMeeting(mid).length, 2);
    expect(a.snapshot(), b.snapshot());
  });

  test('同一条记录在两台设备上同时修改：保留两个版本，可以查看并合并', () {
    final a = Device('aaaa'), b = Device('bbbb');
    final id = a.notes.addEntry(kind: Kind.note, body: '原文');
    b.pull(a);
    a.clock.advance(const Duration(seconds: 1));
    a.notes.updateBody(id, '电脑改的版本');
    b.clock.advance(const Duration(seconds: 2));
    b.notes.updateBody(id, '手机改的版本');
    b.notes.setStatus(id, ''); // 无关字段
    a.pull(b);
    b.pull(a);
    expect(a.snapshot(), b.snapshot());
    final ea = a.repo.entry(id)!;
    expect(ea.conflict, isTrue);
    expect(ea.body, '手机改的版本', reason: '后改的显示为当前版本');
    final heads = a.store.conflictHeads(ET.entry, id, 'body');
    expect(heads.map((h) => h.value), ['电脑改的版本']);
    // 在电脑上合并
    a.notes.store.resolveText(ET.entry, id, 'body', '合并后的版本');
    expect(a.repo.entry(id)!.conflict, isFalse);
    b.pull(a);
    expect(b.repo.entry(id)!.conflict, isFalse);
    expect(b.repo.entry(id)!.body, '合并后的版本');
    // 先后修改（看过对方的版本再改）不算冲突
    b.clock.advance(const Duration(seconds: 5));
    b.notes.updateBody(id, '再改一次');
    a.pull(b);
    expect(a.repo.entry(id)!.conflict, isFalse);
    expect(a.store.textVersions(ET.entry, id, 'body').length, 5, reason: '历史版本都保留');
  });

  for (final seed in [7, 11, 23, 42, 99]) {
    test('乱序、重复导入：任意顺序收到改动，结果都一样（随机种子 $seed）', () => _randomConvergence(seed));
  }

  test('归档人物和项目：日常列表不显示，关联不断', () {
    final d = Device('dev1');
    final p = d.notes.createPerson(name: '已离组的同学');
    final proj = d.notes.createProject(name: '结题项目');
    final e = d.notes.addEntry(kind: Kind.note, body: '讨论', persons: {p}, projects: {proj});
    d.notes.archivePerson(p, true);
    d.notes.archiveProject(proj, true);
    expect(d.repo.persons(includeArchived: false).where((x) => x.id == p), isEmpty);
    expect(d.repo.projects(includeArchived: false), isEmpty);
    expect(d.repo.entries(EntryFilter(personIds: {p})).single.id, e);
    expect(d.repo.entries(EntryFilter(projectIds: {proj})).single.id, e);
    // 改名后关联照旧
    d.notes.updateProject(proj, {'name': '新名字'});
    expect(d.repo.projectPath(proj), '新名字');
  });

  test('项目层级：路径、下级、不能移到自己下面', () {
    final d = Device('dev1');
    final a = d.notes.createProject(name: '水文', kind: 'area');
    final b = d.notes.createProject(name: '径流预估', parent: a);
    final c = d.notes.createProject(name: '青藏高原', parent: b, kind: 'sub');
    expect(d.repo.projectPath(c), '水文 / 径流预估 / 青藏高原');
    expect(d.repo.withDescendants({a}), {a, b, c});
    d.notes.updateProject(a, {'parent': c});
    expect(d.repo.project(a)!.parent, '', reason: '拒绝形成环');
  });

  test('同步设置：会议类型、模板、保存的视图', () {
    final d = Device('dev1');
    expect(d.notes.meetingTypes(), contains('组会'));
    d.notes.setMeetingTypes(['组会', '基金评审']);
    expect(d.notes.meetingTypes(), ['组会', '基金评审']);
    final t = d.notes.saveTemplate(name: '基金评审', mtype: '基金评审', sections: ['评审意见', '修改计划']);
    expect(d.notes.templates().first.id, t);
    expect(d.notes.templates().first.sections, ['评审意见', '修改计划']);
    final v = d.notes.saveView('降水未决问题', const EntryFilter(kinds: {Kind.question}, onlyOpen: true, text: '降水'));
    final back = EntryFilter.fromJson(d.repo.views().single.query);
    expect(back.text, '降水');
    expect(back.onlyOpen, isTrue);
    d.notes.deleteView(v);
    expect(d.repo.views(), isEmpty);
  });
}

void _randomConvergence(int seed) {
    final devices = [Device('aaaa'), Device('bbbb'), Device('cccc')];
    final rnd = Random(seed);
    final ids = <String>[];
    // 先共享一些基础数据
    final p = devices[0].notes.createPerson(name: '合作者');
    final mid = devices[0].notes.createMeeting(mtype: '项目会');
    for (final d in devices.skip(1)) {
      d.pull(devices[0]);
    }
    for (var round = 0; round < 60; round++) {
      final d = devices[rnd.nextInt(3)];
      d.clock.advance(Duration(milliseconds: rnd.nextInt(5000)));
      switch (rnd.nextInt(6)) {
        case 0:
          ids.add(d.notes.addEntry(kind: Kind.values[rnd.nextInt(5)], body: '记录$round', meeting: rnd.nextBool() ? mid : ''));
        case 1:
          final known = ids.where((i) => d.repo.entry(i) != null).toList();
          if (known.isNotEmpty) d.notes.updateBody(known[rnd.nextInt(known.length)], '修改$round');
        case 2:
          final known = ids.where((i) => d.repo.entry(i) != null).toList();
          if (known.isNotEmpty) d.notes.setEntryLinks(known[rnd.nextInt(known.length)], persons: rnd.nextBool() ? {p} : {});
        case 3:
          final known = ids.where((i) => d.repo.entry(i) != null).toList();
          if (known.isNotEmpty) d.notes.setStatus(known[rnd.nextInt(known.length)], 'done');
        case 4:
          d.notes.updateMeeting(mid, {'title': '标题$round'});
        default:
          final other = devices[rnd.nextInt(3)];
          if (other != d) d.pull(other);
      }
    }
    // 每台设备按不同的随机顺序收齐所有改动（含重复）
    final all = [for (final d in devices) ...d.allOps()];
    for (final d in devices) {
      final shuffled = List.of(all)..shuffle(rnd);
      d.store.importOps(shuffled);
      d.store.importOps(shuffled.take(20));
    }
    expect(devices[1].snapshot(), devices[0].snapshot());
    expect(devices[2].snapshot(), devices[0].snapshot());
    // 重建投影结果不变
    final before = devices[0].snapshot();
    devices[0].store.rebuildProjections();
    expect(devices[0].snapshot(), before);
  }
