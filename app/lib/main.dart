import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:rn_sync/rn_sync.dart';

import 'app_state.dart';
import 'core/model.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final smoke = args.where((a) => a.startsWith('--smoke-test=')).firstOrNull;
  if (smoke != null) {
    await _smokeTest(smoke.substring('--smoke-test='.length));
    return;
  }
  try {
    final state = await AppState.create();
    runApp(ChangeNotifierProvider<AppState>.value(value: state, child: const ResearchNoteApp()));
    await state.startBackground();
  } catch (e, st) {
    runApp(StartupError('$e\n\n$st'));
  }
}

class ResearchNoteApp extends StatefulWidget {
  const ResearchNoteApp({super.key});

  @override
  State<ResearchNoteApp> createState() => _ResearchNoteAppState();
}

class _ResearchNoteAppState extends State<ResearchNoteApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台时立即同步一次（手机上从后台切回来）
    final app = Provider.of<AppState>(context, listen: false);
    if (state == AppLifecycleState.resumed) {
      app.onResume();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      app.lock.onBackground();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = context.select<AppState, String>((s) => s.settings.themeMode);
    return MaterialApp(
      title: 'ResearchNote',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: switch (mode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const AppShell(),
    );
  }
}

class StartupError extends StatelessWidget {
  const StartupError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('ResearchNote 启动失败')),
          body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: SelectableText(message)),
        ),
      );
}

/// 打包后的冒烟测试（CI 用）：数据库、附件目录、密钥存储、加密都能用就写 ok。
Future<void> _smokeTest(String outPath) async {
  final lines = <String>[];
  try {
    final state = await AppState.create();
    final id = state.notes.addEntry(kind: Kind.idea, body: 'smoke test');
    lines.add('entry=${state.repo.entry(id)?.body}');
    state.notes.deleteEntry(id);
    await state.secrets.write('smoke.key', 'v1');
    lines.add('secret=${await state.secrets.read('smoke.key')}');
    await state.secrets.write('smoke.key', null);
    final sha = await state.blobs.addBytes([1, 2, 3]);
    lines.add('blob=${state.blobs.has(sha)}');
    final c = await SyncCipher.fromPassphrase('smoke-pass');
    lines.add('cipher=${c.encrypted}');
    lines.add('data=${state.paths.dataDir}');
    lines.add('ok');
  } catch (e, st) {
    lines.add('error=$e\n$st');
  }
  File(outPath).writeAsStringSync(lines.join('\n'));
  exit(0);
}
