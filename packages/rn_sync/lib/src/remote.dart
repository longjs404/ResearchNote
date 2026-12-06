import 'dart:typed_data';

/// 远端存储里的一个对象。
class RemoteObject {
  const RemoteObject(this.key, this.size);

  final String key;
  final int size;

  @override
  String toString() => '$key($size)';
}

/// 列举结果的一页。
class RemotePage {
  const RemotePage(this.objects, {this.truncated = false});

  final List<RemoteObject> objects;
  final bool truncated;
}

/// 远端出错。[network] 为真表示连不上（离线、超时），而不是配置错误。
class RemoteException implements Exception {
  RemoteException(this.message, {this.network = false, this.status = 0, this.code = ''});

  final String message;
  final bool network;
  final int status;
  final String code;

  @override
  String toString() => message;
}

/// 同步用的远端：只需要列举、读、写、删四个操作。
///
/// 键一律用 `/` 分隔的相对路径，例如 `ops/<设备>/000000000001-000000000020.seg`。
abstract class RemoteStore {
  /// 稳定的标识，用来区分各远端的同步进度，例如 `oss`、`hub`。
  String get id;

  /// 给人看的名字。
  String get label;

  /// 列举一页：键以 [prefix] 开头、按字典序排在 [startAfter] 之后。
  Future<RemotePage> listPage(String prefix, {String? startAfter, int maxKeys = 1000});

  /// 对象不存在时返回 null。
  Future<Uint8List?> get(String key);

  Future<void> put(String key, List<int> data);

  /// 删除；对象不存在也算成功。
  Future<void> delete(String key);

  Future<void> close() async {}
}

extension RemoteListAll on RemoteStore {
  /// 列举全部（自动翻页）。
  Future<List<RemoteObject>> listAll(String prefix, {String? startAfter}) async {
    final out = <RemoteObject>[];
    var after = startAfter;
    while (true) {
      final page = await listPage(prefix, startAfter: after);
      out.addAll(page.objects);
      if (!page.truncated || page.objects.isEmpty) break;
      after = page.objects.last.key;
    }
    return out;
  }
}

/// 键只允许常见字符，防止路径穿越。
bool isSafeKey(String key) =>
    key.isNotEmpty &&
    key.length <= 512 &&
    !key.startsWith('/') &&
    !key.contains('..') &&
    !key.contains('//') &&
    RegExp(r'^[A-Za-z0-9._\-/]+$').hasMatch(key);
