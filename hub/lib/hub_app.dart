import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:qr/qr.dart';
import 'package:rn_sync/rn_sync.dart';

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
      HubConfig(port: 8765, token: randomToken(), dataDir: 'hub_data', allowLan: true, mirrorSeconds: 60);

  Map<String, dynamic> toJson() => {
        '说明': '端口、令牌、数据文件夹（相对 exe 所在文件夹）、是否允许局域网直连、与 OSS 镜像的间隔秒数；'
            'oss 留 null 表示不连接 OSS。修改后重启 Hub 生效。',
        'port': port,
        'token': token,
        'data_dir': dataDir,
        'allow_lan': allowLan,
        'mirror_seconds': mirrorSeconds,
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
      mirrorSeconds: ((m['mirror_seconds'] as num?)?.toInt() ?? 60).clamp(10, 3600),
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
      sb.write(top && bottom
          ? '█'
          : top
              ? '▀'
              : bottom
                  ? '▄'
                  : ' ');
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
  int _mirrorRuns = 0;
  IOSink? _logSink;

  String get dataPath => p.isAbsolute(config.dataDir) ? config.dataDir : p.join(baseDir, config.dataDir);

  void log(String line) {
    final t = DateTime.now().toString().substring(0, 19);
    final s = '[$t] $line';
    out.writeln(s);
    _logSink?.writeln(s);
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
    _logSink = logFile.openWrite(mode: FileMode.append);
    final s = HubServer(
      store: FolderRemote(dataPath, id: 'hub', label: 'Hub'),
      token: config.token,
      port: config.port,
      allowLan: config.allowLan,
      log: log,
    );
    try {
      await s.start();
    } on SocketException catch (e) {
      throw StateError('端口 ${config.port} 无法使用（Hub 可能已经在运行，或被其他程序占用）：${e.message}');
    }
    server = s;
    if (config.oss != null) {
      _mirrorTimer = Timer.periodic(Duration(seconds: config.mirrorSeconds), (_) => mirrorOnce());
      unawaited(mirrorOnce());
    }
  }

  /// 与 OSS 互相补齐一次。附件每 10 次补一次（列举附件开销大一些）。
  Future<MirrorReport?> mirrorOnce() async {
    final oss = config.oss;
    if (oss == null || _mirroring) return null;
    _mirroring = true;
    final remote = OssRemote(oss);
    try {
      final rep = await mirrorStores(FolderRemote(dataPath), remote, blobs: _mirrorRuns % 10 == 0);
      _mirrorRuns++;
      if (rep.copied > 0 || rep.pruned > 0 || rep.errors.isNotEmpty) log('OSS 镜像：$rep');
      for (final e in rep.errors.take(3)) {
        log('  $e');
      }
      return rep;
    } on RemoteException catch (e) {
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
    File(s).writeAsStringSync('CreateObject("Wscript.Shell").Run """$quoted""", 0, False\r\n');
  }

  static void uninstall() {
    final s = scriptPath;
    if (s != null && File(s).existsSync()) File(s).deleteSync();
  }
}
