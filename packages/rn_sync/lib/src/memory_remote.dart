import 'dart:collection';
import 'dart:typed_data';

import 'remote.dart';

/// 内存里的远端：测试用，也可以当作示例实现。
class MemoryRemote extends RemoteStore {
  MemoryRemote({this.id = 'mem', this.label = '内存', this.pageSize = 1000});

  @override
  final String id;
  @override
  final String label;

  /// 每页最多返回几个对象（测试翻页用）。
  final int pageSize;

  final SplayTreeMap<String, Uint8List> objects = SplayTreeMap();

  /// 置为真时所有请求都抛出网络错误（模拟离线）。
  bool offline = false;

  int requests = 0;

  void _check() {
    requests++;
    if (offline) throw RemoteException('$label 离线', network: true);
  }

  @override
  Future<RemotePage> listPage(String prefix, {String? startAfter, int maxKeys = 1000}) async {
    _check();
    final limit = maxKeys < pageSize ? maxKeys : pageSize;
    final out = <RemoteObject>[];
    var truncated = false;
    for (final e in objects.entries) {
      if (!e.key.startsWith(prefix)) continue;
      if (startAfter != null && e.key.compareTo(startAfter) <= 0) continue;
      if (out.length >= limit) {
        truncated = true;
        break;
      }
      out.add(RemoteObject(e.key, e.value.length));
    }
    return RemotePage(out, truncated: truncated);
  }

  @override
  Future<Uint8List?> get(String key) async {
    _check();
    final v = objects[key];
    return v == null ? null : Uint8List.fromList(v);
  }

  @override
  Future<void> put(String key, List<int> data) async {
    _check();
    if (!isSafeKey(key)) throw RemoteException('不合法的键：$key');
    objects[key] = Uint8List.fromList(data);
  }

  @override
  Future<void> delete(String key) async {
    _check();
    objects.remove(key);
  }
}
