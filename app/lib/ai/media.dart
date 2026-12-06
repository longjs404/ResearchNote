import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/model.dart';
import '../core/util.dart';
import '../services/settings.dart';
import 'llm.dart';
import 'providers.dart';

/// 看图、语音转写、语义检索：用的是“设置 › 大模型”里已经填好 Key 的服务商，这里只选哪家、用哪个模型。

/// 各家的看图模型（建议值，名字以服务商的模型列表为准）。空 = 用聊天模型本身（Claude 等本来就能看图）。
const visionDefaults = <String, String>{
  'dashscope': 'qwen3-vl-plus',
  'zhipu': 'glm-4.6v-flash',
  'moonshot': 'moonshot-v1-8k-vision-preview',
  'siliconflow': 'Qwen/Qwen2.5-VL-72B-Instruct',
  'openrouter': 'google/gemini-2.5-flash',
  'openai': 'gpt-4.1-mini',
  'anthropic': '',
  'gemini': 'gemini-2.5-flash',
  'mistral': 'mistral-medium-latest',
  'groq': 'meta-llama/llama-4-scout-17b-16e-instruct',
  'ollama': 'qwen2.5vl',
  'doubao': '',
  'xai': '',
  'lmstudio': '',
  'custom1': '',
  'custom2': '',
  'custom3': '',
};

/// 各家的向量模型（语义检索用）。没有向量接口的服务商不列。
const embedDefaults = <String, String>{
  'dashscope': 'text-embedding-v4',
  'zhipu': 'embedding-3',
  'siliconflow': 'BAAI/bge-m3',
  'openai': 'text-embedding-3-small',
  'gemini': 'gemini-embedding-001',
  'mistral': 'mistral-embed',
  'hunyuan': 'hunyuan-embedding',
  'ollama': 'bge-m3',
  'lmstudio': '',
  'custom1': '',
  'custom2': '',
  'custom3': '',
};

/// 语音转写：百炼（长录音用 paraformer-v2，能分说话人；短语音用 qwen3-asr-flash），或 OpenAI 兼容的 /audio/transcriptions。
const asrDefaults = <String, String>{
  'dashscope': 'paraformer-v2',
  'openai': 'whisper-1',
  'groq': 'whisper-large-v3-turbo',
  'siliconflow': 'FunAudioLLM/SenseVoiceSmall',
  'custom1': 'whisper-1',
  'custom2': 'whisper-1',
  'custom3': 'whisper-1',
};

class MediaException implements Exception {
  MediaException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一种能力的设置：哪家、哪个模型。
class MediaChoice {
  const MediaChoice(this.provider, this.model);

  final String provider;
  final String model;

  bool get isSet => provider.isNotEmpty;
}

class MediaService {
  MediaService(this.settings, this.llm);

  final LocalSettings settings;
  final LlmService llm;

  /// 测试时注入。
  http.Client? httpClient;

  Map<String, dynamic> get _raw => settings.section('ai_media');

  void _save(String key, Map<String, dynamic> v) =>
      settings.setSection('ai_media', {...Map<String, dynamic>.from(_raw), key: v});

  MediaChoice _choice(String key, Map<String, String> defaults) {
    final m = asMap(_raw[key]);
    final p = asStr(m['provider']);
    if (p.isEmpty || providerById(p) == null) return const MediaChoice('', '');
    final model = asStr(m['model']);
    return MediaChoice(p, model.isNotEmpty ? model : (defaults[p] ?? ''));
  }

  MediaChoice get vision => _choice('vision', visionDefaults);
  MediaChoice get embed => _choice('embed', embedDefaults);
  MediaChoice get asr => _choice('asr', asrDefaults);

  void setVision(String provider, String model) => _save('vision', {'provider': provider, 'model': model});
  void setEmbed(String provider, String model) => _save('embed', {'provider': provider, 'model': model});
  void setAsr(String provider, String model) => _save('asr', {...asrOptions, 'provider': provider, 'model': model});

  /// 转写选项：lang（auto/zh/en）、diarize（分说话人）、auto（录完自动转写）。
  Map<String, dynamic> get asrOptions => asMap(_raw['asr']);
  String get asrLang => asStr(asrOptions['lang'], 'auto');
  bool get asrDiarize => asrOptions['diarize'] != false;
  bool get asrAuto => asrOptions['auto'] != false;

