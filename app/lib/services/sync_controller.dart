import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:longjs_linkhub/change_sync.dart';
import 'package:longjs_linkhub/managed_oss.dart';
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

  ManagedOss? managed;
  bool get automatic => managed?.automatic(settings.autoSync) ?? settings.autoSync;
  bool ossEnabled = false;
  OssConfig? oss;
  bool hubEnabled = false;
  List<String> hubUrls = [];
  String hubToken = '';
  String passphrase = '';
  bool autoDownloadBlobs = Platform.isWindows;

  /// 这台电脑自己运行着 Hub 时，直接读写 Hub 的文件夹（不经 HTTP）。
  FolderRemote? localHubStore;
  Future<void> Function()? beforeHubSync;
  static const _hubChange = 'linkhub.sync.inbound';
  int _inboundRevision = 0;

  void hubChanged() {
    if (_closed) return;
    _inboundRevision++;
    engine.store.db.setMeta(_hubChange, '1');
    schedule(restored: true);
  }

  bool _running = false;
  late final ChangeSync _queue = ChangeSync(
    read: engine.store.db.meta,
    write: engine.store.db.setMeta,
    ready: () => automatic && hasRemotes && cipherError == null,
    minutes: () => managed?.minutes ?? settings.syncMinutes,
    run: () => syncNow(manual: false),
  );
  bool _closed = false;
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
    final profile = managed = ManagedOss.load('researchnote');
    if (profile != null) {
      oss = OssConfig.fromJson(profile.config);
      ossEnabled = profile.valid && oss != null;
      passphrase = profile.password;
      hubEnabled = false;
      hubUrls = [];
      hubToken = '';
    }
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
        if (managed == null) await secrets.write('sync.key', '$tag:${base64.encode(key)}');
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
    if (managed != null) throw const FormatException('请在 LinkHub 修改统一同步方案');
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
    final shared = info.extra['managed'] == true;
    if (shared) {
      if (managed != null || info.extra['target'] != 'researchnote' || info.oss?.prefix != 'researchnote/') {
        throw const FormatException('请使用 LinkHub 中本应用的配对码');
      }
      final delay = info.extra['minutes'];
      if (delay is int && delay >= 1 && delay <= 1440) settings.syncMinutes = delay;
      if (info.extra['auto'] == 'auto') settings.autoSync = true;
      if (info.extra['auto'] == 'manual') settings.autoSync = false;
    }
    await saveConfig(
      ossEnabled: info.oss != null ? true : ossEnabled,
      oss: info.oss ?? oss,
      hubEnabled: shared ? false : info.hasHub || hubEnabled,
      hubUrls: shared ? const [] : (info.hasHub ? info.hubUrls : hubUrls),
      hubToken: shared ? '' : (info.hasHub ? info.hubToken : hubToken),
      passphrase: shared || info.passphrase.isNotEmpty ? info.passphrase : passphrase,
    );
  }

  ConnectionInfo connectionInfo({
    bool includePassphrase = true,
    Map<String, dynamic> extra = const {},
    List<String>? urls,
    String? token,
  }) => ConnectionInfo(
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

  Future<void> syncNow({bool manual = true}) async {
    if (_closed || _running || !hasRemotes || cipherError != null) return;
    if (managed?.current == false) {
      cipherError = 'LinkHub 账户变更，请重新启动本应用';
      notifyListeners();
      return;
    }
    _queue.begin();
    _running = true;
    lastAttemptAt = DateTime.now();
    notifyListeners();
    var success = false;
    try {
      final inbound = _inboundRevision;
      final bridge = beforeHubSync;
      if (bridge != null && (manual || engine.store.db.meta(_hubChange) == '1')) {
        await bridge();
      }
      final list = remotes();
      try {
        var allOk = list.isNotEmpty;
        for (final r in list) {
          final res = await engine.sync(r, downloadBlobLimit: autoDownloadBlobs ? 20 : 0);
          lastResults[r.id] = res;
          if (!res.ok) allOk = false;
          if (!res.ok || res.summary != '已是最新') _log('${r.label} · ${res.summary}');
        }
        success = allOk;
        if (allOk && bridge != null && inbound == _inboundRevision && engine.store.db.meta(_hubChange) == '1') {
          engine.store.db.setMeta(_hubChange, '');
        }
      } finally {
        await _closeAll(list);
      }
      if (success) lastSyncAt = DateTime.now();
    } catch (e) {
      success = false;
      _log('同步出错 · $e');
    } finally {
      _running = false;
      _queue.finish(success);
      if (!_closed) notifyListeners();
    }
  }

  void schedule({bool restored = false}) {
    if (_closed || (!restored && pending == 0)) return;
    _queue.changed();
    notifyListeners();
  }

  void start() {
    if (!_closed) _queue.resume(unsent: pending > 0);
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
    _closed = true;
    _queue.dispose();
    super.dispose();
  }
}
