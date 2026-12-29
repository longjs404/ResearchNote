import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:qr/qr.dart';
import 'package:rn_sync/rn_sync.dart';

import 'admin.dart';

/// Hub 的配置文件 ResearchNoteHub.json（放在 exe 旁边）。
class HubConfig {
  HubConfig({
    required this.port,
    required this.token,
    required this.dataDir,
    required this.allowLan,
    required this.mirrorSeconds,
    this.oss,
    this.extraUrls = const [],
  });

  int port;
  String token;
  String dataDir;
  bool allowLan;
  int mirrorSeconds;
  OssConfig? oss;

  /// 额外写进连接码的地址（例如 Tailscale 的 MagicDNS 名称）。
  List<String> extraUrls;

  static HubConfig defaults() =>
      HubConfig(port: 8765, token: randomToken(), dataDir: 'hub_data', allowLan: true, mirrorSeconds: 1800);

  Map<String, dynamic> toJson() => {
    '说明':
        '端口、令牌、数据文件夹（相对 exe 所在文件夹）、是否允许局域网直连、新数据到达后等待的秒数，0 表示仅手动；'
        'oss 留 null 表示不连接 OSS。也可以在管理页（http://127.0.0.1:端口/admin）里改，改了立即生效。',
    'port': port,
    'token': token,
    'data_dir': dataDir,
    'allow_lan': allowLan,
    'mirror_seconds': mirrorSeconds,
    'change_only': true,
    'extra_urls': extraUrls,
    'oss': oss?.toJson(),
  };

  static HubConfig fromJson(Map<String, dynamic> m) {
    final d = defaults();
    return HubConfig(
      port: (m['port'] as num?)?.toInt() ?? d.port,
      token: (m['token'] as String?)?.trim().isNotEmpty == true ? (m['token'] as String).trim() : d.token,
      dataDir: (m['data_dir'] as String?)?.trim().isNotEmpty == true ? m['data_dir'] as String : d.dataDir,
      allowLan: m['allow_lan'] as bool? ?? true,
      mirrorSeconds: m['change_only'] == true ? ((m['mirror_seconds'] as num?)?.toInt() ?? 1800).clamp(0, 86400) : 1800,
      extraUrls: [for (final u in (m['extra_urls'] as List?) ?? const []) '$u'],
      oss: OssConfig.fromJson(m['oss']),
    );
  }
}

/// 把连接码画成终端里的二维码（浅色模块用方块字符，黑底窗口上看起来就是正常的二维码）。
String terminalQr(String data) {
  final qr = QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.low);
  final img = QrImage(qr);
  final n = qr.moduleCount;
  const quiet = 2;
  bool light(int y, int x) {
    if (y < 0 || x < 0 || y >= n || x >= n) return true;
    return !img.isDark(y, x);
  }

  final sb = StringBuffer();
  for (var y = -quiet; y < n + quiet; y += 2) {
    for (var x = -quiet; x < n + quiet; x++) {
      final top = light(y, x);
      final bottom = y + 1 < n + quiet ? light(y + 1, x) : false;
      sb.write(
        top && bottom
            ? '█'
            : top
            ? '▀'
            : bottom
            ? '▄'
            : ' ',
      );
    }
    sb.writeln();
  }
  return sb.toString();
}

/// Hub 程序本体（命令行入口在 bin/researchnote_hub.dart）。
class HubApp {
  HubApp(this.baseDir, {IOSink? out}) : out = out ?? stdout;

  final String baseDir;
  final IOSink out;
  late HubConfig config;
  late String configPath;
  HubServer? server;
  Timer? _mirrorTimer;
  bool _mirroring = false;
  int _revision = 0;
  File get _pending => File(p.join(baseDir, '.pending-mirror'));

  void _received(String key) {
    _revision++;
    _pending.writeAsStringSync(DateTime.now().millisecondsSinceEpoch.toString());
    _scheduleMirror();
  }
  IOSink? _logSink;
  DateTime? startedAt;

  /// 最近的日志（管理页显示）。
  final List<String> logLines = [];
  String lastMirrorText = '';
  DateTime? lastMirrorAt;

  String get adminUrl => 'http://127.0.0.1:${server?.boundPort ?? config.port}/admin';

  String get dataPath => p.isAbsolute(config.dataDir) ? config.dataDir : p.join(baseDir, config.dataDir);