  void setAsrOptions({String? lang, bool? diarize, bool? auto}) =>
      _save('asr', {...asrOptions, 'lang': ?lang, 'diarize': ?diarize, 'auto': ?auto});

  Map<String, dynamic> exportForConnection() => Map<String, dynamic>.from(_raw);

  void importFromConnection(Map<String, dynamic> m) {
    if (m.isNotEmpty) settings.setSection('ai_media', m);
  }

  Future<(String base, String key, ProviderSpec spec)?> _endpoint(String provider) async {
    final spec = providerById(provider);
    if (spec == null) return null;
    final c = llm.config(provider);
    final key = await llm.apiKey(provider);
    if (spec.needsKey && key.isEmpty) return null;
    final base = c.effectiveBase.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return null;
    return (base, key, spec);
  }

  http.Client get _http => httpClient ?? http.Client();

  void _done(http.Client c) {
    if (httpClient == null) c.close();
  }

  // ───────────────────────── 看图 ─────────────────────────

  Future<bool> get visionReady async => vision.isSet && await _endpoint(vision.provider) != null;

  /// 看图并回答 [prompt]（图片已经缩小过）。返回模型的文字。
  Future<String> describe(List<(Uint8List, String)> images, String prompt, {int maxTokens = 3000}) async {
    final ch = vision;
    if (!ch.isSet) throw MediaException('还没有选看图模型：请在 设置 › 大模型 › 看图与语音 里选择');
    final ep = await _endpoint(ch.provider);
    if (ep == null) throw MediaException('看图用的 ${providerById(ch.provider)?.label} 还没有填 API Key');
    final (base, key, spec) = ep;
    final model = ch.model.isNotEmpty ? ch.model : llm.config(ch.provider).effectiveModel;
    final client = LlmClient(
      spec: spec,
      label: llm.config(ch.provider).effectiveLabel,
      baseUrl: base,
      apiKey: key,
      model: model,
      client: httpClient,
    );
    try {
      return await client.vision(prompt, images, maxTokens: maxTokens);
    } on AiException catch (e) {
      throw MediaException(e.message);
    }
  }

  // ───────────────────────── 语义向量 ─────────────────────────

  Future<bool> get embedReady async => embed.isSet && embed.model.isNotEmpty && await _endpoint(embed.provider) != null;

  /// 文字 → 向量（每批最多 10 条，长文截到 2000 字）。
  Future<List<List<double>>> embedTexts(List<String> texts) async {
    final ch = embed;
    if (!ch.isSet || ch.model.isEmpty) throw MediaException('还没有选向量模型：请在 设置 › 大模型 › 看图与语音 里选择');
    final ep = await _endpoint(ch.provider);
    if (ep == null) throw MediaException('语义检索用的服务商还没有填 API Key');
    final (base, key, _) = ep;
    final out = <List<double>>[];
    final c = _http;
    try {
      for (var i = 0; i < texts.length; i += 10) {
        final batch = [
          for (final t in texts.skip(i).take(10)) t.length > 2000 ? t.substring(0, 2000) : (t.isEmpty ? ' ' : t),
        ];
        final r = await c
            .post(
              Uri.parse('$base/embeddings'),
              headers: {if (key.isNotEmpty) 'Authorization': 'Bearer $key', 'Content-Type': 'application/json'},
              body: jsonEncode({'model': ch.model, 'input': batch, 'encoding_format': 'float'}),
            )
            .timeout(const Duration(seconds: 60));
        final text = utf8.decode(r.bodyBytes, allowMalformed: true);
        if (r.statusCode != 200) throw MediaException('向量接口返回 ${r.statusCode}：${_detail(text)}');
        final data = asList(asMap(jsonDecode(text))['data']).map(asMap).toList()
          ..sort((a, b) => asInt(a['index']).compareTo(asInt(b['index'])));
        if (data.length != batch.length) throw MediaException('向量接口返回的条数不对');
        for (final d in data) {
          out.add([for (final v in asList(d['embedding'])) asDouble(v)]);
        }
      }
    } on SocketException catch (e) {
      throw MediaException('向量接口连不上：${e.message}');
    } on TimeoutException {
      throw MediaException('向量接口响应超时');
    } finally {
      _done(c);
    }
    return out;
  }

