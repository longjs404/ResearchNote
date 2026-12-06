import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'remote.dart';

/// 经 Tailscale（或局域网）访问 Hub 的远端。可以填多个地址，哪个通用哪个。
class HubRemote extends RemoteStore {
  HubRemote(List<String> urls, this.token, {http.Client? client, this.timeout = const Duration(seconds: 8)})
      : urls = [for (final u in urls) u.replaceAll(RegExp(r'/+$'), '')],
        _http = client ?? http.Client();

  final List<String> urls;
  final String token;
  final Duration timeout;
  final http.Client _http;

  /// 上次连通的地址（优先再用它）。
  String? activeUrl;

  @override
  String get id => 'hub';

  @override
  String get label => 'Tailscale Hub';

  Map<String, String> get _auth => {'Authorization': 'Bearer $token'};

  Future<http.Response> _send(String method, String path, {Map<String, String>? query, List<int>? body}) async {
    if (urls.isEmpty) throw RemoteException('没有填写 Hub 地址');
    final order = [?activeUrl, ...urls.where((u) => u != activeUrl)];
    RemoteException? last;
    for (final base in order) {
      final uri = Uri.parse('$base$path').replace(queryParameters: query);
      final req = http.Request(method, uri)..headers.addAll(_auth);
      if (body != null) {
        req.bodyBytes = body;
        req.headers['Content-Type'] = 'application/octet-stream';
      }
      try {
        final r = await http.Response.fromStream(await _http.send(req).timeout(timeout)).timeout(timeout * 4);
        activeUrl = base;
        if (r.statusCode == 401) throw RemoteException('Hub 令牌不正确', status: 401);
        if (r.statusCode == 403) throw RemoteException('Hub 拒绝了这台设备的地址（只允许 Tailscale 和本机）', status: 403);
        return r;
      } on TimeoutException {
        last = RemoteException('连接 Hub 超时（$base）', network: true);
      } on SocketException catch (e) {
        last = RemoteException('连不上 Hub（$base）：${e.message}', network: true);
      } on http.ClientException catch (e) {
        last = RemoteException('连不上 Hub（$base）：${e.message}', network: true);
      }
    }
    activeUrl = null;
    throw last!;
  }

  static String _path(String key) => '/rn/v1/o/${key.split('/').map(Uri.encodeComponent).join('/')}';

  /// 检查 Hub 是否在线（不需要令牌）。
  Future<Map<String, dynamic>> ping() async {
    final r = await _send('GET', '/rn/v1/ping');
    if (r.statusCode != 200) throw RemoteException('Hub 返回 ${r.statusCode}', status: r.statusCode);
    final m = jsonDecode(utf8.decode(r.bodyBytes));
    if (m is! Map || m['app'] != 'researchnote-hub') throw RemoteException('这个地址上不是 ResearchNote Hub');
    return m.cast<String, dynamic>();
  }

  @override
  Future<RemotePage> listPage(String prefix, {String? startAfter, int maxKeys = 1000}) async {
    final r = await _send('GET', '/rn/v1/list', query: {
      'prefix': prefix,
      'max-keys': '$maxKeys',
      'start-after': ?startAfter,
    });
    if (r.statusCode != 200) throw RemoteException('Hub 列举失败：${r.statusCode}', status: r.statusCode);
    final m = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    final keys = (m['keys'] as List?) ?? const [];
    return RemotePage([
      for (final k in keys) RemoteObject('${(k as Map)['k']}', (k['s'] as num?)?.toInt() ?? 0),
    ], truncated: m['truncated'] == true);
  }

  @override
  Future<Uint8List?> get(String key) async {
    final r = await _send('GET', _path(key));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw RemoteException('Hub 读取失败：${r.statusCode}', status: r.statusCode);
    return r.bodyBytes;
  }

  @override
  Future<void> put(String key, List<int> data) async {
    if (!isSafeKey(key)) throw RemoteException('不合法的键：$key');
    final r = await _send('PUT', _path(key), body: data);
    if (r.statusCode != 200) throw RemoteException('Hub 写入失败：${r.statusCode}', status: r.statusCode);
  }

  @override
  Future<void> delete(String key) async {
    final r = await _send('DELETE', _path(key));
    if (r.statusCode != 200 && r.statusCode != 404) {
      throw RemoteException('Hub 删除失败：${r.statusCode}', status: r.statusCode);
    }
  }

  @override
  Future<void> close() async => _http.close();
}
