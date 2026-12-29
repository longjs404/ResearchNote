import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:rn_sync/rn_sync.dart';

import '../core/store.dart';
import '../core/util.dart';
import 'blobs.dart';

/// 需要用户处理的同步问题（口令不对、配置错误等）。
class SyncException implements Exception {
  SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一个远端的一次同步结果。
class RemoteSyncResult {
  RemoteSyncResult(this.remoteId, this.label);

  final String remoteId;
  final String label;
  int pushed = 0;
  int pulled = 0;
  int republished = 0;
  int compacted = 0;
  int blobsUp = 0;
  int blobsDown = 0;
  String? error;
  bool offline = false;
  DateTime at = DateTime.now();

  bool get ok => error == null;

  String get summary {
    if (error != null) return error!;
    final parts = <String>[
      if (pushed > 0) '上传 $pushed 条',
      if (pulled > 0) '收到 $pulled 条',
      if (republished > 0) '代传 $republished 条',
      if (blobsUp > 0) '上传附件 $blobsUp 个',
      if (blobsDown > 0) '下载附件 $blobsDown 个',
    ];
    return parts.isEmpty ? '已是最新' : parts.join('，');
  }
}

/// 设备信息（设置页的设备列表）。
class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.lastSync,
    this.seq = 0,
  });

  final String id;
  final String name;
  final String platform;
  final int lastSync;
  final int seq;
}

List<int> encodeSegment(String device, int from, int to, List<Op> ops) => utf8.encode(
  jsonEncode({
    'v': 1,
    'device': device,
    'from': from,
    'to': to,
    'ops': [for (final o in ops) o.toJson()],
  }),
);

List<Op> decodeSegment(List<int> bytes) {
  final m = asMap(jsonDecode(utf8.decode(bytes)));
  return [for (final o in asList(m['ops'])) Op.fromJson(asMap(o))];
}

/// 同步引擎：把本机改动打包成“段”推到远端，再把别的设备的段拉下来合并。
///
/// 远端只需要列举、读、写、删；每个远端各记各的推送进度。一次同步通常只有一次列举请求。
class SyncEngine {
  SyncEngine({
    required this.store,
    required this.blobs,
    required this.deviceName,
    required this.platform,
    this.segmentSize = 400,
    this.compactThreshold = 48,
    this.keepRecent = 8,
  });

  final NoteStore store;
  final BlobStore blobs;
  String deviceName;
  final String platform;
  final int segmentSize;
  final int compactThreshold;
  final int keepRecent;

  SyncCipher _cipher = SyncCipher.plain();
  final Set<String> _keychecked = {};

  SyncCipher get cipher => _cipher;

  set cipher(SyncCipher c) {
    _cipher = c;
    _keychecked.clear();
  }

  String get me => store.deviceId;

  // ───────────────────────── 主流程 ─────────────────────────

  Future<RemoteSyncResult> sync(RemoteStore r, {bool uploadBlobs = true, bool verifyBlobs = false, int downloadBlobLimit = 0}) async {
    final res = RemoteSyncResult(r.id, r.label);
    try {
      await _ensureKeycheck(r);
      final listing = await r.listAll(opsPrefix);
      final groups = groupSegments([for (final o in listing) ?parseSegmentKey(o.key, size: o.size)]);
      final pushedSegs = await _push(r, groups[me] ?? const [], res);
      await _pull(r, groups, res);
      await _republish(r, groups, res);
      if (pushedSegs.isNotEmpty) await _compactOwn(r, [...?groups[me], ...pushedSegs], res);
      await _writeDeviceInfo(r);
      if (uploadBlobs) await _uploadBlobs(r, res, verifyBlobs || listing.isEmpty);
      if (downloadBlobLimit > 0) await downloadMissingBlobs([r], limit: downloadBlobLimit, res: res);
    } on SyncException catch (e) {
      res.error = e.message;
    } on CipherException catch (e) {
      res.error = e.message;
    } on RemoteException catch (e) {
      res.error = e.message;
      res.offline = e.network;
    }
    return res;
  }

  Future<void> _ensureKeycheck(RemoteStore r) async {
    if (_keychecked.contains(_scope(r))) return;
    final obj = await r.get(keycheckKey);
    if (obj == null) {
      await r.put(keycheckKey, await _cipher.keycheckObject());
    } else {
      switch (await _cipher.verifyKeycheck(obj)) {
        case KeycheckStatus.ok:
          break;
        case KeycheckStatus.needPassphrase:
          throw SyncException('${r.label} 里的数据已加密：请在 设置 › 同步 里填写加密口令');
        case KeycheckStatus.wrongPassphrase:
          throw SyncException('加密口令与其他设备不一致（${r.label}）：请检查口令');
        case KeycheckStatus.remoteIsPlain:
          // 以前没加密，现在开始加密：之后上传的数据都是密文，旧数据仍可读
          await r.put(keycheckKey, await _cipher.keycheckObject());
      }
    }
    _keychecked.add(_scope(r));
  }