  // ───────────────────────── 语音转写 ─────────────────────────

  Future<bool> get asrReady async => asr.isSet && await _endpoint(asr.provider) != null;

  String get asrLabel => asr.isSet ? '${providerById(asr.provider)?.label ?? asr.provider} ${asr.model}' : '';

  /// 转写一个音频文件。[long] 为 true 表示会议录音（百炼用 paraformer-v2 异步识别，带时间戳和说话人）。
  Future<List<TranscriptLine>> transcribe(File file, {bool long = false, void Function(String)? progress}) async {
    final ch = asr;
    if (!ch.isSet) throw MediaException('还没有选语音转写：请在 设置 › 大模型 › 看图与语音 里选择');
    final ep = await _endpoint(ch.provider);
    if (ep == null) throw MediaException('语音转写用的 ${providerById(ch.provider)?.label} 还没有填 API Key');
    final (base, key, _) = ep;
    final c = _http;
    try {
      if (ch.provider == 'dashscope') {
        final size = await file.length();
        // 短语音（5 分钟、10 MB 以内的 WAV）直接用千问识别，快；其余用录音文件识别
        if (!long && size < 7 * 1024 * 1024 && file.path.toLowerCase().endsWith('.wav')) {
          final text = await qwenAsr(c, base: base, key: key, wav: await file.readAsBytes(), lang: asrLang);
          return text.isEmpty ? const [] : [TranscriptLine(0, 0, text)];
        }
        final t = FileTranscriber(apiKey: key, baseUrl: base, client: c);
        return await t.transcribe(file, languages: _hints(asrLang), diarize: asrDiarize, progress: progress);
      }
      return await openAiTranscribe(
        c,
        base: base,
        key: key,
        model: ch.model,
        file: file,
        lang: asrLang,
        progress: progress,
      );
    } on SocketException catch (e) {
      throw MediaException('语音转写连不上：${e.message}');
    } on TimeoutException {
      throw MediaException('语音转写响应超时');
    } finally {
      _done(c);
    }
  }

  static List<String> _hints(String lang) => switch (lang) {
    'zh' => const ['zh'],
    'en' => const ['en'],
    _ => const ['zh', 'en'],
  };
}

String _detail(String body) {
  try {
    final m = asMap(jsonDecode(body));
    final err = m['error'];
    if (err is Map) return asStr(err['message']);
    return asStr(m['message'] ?? m['detail'] ?? err);
  } catch (_) {
    return body.length > 160 ? body.substring(0, 160) : body;
  }
}

/// 百炼千问语音识别（短语音，OpenAI 兼容接口，音频 Base64 放在消息里）。
Future<String> qwenAsr(
  http.Client c, {
  required String base,
  required String key,
  required Uint8List wav,
  String lang = 'auto',
}) async {
  final origin = Uri.tryParse(base)?.origin ?? 'https://dashscope.aliyuncs.com';
  final r = await c
      .post(
        Uri.parse('$origin/compatible-mode/v1/chat/completions'),
        headers: {'Authorization': 'Bearer $key', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'model': 'qwen3-asr-flash',
          'messages': [
            {
              'role': 'user',
              'content': [
                {
                  'type': 'input_audio',
                  'input_audio': {'data': 'data:audio/wav;base64,${base64Encode(wav)}'},
                },
              ],
            },
          ],
          'stream': false,
          'asr_options': {if (lang != 'auto') 'language': lang, 'enable_itn': true},
        }),
      )
      .timeout(const Duration(seconds: 90));
  final text = utf8.decode(r.bodyBytes, allowMalformed: true);
  if (r.statusCode != 200) throw MediaException('百炼语音识别返回 ${r.statusCode}：${_detail(text)}');
  final choices = asList(asMap(jsonDecode(text))['choices']);
  if (choices.isEmpty) return '';
  return asStr(asMap(asMap(choices.first)['message'])['content']).trim();
}

