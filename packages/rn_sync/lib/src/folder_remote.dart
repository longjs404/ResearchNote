import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'remote.dart';

/// 本地文件夹当作远端：Hub 用它保存数据；也可以指向网盘或 NAS 上的共享文件夹。
class FolderRemote extends RemoteStore {
  FolderRemote(this.root, {this.id = 'folder', this.label = '文件夹'});

  final String root;
  @override
  final String id;
  @override
  final String label;

  static final _rand = Random();

  File _file(String key) {
    if (!isSafeKey(key)) throw RemoteException('不合法的键：$key');
    return File(p.joinAll([root, ...key.split('/')]));
  }

  @override
  Future<RemotePage> listPage(String prefix, {String? startAfter, int maxKeys = 1000}) async {
    final slash = prefix.lastIndexOf('/');
    final dirKey = slash < 0 ? '' : prefix.substring(0, slash);
    final dir = Directory(dirKey.isEmpty ? root : p.joinAll([root, ...dirKey.split('/')]));
    if (!dir.existsSync()) return const RemotePage([]);
    final all = <RemoteObject>[];
    await for (final ent in dir.list(recursive: true, followLinks: false)) {
      if (ent is! File) continue;
      final rel = p.relative(ent.path, from: root).split(p.separator).join('/');
      if (rel.contains('.tmp-')) continue;
      if (!rel.startsWith(prefix)) continue;
      if (startAfter != null && rel.compareTo(startAfter) <= 0) continue;
      try {
        all.add(RemoteObject(rel, ent.lengthSync()));
      } on FileSystemException {
        // 列举时恰好被删掉
      }
    }
    all.sort((a, b) => a.key.compareTo(b.key));
    if (all.length > maxKeys) return RemotePage(all.sublist(0, maxKeys), truncated: true);
    return RemotePage(all);
  }

  @override
  Future<Uint8List?> get(String key) async {
    final f = _file(key);
    try {
      return await f.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> put(String key, List<int> data) async {
    final f = _file(key);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp-${_rand.nextInt(1 << 32).toRadixString(36)}');
    await tmp.writeAsBytes(data, flush: true);
    try {
      await tmp.rename(f.path);
    } on FileSystemException {
      // Windows 上目标已存在时先删再改名
      if (f.existsSync()) await f.delete();
      await tmp.rename(f.path);
    }
  }

  @override
  Future<void> delete(String key) async {
    final f = _file(key);
    try {
      await f.delete();
    } on PathNotFoundException {
      // 已经不在了
    }
  }

  /// 已占用空间（字节）。
  Future<int> usedBytes() async {
    final dir = Directory(root);
    if (!dir.existsSync()) return 0;
    var total = 0;
    await for (final ent in dir.list(recursive: true, followLinks: false)) {
      if (ent is File) {
        try {
          total += ent.lengthSync();
        } on FileSystemException {
          // 忽略
        }
      }
    }
    return total;
  }
}
