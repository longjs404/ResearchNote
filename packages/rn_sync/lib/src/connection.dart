import 'dart:convert';
import 'dart:io';

import 'oss.dart';

/// 连接码里的内容：Hub 地址和令牌、OSS 设置、加密口令，以及应用自己的附加设置（如大模型）。
class ConnectionInfo {
  const ConnectionInfo({
    this.hubUrls = const [],
    this.hubToken = '',
    this.oss,
    this.passphrase = '',
    this.extra = const {},
  });

  final List<String> hubUrls;
  final String hubToken;
  final OssConfig? oss;
  final String passphrase;

  /// 应用自定义的附加内容（例如大模型设置），原样带过去。
  final Map<String, dynamic> extra;

  bool get hasHub => hubUrls.isNotEmpty && hubToken.isNotEmpty;
}

/// 连接码：`RN1.` + base64url(zlib(JSON))。等同密码，只发给自己的设备。
class ConnectionCode {
  static const prefix = 'RN1.';

  static bool looksLike(String text) => text.trim().startsWith(prefix);

  static String encode(ConnectionInfo info) {
    final m = <String, dynamic>{
      'v': 1,
      if (info.hubUrls.isNotEmpty) 'h': info.hubUrls,
      if (info.hubToken.isNotEmpty) 't': info.hubToken,
      if (info.oss != null)
        'o': {
          'e': info.oss!.endpoint,
          'r': info.oss!.toJson()['region'],
          'b': info.oss!.bucket,
          'k': info.oss!.accessKeyId,
          's': info.oss!.accessKeySecret,
          'p': info.oss!.prefix,
        },
      if (info.passphrase.isNotEmpty) 'x': info.passphrase,
      if (info.extra.isNotEmpty) 'a': info.extra,
    };
    final z = ZLibCodec(level: 9).encode(utf8.encode(jsonEncode(m)));
    return prefix + base64Url.encode(z).replaceAll('=', '');
  }

  static ConnectionInfo parse(String text) {
    final code = text.replaceAll(RegExp(r'\s'), '');
    if (!code.startsWith(prefix)) throw const FormatException('这不是 ResearchNote 连接码（应以 RN1. 开头）');
    var body = code.substring(prefix.length);
    body += '=' * ((4 - body.length % 4) % 4);
    final Map m;
    try {
      m = jsonDecode(utf8.decode(ZLibCodec().decode(base64Url.decode(body)))) as Map;
    } catch (_) {
      throw const FormatException('连接码不完整，请重新复制或扫码');
    }
    final urls = (m['h'] is List ? m['h'] as List : const []).map((e) => '$e').where((e) => e.isNotEmpty).toList();
    final o = m['o'];
    final oss = o is Map
        ? OssConfig.fromJson({
            'endpoint': o['e'],
            'region': o['r'],
            'bucket': o['b'],
            'access_key_id': o['k'],
            'access_key_secret': o['s'],
            'prefix': o['p'] ?? 'researchnote/',
          })
        : null;
    final info = ConnectionInfo(
      hubUrls: urls,
      hubToken: '${m['t'] ?? ''}',
      oss: oss,
      passphrase: '${m['x'] ?? ''}',
      extra: m['a'] is Map ? (m['a'] as Map).cast<String, dynamic>() : const {},
    );
    if (!info.hasHub && info.oss == null && info.extra.isEmpty) {
      throw const FormatException('连接码里既没有 Hub 也没有 OSS 设置');
    }
    return info;
  }
}

/// 把“地址”文本（每行一个，或用逗号、空格分隔）拆成列表，并补上 http:// 和默认端口。
List<String> splitHubUrls(String text, {int defaultPort = 8765}) {
  final out = <String>[];
  for (var s in text.split(RegExp(r'[\s,，;；]+'))) {
    s = s.trim();
    if (s.isEmpty) continue;
    if (!s.contains('://')) s = 'http://$s';
    final u = Uri.tryParse(s);
    if (u == null || u.host.isEmpty) continue;
    final withPort = u.hasPort ? u : u.replace(port: defaultPort);
    out.add(withPort.toString().replaceAll(RegExp(r'/+$'), ''));
  }
  return out;
}
