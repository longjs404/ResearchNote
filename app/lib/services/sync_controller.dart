import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rn_sync/rn_sync.dart';

import '../core/util.dart';
import '../sync/engine.dart';
import 'settings.dart';

enum SyncState { notConfigured, idle, syncing, ok, offline, error }

/// 同步的配置、定时和状态（界面上的同步图标、设置页都看这里）。
class SyncController extends ChangeNotifier {
  SyncController({required this.engine, required this.settings, required this.secrets});

  final SyncEngine engine;
  final LocalSettings settings;
  final SecretStore secrets;

  bool ossEnabled = false;
  OssConfig? oss;
  bool hubEnabled = false;
  List<String> hubUrls = [];
  String hubToken = '';
  String passphrase = '';
  bool autoDownloadBlobs = Platform.isWindows;

  /// 这台电脑自己运行着 Hub 时，直接读写 Hub 的文件夹（不经 HTTP）。
  FolderRemote? localHubStore;

  bool _running = false;
  bool _again = false;
  Timer? _timer;
  Timer? _debounce;
  bool _fast = false;
  DateTime? lastSyncAt;
  DateTime? lastAttemptAt;
  final Map<String, RemoteSyncResult> lastResults = {};
  final List<String> log = [];
  String? cipherError;

  bool get running => _running;

  int get pending => engine.store.unpushedCount;

  /// 是否配置了至少一个远端（不创建网络客户端，界面上频繁调用）。
  bool get hasRemotes =>
      (ossEnabled && oss != null && oss!.valid) ||
      localHubStore != null ||
      (hubEnabled && hubUrls.isNotEmpty && hubToken.isNotEmpty);

  SyncState get state {
    if (_running) return SyncState.syncing;
    if (cipherError != null) return SyncState.error;
    if (!hasRemotes) return SyncState.notConfigured;
    if (lastResults.isEmpty) return SyncState.idle;
    final results = lastResults.values.toList();
    if (results.any((r) => !r.ok && !r.offline)) return SyncState.error;
    if (results.every((r) => r.offline)) return SyncState.offline;
    return SyncState.ok;
  }

  String get stateText {
    final p = pending;
    switch (state) {
      case SyncState.notConfigured:
        return '未设置同步（数据只在本机）';
      case SyncState.idle:
        return p > 0 ? '$p 条改动待同步' : '等待同步';
      case SyncState.syncing:
        return '正在同步…';
      case SyncState.ok:
        return p > 0 ? '已存本机，$p 条改动待同步' : '已同步 ${lastSyncAt == null ? '' : fmtShort(lastSyncAt!)}';
      case SyncState.offline:
        return '离线：已存本机${p > 0 ? '，$p 条待同步' : ''}';
      case SyncState.error:
        return cipherError ?? lastResults.values.firstWhere((r) => !r.ok && !r.offline).error ?? '同步出错';
    }
  }

  // ───────────────────────── 配置 ─────────────────────────

  Future<void> load() async {
    final s = settings.section('sync');
    ossEnabled = s['oss_enabled'] == true;
    final ossRaw = asMap(s['oss']);
    oss = OssConfig.fromJson({...ossRaw, 'access_key_secret': await secrets.read('oss.secret') ?? ''});
    hubEnabled = s['hub_enabled'] == true;
    hubUrls = [for (final u in asList(s['hub_urls'])) asStr(u)];
    hubToken = await secrets.read('hub.token') ?? '';
    passphrase = await secrets.read('sync.passphrase') ?? '';
    autoDownloadBlobs = s.containsKey('auto_blobs') ? s['auto_blobs'] == true : Platform.isWindows;
    engine.deviceName = deviceName;
    await _setupCipher();
  }

  String get deviceName {
    final n = settings.deviceName.trim();
    if (n.isNotEmpty) return n;
    if (Platform.isAndroid) return '安卓手机';
    try {
      return Platform.localHostname;
    } catch (_) {
      return '电脑';
    }
  }

  Future<void> _setupCipher() async {
    cipherError = null;
    if (passphrase.isEmpty) {
      engine.cipher = SyncCipher.plain();
      return;
    }
    final tag = SyncCipher.passphraseTag(passphrase);
    final cached = await secrets.read('sync.key') ?? '';
    final parts = cached.split(':');
    try {
      if (parts.length == 2 && parts[0] == tag) {
        engine.cipher = SyncCipher.fromKeyBytes(base64.decode(parts[1]));
      } else {
        final key = await SyncCipher.deriveKeyBytes(passphrase);
        await secrets.write('sync.key', '$tag:${base64.encode(key)}');
        engine.cipher = SyncCipher.fromKeyBytes(key);
      }
    } catch (e) {
      cipherError = '加密口令无法使用：$e';
    }
  }

