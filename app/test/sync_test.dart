import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:researchnote/core/db.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/core/notes.dart';
import 'package:researchnote/core/store.dart';
import 'package:researchnote/core/util.dart';
import 'package:researchnote/sync/blobs.dart';
import 'package:researchnote/sync/engine.dart';
import 'package:rn_sync/rn_sync.dart';

class Dev {
  Dev(this.id, Directory tmp, {int segmentSize = 400, int compactThreshold = 48})
    : clock = ManualClock(DateTime(2026, 12, 6, 9)) {
    store = NoteStore(AppDatabase.memory(), deviceId: id, clock: clock);
    notes = Notes(store);
    blobs = BlobStore('${tmp.path}/$id-blobs');
    engine = SyncEngine(
      store: store,
      blobs: blobs,
      deviceName: '设备$id',
      platform: 'test',
      segmentSize: segmentSize,
      compactThreshold: compactThreshold,
      keepRecent: 2,
    );
  }

  final String id;
  final ManualClock clock;
  late final NoteStore store;
  late final Notes notes;
  late final BlobStore blobs;
  late final SyncEngine engine;

  Future<RemoteSyncResult> sync(RemoteStore r) async {
    final res = await engine.sync(r);
    expect(res.error, isNull, reason: '$id 同步 ${r.id} 出错：${res.error}');
    return res;
  }

