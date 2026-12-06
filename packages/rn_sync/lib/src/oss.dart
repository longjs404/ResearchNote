import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'remote.dart';

/// 阿里云 OSS 的出错说明（中文）。
const _ossErrors = {
  'NoSuchBucket': '存储桶不存在：请检查 Bucket 名称和地域（Endpoint）',
  'AccessDenied': '没有权限：请确认 AccessKey 对这个存储桶有读、写、删除和列举权限',
  'InvalidAccessKeyId': 'AccessKey ID 不正确或已停用',
  'SignatureDoesNotMatch': 'AccessKey Secret 不正确',
  'RequestTimeTooSkewed': '这台设备的时间不准，请打开系统的自动设置时间',
  'InvalidBucketName': '存储桶名称不合法',
};

/// 按 OSS V4 签名的要求编码：只保留 A-Z a-z 0-9 - _ . ~（路径里再保留 /）。
String ossUriEncode(String s, {bool keepSlash = false}) {
  final out = StringBuffer();
  for (final b in utf8.encode(s)) {
    final c = String.fromCharCode(b);
    final unreserved =
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || '-_.~'.contains(c);
    if (unreserved || (keepSlash && c == '/')) {
      out.write(c);
    } else {
      out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String _two(int n) => n.toString().padLeft(2, '0');

String ossStamp(DateTime utc) =>
    '${utc.year}${_two(utc.month)}${_two(utc.day)}T${_two(utc.hour)}${_two(utc.minute)}${_two(utc.second)}Z';

/// OSS V4 签名（OSS4-HMAC-SHA256），算法与官方 SDK 一致（测试里有官方 SDK 算出的签名）。
class OssSigner {
  OssSigner({required this.accessKeyId, required this.secret, required this.region});

  final String accessKeyId;
  final String secret;
  final String region;

  static String canonicalRequest(String method, String bucket, String key, Map<String, String> query,
      Map<String, String> headers, List<String> additional) {
    final uri = ossUriEncode(bucket.isEmpty ? '/' : '/$bucket/$key', keepSlash: true);
    final q = query.entries.map((e) => (ossUriEncode(e.key), e.value.isEmpty ? null : ossUriEncode(e.value))).toList()
      ..sort((a, b) {
        final c = a.$1.compareTo(b.$1);
        return c != 0 ? c : (a.$2 ?? '').compareTo(b.$2 ?? '');
      });
    final qs = q.map((p) => p.$2 == null ? p.$1 : '${p.$1}=${p.$2}').join('&');
    final lower = {for (final e in headers.entries) e.key.toLowerCase(): e.value.trim()};
    final names = lower.keys
        .where((n) => n.startsWith('x-oss-') || n == 'content-type' || n == 'content-md5' || additional.contains(n))
        .toList()
      ..sort();
    final canon = names.map((n) => '$n:${lower[n]}\n').join();
    return [method, uri, qs, canon, (List.of(additional)..sort()).join(';'), 'UNSIGNED-PAYLOAD'].join('\n');
  }

  List<int> signingKey(String date) {
    var k = Hmac(sha256, utf8.encode('aliyun_v4$secret')).convert(utf8.encode(date)).bytes;
    k = Hmac(sha256, k).convert(utf8.encode(region)).bytes;
    k = Hmac(sha256, k).convert(utf8.encode('oss')).bytes;
    return Hmac(sha256, k).convert(utf8.encode('aliyun_v4_request')).bytes;
  }

  /// 返回加上 x-oss-date、x-oss-content-sha256、Authorization 的新头部。
  Map<String, String> sign(String method, String bucket, String key, Map<String, String> query,
      Map<String, String> headers,
      {required DateTime when, List<String> additional = const []}) {
    final stamp = ossStamp(when.toUtc());
    final date = stamp.substring(0, 8);
    final h = {...headers, 'x-oss-date': stamp, 'x-oss-content-sha256': 'UNSIGNED-PAYLOAD'};
    final add = additional.map((a) => a.toLowerCase()).toList()..sort();
    final creq = canonicalRequest(method, bucket, key, query, h, add);
    final scope = '$date/$region/oss/aliyun_v4_request';
    final sts = ['OSS4-HMAC-SHA256', stamp, scope, sha256.convert(utf8.encode(creq)).toString()].join('\n');
    final sig = Hmac(sha256, signingKey(date)).convert(utf8.encode(sts)).toString();
    var auth = 'OSS4-HMAC-SHA256 Credential=$accessKeyId/$scope';
    if (add.isNotEmpty) auth += ',AdditionalHeaders=${add.join(';')}';
    h['Authorization'] = '$auth,Signature=$sig';
    return h;
  }
}

/// OSS 设置。每台设备各存一份（密钥放在系统安全存储里）。
class OssConfig {
  const OssConfig({
    required this.endpoint,
    required this.bucket,
    required this.accessKeyId,
    required this.accessKeySecret,
    this.regionOverride = '',
    this.prefix = 'researchnote/',
  });

  final String endpoint;
  final String bucket;
  final String accessKeyId;
  final String accessKeySecret;

  /// 手动填写的地域（一般留空，从 Endpoint 推出来）。
  final String regionOverride;
  final String prefix;

  /// 没填地域时从 Endpoint 推出来。
  String get region => regionOverride.trim().isNotEmpty ? regionOverride.trim() : regionFromEndpoint(endpoint);

  bool get valid =>
      endpoint.trim().isNotEmpty &&
      region.isNotEmpty &&
      bucket.trim().isNotEmpty &&
      accessKeyId.trim().isNotEmpty &&
      accessKeySecret.trim().isNotEmpty;

  /// “oss-cn-beijing.aliyuncs.com” → “cn-beijing”。
  static String regionFromEndpoint(String endpoint) {
    final host = endpoint.trim().replaceFirst(RegExp(r'^https?://'), '').split('/').first;
    final m = RegExp(r'^oss-([a-z0-9-]+?)(-internal)?\.aliyuncs\.com$').firstMatch(host);
    return m?.group(1) ?? '';
  }

  /// 前缀统一成以 / 结尾（空前缀表示存储桶根目录）。
  static String normalizePrefix(String p) {
    var s = p.trim().replaceAll('\\', '/');
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    if (s.isNotEmpty && !s.endsWith('/')) s = '$s/';
    return s;
  }

  Map<String, dynamic> toJson() => {
        'endpoint': endpoint,
        'region': regionOverride,
        'bucket': bucket,
        'access_key_id': accessKeyId,
        'access_key_secret': accessKeySecret,
        'prefix': prefix,
      };

  static OssConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String s(String k) => (raw[k] ?? '').toString().trim();
    final c = OssConfig(
      endpoint: s('endpoint'),
      regionOverride: s('region'),
      bucket: s('bucket'),
      accessKeyId: s('access_key_id'),
      accessKeySecret: s('access_key_secret'),
      prefix: normalizePrefix(raw.containsKey('prefix') ? s('prefix') : 'researchnote/'),
    );
    return c.valid ? c : null;
  }

  @override
  bool operator ==(Object other) => other is OssConfig && jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// 极简 OSS 客户端：PUT、GET、DELETE、ListObjectsV2。
class OssClient {
  OssClient(this.config, {http.Client? client, this.timeout = const Duration(seconds: 30)})
      : host = config.endpoint.trim().replaceFirst(RegExp(r'^https?://'), '').replaceAll(RegExp(r'/+$'), ''),
        signer = OssSigner(accessKeyId: config.accessKeyId.trim(), secret: config.accessKeySecret.trim(), region: config.region),
        _http = client ?? http.Client();

  final OssConfig config;
  final String host;
  final OssSigner signer;
  final Duration timeout;
  final http.Client _http;

  /// 本机时间与 OSS 服务器时间的差（毫秒）：手机时间不准时自动校正。
  int clockOffsetMs = 0;

  String get bucket => config.bucket.trim();

  Future<http.Response> _send(String method, String key,
      {Map<String, String> query = const {}, List<int>? body, String? contentType, bool retried = false}) async {
    final headers = <String, String>{'Content-Type': ?contentType};
    final when = DateTime.now().toUtc().add(Duration(milliseconds: clockOffsetMs));
    final signed = signer.sign(method, bucket, key, query, headers, when: when);
    final qs = (query.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
        .map((e) => '${ossUriEncode(e.key)}=${ossUriEncode(e.value)}')
        .join('&');
    final url = 'https://$bucket.$host/${ossUriEncode(key, keepSlash: true)}${qs.isEmpty ? '' : '?$qs'}';
    final req = http.Request(method, Uri.parse(url))..headers.addAll(signed);
    if (body != null) req.bodyBytes = body;
    late http.Response r;
    try {
      r = await http.Response.fromStream(await _http.send(req).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw RemoteException('连接 OSS 超时', network: true);
    } on SocketException catch (e) {
      throw RemoteException('连不上 OSS：${e.message}', network: true);
    } on HandshakeException catch (e) {
      throw RemoteException('连不上 OSS：${e.message}', network: true);
    } on http.ClientException catch (e) {
      throw RemoteException('连不上 OSS：${e.message}', network: true);
    }
    if (r.statusCode < 400 || (method == 'GET' && r.statusCode == 404 && key.isNotEmpty)) return r;
    if (method == 'DELETE' && r.statusCode == 404) return r;
    var code = '', message = utf8.decode(r.bodyBytes, allowMalformed: true);
    String? serverTime;
    try {
      final doc = XmlDocument.parse(message);
      code = doc.findAllElements('Code').firstOrNull?.innerText ?? '';
      message = doc.findAllElements('Message').firstOrNull?.innerText ?? message;
      serverTime = doc.findAllElements('ServerTime').firstOrNull?.innerText;
    } catch (_) {}
    if (code == 'RequestTimeTooSkewed' && !retried) {
      final server = DateTime.tryParse(serverTime ?? '') ?? _httpDate(r.headers['date']);
      if (server != null) {
        clockOffsetMs = server.toUtc().difference(DateTime.now().toUtc()).inMilliseconds;
        return _send(method, key, query: query, body: body, contentType: contentType, retried: true);
      }
    }
    throw RemoteException(_ossErrors[code] ?? 'OSS 返回错误 ${r.statusCode} $code：$message',
        status: r.statusCode, code: code);
  }

  static DateTime? _httpDate(String? v) {
    if (v == null) return null;
    try {
      return HttpDate.parse(v);
    } catch (_) {
      return null;
    }
  }

  Future<void> put(String key, List<int> data) =>
      _send('PUT', key, body: data, contentType: 'application/octet-stream');

  /// 对象不存在时返回 null。
  Future<Uint8List?> get(String key) async {
    final r = await _send('GET', key);
    return r.statusCode == 404 ? null : r.bodyBytes;
  }

  Future<void> delete(String key) => _send('DELETE', key);

  /// ListObjectsV2 的一页。返回的键是存储桶里的完整键。
  Future<RemotePage> listPage(String prefix, {String? startAfter, int maxKeys = 1000}) async {
    final r = await _send('GET', '', query: {
      'list-type': '2',
      'prefix': prefix,
      'max-keys': '$maxKeys',
      if (startAfter != null && startAfter.isNotEmpty) 'start-after': startAfter,
    });
    final doc = XmlDocument.parse(utf8.decode(r.bodyBytes));
    final objects = [
      for (final c in doc.findAllElements('Contents'))
        RemoteObject(c.findElements('Key').firstOrNull?.innerText ?? '',
            int.tryParse(c.findElements('Size').firstOrNull?.innerText ?? '') ?? 0),
    ];
    final truncated = (doc.findAllElements('IsTruncated').firstOrNull?.innerText ?? 'false') == 'true';
    return RemotePage(objects, truncated: truncated);
  }

  void close() => _http.close();
}

/// 把 OSS 存储桶里的一个前缀当作同步远端。
class OssRemote extends RemoteStore {
  OssRemote(this.config, {http.Client? client, Duration timeout = const Duration(seconds: 30)})
      : client = OssClient(config, client: client, timeout: timeout),
        prefix = OssConfig.normalizePrefix(config.prefix);

  final OssConfig config;
  final OssClient client;
  final String prefix;

  @override
  String get id => 'oss';

  @override
  String get label => '阿里云 OSS';

  @override
  Future<RemotePage> listPage(String keyPrefix, {String? startAfter, int maxKeys = 1000}) async {
    final page = await client.listPage('$prefix$keyPrefix',
        startAfter: startAfter == null ? null : '$prefix$startAfter', maxKeys: maxKeys);
    return RemotePage([
      for (final o in page.objects)
        if (o.key.startsWith(prefix)) RemoteObject(o.key.substring(prefix.length), o.size),
    ], truncated: page.truncated);
  }

  @override
  Future<Uint8List?> get(String key) => client.get('$prefix$key');

  @override
  Future<void> put(String key, List<int> data) {
    if (!isSafeKey(key)) throw RemoteException('不合法的键：$key');
    return client.put('$prefix$key', data);
  }

  @override
  Future<void> delete(String key) => client.delete('$prefix$key');

  @override
  Future<void> close() async => client.close();
}
