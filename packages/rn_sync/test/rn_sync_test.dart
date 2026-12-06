import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rn_sync/rn_sync.dart';
import 'package:test/test.dart';

/// 官方 SDK（alibabacloud-oss-v2）对同样四个请求算出的签名（与 HydroSpeak 的测试向量相同）。
const sdkSignatures = [
  'OSS4-HMAC-SHA256 Credential=LTAI5tTestKeyId/20261204/cn-beijing/oss/aliyun_v4_request,Signature=a507bc239cd6e4606a3bb932922b28673e5a875b068ec90f0d7987fcf6cfc3b6',
  'OSS4-HMAC-SHA256 Credential=LTAI5tTestKeyId/20261204/cn-beijing/oss/aliyun_v4_request,Signature=151e802d940e975b03adebc393bc6a770b2caf61f1ebe700a2797318c76bf926',
  'OSS4-HMAC-SHA256 Credential=LTAI5tTestKeyId/20261204/cn-beijing/oss/aliyun_v4_request,Signature=b321940d37b5728d0cbeeb79f4a339960c63763d3dab2e0529d92363aced4ddc',
  'OSS4-HMAC-SHA256 Credential=LTAI5tTestKeyId/20261204/cn-beijing/oss/aliyun_v4_request,Signature=903214a403a185b242370db1c139f1a6d82f2a74519c25b9f32eba353c6d823d',
];

/// 内存里模拟 OSS 的 HTTP 接口（签名头、ListObjectsV2 翻页）。
http.Client fakeOss(Map<String, List<int>> objects, {int pageSize = 1000}) => MockClient((req) async {
      expect(req.headers['Authorization'], startsWith('OSS4-HMAC-SHA256 Credential=AK/'));
      expect(req.url.host, 'bucket1.oss-cn-beijing.aliyuncs.com');
      final key = Uri.decodeComponent(req.url.path.substring(1));
      if (req.method == 'PUT') {
        objects[key] = req.bodyBytes;
        return http.Response('', 200);
      }
      if (req.method == 'DELETE') {
        objects.remove(key);
        return http.Response('', 204);
      }
      if (key.isEmpty) {
        final q = req.url.queryParameters;
        final prefix = q['prefix'] ?? '';
        final after = q['start-after'];
        final max = int.parse(q['max-keys'] ?? '1000');
        final keys = (objects.keys.where((k) => k.startsWith(prefix) && (after == null || k.compareTo(after) > 0)).toList()
          ..sort());
        final limit = max < pageSize ? max : pageSize;
        final page = keys.take(limit).toList();
        final body = page.map((k) => '<Contents><Key>$k</Key><Size>${objects[k]!.length}</Size></Contents>').join();
        return http.Response(
            '<ListBucketResult><IsTruncated>${keys.length > limit}</IsTruncated>$body</ListBucketResult>', 200);
      }
      final v = objects[key];
      return v == null
          ? http.Response('<Error><Code>NoSuchKey</Code></Error>', 404)
          : http.Response.bytes(v, 200);
    });

const ossCfg = OssConfig(
    endpoint: 'oss-cn-beijing.aliyuncs.com', bucket: 'bucket1', accessKeyId: 'AK', accessKeySecret: 'SK');