/// OpenAI 兼容的 /audio/transcriptions（OpenAI、Groq、硅基流动等）。能拿到分段时间就用分段。
Future<List<TranscriptLine>> openAiTranscribe(
  http.Client c, {
  required String base,
  required String key,
  required String model,
  required File file,
  String lang = 'auto',
  void Function(String)? progress,
}) async {
  final size = await file.length();
  if (size > 25 * 1024 * 1024) {
    throw MediaException('录音有 ${humanBytes(size)}，超过这家接口 25 MB 的上限：长录音请改用阿里云百炼（paraformer-v2，支持几小时的录音和说话人分离）');
  }
  progress?.call('正在上传并识别…');
  final name = file.uri.pathSegments.last;
  Future<http.Response> send(bool verbose) async {
    final req = http.MultipartRequest('POST', Uri.parse('$base/audio/transcriptions'))
      ..fields['model'] = model
      ..fields['response_format'] = verbose ? 'verbose_json' : 'json'
      ..files.add(http.MultipartFile.fromBytes('file', await file.readAsBytes(), filename: name));
    if (lang != 'auto') req.fields['language'] = lang;
    if (key.isNotEmpty) req.headers['Authorization'] = 'Bearer $key';
    return http.Response.fromStream(await c.send(req).timeout(const Duration(minutes: 10)));
  }

  var r = await send(true);
  if (r.statusCode == 400) r = await send(false); // 有的模型不支持 verbose_json
  final text = utf8.decode(r.bodyBytes, allowMalformed: true);
  if (r.statusCode != 200) throw MediaException('语音转写返回 ${r.statusCode}：${_detail(text)}');
  return parseOpenAiTranscript(text);
}

List<TranscriptLine> parseOpenAiTranscript(String body) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return body.trim().isEmpty ? const [] : [TranscriptLine(0, 0, body.trim())];
  }
  final m = asMap(j);
  final segs = asList(m['segments']);
  if (segs.isNotEmpty) {
    return [
      for (final s in segs.map(asMap))
        if (asStr(s['text']).trim().isNotEmpty)
          TranscriptLine(
            (asDouble(s['start']) * 1000).round(),
            (asDouble(s['end']) * 1000).round(),
            asStr(s['text']).trim(),
          ),
    ];
  }
  final t = asStr(m['text']).trim();
  return t.isEmpty ? const [] : [TranscriptLine(0, 0, t)];
}

/// 阿里云百炼（DashScope）录音文件识别：先传到百炼的免费临时存储（48 小时），再提交 paraformer-v2 异步任务。
/// 来自 HydroSpeak 的同一套实现，这里加了说话人分离和中英文混合。
class FileTranscriber {
  FileTranscriber({
    required this.apiKey,
    String baseUrl = 'https://dashscope.aliyuncs.com',
    required http.Client client,
    this.pollEvery = const Duration(seconds: 3),
  }) : base = _origin(baseUrl),
       _http = client;

  final String apiKey;
  final String base;
  final Duration pollEvery;
  final http.Client _http;
  static const model = 'paraformer-v2';

  Map<String, String> get _auth => {'Authorization': 'Bearer $apiKey'};

