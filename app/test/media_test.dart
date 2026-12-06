import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:researchnote/ai/extract.dart';
import 'package:researchnote/ai/llm.dart';
import 'package:researchnote/ai/media.dart';
import 'package:researchnote/ai/prompts.dart';
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/services/app_lock.dart';
import 'package:researchnote/services/reminders.dart';
import 'package:researchnote/services/settings.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// 假的向量：按字出现与否算 64 维（意思相近 = 字相近），够测检索流程。
List<double> _fakeVec(String s) {
  final v = List<double>.filled(64, 0);
  for (final r in s.runes) {
    v[r % 64] += 1;
  }
  return v;
}

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('rn_media'));
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<AppState> app0() async {
    final app = AppState.forTest(tmp.path);
    app.llm.saveProvider(ProviderConfig(id: 'dashscope', enabled: true));
    await app.llm.setApiKey('dashscope', 'dk');
    app.llm.saveProvider(ProviderConfig(id: 'openai', enabled: false));
    await app.llm.setApiKey('openai', 'ok');
    return app;
  }

  test('看图：OpenAI 兼容格式带 data URI，模型用看图模型', () async {
    final app = await app0();
    app.media.setVision('dashscope', '');
    app.media.httpClient = MockClient((req) async {
      final body = jsonDecode(req.body) as Map;
      expect(req.url.path, endsWith('/chat/completions'));
      expect(body['model'], 'qwen3-vl-plus');
      final content = (body['messages'] as List).first['content'] as List;
      expect((content.first as Map)['image_url']['url'], startsWith('data:image/jpeg;base64,'));
      return _json({
        'choices': [
          {
            'message': {
              'content': '{"title":"白板","text":"雨量站日界","items":[{"kind":"action","body":"确认日界","owner":"我","due":"2026-12-11"}]}',
            },
          },
        ],
      });
    });
    final out = await app.media.describe([(utf8.encode('jpg'), 'image/jpeg')], visionPrompt());
    final items = parseExtracted(jsonDecode(out));
    expect(items.single.kind, Kind.action);
    final ids = insertExtracted(app.notes, items, origin: 'photo');
    final e = app.repo.entry(ids.single)!;
    expect(e.owner, app.notes.meId);
    expect(e.due, '2026-12-11');
    expect(e.origin, 'photo');
  });

  test('语音转写：OpenAI 兼容接口的分段、百炼 paraformer 的说话人', () async {
    final app = await app0();
    app.media.setAsr('openai', 'whisper-1');
    final f = File('${tmp.path}/a.wav')..writeAsBytesSync([1, 2, 3]);
    app.media.httpClient = MockClient((req) async {
      expect(req.url.toString(), 'https://api.openai.com/v1/audio/transcriptions');
      expect(req.headers['Authorization'], 'Bearer ok');
      return _json({
        'text': '你好 世界',
        'segments': [
          {'start': 0.0, 'end': 1.5, 'text': '你好'},
          {'start': 1.5, 'end': 3.0, 'text': '世界'},
        ],
      });
    });
    final lines = await app.media.transcribe(f, long: true);
    expect(lines.map((l) => l.start), [0, 1500]);
    expect(parseOpenAiTranscript('{"text":"只有全文"}').single.text, '只有全文');
    final para = parseParaformer({
      'transcripts': [
        {
          'sentences': [
            {'begin_time': 100, 'end_time': 2000, 'text': '我们先看数据', 'speaker_id': 0},
            {'begin_time': 2100, 'end_time': 4000, 'text': '好的', 'speaker_id': 1},
          ],
        },
      ],
    });
    expect(para.map((l) => l.speaker), ['说话人1', '说话人2']);
    // 说话人1 这种标签不会被当成人名
    final ids = insertExtracted(app.notes, [ExtractedItem(kind: Kind.note, body: '先看数据', speaker: '说话人1')]);
    expect(app.repo.entry(ids.single)!.body, '说话人1：先看数据');
  });

  test('语义检索：算向量、按意思找、相似记录、隐私排除', () async {
    final app = await app0();
    app.media.setEmbed('dashscope', '');
    var calls = 0;
    app.media.httpClient = MockClient((req) async {
      calls++;
      final body = jsonDecode(req.body) as Map;
      expect(body['model'], 'text-embedding-v4');
      final input = (body['input'] as List).cast<String>();
      expect(input.length, lessThanOrEqualTo(10));
      return _json({
        'data': [
          for (var i = 0; i < input.length; i++) {'index': i, 'embedding': _fakeVec(input[i])},
        ],
      });
    });
    final a = app.notes.addEntry(kind: Kind.question, body: '雨量站日累计采用哪个时区');
    final b = app.notes.addEntry(kind: Kind.note, body: '雨量站日累计用北京时间');
    app.notes.addEntry(kind: Kind.idea, body: 'deep learning permafrost model');
    final secret = app.notes.addEntry(kind: Kind.note, body: '雨量站 私密', extra: {'noai': true});
    for (var i = 0; i < 12; i++) {
      app.notes.addEntry(kind: Kind.note, body: '填充记录 $i');
    }
    expect(await app.semantic.update(), 15); // 私密的不算
    expect(calls, 2); // 每批 10 条
    expect(await app.semantic.update(), 0); // 没变就不重算
    final hits = await app.semantic.search('雨量站日累计时区');
    expect(hits.first.$1.id, anyOf(a, b));
    expect(hits.any((h) => h.$1.id == secret), isFalse);
    expect(app.semantic.similarTo(a).first.$1.id, b);
    app.notes.updateBody(b, '改了内容 deep learning');
    expect(await app.semantic.update(), 1);
  });

  test('提取条目的提示词带上已有人物和今天的日期；不发给 AI 的记录不进提示词', () async {
    final app = await app0();
    app.notes.createPerson(name: '林老师');
    final msgs = extractPrompt(app.notes, '周五前林老师给数据', now: DateTime(2026, 12, 7));
    expect(msgs.last.content, contains('林老师'));
    expect(msgs.last.content, contains('2026-12-07（周一）'));
    final p = app.notes.createProject(name: '保密项目');
    app.notes.updateProject(p, {'noai': true});
    final e1 = app.notes.addEntry(kind: Kind.note, body: '#保密项目 内部讨论');
    final e2 = app.notes.addEntry(kind: Kind.note, body: '公开内容');
    final text = formatEntries(app.notes, [app.repo.entry(e1)!, app.repo.entry(e2)!]);
    expect(text, isNot(contains('内部讨论')));
    expect(text, contains('公开内容'));
  });

  test('提醒计划：到期当天和前一天、会前、每日简报', () async {
    final app = await app0();
    final now = DateTime(2026, 12, 7, 8); // 周一 8 点
    final lin = app.notes.createPerson(name: '林老师');
    app.notes.addEntry(kind: Kind.question, body: '日界用哪个时区', persons: {lin});
    final act = app.notes.addEntry(kind: Kind.action, body: '交初稿', due: '2026-12-09');
    final m = app.notes.createMeeting(title: '一对一', start: DateTime(2026, 12, 8, 14), attendees: {lin}, planned: true);
    final plan = planReminders(app.notes, ReminderSettings({'enabled': true}), now);
    final keys = plan.map((r) => r.key).toList();
    expect(keys, contains('due:$act:2026-12-09'));
    expect(keys, contains('pre:$act:2026-12-09'));
    final meet = plan.firstWhere((r) => r.payload == 'meeting:$m');
    expect(meet.at, DateTime(2026, 12, 8, 13, 45));
    expect(meet.body, contains('待问 1 条'));
    expect(plan.where((r) => r.payload == 'today').length, 2); // 8 号有会，9 号有到期
    expect(plan.first.at.isAfter(now), isTrue);
  });

  test('应用锁与自动备份', () async {
    final s = LocalSettings.memory();
    final lock = AppLock(s);
    expect(lock.locked, isFalse);
    lock.setPin('2468');
    expect(lock.enabled, isTrue);
    lock.lockNow();
    expect(lock.check('1111'), isFalse);
    expect(lock.locked, isTrue);
    expect(lock.check('2468'), isTrue);
    expect(lock.locked, isFalse);
    expect(AppLock(s).locked, isTrue); // 重新打开应用要输 PIN

    final app = await app0();
    app.backup.save({'enabled': true, 'keep': 2, 'dir': '${tmp.path}/bk'});
    final rnd = Random(1);
    for (var i = 0; i < 3; i++) {
      app.notes.addEntry(kind: Kind.idea, body: '想法 ${rnd.nextInt(1000)}');
      await app.backup.runNow(now: DateTime(2026, 12, 1 + i, 9));
    }
    expect(app.backup.existing().length, 2);
    expect(await app.backup.runIfDue(now: DateTime(2026, 12, 3, 12)), isNull); // 刚备份过
    expect(await app.backup.runIfDue(now: DateTime(2026, 12, 5, 12)), isNotNull);
  });

  test('录音控制：录音时新记录带上位置（不碰插件，只测字段）', () async {
    final app = await app0();
    final m = app.notes.createMeeting(title: '组会');
    expect(app.recorder.anchorFields(m), isEmpty);
    // 语音速记的占位正文
    final id = app.notes.addEntry(kind: Kind.idea, body: '🎤 语音速记（待转写）', origin: 'voice');
    expect(app.repo.entry(id)!.origin, 'voice');
  });
}
