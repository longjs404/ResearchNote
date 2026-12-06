import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:researchnote/ai/llm.dart';
import 'package:researchnote/ai/prompts.dart';
import 'package:researchnote/ai/providers.dart';
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/export.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/services/settings.dart';
import 'package:rn_sync/rn_sync.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('rn_srv'));
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  test('大模型：OpenAI 兼容格式、Anthropic 格式、失败自动换下一家、模型列表', () async {
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url}');
      final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
      if (req.url.host == 'api.deepseek.com') {
        expect(req.headers['Authorization'], 'Bearer dk');
        expect(body['thinking'], {'type': 'disabled'});
        return http.Response.bytes(utf8.encode('{"error":{"message":"余额不足"}}'), 402);
      }
      if (req.url.host == 'api.anthropic.com') {
        if (req.method == 'GET') {
          return http.Response('{"data":[{"id":"claude-sonnet-5-5"},{"id":"claude-haiku-5-5"}]}', 200);
        }
        expect(req.headers['x-api-key'], 'ak');
        expect(body['system'], contains('科研助理'));
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': '{"items":[{"id":"e1","kind":"decision"}]}'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (req.url.host == 'api.openai.com') {
        expect(body.containsKey('temperature'), isFalse, reason: 'OpenAI 新模型不发 temperature');
        expect(body['max_completion_tokens'], isNotNull);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '<think>想一想</think>答案是 2'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('not found', 404);
    });
    final settings = LocalSettings.memory();
    final secrets = MemorySecretStore();
    final llm = LlmService(settings, secrets)..httpClient = client;
    expect(await llm.available, isFalse);
    llm.saveProvider(ProviderConfig(id: 'deepseek', enabled: true));
    await llm.setApiKey('deepseek', 'dk');
    llm.saveProvider(ProviderConfig(id: 'anthropic', enabled: true));
    await llm.setApiKey('anthropic', 'ak');
    llm.saveOrder(['deepseek', 'anthropic', 'openai']);
    final j = await llm.chatJson(const [ChatMsg.system('你是一位科研助理'), ChatMsg.user('分类')]);
    expect(llm.lastProvider, 'Anthropic Claude', reason: 'DeepSeek 失败后换下一家');
    expect((j as Map)['items'], isA<List>());
    expect(await llm.models('anthropic'), ['claude-haiku-5-5', 'claude-sonnet-5-5']);

    llm.saveProvider(ProviderConfig(id: 'openai', enabled: true));
    await llm.setApiKey('openai', 'ok');
    llm.saveOrder(['openai', 'deepseek']);
    expect(await llm.chat(const [ChatMsg.user('1+1')]), '答案是 2');

    // 连接码里带大模型设置，另一台设备导入
    final exported = await llm.exportForConnection();
    final other = LlmService(LocalSettings.memory(), MemorySecretStore());
    expect(await other.importFromConnection(exported), 3);
    expect(await other.apiKey('anthropic'), 'ak');
    expect(other.order.first, 'openai');
    expect(providerById('deepseek')!.model, 'deepseek-flash');
  });

  test('提示词：会议摘要里默认不含“我的想法”；问笔记的关键词', () {
    final app = AppState.forTest(tmp.path);
    final m = app.notes.createMeeting(mtype: '组会');
    app.notes.addEntry(kind: Kind.idea, body: '私人想法XYZ', meeting: m);
    app.notes.addEntry(kind: Kind.decision, body: '采用分位数映射', rationale: '误差最小', meeting: m);
    final msgs = meetingSummaryPrompt(app.notes, app.repo.meeting(m)!, app.repo.entriesOfMeeting(m));
    expect(msgs.last.content, isNot(contains('私人想法XYZ')));
    expect(msgs.last.content, contains('理由：误差最小'));
    expect(keywordsOf('上次林老师说的雨量站时区是什么？DEM resolution'), containsAll(['DEM', 'resolution']));
  });

  test('导出 Markdown、完整备份、恢复到另一台设备', () async {
    final a = AppState.forTest('${tmp.path}/a');
    final lin = a.notes.createPerson(name: '林老师');
    final proj = a.notes.createProject(name: '降水订正');
    final m = a.notes.createMeeting(mtype: '组会', title: '12 月组会', attendees: {lin}, projects: {proj}, sections: ['进展']);
    final q = a.notes.addEntry(kind: Kind.question, body: '日累计用哪个时区？', meeting: m, persons: {lin});
    a.notes.addAnswer(q, '北京时间', speaker: lin);
    a.notes.addEntry(kind: Kind.decision, body: '暂不调整参数', rationale: '先看误差', meeting: m, share: true);
    final e = a.notes.addEntry(kind: Kind.note, body: '白板');
    await a.attachBytes(e, utf8.encode('fake image bytes'), 'whiteboard.jpg');

    final md = a.exporter.meeting(m);
    expect(md, contains('# 12 月组会'));
    expect(md, contains('答（'));
    final minutes = a.exporter.meeting(
      m,
      onlyIds: {
        for (final x in a.repo.entriesOfMeeting(m))
          if (x.share) x.id,
      },
    );
    expect(minutes, contains('决定汇总'));
    expect(minutes, isNot(contains('日累计')));
    expect(a.exporter.person(lin), contains('相关记录'));
    expect(a.exporter.project(proj), contains('决策日志'));

    final zip = ZipDecoder().decodeBytes(await a.exporter.allMarkdownZip());
    final names = zip.files.map((f) => f.name).toList();
    expect(names.any((n) => n.startsWith('会议/') && n.contains('12 月组会')), isTrue);
    expect(names.any((n) => n.startsWith('人物/林老师')), isTrue);
    expect(names.any((n) => n.startsWith('附件/')), isTrue);

    final backup = await a.exporter.backupZip(a.store);
    final b = AppState.forTest('${tmp.path}/b');
    final (ops, blobs) = await Exporter.restore(b.store, b.blobs, backup);
    expect(ops, a.store.opCount);
    expect(blobs, 1);
    expect(b.repo.meetings().single.title, '12 月组会');
    expect(b.repo.answersOf(q).single.body, '北京时间');
    expect(b.repo.entry(q)!.status, 'resolved');
    final att = b.repo.attachments(e).single;
    expect(utf8.decode((await b.blobs.read(att.sha))!), 'fake image bytes');
    final (again, _) = await Exporter.restore(b.store, b.blobs, backup);
    expect(again, 0, reason: '重复恢复不会重复添加');
  });

  test('同步设置：连接码一次填好 OSS、Hub、口令；本机 Hub 优先直接读写文件夹', () async {
    final app = AppState.forTest(tmp.path);
    final code = ConnectionCode.encode(
      ConnectionInfo(
        hubUrls: ['http://100.64.1.2:8765'],
        hubToken: 'tok',
        oss: const OssConfig(
          endpoint: 'oss-cn-beijing.aliyuncs.com',
          bucket: 'b',
          accessKeyId: 'k',
          accessKeySecret: 's',
        ),
        passphrase: 'secret-pass',
      ),
    );
    await app.sync.applyConnection(ConnectionCode.parse(code));
    expect(app.sync.ossEnabled, isTrue);
    expect(app.sync.hubEnabled, isTrue);
    expect(app.sync.engine.cipher.encrypted, isTrue);
    expect(app.sync.remotes().map((r) => r.id), ['oss', 'hub']);
    expect(await app.secrets.read('oss.secret'), 's');
    // 重新加载：密钥从安全存储读回，口令派生的密钥走缓存
    await app.sync.load();
    expect(app.sync.oss!.accessKeySecret, 's');
    expect(app.sync.engine.cipher.encrypted, isTrue);
    app.sync.localHubStore = FolderRemote('${tmp.path}/hub', id: 'hub');
    expect(app.sync.remotes().last, isA<FolderRemote>());
    app.sync.dispose();
  });
}
