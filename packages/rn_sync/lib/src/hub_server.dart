import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'remote.dart';

const hubVersion = '1.2.0';

/// 是否是 Tailscale 分配的地址（100.64.0.0/10 或 fd7a:115c:a1e0::/48）。
bool isTailscaleAddress(InternetAddress a) {
  final v4 = _asV4(a);
  if (v4 != null) return v4[0] == 100 && (v4[1] & 0xC0) == 64;
  final b = a.rawAddress;
  return b.length == 16 && b[0] == 0xfd && b[1] == 0x7a && b[2] == 0x11 && b[3] == 0x5c && b[4] == 0xa1 && b[5] == 0xe0;
}

/// 局域网地址（10/8、172.16/12、192.168/16、169.254/16、fe80::/10、fc00::/7）。
bool isLanAddress(InternetAddress a) {
  final v4 = _asV4(a);
  if (v4 != null) {
    return v4[0] == 10 ||
        (v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31) ||
        (v4[0] == 192 && v4[1] == 168) ||
        (v4[0] == 169 && v4[1] == 254);
  }
  final b = a.rawAddress;
  return b.length == 16 && ((b[0] == 0xfe && (b[1] & 0xC0) == 0x80) || (b[0] & 0xFE) == 0xfc);
}

List<int>? _asV4(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length == 4) return b;
  // ::ffff:a.b.c.d
  if (b.length == 16 && b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) return b.sublist(12);
  return null;
}

bool _isLoopback(InternetAddress a) {
  final v4 = _asV4(a);
  if (v4 != null) return v4[0] == 127;
  return a.isLoopback;
}

/// 这台电脑上的 Tailscale 地址和局域网地址（显示给用户、写进连接码）。
Future<({List<String> tailscale, List<String> lan})> localAddresses() async {
  final ts = <String>[], lan = <String>[];
  try {
    for (final ni in await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.any)) {
      for (final a in ni.addresses) {
        if (isTailscaleAddress(a)) {
          if (a.type == InternetAddressType.IPv4) ts.insert(0, a.address);
        } else if (isLanAddress(a) && a.type == InternetAddressType.IPv4) {
          lan.add(a.address);
        }
      }
    }
  } catch (_) {
    // 某些系统上列举网卡会失败
  }
  return (tailscale: ts, lan: lan);
}

typedef HubLog = void Function(String line);

/// Hub：把一个远端（通常是本地文件夹）通过 HTTP 提供给经 Tailscale 连进来的设备。
///
/// 它只存取加密后的对象，不需要口令，也看不到笔记内容。
class HubServer {
  HubServer({
    required this.store,
    required this.token,
    this.port = 8765,
    this.allowLan = true,
    this.allowAny = false,
    this.log,
    this.maxBodyBytes = 200 * 1024 * 1024,
    this.extra,
    this.onWrite,
  });

  final RemoteStore store;
  final void Function(String key)? onWrite;

  /// 令牌（管理页可以重置，不用重启）。
  String token;
  final int port;

  /// 额外的请求处理（Hub 的管理页）：返回 true 表示已处理。在来源地址检查之后、令牌检查之前调用。
  final Future<bool> Function(HttpRequest req)? extra;

  /// 最近访问过的地址 → （最后时间，请求数）。
  final Map<String, (DateTime, int)> clients = {};

  /// 允许局域网地址（同一 Wi-Fi 下直连）。
  final bool allowLan;

  /// 不限制来源地址（仅测试或特殊网络使用）。
  final bool allowAny;
  final HubLog? log;
  final int maxBodyBytes;

  HttpServer? _server;
  int requests = 0;
  String lastClient = '';
  DateTime? lastRequestAt;

  bool get running => _server != null;

  int get boundPort => _server?.port ?? port;

  Future<void> start() async {
    if (_server != null) return;
    HttpServer s;
    try {
      s = await HttpServer.bind(InternetAddress.anyIPv6, port, v6Only: false);
    } on SocketException {
      s = await HttpServer.bind(InternetAddress.anyIPv4, port);
    }
    s.autoCompress = false;
    _server = s;
    s.listen(_handle, onError: (Object e) => log?.call('连接出错：$e'));
    log?.call('Hub 已启动，端口 ${s.port}');
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
    log?.call('Hub 已停止');
  }

  /// 本机地址（127.0.0.1、::1，或 IPv4 映射的回环）。
  static bool isLoopback(InternetAddress a) => _isLoopback(a);

  bool _allowed(InternetAddress a) =>
      allowAny || _isLoopback(a) || isTailscaleAddress(a) || (allowLan && isLanAddress(a));

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    requests++;
    lastRequestAt = DateTime.now();
    try {
      final remote = req.connectionInfo?.remoteAddress;
      lastClient = remote?.address ?? '';
      if (remote != null && !_allowed(remote)) {
        await _json(res, 403, {'error': '只允许 Tailscale、局域网和本机访问'});
        return;
      }
      final path = req.uri.path;
      final ex = extra;
      if (ex != null && await ex(req)) return;
      if (remote != null && path.startsWith('/rn/v1/') && path != '/rn/v1/ping') {
        final c = clients[remote.address];
        clients[remote.address] = (DateTime.now(), (c?.$2 ?? 0) + 1);
      }
      if (path == '/rn/v1/ping') {
        await _json(res, 200, {'app': 'researchnote-hub', 'version': hubVersion});
        return;
      }
      if (req.headers.value('authorization') != 'Bearer $token') {
        await _json(res, 401, {'error': '令牌不正确'});
        return;
      }
      if (path == '/rn/v1/list' && req.method == 'GET') {
        final q = req.uri.queryParameters;
        final max = (int.tryParse(q['max-keys'] ?? '') ?? 1000).clamp(1, 1000);
        final page = await store.listPage(q['prefix'] ?? '', startAfter: q['start-after'], maxKeys: max);
        await _json(res, 200, {
          'keys': [
            for (final o in page.objects) {'k': o.key, 's': o.size},
          ],
          'truncated': page.truncated,
        });
        return;
      }
      if (path.startsWith('/rn/v1/o/')) {
        final key = path.substring('/rn/v1/o/'.length).split('/').map(Uri.decodeComponent).join('/');
        if (!isSafeKey(key)) {
          await _json(res, 400, {'error': '不合法的键'});
          return;
        }
        switch (req.method) {
          case 'GET':
            final data = await store.get(key);
            if (data == null) {
              await _json(res, 404, {'error': '不存在'});
            } else {
              res.statusCode = 200;
              res.headers.contentType = ContentType.binary;
              res.headers.contentLength = data.length;
              res.add(data);
              await res.close();
            }
            return;
          case 'PUT':
            final builder = BytesBuilder(copy: false);
            await for (final chunk in req) {
              builder.add(chunk);
              if (builder.length > maxBodyBytes) {
                await _json(res, 413, {'error': '文件太大'});
                return;
              }
            }
            await store.put(key, builder.takeBytes());
            if (key.startsWith('ops/') || key.startsWith('blobs/')) onWrite?.call(key);
            await _json(res, 200, {'ok': true});
            return;
          case 'DELETE':
            await store.delete(key);
            await _json(res, 200, {'ok': true});
            return;
        }
      }
      await _json(res, 404, {'error': '没有这个接口'});
    } catch (e) {
      log?.call('处理请求出错：$e');
      try {
        await _json(res, 500, {'error': '$e'});
      } catch (_) {}
    }
  }

  static Future<void> json(HttpResponse res, int status, Object body) => _json(res, status, body);

  static Future<void> _json(HttpResponse res, int status, Object body) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    await res.close();
  }
}