  static String _origin(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.hasScheme || u.host.isEmpty) return 'https://dashscope.aliyuncs.com';
    // 业务空间专属域名（xxx.cn-beijing.maas.aliyuncs.com）不提供上传接口：用公共域名
    return u.host.endsWith('.maas.aliyuncs.com') ? 'https://dashscope.aliyuncs.com' : u.origin;
  }

  Map<String, dynamic> _json(http.Response r, String what) {
    Map<String, dynamic> m = {};
    try {
      m = asMap(jsonDecode(utf8.decode(r.bodyBytes)));
    } catch (_) {}
    if (r.statusCode >= 400) {
      final msg = asStr(m['message'], utf8.decode(r.bodyBytes, allowMalformed: true));
      throw MediaException('$what失败（${r.statusCode}）：${msg.length > 160 ? msg.substring(0, 160) : msg}');
    }
    return m;
  }

  Future<String> upload(File file) async {
    final p = asMap(
      _json(
        await _http.get(
          Uri.parse('$base/api/v1/uploads').replace(queryParameters: {'action': 'getPolicy', 'model': model}),
          headers: _auth,
        ),
        '获取上传凭证',
      )['data'],
    );
    final maxMb = asInt(p['max_file_size_mb']);
    final size = await file.length();
    if (maxMb > 0 && size > maxMb * 1024 * 1024) {
      throw MediaException('录音有 ${humanBytes(size)}，超过百炼临时存储的上限 $maxMb MB');
    }
    final name = file.uri.pathSegments.last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final key = '${asStr(p['upload_dir'])}/$name';
    final req = http.MultipartRequest('POST', Uri.parse(asStr(p['upload_host'])))
      ..fields['OSSAccessKeyId'] = asStr(p['oss_access_key_id'])
      ..fields['Signature'] = asStr(p['signature'])
      ..fields['policy'] = asStr(p['policy'])
      ..fields['x-oss-object-acl'] = asStr(p['x_oss_object_acl'])
      ..fields['x-oss-forbid-overwrite'] = asStr(p['x_oss_forbid_overwrite'])
      ..fields['key'] = key
      ..fields['success_action_status'] = '200'
      ..files.add(http.MultipartFile.fromBytes('file', await file.readAsBytes(), filename: name));
    final r = await http.Response.fromStream(await _http.send(req));
    if (r.statusCode != 200) throw MediaException('上传录音失败（${r.statusCode}）');
    return 'oss://$key';
  }

  Future<List<TranscriptLine>> transcribe(
    File file, {
    List<String> languages = const ['zh', 'en'],
    bool diarize = true,
    void Function(String)? progress,
    Duration timeout = const Duration(minutes: 60),
  }) async {
    progress?.call('正在上传录音…');
    final url = await upload(file);
    progress?.call('已提交，排队识别…');
    final sub = _json(
      await _http.post(
        Uri.parse('$base/api/v1/services/audio/asr/transcription'),
        headers: {
          ..._auth,
          'Content-Type': 'application/json',
          'X-DashScope-Async': 'enable',
          'X-DashScope-OssResourceResolve': 'enable',
        },
        body: jsonEncode({
          'model': model,
          'input': {
            'file_urls': [url],
          },
          'parameters': {'language_hints': languages, if (diarize) 'diarization_enabled': true},
        }),
      ),
      '提交识别任务',
    );
    final taskId = asStr(asMap(sub['output'])['task_id']);
    if (taskId.isEmpty) throw MediaException('提交识别任务失败：没有返回任务号');
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollEvery);
      final q = asMap(_json(await _queryTask(taskId), '查询识别任务')['output']);
      final status = asStr(q['task_status']);
      if (status == 'PENDING' || status == 'RUNNING') {
        progress?.call(status == 'PENDING' ? '排队中…' : '识别中…');
        continue;
      }
      final res = asList(q['results']).map(asMap).firstOrNull ?? const {};
      if (status != 'SUCCEEDED' || asStr(res['subtask_status']) == 'FAILED') {
        throw MediaException('识别失败：${asStr(res['message'], asStr(q['message'], status))}');
      }
      progress?.call('下载识别结果…');
      final t = await _http.get(Uri.parse(asStr(res['transcription_url'])));
      return parseParaformer(asMap(jsonDecode(utf8.decode(t.bodyBytes))));
    }
    throw MediaException('识别超时');
  }

  bool _queryByPost = false;

  Future<http.Response> _queryTask(String taskId) async {
    final url = Uri.parse('$base/api/v1/tasks/$taskId');
    if (!_queryByPost) {
      final r = await _http.get(url, headers: _auth);
      if (r.statusCode != 405) return r;
      _queryByPost = true;
    }
    return _http.post(url, headers: _auth);
  }
}

/// paraformer 的识别结果 → 句子（有说话人分离时标“说话人1、2…”）。
List<TranscriptLine> parseParaformer(Map<String, dynamic> j) => [
  for (final tr in asList(j['transcripts']).map(asMap))
    for (final s in asList(tr['sentences']).map(asMap))
      if (asStr(s['text']).trim().isNotEmpty)
        TranscriptLine(
          asInt(s['begin_time']),
          asInt(s['end_time']),
          asStr(s['text']).trim(),
          speaker: s.containsKey('speaker_id') ? '说话人${asInt(s['speaker_id']) + 1}' : '',
        ),
];
