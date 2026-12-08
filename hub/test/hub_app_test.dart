import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:researchnote_hub/hub_app.dart';
import 'package:rn_sync/rn_sync.dart';
import 'package:test/test.dart';

void main() {
  test('第一次运行生成配置；启动后可经 HTTP 读写；连接码和二维码可用', () async {
    final dir = await Directory.systemTemp.createTemp('rn_hub_app');
    addTearDown(() => dir.delete(recursive: true));
    final sink = IOSink(StreamController<List<int>>().sink);
    final app = HubApp(dir.path, out: sink);
    expect(app.loadConfig(), isTrue);
    expect(File('${dir.path}/ResearchNoteHub.json').existsSync(), isTrue);
    expect(app.config.token.length, greaterThan(16));
    final again = HubApp(dir.path, out: sink)..loadConfig();
    expect(again.config.token, app.config.token, reason: '第二次运行沿用原来的令牌');

    app.config.port = 0;
    await app.start();
    addTearDown(app.stop);
    final hub = HubRemote(['http://127.0.0.1:${app.server!.boundPort}'], app.config.token);
    await hub.put('ops/dev/000000000001-000000000001.seg', utf8.encode('x'));
    expect(File('${app.dataPath}/ops/dev/000000000001-000000000001.seg').existsSync(), isTrue);
    expect(await app.mirrorOnce(), isNull, reason: '没设置 OSS 时不镜像');

    final code = await app.connectionCode();
    final info = ConnectionCode.parse(code);
    expect(info.hubToken, app.config.token);
    final qr = terminalQr(code);
    expect(qr.split('\n').where((l) => l.isNotEmpty).length, greaterThan(10));
  });

  test('配置文件里的 OSS 设置能读出来', () {
    final c = HubConfig.fromJson({
      'port': 9000,
      'token': 't',
      'oss': {
        'endpoint': 'oss-cn-beijing.aliyuncs.com',
        'bucket': 'b',
        'access_key_id': 'k',
        'access_key_secret': 's',
        'prefix': 'rn',
      },
    });
    expect(c.port, 9000);
    expect(c.oss!.region, 'cn-beijing');
    expect(c.oss!.prefix, 'rn/');
    expect(HubConfig.fromJson(c.toJson()).oss, c.oss);
  });

  test('管理页：状态、改端口立即生效、重置令牌、防跨站', () async {
    final dir = await Directory.systemTemp.createTemp('rn_hub_admin');
    addTearDown(() => dir.delete(recursive: true));
    final app = HubApp(dir.path, out: IOSink(StreamController<List<int>>().sink));
    app.loadConfig();
    app.config.port = 0;
    await app.start();
    addTearDown(app.stop);
    final client = HttpClient();
    addTearDown(client.close);
    Future<(int, String)> call(
      String method,
      String path, {
      Object? body,
      Map<String, String> headers = const {'X-RN-Admin': '1'},
      int? port,
    }) async {
      final req = await client.openUrl(method, Uri.parse('http://127.0.0.1:${port ?? app.server!.boundPort}$path'));
      headers.forEach(req.headers.set);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      return (res.statusCode, await utf8.decodeStream(res));
    }

    final page = await call('GET', '/admin', headers: const {});
    expect(page.$1, 200);
    expect(page.$2, contains('ResearchNote Hub'));
    final st = await call('GET', '/admin/api/status');
    expect(st.$1, 200);
    final j = jsonDecode(st.$2) as Map;
    expect(j['qr'], startsWith('<svg'));
    expect(ConnectionCode.parse(j['code'] as String).hubToken, app.config.token);
    expect((await call('GET', '/admin/api/status', headers: const {})).$1, 403, reason: '没有管理请求头');
    expect(
      (await call('GET', '/admin/api/status', headers: const {'X-RN-Admin': '1', 'Origin': 'http://evil.example'})).$1,
      403,
    );

    // 同步接口照常要令牌
    final hub = HubRemote(['http://127.0.0.1:${app.server!.boundPort}'], app.config.token);
    await hub.put('ops/dev1/000000000001-000000000003.seg', utf8.encode('x'));
    final st2 = jsonDecode((await call('GET', '/admin/api/status')).$2) as Map;
    expect((st2['devices'] as List).single['ops'], 3);
    expect((st2['clients'] as List).single['kind'], '本机');

    // 改端口：换到一个空闲端口，旧端口不久后关闭
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final newPort = probe.port;
    await probe.close();
    final r = await call(
      'POST',
      '/admin/api/settings',
      body: {'port': newPort, 'allowLan': false, 'mirrorSeconds': 120},
    );
    expect(r.$1, 200, reason: r.$2);
    expect(app.server!.boundPort, newPort);
    expect(app.config.port, newPort);
    expect(app.config.allowLan, isFalse);
    expect(jsonDecode(File(app.configPath).readAsStringSync())['port'], newPort);
    expect((await call('GET', '/admin/api/status', port: newPort)).$1, 200);
    expect((await call('POST', '/admin/api/settings', body: {'port': 80}, port: newPort)).$1, 400);

    final old = app.config.token;
    expect((await call('POST', '/admin/api/token', body: {}, port: newPort)).$1, 200);
    expect(app.config.token, isNot(old));
    final stale = HubRemote(['http://127.0.0.1:$newPort'], old);
    await expectLater(stale.get('ops/dev1/000000000001-000000000003.seg'), throwsA(isA<RemoteException>()));
    final fresh = HubRemote(['http://127.0.0.1:$newPort'], app.config.token);
    expect(await fresh.get('ops/dev1/000000000001-000000000003.seg'), isNotNull);
  });
}
