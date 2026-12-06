import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rn_sync/rn_sync.dart';

import '../core/util.dart';
import 'paths.dart';
import 'settings.dart';
import 'sync_controller.dart';

/// 在这台电脑上运行 Hub（应用开着时有效；要 24 小时运行请用单独的 ResearchNoteHub.exe）。
class HubController extends ChangeNotifier {
  HubController({required this.paths, required this.settings, required this.secrets, required this.sync});

  final AppPaths paths;
  final LocalSettings settings;
  final SecretStore secrets;
  final SyncController sync;

  HubServer? _server;
  Timer? _mirrorTimer;
  bool _mirroring = false;
  int _mirrorRuns = 0;
  MirrorReport? lastMirror;
  DateTime? lastMirrorAt;
  String? error;
  List<String> addresses = [];
  final List<String> log = [];

  bool get running => _server?.running ?? false;

  Map<String, dynamic> get _cfg => settings.section('hub_server');

  bool get enabled => _cfg['enabled'] == true;
  int get port => asInt(_cfg['port'], 8765);
  bool get allowLan => _cfg['allow_lan'] != false;
  bool get mirrorOss => _cfg['mirror_oss'] != false;

  int get requests => _server?.requests ?? 0;
  String get lastClient => _server?.lastClient ?? '';

  Future<String> token() async {
    var t = await secrets.read('hub_server.token') ?? '';
    if (t.isEmpty) {
      t = newRandomToken();
      await secrets.write('hub_server.token', t);
    }
    return t;
  }

  Future<void> resetToken() async {
    await secrets.write('hub_server.token', newRandomToken());
    if (running) {
      await stop();
      await start();
    }
  }

  void _log(String line) {
    log.insert(0, '${fmtTime(DateTime.now())} $line');
    if (log.length > 100) log.removeLast();
    notifyListeners();
  }

  Future<void> saveConfig({
    required bool enabled,
    required int port,
    required bool allowLan,
    required bool mirrorOss,
  }) async {
    settings.setSection('hub_server', {
      'enabled': enabled,
      'port': port,
      'allow_lan': allowLan,
      'mirror_oss': mirrorOss,
    });
    if (running) await stop();
    if (enabled) await start();
    notifyListeners();
  }

  Future<void> start() async {
    if (running) return;
    error = null;
    final store = FolderRemote(paths.hubStoreDir, id: 'hub', label: '本机 Hub');
    final s = HubServer(store: store, token: await token(), port: port, allowLan: allowLan, log: _log);
    try {
      await s.start();
    } catch (e) {
      error = '端口 $port 无法使用（可能已有 Hub 在运行）：$e';
      notifyListeners();
      return;
    }
    _server = s;
    sync.localHubStore = store;
    sync.start();
    final addrs = await localAddresses();
    addresses = [
      for (final a in addrs.tailscale) 'http://$a:$port',
      if (allowLan)
        for (final a in addrs.lan) 'http://$a:$port',
    ];
    _mirrorTimer = Timer.periodic(const Duration(seconds: 60), (_) => mirrorNow());
    unawaited(mirrorNow());
    notifyListeners();
    unawaited(sync.syncNow());
  }

  Future<void> stop() async {
    _mirrorTimer?.cancel();
    _mirrorTimer = null;
    await _server?.stop();
    _server = null;
    sync.localHubStore = null;
    sync.start();
    notifyListeners();
  }

  /// 与 OSS 互相补齐（只开 OSS 的手机也能和这台电脑同步）。
  Future<void> mirrorNow() async {
    final oss = sync.oss;
    if (!running || !mirrorOss || !sync.ossEnabled || oss == null || _mirroring) return;
    _mirroring = true;
    final remote = OssRemote(oss);
    try {
      lastMirror = await mirrorStores(FolderRemote(paths.hubStoreDir), remote, blobs: _mirrorRuns % 10 == 0);
      _mirrorRuns++;
      lastMirrorAt = DateTime.now();
      if (lastMirror!.copied > 0 || lastMirror!.pruned > 0) _log('OSS 镜像：$lastMirror');
    } on RemoteException catch (e) {
      _log('OSS 镜像失败：$e');
    } finally {
      _mirroring = false;
      await remote.close();
      notifyListeners();
    }
  }

  /// 给手机和其他电脑用的连接码（Hub 地址 + 令牌，再加上本机的 OSS 设置和口令）。
  Future<String> connectionCode({bool includePassphrase = true, Map<String, dynamic> extra = const {}}) async {
    final urls = addresses.isEmpty ? ['http://127.0.0.1:$port'] : addresses;
    return ConnectionCode.encode(
      sync.connectionInfo(includePassphrase: includePassphrase, extra: extra, urls: urls, token: await token()),
    );
  }

  @override
  void dispose() {
    _mirrorTimer?.cancel();
    _server?.stop();
    super.dispose();
  }
}
