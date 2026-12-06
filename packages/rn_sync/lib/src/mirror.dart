import 'keys.dart';
import 'remote.dart';

/// 一次镜像的结果。
class MirrorReport {
  int copiedToA = 0;
  int copiedToB = 0;
  int pruned = 0;
  final List<String> errors = [];

  int get copied => copiedToA + copiedToB;

  @override
  String toString() => '复制 $copied 个（到 A $copiedToA，到 B $copiedToB），清理 $pruned 个'
      '${errors.isEmpty ? '' : '，出错 ${errors.length} 个'}';
}

/// 在两个远端之间互相补齐（Hub 用它连接 OSS，让只开 OSS 的手机和只连 Tailscale 的电脑也能同步）。
///
/// 只复制对方缺的：改动段按覆盖范围判断（不会把已经合并掉的小段复制回去），
/// 附件和设备信息按键判断。对象都是加密后的原样，不需要口令。
Future<MirrorReport> mirrorStores(RemoteStore a, RemoteStore b, {bool blobs = true}) async {
  final report = MirrorReport();

  Future<void> copy(RemoteStore from, RemoteStore to, String key, {required bool toB}) async {
    try {
      final data = await from.get(key);
      if (data == null) return;
      await to.put(key, data);
      if (toB) {
        report.copiedToB++;
      } else {
        report.copiedToA++;
      }
    } on RemoteException catch (e) {
      if (e.network) rethrow;
      report.errors.add('$key：$e');
    }
  }

  // keycheck
  final ka = await a.get(keycheckKey);
  final kb = await b.get(keycheckKey);
  if (ka != null && kb == null) {
    await b.put(keycheckKey, ka);
    report.copiedToB++;
  } else if (kb != null && ka == null) {
    await a.put(keycheckKey, kb);
    report.copiedToA++;
  }

  // 设备信息
  final da = {for (final o in await a.listAll(devicesPrefix)) o.key};
  final db = {for (final o in await b.listAll(devicesPrefix)) o.key};
  for (final k in da.difference(db)) {
    await copy(a, b, k, toB: true);
  }
  for (final k in db.difference(da)) {
    await copy(b, a, k, toB: false);
  }

  // 改动段
  final sa = [for (final o in await a.listAll(opsPrefix)) ?parseSegmentKey(o.key, size: o.size)];
  final sb = [for (final o in await b.listAll(opsPrefix)) ?parseSegmentKey(o.key, size: o.size)];
  final ga = groupSegments(sa), gb = groupSegments(sb);
  for (final dev in {...ga.keys, ...gb.keys}) {
    final la = ga[dev] ?? const <SegmentRef>[];
    final lb = gb[dev] ?? const <SegmentRef>[];
    for (final s in la) {
      if (!lb.any((t) => t.contains(s))) await copy(a, b, s.key, toB: true);
    }
    for (final s in lb) {
      if (!la.any((t) => t.contains(s))) await copy(b, a, s.key, toB: false);
    }
  }
  // 一边合并过的小段，在两边都清理掉（大段已经在两边都有了）
  for (final store in [a, b]) {
    final segs = [for (final o in await store.listAll(opsPrefix)) ?parseSegmentKey(o.key, size: o.size)];
    for (final list in groupSegments(segs).values) {
      for (final s in list) {
        final covered = list.any((t) => t.key != s.key && t.contains(s) && (t.to - t.from) > (s.to - s.from));
        if (covered) {
          try {
            await store.delete(s.key);
            report.pruned++;
          } on RemoteException catch (e) {
            if (e.network) rethrow;
            report.errors.add('${s.key}：$e');
          }
        }
      }
    }
  }

  // 附件
  if (blobs) {
    final ba = {for (final o in await a.listAll(blobsPrefix)) o.key};
    final bb = {for (final o in await b.listAll(blobsPrefix)) o.key};
    for (final k in ba.difference(bb)) {
      await copy(a, b, k, toB: true);
    }
    for (final k in bb.difference(ba)) {
      await copy(b, a, k, toB: false);
    }
  }
  return report;
}