  String snapshot() {
    final b = StringBuffer();
    for (final spec in specs.values) {
      for (final r in store.db.select('SELECT * FROM ${spec.table} ORDER BY id')) {
        b.writeln('${spec.table} ${Map.of(r)..remove('fv')}');
      }
    }
    return b.toString();
  }
}

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('rn_sync_app'));
  tearDown(() => tmp.delete(recursive: true));

  test('两台设备经同一远端同步；一次同步只有很少的请求', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    final mid = a.notes.createMeeting(mtype: '组会', sections: ['进展']);
    a.notes.addEntry(kind: Kind.decision, body: '暂不调整模型参数', rationale: '先看误差', meeting: mid);
    expect(a.store.unpushedCount, greaterThan(0));
    final r1 = await a.sync(oss);
    expect(r1.pushed, greaterThan(0));
    expect(a.store.unpushedCount, 0, reason: '推送后标记为已同步');
    final r2 = await b.sync(oss);
    expect(r2.pulled, r1.pushed);
    expect(b.notes.repo.entriesOfMeeting(mid).single.rationale, '先看误差');
    b.notes.addEntry(kind: Kind.question, body: '手机上记的问题');
    await b.sync(oss);
    await a.sync(oss);
    expect(a.snapshot(), b.snapshot());
    oss.requests = 0;
    final idle = await a.sync(oss);
    expect(idle.summary, '已是最新');
    expect(oss.requests, lessThanOrEqualTo(2), reason: '没有新数据时只列举一次');
  });

  test('端到端加密：远端只有密文；口令不一致或缺口令时给出明确提示', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    a.engine.cipher = await SyncCipher.fromPassphrase('my secret');
    a.notes.addEntry(kind: Kind.idea, body: '这是不想让云端看到的想法');
    await a.sync(oss);
    final all = oss.objects.values.map((v) => latin1.decode(v)).join();
    expect(all.contains('不想让云端看到'), isFalse);
    for (final v in oss.objects.entries.where((e) => e.key.startsWith('ops/'))) {
      expect(ascii.decode(v.value.sublist(0, 4)), 'RN1E');
    }
    var res = await b.engine.sync(oss);
    expect(res.error, contains('已加密'));
    b.engine.cipher = await SyncCipher.fromPassphrase('wrong');
    res = await b.engine.sync(oss);
    expect(res.error, contains('口令'));
    b.engine.cipher = await SyncCipher.fromPassphrase('my secret');
    await b.sync(oss);
    expect(b.notes.repo.inbox().single.body, '这是不想让云端看到的想法');
  });

  test('只开 OSS 的手机和只连 Hub 的电脑：由同时连两边的设备代传，或由 Hub 镜像', () async {
    final oss = MemoryRemote(id: 'oss'), hub = MemoryRemote(id: 'hub');
    final phone = Dev('phoneaaaaaaa', tmp), pc = Dev('pcbbbbbbbbbb', tmp), laptop = Dev('lapccccccccc', tmp);
    phone.notes.addEntry(kind: Kind.idea, body: '手机想法');
    pc.notes.addEntry(kind: Kind.note, body: '电脑记录');
    await phone.sync(oss);
    await pc.sync(hub);
    final rl1 = await laptop.sync(oss);
    final rl2 = await laptop.sync(hub);
    expect(rl1.pulled + rl2.pulled, 2);
    expect(rl2.republished, greaterThan(0), reason: '把手机的改动代传到 Hub');
    await laptop.sync(oss);
    await phone.sync(oss);
    await pc.sync(hub);
    expect(phone.snapshot(), pc.snapshot());

    // 另一种方式：Hub 自己与 OSS 镜像
    final oss2 = MemoryRemote(id: 'oss'), hub2 = MemoryRemote(id: 'hub');
    final p2 = Dev('phonedddddd2', tmp), c2 = Dev('pceeeeeeeee2', tmp);
    p2.notes.addEntry(kind: Kind.question, body: '经 OSS 的问题');
    c2.notes.addEntry(kind: Kind.action, body: '经 Hub 的行动');
    await p2.sync(oss2);
    await c2.sync(hub2);
    await mirrorStores(hub2, oss2);
    await p2.sync(oss2);
    await c2.sync(hub2);
    expect(p2.snapshot(), c2.snapshot());
  });

  test('小段合并：段数受控，新设备照样能拿到全部数据', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp, segmentSize: 3, compactThreshold: 4);
    for (var i = 0; i < 12; i++) {
      a.notes.addEntry(kind: Kind.note, body: '记录$i');
      await a.sync(oss);
    }
    final segs = oss.objects.keys.where((k) => k.startsWith('ops/${a.id}/')).toList();
    expect(segs.length, lessThanOrEqualTo(5));
    final fresh = Dev('newdevice123', tmp);
    await fresh.sync(oss);
    expect(fresh.snapshot(), a.snapshot());
  });

  test('远端被清空（换了存储桶）：各设备自动把自己知道的数据补回去', () async {
    var oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    a.notes.addEntry(kind: Kind.note, body: 'A 的记录');
    b.notes.addEntry(kind: Kind.note, body: 'B 的记录');
    await a.sync(oss);
    await b.sync(oss);
    await a.sync(oss);
    oss = MemoryRemote(id: 'oss'); // 新存储桶，推送进度却还记着
    final r = await a.sync(oss);
    expect(r.pushed, greaterThan(0), reason: '发现远端缺自己的数据，重新推送');
    expect(r.republished, greaterThan(0), reason: '顺带补上 B 的数据');
    final c = Dev('lapccccccccc', tmp);
    await c.sync(oss);
    expect(c.notes.repo.inbox().length, 2);
  });

  test('中间缺一段：先停在缺口前，缺的段出现后补齐', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp, segmentSize: 2);
    for (var i = 0; i < 6; i++) {
      a.notes.addEntry(kind: Kind.note, body: '记录$i');
    }
    await a.sync(oss);
    final keys = oss.objects.keys.where((k) => k.startsWith('ops/')).toList()..sort();
    final hidden = keys[1];
    final saved = oss.objects.remove(hidden)!;
    final b = Dev('phbbbbbbbbbb', tmp);
    final probe = MemoryRemote(id: 'oss')..objects.addAll(oss.objects);
    await b.engine.sync(probe);
    expect(b.store.knownSeq(a.id), 2);
    oss.objects[hidden] = saved;
    await b.sync(oss);
    expect(b.store.knownSeq(a.id), a.store.lastSeq);
    expect(b.snapshot(), a.snapshot());
  });

  test('不同设备上传同一附件只存一次，远端清空可以补回', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    final bytes = utf8.encode('same PDF content');
    final sha = await a.blobs.addBytes(bytes);
    await b.blobs.addBytes(bytes);
    for (final d in [a, b]) {
      final e = d.notes.addEntry(kind: Kind.note, body: d.id);
      d.notes.addAttachment(owner: e, name: '${d.id}.pdf', mime: 'application/pdf', size: bytes.length, sha: sha);
    }
    expect((await a.sync(oss)).blobsUp, 1);
    final original = oss.objects[blobKey(sha)];
    expect((await b.sync(oss)).blobsUp, 0);
    expect(oss.objects[blobKey(sha)], same(original));
    oss.objects.clear();
    expect((await b.sync(oss)).blobsUp, 1);
    expect((await b.sync(oss)).blobsUp, 0);
  });

  test('附件：上传加密内容，另一台设备按需下载并校验', () async {
    final oss = MemoryRemote(id: 'oss');
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    a.engine.cipher = await SyncCipher.fromPassphrase('pw');
    b.engine.cipher = await SyncCipher.fromPassphrase('pw');
    final bytes = List<int>.generate(50000, (i) => i % 251);
    final sha = await a.blobs.addBytes(bytes);
    final e = a.notes.addEntry(kind: Kind.note, body: '白板照片');
    a.notes.addAttachment(owner: e, name: '白板.jpg', mime: 'image/jpeg', size: bytes.length, sha: sha);
    final r = await a.sync(oss);
    expect(r.blobsUp, 1);
    await b.sync(oss);
    expect(b.blobs.has(sha), isFalse);
    expect(b.engine.missingBlobCount(), 1);
    expect(await b.engine.downloadBlob(sha, [oss]), isTrue);
    expect(await b.blobs.read(sha), bytes);
    final again = await a.sync(oss);
    expect(again.blobsUp, 0, reason: '已上传的不重复上传');
  });

  test('经真实 HTTP Hub（Tailscale 中转）同步，Hub 只保存密文', () async {
    final hubDir = Directory('${tmp.path}/hub')..createSync();
    final server = HubServer(store: FolderRemote(hubDir.path), token: 'tok', port: 0);
    await server.start();
    addTearDown(server.stop);
    final url = 'http://127.0.0.1:${server.boundPort}';
    final a = Dev('pcaaaaaaaaaa', tmp), b = Dev('phbbbbbbbbbb', tmp);
    a.engine.cipher = await SyncCipher.fromPassphrase('pw');
    b.engine.cipher = await SyncCipher.fromPassphrase('pw');
    final lin = a.notes.createPerson(name: '林老师');
    a.notes.addEntry(kind: Kind.question, body: '雨量站日累计采用哪个时区？', persons: {lin});
    await a.sync(HubRemote([url], 'tok'));
    await b.sync(HubRemote([url], 'tok'));
    expect(b.notes.repo.openQuestionsFor(personIds: {lin}).single.body, '雨量站日累计采用哪个时区？');
    final onDisk = hubDir
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => latin1.decode(f.readAsBytesSync()))
        .join();
    expect(onDisk.contains('时区'), isFalse);
    final devs = await b.engine.devices(HubRemote([url], 'tok'));
    expect(devs.map((d) => d.name).toSet(), {'设备pcaaaaaaaaaa', '设备phbbbbbbbbbb'});
    expect(await b.engine.test(HubRemote([url], 'tok')), contains('连接正常'));
    final offline = await b.engine.sync(HubRemote(['http://127.0.0.1:1'], 'tok', timeout: const Duration(seconds: 1)));
    expect(offline.offline, isTrue);
  });
}