  Future<void> saveConfig({
    required bool ossEnabled,
    OssConfig? oss,
    required bool hubEnabled,
    required List<String> hubUrls,
    required String hubToken,
    required String passphrase,
    bool? autoDownloadBlobs,
  }) async {
    this.ossEnabled = ossEnabled && oss != null;
    this.oss = oss;
    this.hubEnabled = hubEnabled && hubUrls.isNotEmpty && hubToken.isNotEmpty;
    this.hubUrls = hubUrls;
    this.hubToken = hubToken;
    if (autoDownloadBlobs != null) this.autoDownloadBlobs = autoDownloadBlobs;
    final ossJson = oss?.toJson()?..remove('access_key_secret');
    settings.setSection('sync', {
      'oss_enabled': this.ossEnabled,
      'oss': ?ossJson,
      'hub_enabled': this.hubEnabled,
      'hub_urls': hubUrls,
      'auto_blobs': this.autoDownloadBlobs,
    });
    await secrets.write('oss.secret', oss?.accessKeySecret);
    await secrets.write('hub.token', hubToken);
    if (passphrase != this.passphrase) {
      this.passphrase = passphrase;
      await secrets.write('sync.passphrase', passphrase);
      await _setupCipher();
    }
    lastResults.clear();
    start();
    notifyListeners();
  }

  /// 用连接码一次填好 Hub、OSS 和口令（只覆盖连接码里有的部分）。
  Future<void> applyConnection(ConnectionInfo info) async {
    await saveConfig(
      ossEnabled: info.oss != null ? true : ossEnabled,
      oss: info.oss ?? oss,
      hubEnabled: info.hasHub ? true : hubEnabled,
      hubUrls: info.hasHub ? info.hubUrls : hubUrls,
      hubToken: info.hasHub ? info.hubToken : hubToken,
      passphrase: info.passphrase.isNotEmpty ? info.passphrase : passphrase,
    );
  }

  ConnectionInfo connectionInfo({bool includePassphrase = true, Map<String, dynamic> extra = const {}, List<String>? urls, String? token}) =>
      ConnectionInfo(
        hubUrls: urls ?? (hubEnabled ? hubUrls : const []),
        hubToken: token ?? (hubEnabled ? hubToken : ''),
        oss: ossEnabled ? oss : null,
        passphrase: includePassphrase ? passphrase : '',
        extra: extra,
      );

  List<RemoteStore> remotes() => [
        if (ossEnabled && oss != null && oss!.valid) OssRemote(oss!),
        if (localHubStore != null)
          localHubStore!
        else if (hubEnabled && hubUrls.isNotEmpty && hubToken.isNotEmpty)
          HubRemote(hubUrls, hubToken),
      ];

  /// 已启用远端的 (标识, 名称)，界面显示用。
  List<(String, String)> remoteLabels() => [
        if (ossEnabled && oss != null && oss!.valid) ('oss', '阿里云 OSS'),
        if (localHubStore != null)
          ('hub', '本机 Hub')
        else if (hubEnabled && hubUrls.isNotEmpty && hubToken.isNotEmpty)
          ('hub', 'Tailscale Hub'),
      ];

  Future<void> _closeAll(List<RemoteStore> list) async {
    for (final r in list) {
      if (r is! FolderRemote) await r.close();
    }
  }

  RemoteStore? remoteById(String id) {
    for (final r in remotes()) {
      if (r.id == id) return r;
    }
    return null;
  }

  // ───────────────────────── 同步 ─────────────────────────

  void _log(String line) {
    log.insert(0, '${fmtTime(DateTime.now())} $line');
    if (log.length > 80) log.removeLast();
  }

  Future<void> syncNow() async {
    if (_running) {
      _again = true;
      return;
    }
    final list = remotes();
    if (list.isEmpty || cipherError != null) {
      notifyListeners();
      return;
    }
    _running = true;
    lastAttemptAt = DateTime.now();
    notifyListeners();
    try {
      do {
        _again = false;
        for (final r in list) {
          final res = await engine.sync(r, downloadBlobLimit: autoDownloadBlobs ? 20 : 0);
          lastResults[r.id] = res;
          if (res.ok) lastSyncAt = DateTime.now();
          if (!res.ok || res.summary != '已是最新') _log('${r.label}：${res.summary}');
          await _closeAll([r]);
        }
      } while (_again);
    } catch (e) {
      _log('同步出错：$e');
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  /// 本地有改动后稍等几秒再推（连续记录时合并成一次）。
  void schedule({Duration delay = const Duration(seconds: 8)}) {
    if (!settings.autoSync || !hasRemotes) {
      notifyListeners();
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(delay, syncNow);
    notifyListeners();
  }

  void start() {
    _timer?.cancel();
    _timer = null;
    if (!settings.autoSync || !hasRemotes) return;
    final interval = Duration(seconds: _fast ? 20 : settings.syncIntervalSec);
    _timer = Timer.periodic(interval, (_) => syncNow());
  }

  /// 会议页开着时加快同步（两台设备同时记同一场会）。
  set fast(bool v) {
    if (_fast == v) return;
    _fast = v;
    start();
  }

  Future<String> test(String id) async {
    final r = remoteById(id);
    if (r == null) throw SyncException('没有启用这个远端');
    try {
      return await engine.test(r);
    } on RemoteException catch (e) {
      throw SyncException(e.message);
    } on CipherException catch (e) {
      throw SyncException(e.message);
    } finally {
      await _closeAll([r]);
    }
  }

  Future<List<DeviceInfo>> devices() async {
    final list = remotes();
    try {
      for (final r in list) {
        try {
          return await engine.devices(r);
        } catch (_) {
          continue;
        }
      }
      return const [];
    } finally {
      await _closeAll(list);
    }
  }

  Future<bool> fetchBlob(String sha) async {
    final list = remotes();
    try {
      return await engine.downloadBlob(sha, list);
    } finally {
      await _closeAll(list);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