  // The same transport can point at several buckets, prefixes or Hub roots.
  String _scope(RemoteStore r) {
    if (r is OssRemote) return 'oss:${r.config.endpoint}/${r.config.bucket}/${r.prefix}';
    if (r is FolderRemote) return 'folder:${r.root}';
    if (r is HubRemote) return 'hub:${r.urls.join('|')}';
    return r.id;
  }

  // Only fill uncovered ranges. An interrupted upload can leave later
  // segments present even when an earlier range needs repair.
  Iterable<(int, int)> _gaps(List<SegmentRef> segments, int last) sync* {
    var next = 1;
    for (final s in segments) {
      while (next <= last && next < s.from) {
        final end = min(last, min(s.from - 1, next + segmentSize - 1));
        yield (next, end);
        next = end + 1;
      }
      next = max(next, s.to + 1);
    }
    while (next <= last) {
      final end = min(last, next + segmentSize - 1);
      yield (next, end);
      next = end + 1;
    }
  }

  Future<List<SegmentRef>> _push(RemoteStore r, List<SegmentRef> ownSegs, RemoteSyncResult res) async {
    final out = <SegmentRef>[];
    final last = store.lastSeq;
    for (final (from, to) in _gaps(ownSegs, last)) {
      final ops = store.opsOfDevice(me, from, to);
      if (ops.length != to - from + 1) throw SyncException('本机操作记录不完整，请检查备份');
      final key = segmentKey(me, from, to);
      await r.put(key, await _cipher.seal(encodeSegment(me, from, to, ops), key));
      res.pushed += ops.length;
      out.add(SegmentRef(key, me, from, to));
    }
    if (last > 0) store.markPushed(last);
    return out;
  }

  Future<void> _pull(RemoteStore r, Map<String, List<SegmentRef>> groups, RemoteSyncResult res) async {
    for (final e in groups.entries) {
      if (e.key == me) continue;
      var known = store.knownSeq(e.key);
      for (final s in e.value) {
        if (s.to <= known) continue;
        final data = await r.get(s.key);
        if (data == null) continue; // 刚被合并删除；下次同步会看到大段
        final ops = decodeSegment(await _cipher.open(data, s.key))
            .where((o) => o.device == e.key && o.seq >= s.from && o.seq <= s.to)
            .toList();
        res.pulled += store.importOps(ops);
        known = store.knownSeq(e.key);
        await Future<void>.delayed(Duration.zero); // 让界面喘口气
      }
    }
  }

  /// 本机知道而远端没有的别的设备的改动，代为上传（让只开 OSS 的手机和只连 Hub 的电脑互通，也能修复被清空的远端）。
  Future<void> _republish(RemoteStore r, Map<String, List<SegmentRef>> groups, RemoteSyncResult res) async {
    for (final dev in store.knownDevices()) {
      if (dev == me) continue;
      final remoteSegments = groups[dev] ?? const <SegmentRef>[];
      for (final (from, to) in _gaps(remoteSegments, store.knownSeq(dev))) {
        final ops = store.opsOfDevice(dev, from, to);
        if (ops.length != to - from + 1) break;
        final key = segmentKey(dev, from, to);
        await r.put(key, await _cipher.seal(encodeSegment(dev, from, to, ops), key));
        res.republished += ops.length;
      }
    }
  }

  /// 本机推的小段太多时合并成一个大段（新设备第一次同步就快了）。
  Future<void> _compactOwn(RemoteStore r, List<SegmentRef> own, RemoteSyncResult res) async {
    final segs = {for (final s in own) s.key: s}.values.toList()..sort((a, b) => a.from.compareTo(b.from));
    if (segs.length <= compactThreshold) return;
    // Never re-seal a growing lifetime archive. Merge only bounded spans.
    final cold = segs.take(segs.length - keepRecent);
    final victims = <SegmentRef>[];
    final cap = max(64, segmentSize);
    for (final seg in cold) {
      if (seg.to - seg.from + 1 >= cap) continue;
      if (victims.isNotEmpty && (seg.from != victims.last.to + 1 || seg.to - victims.first.from >= cap)) {
        if (victims.length >= 2) break;
        victims.clear();
      }
      victims.add(seg);
    }
    if (victims.length < 2) return;
    final from = victims.first.from;
    final to = victims.map((s) => s.to).reduce(max);
    if (contiguousEnd(victims, start: from - 1) != to) return;
    final ops = store.opsOfDevice(me, from, to);
    if (ops.length != to - from + 1) return;
    final key = segmentKey(me, from, to);
    await r.put(key, await _cipher.seal(encodeSegment(me, from, to, ops), key));
    for (final v in victims) {
      if (v.key == key) continue;
      try {
        await r.delete(v.key);
        res.compacted++;
      } on RemoteException catch (e) {
        if (e.network) rethrow;
      }
    }
  }

  Future<void> _writeDeviceInfo(RemoteStore r) async {
    final mark = '$deviceName|${todayKey()}|${store.lastSeq ~/ 200}';
    if (store.db.meta('devinfo:${_scope(r)}') == mark) return;
    final key = deviceKey(me);
    final body = utf8.encode(
      jsonEncode({
        'id': me,
        'name': deviceName,
        'platform': platform,
        'last_sync': DateTime.now().millisecondsSinceEpoch,
        'seq': store.lastSeq,
      }),
    );
    await r.put(key, await _cipher.seal(body, key));
    store.db.setMeta('devinfo:${_scope(r)}', mark);
  }