void main() {
  test('OSS V4 签名与阿里云文档示例、官方 SDK 一致', () {
    final creq = OssSigner.canonicalRequest('PUT', 'examplebucket', 'exampleobject', {}, {
      'Content-Disposition': 'attachment',
      'Content-Length': '3',
      'Content-MD5': 'ICy5YqxZB1uWSwcVLSNLcA==',
      'Content-Type': 'text/plain',
      'x-oss-date': '20250411T064124Z',
      'x-oss-content-sha256': 'UNSIGNED-PAYLOAD',
    }, [
      'content-disposition',
      'content-length'
    ]);
    expect(sha256.convert(utf8.encode(creq)).toString(), 'c46d96390bdbc2d739ac9363293ae9d710b14e48081fcb22cd8ad54b63136eca');
    final s = OssSigner(accessKeyId: 'LTAI5tTestKeyId', secret: 'TestSecretValue123', region: 'cn-beijing');
    final when = DateTime.utc(2026, 12, 4, 8, 30, 5);
    final got = [
      s.sign('PUT', 'my-bucket', 'hydrospeak/rq/1764837005000-abc', {}, {'Content-Type': 'application/octet-stream'},
          when: when),
      s.sign('GET', 'my-bucket', 'hydrospeak/rs/x y+z~1', {}, {}, when: when),
      s.sign('DELETE', 'my-bucket', 'hydrospeak/hb', {}, {}, when: when),
      s.sign('GET', 'my-bucket', '', {'list-type': '2', 'max-keys': '50', 'prefix': 'hydrospeak/rq/'}, {}, when: when),
    ].map((h) => h['Authorization']).toList();
    expect(got, sdkSignatures);
    expect(ossUriEncode('a b/c~d+é', keepSlash: true), 'a%20b/c~d%2B%C3%A9');
    expect(OssConfig.regionFromEndpoint('https://oss-cn-hangzhou.aliyuncs.com/'), 'cn-hangzhou');
    expect(OssConfig.regionFromEndpoint('oss-eu-central-1-internal.aliyuncs.com'), 'eu-central-1');
    expect(OssConfig.normalizePrefix('/a/b'), 'a/b/');
  });

  test('OssRemote：前缀、读写删、自动翻页', () async {
    final objects = <String, List<int>>{};
    final r = OssRemote(ossCfg, client: fakeOss(objects, pageSize: 2));
    for (var i = 1; i <= 5; i++) {
      await r.put(segmentKey('dev1', i, i), [i]);
    }
    expect(objects.keys.first, startsWith('researchnote/ops/dev1/'));
    final all = await r.listAll('ops/');
    expect(all.map((o) => o.key).toList(), [for (var i = 1; i <= 5; i++) segmentKey('dev1', i, i)]);
    expect((await r.get(segmentKey('dev1', 3, 3)))!.toList(), [3]);
    expect(await r.get('nope'), isNull);
    await r.delete(segmentKey('dev1', 3, 3));
    expect((await r.listAll('ops/')).length, 4);
  });

  test('OSS 权限错误给出中文说明', () async {
    final r = OssRemote(ossCfg,
        client: MockClient((req) async => http.Response('<Error><Code>AccessDenied</Code><Message>x</Message></Error>', 403)));
    await expectLater(r.listPage('ops/'), throwsA(isA<RemoteException>().having((e) => e.message, 'message', contains('没有权限'))));
  });

  test('端到端加密：往返、键绑定、口令不一致、未加密模式', () async {
    final a = await SyncCipher.fromPassphrase('correct horse');
    final b = await SyncCipher.fromPassphrase('correct horse');
    final wrong = await SyncCipher.fromPassphrase('battery staple');
    final plain = SyncCipher.plain();
    expect(a.keyBytes, b.keyBytes, reason: '同一口令在不同设备上派生出同一把钥匙');
    final data = utf8.encode('会议记录：雨量站日累计采用北京时间' * 20);
    final sealed = await a.seal(data, 'ops/x/1');
    expect(sealed.length, lessThan(data.length), reason: '先压缩');
    expect(utf8.decode(await b.open(sealed, 'ops/x/1')), utf8.decode(data));
    await expectLater(b.open(sealed, 'ops/x/2'), throwsA(isA<CipherException>()));
    await expectLater(wrong.open(sealed, 'ops/x/1'), throwsA(isA<CipherException>()));
    await expectLater(plain.open(sealed, 'ops/x/1'), throwsA(isA<CipherException>()));
    final p = await plain.seal(data, 'k');
    expect(utf8.decode(await a.open(p, 'k')), utf8.decode(data), reason: '加密设备也能读未加密的数据');

    final kc = await a.keycheckObject();
    expect(await b.verifyKeycheck(kc), KeycheckStatus.ok);
    expect(await wrong.verifyKeycheck(kc), KeycheckStatus.wrongPassphrase);
    expect(await plain.verifyKeycheck(kc), KeycheckStatus.needPassphrase);
    expect(await a.verifyKeycheck(await plain.keycheckObject()), KeycheckStatus.remoteIsPlain);
    expect(await plain.verifyKeycheck(await plain.keycheckObject()), KeycheckStatus.ok);
    expect(SyncCipher.passphraseTag('x'), isNot(SyncCipher.passphraseTag('y')));
  });

  test('连接码往返；地址补全', () {
    final info = ConnectionInfo(
      hubUrls: ['http://100.101.102.103:8765'],
      hubToken: 'tok',
      oss: ossCfg,
      passphrase: '口令',
      extra: {
        'llm': {'order': ['deepseek']}
      },
    );
    final code = ConnectionCode.encode(info);
    expect(code, startsWith('RN1.'));
    final back = ConnectionCode.parse('  ${code.substring(0, 20)}\n${code.substring(20)} ');
    expect(back.hubUrls, info.hubUrls);
    expect(back.hubToken, 'tok');
    expect(back.oss, ossCfg);
    expect(back.passphrase, '口令');
    expect(back.extra['llm'], {'order': ['deepseek']});
    expect(() => ConnectionCode.parse('HS1.abc'), throwsFormatException);
    expect(splitHubUrls('100.1.2.3, http://pc.tail1234.ts.net:9000\nlocalhost'),
        ['http://100.1.2.3:8765', 'http://pc.tail1234.ts.net:9000', 'http://localhost:8765']);
  });

  test('改动段键：解析、分组、连续范围', () {
    final segs = [
      parseSegmentKey(segmentKey('d', 1, 10))!,
      parseSegmentKey(segmentKey('d', 11, 20))!,
      parseSegmentKey(segmentKey('d', 31, 40))!,
      parseSegmentKey(segmentKey('e', 1, 5))!,
    ];
    expect(parseSegmentKey('ops/d/1-2.seg'), isNull);
    expect(parseSegmentKey(segmentKey('d', 5, 3)), isNull);
    final g = groupSegments(segs);
    expect(contiguousEnd(g['d']!), 20, reason: '21～30 缺失');
    expect(contiguousEnd(g['e']!), 5);
    expect(contiguousEnd([parseSegmentKey(segmentKey('d', 1, 40))!, ...g['d']!]), 40);
    expect(parseBlobKey(blobKey('a' * 64)), 'a' * 64);
    expect(isSafeKey('../x'), isFalse);
    expect(isSafeKey('ops/a b'), isFalse);
  });

  test('FolderRemote：写入、覆盖、列举、翻页、删除', () async {
    final dir = await Directory.systemTemp.createTemp('rn_folder');
    addTearDown(() => dir.delete(recursive: true));
    final r = FolderRemote(dir.path);
    await r.put('ops/d1/000000000001-000000000002.seg', [1, 2]);
    await r.put('ops/d1/000000000003-000000000004.seg', [3]);
    await r.put('ops/d2/000000000001-000000000001.seg', [4]);
    await r.put('devices/d1.json', [5]);
    await r.put('devices/d1.json', [6]);
    expect((await r.get('devices/d1.json'))!.toList(), [6]);
    expect((await r.listAll('ops/')).map((o) => o.key), [
      'ops/d1/000000000001-000000000002.seg',
      'ops/d1/000000000003-000000000004.seg',
      'ops/d2/000000000001-000000000001.seg',
    ]);
    final page = await r.listPage('ops/', maxKeys: 2);
    expect(page.truncated, isTrue);
    expect((await r.listPage('ops/d1/', startAfter: 'ops/d1/000000000001-000000000002.seg')).objects.single.size, 1);
    expect((await r.listAll('')).length, 4);
    await r.delete('ops/d2/000000000001-000000000001.seg');
    await r.delete('ops/d2/missing.seg');
    expect(await r.get('ops/d2/000000000001-000000000001.seg'), isNull);
    expect(await r.usedBytes(), 4);
    expect(() => r.put('../evil', [1]), throwsA(isA<RemoteException>()));
  });

  test('Hub：HTTP 读写、令牌、地址限制，客户端多地址自动切换', () async {
    final dir = await Directory.systemTemp.createTemp('rn_hub');
    addTearDown(() => dir.delete(recursive: true));
    final server = HubServer(store: FolderRemote(dir.path), token: 'secret', port: 0);
    await server.start();
    addTearDown(server.stop);
    final url = 'http://127.0.0.1:${server.boundPort}';
    // 第一个地址不通，自动用第二个
    final hub = HubRemote(['http://127.0.0.1:1', url], 'secret', timeout: const Duration(seconds: 2));
    expect((await hub.ping())['app'], 'researchnote-hub');
    expect(hub.activeUrl, url);
    await hub.put('ops/dev/000000000001-000000000003.seg', utf8.encode('abc'));
    await hub.put('blobs/${'b' * 64}', List.filled(100000, 7));
    expect(utf8.decode((await hub.get('ops/dev/000000000001-000000000003.seg'))!), 'abc');
    expect((await hub.get('blobs/${'b' * 64}'))!.length, 100000);
    expect(await hub.get('ops/none'), isNull);
    expect((await hub.listAll('ops/')).single.key, 'ops/dev/000000000001-000000000003.seg');
    await hub.delete('ops/dev/000000000001-000000000003.seg');
    expect(await hub.listAll('ops/'), isEmpty);
    final bad = HubRemote([url], 'wrong');
    await expectLater(bad.listPage(''), throwsA(isA<RemoteException>().having((e) => e.status, 'status', 401)));
    expect(isTailscaleAddress(InternetAddress('100.100.1.2')), isTrue);
    expect(isTailscaleAddress(InternetAddress('100.200.1.2')), isFalse);
    expect(isTailscaleAddress(InternetAddress('fd7a:115c:a1e0::1')), isTrue);
    expect(isLanAddress(InternetAddress('192.168.1.5')), isTrue);
    expect(isLanAddress(InternetAddress('8.8.8.8')), isFalse);
  });

  test('镜像：按覆盖范围补齐改动段、清理已合并的小段、补齐附件', () async {
    final a = MemoryRemote(id: 'a', pageSize: 3), b = MemoryRemote(id: 'b');
    await a.put(keycheckKey, [1]);
    await a.put(segmentKey('p', 1, 10), [1]);
    await a.put(segmentKey('p', 11, 20), [2]);
    await b.put(segmentKey('p', 1, 20), [3]); // B 上已经合并成大段
    await b.put(segmentKey('q', 1, 5), [4]);
    await a.put(deviceKey('p'), [5]);
    await b.put(blobKey('c' * 64), [6]);
    final rep = await mirrorStores(a, b);
    expect(b.objects.containsKey(keycheckKey), isTrue);
    expect(b.objects.keys.where((k) => k.startsWith('ops/p/')), [segmentKey('p', 1, 20)], reason: '小段不会复制过去');
    expect(a.objects.keys.where((k) => k.startsWith('ops/')).toList(),
        [segmentKey('p', 1, 20), segmentKey('q', 1, 5)], reason: 'A 上的小段被大段取代后清理');
    expect(a.objects.containsKey(blobKey('c' * 64)), isTrue);
    expect(b.objects.containsKey(deviceKey('p')), isTrue);
    expect(rep.pruned, 2);
    final again = await mirrorStores(a, b);
    expect(again.copied, 0);
    expect(again.pruned, 0);
  });
}