  void log(String line) {
    final t = DateTime.now().toString().substring(0, 19);
    final s = '[$t] $line';
    out.writeln(s);
    _logSink?.writeln(s);
    logLines.add(s);
    if (logLines.length > 200) logLines.removeRange(0, logLines.length - 200);
  }

  /// 读配置；没有就生成一份（随机令牌）。返回是否是新生成的。
  bool loadConfig([String? path]) {
    configPath = path ?? p.join(baseDir, 'ResearchNoteHub.json');
    final f = File(configPath);
    if (f.existsSync()) {
      config = HubConfig.fromJson((jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>());
      return false;
    }
    config = HubConfig.defaults();
    saveConfig();
    return true;
  }

  void saveConfig() => File(configPath).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config.toJson()));

  Future<List<String>> hubUrls() async {
    final addrs = await localAddresses();
    final urls = [
      ...config.extraUrls,
      for (final a in addrs.tailscale) 'http://$a:${config.port}',
      if (config.allowLan)
        for (final a in addrs.lan) 'http://$a:${config.port}',
    ];
    // 一个外部地址都没找到时（Tailscale 没开），至少给本机用的地址，连接码照样能用，地址可在应用里再改
    if (urls.isEmpty) urls.add('http://127.0.0.1:${config.port}');
    return urls;
  }

  Future<String> connectionCode() async =>
      ConnectionCode.encode(ConnectionInfo(hubUrls: await hubUrls(), hubToken: config.token, oss: config.oss));

  Future<void> start() async {
    Directory(dataPath).createSync(recursive: true);
    final logFile = File(p.join(baseDir, 'hub.log'));
    if (logFile.existsSync() && logFile.lengthSync() > 2 * 1024 * 1024) {
      logFile.renameSync(p.join(baseDir, 'hub.old.log'));
    }
    _logSink ??= logFile.openWrite(mode: FileMode.append);
    await _listen(config.port);
    startedAt ??= DateTime.now();
    _scheduleMirror();
  }

  Future<void> _listen(int port) async {
    final s = HubServer(
      store: FolderRemote(dataPath, id: 'hub', label: 'Hub'),
      token: config.token,
      port: port,
      allowLan: config.allowLan,
      log: log,
      extra: HubAdmin(this).handle,
      onWrite: _received,
    );
    try {
      await s.start();
    } on SocketException catch (e) {
      throw StateError('端口 $port 无法使用（Hub 可能已经在运行，或被其他程序占用）：${e.message}');
    }
    final old = server;
    server = s;
    if (old != null) {
      s.requests = old.requests;
      s.clients.addAll(old.clients);
    }
  }

  void _scheduleMirror() {
    _mirrorTimer?.cancel();
    _mirrorTimer = null;
    if (config.oss == null || config.mirrorSeconds == 0 || !_pending.existsSync()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = int.tryParse(_pending.readAsStringSync()) ?? now;
    final delay = last + config.mirrorSeconds * 1000 - now;
    _mirrorTimer = Timer(Duration(milliseconds: delay < 0 ? 0 : delay), () => mirrorOnce(blobs: true));
  }

  /// 管理页“保存”：端口、局域网、镜像间隔、额外地址、OSS。端口变了就换到新端口重新监听（先试新端口，成功了再关旧的）。
  Future<Map<String, Object?>> applySettings(Map<String, dynamic> m) async {
    var port = config.port;
    if (m.containsKey('port')) {
      final v = (m['port'] as num?)?.toInt() ?? port;
      if (v < 1024 || v > 65535) throw StateError('端口要在 1024～65535 之间');
      port = v;
    }
    if (m.containsKey('allowLan')) config.allowLan = m['allowLan'] == true;
    if (m.containsKey('mirrorSeconds')) {
      config.mirrorSeconds = ((m['mirrorSeconds'] as num?)?.toInt() ?? 1800).clamp(0, 86400);
    }
    if (m.containsKey('extraUrls')) {
      config.extraUrls = [for (final u in (m['extraUrls'] as List? ?? const [])) '$u'.trim()]
        ..removeWhere((u) => u.isEmpty);
    }
    if (m.containsKey('oss')) {
      final o = m['oss'];
      if (o == null) {
        config.oss = null;
      } else {
        final mm = Map<String, dynamic>.from(o as Map);
        if ('${mm['accessKeySecret'] ?? ''}'.isEmpty && config.oss != null) {
          mm['accessKeySecret'] = config.oss!.accessKeySecret;
        }
        final c = OssConfig.fromJson(mm);
        if (c == null || !c.valid) throw StateError('OSS 的 Endpoint、Bucket、AccessKey 都要填');
        config.oss = c;
      }
    }
    final portChanged = port != (server?.boundPort ?? config.port);
    final lanChanged = server != null && server!.allowLan != config.allowLan;
    if (portChanged || lanChanged) {
      final old = server;
      if (portChanged) {
        // 先在新端口起一个，成功了再关旧的（失败就保持原样）
        final keep = server;
        server = null;
        try {
          await _listen(port);
        } catch (e) {
          server = keep;
          rethrow;
        }
        config.port = port;
        // 旧端口的连接稍后关闭，先让这次回复发出去
        Timer(const Duration(milliseconds: 800), () => keep?.stop());
      } else {
        server = null;
        await old?.stop();
        await _listen(config.port);
      }
      log('设置已更新：端口 ${config.port}，${config.allowLan ? '允许' : '不允许'}局域网');
    }
    saveConfig();
    _scheduleMirror();
    return {'ok': true, 'port': config.port, 'text': portChanged ? '已改为端口 ${config.port}' : '已保存，立即生效'};
  }

  void resetToken() {
    config.token = randomToken();
    server?.token = config.token;
    saveConfig();
    log('已重新生成令牌：各设备需要重新扫连接码');
  }

  Future<String> testOss(OssConfig? c) async {
    if (c == null) return '还没有填 OSS';
    var cfg = c;
    if (c.accessKeySecret.isEmpty && config.oss != null) {
      cfg = OssConfig.fromJson({...c.toJson(), 'accessKeySecret': config.oss!.accessKeySecret}) ?? c;
    }
    final r = OssRemote(cfg);
    try {
      final page = await r.listPage('', maxKeys: 5);
      return '连接成功：${cfg.bucket} 可以读写（前缀 ${cfg.prefix} 下已有 ${page.objects.length}${page.truncated ? '+' : ''} 个对象）';
    } on RemoteException catch (e) {
      return '连接失败：$e';
    } finally {
      await r.close();
    }
  }

  /// 管理页显示的全部状态。
  Future<Map<String, Object?>> status() async {
    final urls = await hubUrls();
    final code = await connectionCode();
    final up = startedAt == null ? Duration.zero : DateTime.now().difference(startedAt!);
    String human(Duration d) => d.inDays > 0
        ? '${d.inDays} 天 ${d.inHours % 24} 小时'
        : d.inHours > 0
        ? '${d.inHours} 小时 ${d.inMinutes % 60} 分'
        : '${d.inMinutes} 分钟';
    final devices = <Map<String, Object>>[];
    final opsDir = Directory(p.join(dataPath, 'ops'));
    if (opsDir.existsSync()) {
      for (final d in opsDir.listSync().whereType<Directory>()) {
        var ops = 0;
        var last = 0;
        for (final f in d.listSync().whereType<File>()) {
          final ref = parseSegmentKey('ops/${p.basename(d.path)}/${p.basename(f.path)}');
          if (ref != null) ops = ref.to > ops ? ref.to : ops;
          final t = f.lastModifiedSync().millisecondsSinceEpoch;
          if (t > last) last = t;
        }
        devices.add({'id': p.basename(d.path), 'ops': ops, 'last': last});
      }
    }
    devices.sort((a, b) => (b['last'] as int).compareTo(a['last'] as int));
    var objects = 0, bytes = 0;
    final root = Directory(dataPath);
    if (root.existsSync()) {
      for (final f in root.listSync(recursive: true).whereType<File>()) {
        if (p.basename(f.path).startsWith('.')) continue;
        objects++;
        bytes += f.lengthSync();
      }
    }
    final s = server;
    String kind(String a) {
      final addr = InternetAddress.tryParse(a);
      if (addr == null) return '';
      if (HubServer.isLoopback(addr)) return '本机';
      if (isTailscaleAddress(addr)) return 'Tailscale';
      if (isLanAddress(addr)) return '局域网';
      return '其他';
    }

    final o = config.oss;
    return {
      'version': hubVersion,
      'port': s?.boundPort ?? config.port,
      'started': startedAt?.toString().substring(0, 19) ?? '',
      'uptime': human(up),
      'requests': s?.requests ?? 0,
      'dataPath': dataPath,
      'allowLan': config.allowLan,
      'mirrorSeconds': config.mirrorSeconds,
      'extraUrls': config.extraUrls,
      'urls': urls,
      'code': code,
      'qr': qrSvg(code),
      'windows': Platform.isWindows,
      'startup': Platform.isWindows && WindowsStartup.installed,
      'oss': o == null
          ? null
          : {
              'endpoint': o.endpoint,
              'bucket': o.bucket,
              'accessKeyId': o.accessKeyId,
              'prefix': o.prefix,
              'region': o.regionOverride,
            },
      'mirror': {'text': lastMirrorText, 'at': lastMirrorAt?.millisecondsSinceEpoch ?? 0},
      'storage': {'objects': objects, 'bytes': bytes},
      'devices': devices,
      'clients': [
        for (final e in (s?.clients.entries.toList() ?? [])..sort((a, b) => b.value.$1.compareTo(a.value.$1)))
          {'address': e.key, 'kind': kind(e.key), 'count': e.value.$2, 'last': e.value.$1.millisecondsSinceEpoch},
      ],
      'log': logLines.length > 120 ? logLines.sublist(logLines.length - 120) : logLines,
    };
  }

  /// 用默认浏览器打开管理页。
  Future<void> openAdmin() async {
    final url = adminUrl;
    try {
      if (Platform.isWindows) {
        await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [url]);
      } else {
        await Process.start('xdg-open', [url]);
      }
    } catch (_) {
      // 没有浏览器（例如服务器）就算了，地址已经印在窗口里
    }
  }

  /// 与 OSS 互相补齐一次。仅由本地写入或用户手动触发。
  Future<MirrorReport?> mirrorOnce({bool force = false, bool blobs = false}) async {
    final oss = config.oss;
    if (oss == null || _mirroring) return null;
    _mirrorTimer?.cancel();
    final started = _revision;
    _mirroring = true;
    final remote = OssRemote(oss);
    try {
      final rep = await mirrorStores(FolderRemote(dataPath), remote, blobs: blobs || force);
      if (started == _revision && rep.errors.isEmpty && _pending.existsSync()) {
        _pending.deleteSync();
      }
      lastMirrorAt = DateTime.now();
      lastMirrorText =
          '${lastMirrorAt.toString().substring(11, 19)} ${rep.errors.isEmpty ? '正常' : '有 ${rep.errors.length} 个错误'}：$rep';
      if (rep.copied > 0 || rep.pruned > 0 || rep.errors.isNotEmpty) log('OSS 镜像：$rep');
      for (final e in rep.errors.take(3)) {
        log('  $e');
      }
      return rep;
    } on RemoteException catch (e) {
      lastMirrorAt = DateTime.now();
      lastMirrorText = '${lastMirrorAt.toString().substring(11, 19)} 失败：$e';
      log('OSS 镜像失败：$e');
      return null;
    } finally {
      _mirroring = false;
      await remote.close();
    }
  }

  Future<void> stop() async {
    _mirrorTimer?.cancel();
    await server?.stop();
    await _logSink?.flush();
    await _logSink?.close();
    _logSink = null;
  }
}

/// Windows 开机自启：在“启动”文件夹放一个隐藏窗口运行的 VBS 脚本。
class WindowsStartup {
  static String? get _dir {
    final appData = Platform.environment['APPDATA'];
    if (appData == null) return null;
    return p.join(appData, 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup');
  }

  static String? get scriptPath => _dir == null ? null : p.join(_dir!, 'ResearchNoteHub.vbs');

  static bool get installed => scriptPath != null && File(scriptPath!).existsSync();

  static void install(String exePath) {
    final s = scriptPath;
    if (s == null) throw StateError('找不到“启动”文件夹');
    final quoted = exePath.replaceAll('"', '""');
    File(s).writeAsStringSync('CreateObject("Wscript.Shell").Run """$quoted"" --background", 0, False\r\n');
  }

  static void uninstall() {
    final s = scriptPath;
    if (s != null && File(s).existsSync()) File(s).deleteSync();
  }
}