  /// 远端上登记过的设备。
  Future<List<DeviceInfo>> devices(RemoteStore r) async {
    final out = <DeviceInfo>[];
    for (final o in await r.listAll(devicesPrefix)) {
      try {
        final data = await r.get(o.key);
        if (data == null) continue;
        final m = asMap(jsonDecode(utf8.decode(await _cipher.open(data, o.key))));
        out.add(
          DeviceInfo(
            id: asStr(m['id']),
            name: asStr(m['name']),
            platform: asStr(m['platform']),
            lastSync: asInt(m['last_sync']),
            seq: asInt(m['seq']),
          ),
        );
      } on CipherException {
        // 口令不同的设备，跳过
      }
    }
    out.sort((a, b) => b.lastSync.compareTo(a.lastSync));
    return out;
  }

  // ───────────────────────── 附件 ─────────────────────────

  Future<void> _uploadBlobs(RemoteStore r, RemoteSyncResult res, bool verify) async {
    final done = {
      for (final row in store.db.select('SELECT sha FROM blob_state WHERE remote = ?', [_scope(r)])) row['sha'] as String,
    };
    final shas = {
      for (final row in store.db.select("SELECT DISTINCT sha FROM attachments WHERE deleted = 0 AND sha != ''"))
        row['sha'] as String,
    };
    final candidates = (verify ? shas : shas.difference(done)).where(blobs.has).toList();
    if (candidates.isEmpty) return;
    // One prefix list for a batch, a narrow lookup for a single new file.
    // A second client may already have uploaded the same content.
    final prefix = candidates.length == 1 ? blobKey(candidates.single) : blobsPrefix;
    final existing = {for (final o in await r.listAll(prefix)) if (o.size > 0) o.key};
    for (final sha in candidates) {
      if (existing.contains(blobKey(sha))) {
        store.db.exec('INSERT OR IGNORE INTO blob_state(sha, remote) VALUES(?, ?)', [sha, _scope(r)]);
        continue;
      }
      final data = await blobs.read(sha);
      if (data == null) continue;
      final key = blobKey(sha);
      await r.put(key, await _cipher.seal(data, key));
      store.db.exec('INSERT OR IGNORE INTO blob_state(sha, remote) VALUES(?, ?)', [sha, _scope(r)]);
      res.blobsUp++;
    }
  }

  /// 下载一个附件（依次试各个远端）。成功返回真。
  Future<bool> downloadBlob(String sha, List<RemoteStore> remotes) async {
    if (blobs.has(sha)) return true;
    for (final r in remotes) {
      try {
        await _ensureKeycheck(r);
        final key = blobKey(sha);
        final data = await r.get(key);
        if (data == null) continue;
        final plain = await _cipher.open(data, key);
        if (await blobs.write(sha, plain)) {
          store.db.exec('INSERT OR IGNORE INTO blob_state(sha, remote) VALUES(?, ?)', [sha, _scope(r)]);
          return true;
        }
      } on RemoteException {
        continue;
      } on SyncException {
        continue;
      }
    }
    return false;
  }

  /// 本机缺的附件（电脑端默认自动下载）。
  Future<int> downloadMissingBlobs(List<RemoteStore> remotes, {int limit = 30, RemoteSyncResult? res}) async {
    var n = 0;
    for (final row in store.db.select("SELECT DISTINCT sha FROM attachments WHERE deleted = 0 AND sha != ''")) {
      if (n >= limit) break;
      final sha = row['sha'] as String;
      if (blobs.has(sha)) continue;
      if (await downloadBlob(sha, remotes)) {
        n++;
        if (res != null) res.blobsDown++;
      }
    }
    return n;
  }

  /// 测试连接：读写一个临时对象并核对口令。
  Future<String> test(RemoteStore r) async {
    final key = 'probe/${me}_${DateTime.now().millisecondsSinceEpoch}';
    await r.put(key, utf8.encode('ok'));
    final back = await r.get(key);
    await r.delete(key);
    if (back == null || utf8.decode(back) != 'ok') throw SyncException('${r.label} 读写不一致');
    _keychecked.remove(_scope(r));
    await _ensureKeycheck(r);
    final listing = await r.listAll(opsPrefix);
    final devs = groupSegments([for (final o in listing) ?parseSegmentKey(o.key)]).keys.length;
    return '${r.label} 连接正常：读写、列举都可以；加密口令${_cipher.encrypted ? '一致' : '未设置'}；已有 $devs 台设备的数据';
  }

  /// 有附件但本机没有文件的数量。
  int missingBlobCount() {
    var n = 0;
    for (final row in store.db.select("SELECT DISTINCT sha FROM attachments WHERE deleted = 0 AND sha != ''")) {
      if (!blobs.has(row['sha'] as String)) n++;
    }
    return n;
  }
}
