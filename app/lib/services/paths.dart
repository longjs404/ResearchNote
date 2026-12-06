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

  bool get portable => Platform.isWindows && File(p.join(p.dirname(Platform.resolvedExecutable), 'portable.txt')).existsSync();

  static Future<AppPaths> resolve() async {
    String dir;
    if (Platform.isWindows && File(p.join(p.dirname(Platform.resolvedExecutable), 'portable.txt')).existsSync()) {
      dir = p.join(p.dirname(Platform.resolvedExecutable), 'data');
    } else {
      dir = (await getApplicationSupportDirectory()).path;
    }
    final paths = AppPaths(dir);
    for (final d in [paths.dataDir, paths.blobsDir, paths.exportsDir, paths.cacheDir]) {
      Directory(d).createSync(recursive: true);
    }
    return paths;
  }
}
