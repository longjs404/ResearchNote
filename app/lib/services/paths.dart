import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 数据存放位置。Windows 上如果 exe 旁边有 portable.txt，就把数据放在 exe 旁边的 data 文件夹（免安装版、U 盘）。
class AppPaths {
  AppPaths(this.dataDir);

  final String dataDir;

  String get dbPath => p.join(dataDir, 'researchnote.db');
  String get blobsDir => p.join(dataDir, 'blobs');
  String get hubStoreDir => p.join(dataDir, 'hub_store');
  String get exportsDir => p.join(dataDir, 'exports');
  String get settingsPath => p.join(dataDir, 'settings.json');
  String get secretsFallbackPath => p.join(dataDir, 'secrets.dat');
  String get cacheDir => p.join(dataDir, 'cache');
  String get tempDir => p.join(dataDir, 'tmp');

  /// 自动备份的默认位置：电脑上是“文档\ResearchNote备份”（免安装版放在 data 旁边），手机上在应用自己的文件夹里。
  String backupDir = '';

  bool get portable =>
      Platform.isWindows && File(p.join(p.dirname(Platform.resolvedExecutable), 'portable.txt')).existsSync();

  static Future<AppPaths> resolve() async {
    String dir;
    if (Platform.isWindows && File(p.join(p.dirname(Platform.resolvedExecutable), 'portable.txt')).existsSync()) {
      dir = p.join(p.dirname(Platform.resolvedExecutable), 'data');
    } else {
      dir = (await getApplicationSupportDirectory()).path;
    }
    final paths = AppPaths(dir);
    for (final d in [paths.dataDir, paths.blobsDir, paths.exportsDir, paths.cacheDir, paths.tempDir]) {
      Directory(d).createSync(recursive: true);
    }
    if (paths.portable) {
      paths.backupDir = p.join(p.dirname(Platform.resolvedExecutable), '备份');
    } else if (Platform.isWindows) {
      try {
        paths.backupDir = p.join((await getApplicationDocumentsDirectory()).path, 'ResearchNote备份');
      } catch (_) {
        paths.backupDir = p.join(dir, 'backups');
      }
    } else {
      paths.backupDir = p.join(dir, 'backups');
    }
    return paths;
  }
}
