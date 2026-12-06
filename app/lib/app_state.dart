import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:rn_sync/rn_sync.dart';

import 'ai/llm.dart';
import 'core/db.dart';
import 'core/export.dart';
import 'core/model.dart';
import 'core/notes.dart';
import 'core/repo.dart';
import 'core/store.dart';
import 'services/hub_controller.dart';
import 'services/paths.dart';
import 'services/settings.dart';
import 'services/sync_controller.dart';
import 'sync/blobs.dart';
import 'sync/engine.dart';

/// 全局状态：数据库、同步、大模型、Hub。数据一变就通知界面刷新。
class AppState extends ChangeNotifier {
  AppState._({
    required this.paths,
    required this.db,
    required this.store,
    required this.notes,
    required this.settings,
    required this.secrets,
    required this.blobs,
    required this.engine,
    required this.sync,
    required this.llm,
    required this.hub,
  }) {
    _sub = store.changes.listen(_onChange);
    sync.addListener(_onSync);
    hub?.addListener(notifyListeners);
  }

  static Future<AppState> create() async {
    final paths = await AppPaths.resolve();
    final settings = LocalSettings(paths.settingsPath);
    final secrets = SecureSecretStore(FileSecretStore(paths.secretsFallbackPath));
    final db = AppDatabase.open(paths.dbPath);
    return _assemble(paths, db, settings, secrets);
  }

  /// 测试用：内存数据库、临时文件夹。
  static AppState forTest(String tmpDir) => _assemble(
        AppPaths(tmpDir),
        AppDatabase.memory(),
        LocalSettings.memory(),
        MemorySecretStore(),
        hubSupported: false,
      );

  static AppState _assemble(AppPaths paths, AppDatabase db, LocalSettings settings, SecretStore secrets,
      {bool? hubSupported}) {
    var deviceId = db.meta('device_id');
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = randomDeviceId();
      db.setMeta('device_id', deviceId);
    }
    final store = NoteStore(db, deviceId: deviceId);
    final notes = Notes(store)..ensureMe();
    final blobs = BlobStore(paths.blobsDir);
    final engine = SyncEngine(store: store, blobs: blobs, deviceName: '', platform: Platform.operatingSystem);
    final sync = SyncController(engine: engine, settings: settings, secrets: secrets);
    final llm = LlmService(settings, secrets);
    final hub = (hubSupported ?? Platform.isWindows)
        ? HubController(paths: paths, settings: settings, secrets: secrets, sync: sync)
        : null;
    return AppState._(
      paths: paths,
      db: db,
      store: store,
      notes: notes,
      settings: settings,
      secrets: secrets,
      blobs: blobs,
      engine: engine,
      sync: sync,
      llm: llm,
      hub: hub,
    );
  }

  final AppPaths paths;
  final AppDatabase db;
  final NoteStore store;
  final Notes notes;
  final LocalSettings settings;
  final SecretStore secrets;
  final BlobStore blobs;
  final SyncEngine engine;
  final SyncController sync;
  final LlmService llm;
  final HubController? hub;

  late final StreamSubscription<StoreChange> _sub;

  Repo get repo => notes.repo;

  /// 每次数据变化加一；页面用它判断是否要重新查询。
  int version = 0;
  bool _pending = false;
  Set<String>? _unsynced;

  /// 有本机改动还没推到远端的实体（列表里显示“已存本机”标记）。
  Set<String> get unsynced => _unsynced ??= store.unsyncedEntityIds();

  bool get syncConfigured => sync.remotes().isNotEmpty;

  /// 设置改了（外观等）后刷新界面。
  void refresh() => notifyListeners();

  void _onChange(StoreChange c) {
    if (!c.remote) sync.schedule();
    _bump();
  }

  void _onSync() => _bump();

  void _bump() {
    if (_pending) return;
    _pending = true;
    scheduleMicrotask(() {
      _pending = false;
      version++;
      _unsynced = null;
      notifyListeners();
    });
  }

  /// 启动后台任务：读同步配置、定时同步、需要时启动本机 Hub。
  Future<void> startBackground() async {
    await sync.load();
    sync.start();
    unawaited(sync.syncNow());
    final h = hub;
    if (h != null && h.enabled) await h.start();
  }

  // ───────────────────────── 附件 ─────────────────────────

  static String guessMime(String name) {
    final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
    return switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'heic' => 'image/heic',
      'bmp' => 'image/bmp',
      'pdf' => 'application/pdf',
      'm4a' => 'audio/mp4',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'aac' => 'audio/aac',
      'txt' || 'md' => 'text/plain',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      _ => 'application/octet-stream',
    };
  }

  Future<String> attachBytes(String ownerId, Uint8List bytes, String name) async {
    final sha = await blobs.addBytes(bytes);
    return notes.addAttachment(owner: ownerId, name: name, mime: guessMime(name), size: bytes.length, sha: sha);
  }

  Future<String> attachFile(String ownerId, String path) async =>
      attachBytes(ownerId, await File(path).readAsBytes(), p.basename(path));

  /// 附件在本机的文件；没有就从远端下载。
  Future<File?> attachmentFile(Attachment a) async {
    if (!blobs.has(a.sha)) {
      final ok = await sync.fetchBlob(a.sha);
      if (!ok) return null;
    }
    return blobs.file(a.sha);
  }

  Exporter get exporter => Exporter(notes, blobs);

  @override
  void dispose() {
    _sub.cancel();
    sync.dispose();
    hub?.dispose();
    store.dispose();
    db.close();
    super.dispose();
  }
}
