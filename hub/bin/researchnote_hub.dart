import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:researchnote_hub/hub_app.dart';
import 'package:rn_sync/rn_sync.dart' show hubVersion;

const _help = '''
ResearchNote Hub —— 在 24 小时开机的电脑上保存同步数据，经 Tailscale（或局域网）提供给手机和其他电脑。

用法：ResearchNoteHub.exe [选项]
  （不带选项）        启动 Hub，并在浏览器里打开管理页（状态、二维码、端口、OSS 等都在网页里改）；
                      第一次运行会在 exe 旁边生成 ResearchNoteHub.json（含随机令牌）
  --port <端口>       改用这个端口（会保存到配置文件）
  --no-browser        不自动打开管理页
  --background        后台运行（开机自启时用，不打开浏览器）
  --code              只显示连接码和二维码，然后退出
  --startup-on        开机自动在后台启动（不显示窗口，日志写到 hub.log）
  --startup-off       取消开机自动启动
  --config <文件>     使用指定的配置文件
  --help              显示本说明
''';

String _baseDir() {
  final exe = Platform.resolvedExecutable;
  final name = p.basenameWithoutExtension(exe).toLowerCase();
  // 用 dart run 运行时 resolvedExecutable 是 dart 本身，改用当前文件夹
  if (name == 'dart' || name == 'dartaotruntime') return Directory.current.path;
  return p.dirname(exe);
}

Future<void> main(List<String> args) async {
  if (Platform.isWindows) {
    try {
      Process.runSync('cmd', ['/c', 'chcp', '65001'], runInShell: false);
    } catch (_) {}
  }
  stdout.encoding = utf8;
  if (args.contains('--help') || args.contains('-h')) {
    stdout.write(_help);
    return;
  }
  final base = _baseDir();
  final app = HubApp(base);
  final ci = args.indexOf('--config');
  final created = app.loadConfig(ci >= 0 && ci + 1 < args.length ? args[ci + 1] : null);
  final pi = args.indexOf('--port');
  if (pi >= 0 && pi + 1 < args.length) {
    final port = int.tryParse(args[pi + 1]);
    if (port == null || port < 1024 || port > 65535) {
      stdout.writeln('端口要在 1024～65535 之间');
      exitCode = 2;
      return;
    }
    app.config.port = port;
    app.saveConfig();
  }

  if (args.contains('--startup-on')) {
    if (!Platform.isWindows) {
      stdout.writeln('只在 Windows 上支持。');
      return;
    }
    WindowsStartup.install(Platform.resolvedExecutable);
    stdout.writeln('已设置开机自动启动（后台运行，不显示窗口）：${WindowsStartup.scriptPath}');
    return;
  }
  if (args.contains('--startup-off')) {
    WindowsStartup.uninstall();
    stdout.writeln('已取消开机自动启动。');
    return;
  }

  final code = await app.connectionCode();
  final urls = await app.hubUrls();
  stdout.writeln('ResearchNote Hub $hubVersion');
  stdout.writeln('配置文件：${app.configPath}${created ? '（新生成）' : ''}');
  stdout.writeln('数据文件夹：${app.dataPath}');
  stdout.writeln('端口：${app.config.port}    令牌：${app.config.token}');
  stdout.writeln('地址：${urls.join('  ')}');
  if (urls.every((u) => u.contains('127.0.0.1'))) {
    stdout.writeln('（没有找到 Tailscale 或局域网地址：请确认 Tailscale 已登录；也可以在配置文件 extra_urls 里写 MagicDNS 名称）');
  }
  stdout.writeln(
    'OSS 镜像：${app.config.oss == null ? '未设置（可以在管理页里填写）' : '${app.config.oss!.bucket} / ${app.config.oss!.prefix}，每 ${app.config.mirrorSeconds} 秒'}',
  );
  if (Platform.isWindows) {
    stdout.writeln('开机自启：${WindowsStartup.installed ? '已开启' : '未开启（运行 ResearchNoteHub.exe --startup-on 开启）'}');
  }
  stdout.writeln('');
  stdout.writeln('连接码（在 ResearchNote 的 设置 › 同步 › 粘贴连接码；等同密码，只发给自己）：');
  stdout.writeln(code);
  stdout.writeln('');
  stdout.writeln('手机扫码（设置 › 同步 › 扫码连接）：');
  stdout.write(terminalQr(code));
  if (args.contains('--code')) return;

  try {
    await app.start();
  } on StateError catch (e) {
    stdout.writeln(e.message);
    if (stdin.hasTerminal) {
      stdout.writeln('按回车键退出……');
      stdin.readLineSync();
    }
    exitCode = 1;
    return;
  }
  stdout.writeln('');
  stdout.writeln('管理页：${app.adminUrl}（在这台电脑的浏览器里打开；改端口、OSS、令牌、开机自启都在这里）');
  stdout.writeln('Hub 正在运行。关闭此窗口或按 Ctrl+C 停止。');
  if (!args.contains('--no-browser') && !args.contains('--background')) unawaited(app.openAdmin());
  final done = Completer<void>();
  void quit(ProcessSignal _) {
    if (!done.isCompleted) done.complete();
  }

  ProcessSignal.sigint.watch().listen(quit);
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(quit);
  await done.future;
  await app.stop();
}
