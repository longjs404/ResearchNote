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
        'prefix': 'rn'
      },
    });
    expect(c.port, 9000);
    expect(c.oss!.region, 'cn-beijing');
    expect(c.oss!.prefix, 'rn/');
    expect(HubConfig.fromJson(c.toJson()).oss, c.oss);
  });
}
