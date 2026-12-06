import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/util.dart';
import 'settings.dart';

/// 自动本地备份：每天一次完整备份（可恢复全部记录、分类、关联、历史版本和附件），只保留最近几份。
/// 电脑上默认开着，可以放到网盘同步文件夹里；手机上默认关（手机的数据靠同步保存在 OSS 和电脑上）。
class AutoBackup {
  AutoBackup(this.settings, {required this.defaultDir, required this.makeZip});

  final LocalSettings settings;
  final String defaultDir;

  /// 生成备份内容；[audio] 为 false 时不含录音附件（录音很大）。
  final Future<List<int>> Function({required bool audio}) makeZip;

  Map<String, dynamic> get _cfg => settings.section('backup');

  bool get enabled => _cfg.containsKey('enabled') ? _cfg['enabled'] == true : Platform.isWindows;
  String get dir => asStr(_cfg['dir']).isEmpty ? defaultDir : asStr(_cfg['dir']);
  int get keep => asInt(_cfg['keep'], 14).clamp(1, 365);
  bool get withAudio => _cfg['audio'] == true;
  int get last => asInt(_cfg['last']);
  String get lastError => asStr(_cfg['error']);

  void save(Map<String, dynamic> changes) => settings.setSection('backup', {..._cfg, ...changes});

  bool _running = false;

  /// 距离上次超过 20 小时就备份一次。返回新备份的路径；不需要或失败返回 null。
  Future<String?> runIfDue({DateTime? now}) async {
    final t = now ?? DateTime.now();
    if (!enabled || t.millisecondsSinceEpoch - last < const Duration(hours: 20).inMilliseconds) return null;
    try {
      return await runNow(now: t);
    } catch (_) {
      return null;
    }
  }

  Future<String> runNow({DateTime? now}) async {
    if (_running) throw StateError('正在备份');
    _running = true;
    final t = now ?? DateTime.now();
    try {
      final d = Directory(dir);
      if (!d.existsSync()) d.createSync(recursive: true);
      final bytes = await makeZip(audio: withAudio);
      final name = 'ResearchNote-备份-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}.zip';
      final f = File(p.join(d.path, name));
      await f.writeAsBytes(Uint8List.fromList(bytes), flush: true);
      prune();
      save({'last': t.millisecondsSinceEpoch, 'error': ''});
      return f.path;
    } catch (e) {
      save({'error': '$e'});
      rethrow;
    } finally {
      _running = false;
    }
  }

  List<File> existing() {
    final d = Directory(dir);
    if (!d.existsSync()) return const [];
    final files =
        d
            .listSync()
            .whereType<File>()
            .where((f) => p.basename(f.path).startsWith('ResearchNote-备份-') && f.path.endsWith('.zip'))
            .toList()
          ..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    return files;
  }

  /// 只留最近 [keep] 份。
  void prune() {
    final files = existing();
    for (final f in files.skip(keep)) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
}
