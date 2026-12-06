import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// 本机的附件存储：按内容的 SHA-256 存放，同样的文件只存一份。
class BlobStore {
  BlobStore(this.root);

  final String root;

  File file(String sha) => File(p.join(root, sha.substring(0, 2), sha));

  bool has(String sha) => sha.length == 64 && file(sha).existsSync();

  static String shaOf(List<int> bytes) => sha256.convert(bytes).toString();

  Future<String> addBytes(List<int> bytes) async {
    final sha = shaOf(bytes);
    final f = file(sha);
    if (!f.existsSync()) {
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
    }
    return sha;
  }

  Future<String> addFile(String path) async => addBytes(await File(path).readAsBytes());

  Future<Uint8List?> read(String sha) async {
    final f = file(sha);
    return f.existsSync() ? f.readAsBytes() : null;
  }

  /// 写入下载来的内容；内容与指纹不符时拒绝。
  Future<bool> write(String sha, List<int> bytes) async {
    if (shaOf(bytes) != sha) return false;
    await addBytes(bytes);
    return true;
  }

  Future<int> usedBytes() async {
    final dir = Directory(root);
    if (!dir.existsSync()) return 0;
    var n = 0;
    await for (final e in dir.list(recursive: true)) {
      if (e is File) n += await e.length();
    }
    return n;
  }
}
