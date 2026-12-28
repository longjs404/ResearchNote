import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:longjs_linkhub/local_model.dart' as suite;
import 'package:http/http.dart' as http;

import '../core/util.dart';
import '../services/settings.dart';
import 'providers.dart';

class AiException implements Exception {
  AiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ChatMsg {
  const ChatMsg(this.role, this.content);

  const ChatMsg.system(this.content) : role = 'system';

  const ChatMsg.user(this.content) : role = 'user';

  final String role;
  final String content;

  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// 一家服务商的一个配置好的客户端。
class LlmClient {
  LlmClient({
    required this.spec,
    required this.label,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    http.Client? client,
    this.timeout = const Duration(seconds: 120),
  }) : _http = client ?? http.Client();

  final ProviderSpec spec;
  final String label;
  final String baseUrl;
  final String apiKey;
  final String model;
  final Duration timeout;
  final http.Client _http;

  String get _base => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _headers => spec.protocol == LlmProtocol.anthropic
      ? {'x-api-key': apiKey, 'anthropic-version': '2023-06-01', 'Content-Type': 'application/json'}
      : {if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey', 'Content-Type': 'application/json'};

  Future<http.Response> _send(Future<http.Response> Function() fn) async {
    try {
      return await fn().timeout(timeout);
    } on TimeoutException {
      throw AiException('$label 响应超时');
    } on SocketException catch (e) {
      throw AiException('$label 连不上：${e.message}');
    } on HandshakeException catch (e) {
      throw AiException('$label 连不上：${e.message}');
    } on http.ClientException catch (e) {
      throw AiException('$label 连不上：${e.message}');
    }
  }

  static String _errorDetail(String body) {
    try {
      final m = asMap(jsonDecode(body));
      final err = m['error'];
      if (err is Map) return asStr(err['message']);
      return asStr(m['message'] ?? m['detail'] ?? err);
    } catch (_) {
      return body.length > 200 ? body.substring(0, 200) : body;
    }
  }

  Future<String> chat(
    List<ChatMsg> messages, {
    double temperature = 0.3,
    int maxTokens = 2000,
    bool json = false,
  }) async {
    if (model.trim().isEmpty) throw AiException('$label 还没有选模型');
    if (spec.protocol == LlmProtocol.anthropic) return _anthropic(messages, temperature, maxTokens);
    final temp = temperature > spec.maxTemperature ? spec.maxTemperature : temperature;
    Map<String, dynamic> body({required bool withJson, required bool plain}) => {
      'model': model.trim(),
      'messages': [for (final m in messages) m.toJson()],
      if (!plain && spec.sendTemperature) 'temperature': temp,
      if (!plain) spec.tokenParam: maxTokens,
      'stream': false,
      if (!plain) ...spec.extra,
      if (withJson) 'response_format': {'type': 'json_object'},
    };
    var r = await _send(
      () => _http.post(
        Uri.parse('$_base/chat/completions'),
        headers: _headers,
        body: jsonEncode(body(withJson: json, plain: false)),
      ),
    );
    if (r.statusCode == 400) {
      // 个别模型不支持 JSON 模式、温度或额外参数：去掉再试一次
      r = await _send(
        () => _http.post(
          Uri.parse('$_base/chat/completions'),
          headers: _headers,
          body: jsonEncode(body(withJson: false, plain: true)),
        ),
      );
    }
    final text = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) {
      final d = _errorDetail(text);
      throw AiException('$label 返回 ${r.statusCode}${d.isEmpty ? '' : '：$d'}');
    }
    final data = asMap(jsonDecode(text));
    final choices = asList(data['choices']);
    if (choices.isEmpty) throw AiException('$label 没有返回内容');
    final content = asStr(asMap(asMap(choices.first)['message'])['content']).trim();
    if (content.isEmpty) throw AiException('$label 返回了空内容');
    return _stripThinking(content);
  }

  Future<String> _anthropic(List<ChatMsg> messages, double temperature, int maxTokens) async {
    final system = messages.where((m) => m.role == 'system').map((m) => m.content).join('\n\n');
    final rest = [
      for (final m in messages)
        if (m.role != 'system') {'role': m.role == 'assistant' ? 'assistant' : 'user', 'content': m.content},
    ];
    final r = await _send(
      () => _http.post(
        Uri.parse('$_base/v1/messages'),
        headers: _headers,
        body: jsonEncode({
          'model': model.trim(),
          'max_tokens': maxTokens,
          if (system.isNotEmpty) 'system': system,
          'messages': rest,
          'temperature': temperature > 1 ? 1.0 : temperature,
        }),
      ),
    );
    final text = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) {
      final d = _errorDetail(text);
      throw AiException('$label 返回 ${r.statusCode}${d.isEmpty ? '' : '：$d'}');
    }
    final parts = asList(asMap(jsonDecode(text))['content']);
    final out = parts.where((p) => asMap(p)['type'] == 'text').map((p) => asStr(asMap(p)['text'])).join().trim();
    if (out.isEmpty) throw AiException('$label 返回了空内容');
    return out;
  }

  /// 看图：图片（已缩小）+ 提问。OpenAI 兼容接口用 image_url（data URI），Claude 用 base64 图片块。
  Future<String> vision(String prompt, List<(Uint8List, String)> images, {int maxTokens = 3000}) async {
    if (model.trim().isEmpty) throw AiException('$label 还没有选看图模型');
    final http.Response r;
    if (spec.protocol == LlmProtocol.anthropic) {
      r = await _send(
        () => _http.post(
          Uri.parse('$_base/v1/messages'),
          headers: _headers,
          body: jsonEncode({
            'model': model.trim(),
            'max_tokens': maxTokens,
            'messages': [
              {
                'role': 'user',
                'content': [
                  for (final (bytes, mime) in images)
                    {
                      'type': 'image',
                      'source': {'type': 'base64', 'media_type': mime, 'data': base64Encode(bytes)},
                    },
                  {'type': 'text', 'text': prompt},
                ],
              },
            ],
          }),
        ),
      );
      final text = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (r.statusCode != 200) throw AiException('$label 返回 ${r.statusCode}：${_errorDetail(text)}');
      final parts = asList(asMap(jsonDecode(text))['content']);
      return parts.where((p) => asMap(p)['type'] == 'text').map((p) => asStr(asMap(p)['text'])).join().trim();
    }
    r = await _send(
      () => _http.post(
        Uri.parse('$_base/chat/completions'),
        headers: _headers,
        body: jsonEncode({
          'model': model.trim(),
          'messages': [
            {
              'role': 'user',
              'content': [
                for (final (bytes, mime) in images)
                  {
                    'type': 'image_url',
                    'image_url': {'url': 'data:$mime;base64,${base64Encode(bytes)}'},
                  },
                {'type': 'text', 'text': prompt},
              ],
            },
          ],
          spec.tokenParam: maxTokens,
          'stream': false,
        }),
      ),
    );
    final text = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) throw AiException('$label 返回 ${r.statusCode}：${_errorDetail(text)}');
    final choices = asList(asMap(jsonDecode(text))['choices']);
    if (choices.isEmpty) throw AiException('$label 没有返回内容');
    return _stripThinking(asStr(asMap(asMap(choices.first)['message'])['content']).trim());
  }

  /// 有的模型把思考过程放在 `<think>` 标签里，去掉。
  static String _stripThinking(String s) => s.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();

  /// 获取可用模型列表（OpenAI 兼容接口的 /models）。
  Future<List<String>> listModels() async {
    final url = spec.protocol == LlmProtocol.anthropic ? '$_base/v1/models' : '$_base/models';
    final r = await _send(() => _http.get(Uri.parse(url), headers: _headers));
    final text = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode != 200) throw AiException('$label 返回 ${r.statusCode}：${_errorDetail(text)}');
    final data = asList(asMap(jsonDecode(text))['data']);
    final ids = [for (final m in data) asStr(asMap(m)['id'])].where((s) => s.isNotEmpty).toList()..sort();
    return ids;
  }

  void close() => _http.close();
}

/// 一家服务商在本机的设置。
class ProviderConfig {
  ProviderConfig({required this.id, this.enabled = false, this.baseUrl = '', this.model = '', this.label = ''});

  final String id;
  bool enabled;
  String baseUrl;
  String model;
  String label;

  ProviderSpec get spec => providerById(id)!;

  String get effectiveBase => baseUrl.trim().isNotEmpty ? baseUrl.trim() : spec.baseUrl;
  String get effectiveModel => model.trim().isNotEmpty ? model.trim() : spec.model;
  String get effectiveLabel => label.trim().isNotEmpty ? label.trim() : spec.label;

  Map<String, dynamic> toJson() => {'enabled': enabled, 'base_url': baseUrl, 'model': model, 'label': label};
}

/// 大模型：按设置里的顺序依次尝试，前一家失败自动换下一家。
class LlmService {
  LlmService(this.settings, this.secrets);

  final LocalSettings settings;
  final SecretStore secrets;
  String lastProvider = '';

  /// 测试时注入。
  http.Client? httpClient;

  Map<String, dynamic> get _raw => settings.section('llm');

  ProviderConfig config(String id) {
    final m = asMap(asMap(_raw['providers'])[id]);
    return ProviderConfig(
      id: id,
      enabled: m['enabled'] == true,
      baseUrl: asStr(m['base_url']),
      model: asStr(m['model']),
      label: asStr(m['label']),
    );
  }

  List<String> get order {
    final saved = [for (final e in asList(_raw['order'])) asStr(e)].where((id) => providerById(id) != null).toList();
    return [
      ...saved,
      for (final p in llmProviders)
        if (!saved.contains(p.id)) p.id,
    ];
  }

  bool get confirmBeforeSend => _raw['confirm'] != false;
  bool get includeIdeas => _raw['include_ideas'] == true;

  void saveProvider(ProviderConfig c) {
    final raw = Map<String, dynamic>.from(_raw);
    final providers = asMap(raw['providers']);
    providers[c.id] = c.toJson();
    raw['providers'] = providers;
    settings.setSection('llm', raw);
  }

  void saveOrder(List<String> ids) => settings.setSection('llm', {...Map<String, dynamic>.from(_raw), 'order': ids});

  void setOptions({bool? confirm, bool? includeIdeas}) => settings.setSection('llm', {
    ...Map<String, dynamic>.from(_raw),
    'confirm': ?confirm,
    'include_ideas': ?includeIdeas,
  });

  Future<String> apiKey(String id) async => await secrets.read('llm.key.$id') ?? '';

  Future<void> setApiKey(String id, String key) => secrets.write('llm.key.$id', key.trim());

  Future<LlmClient?> client(String id, {bool requireEnabled = true}) async {
    final c = config(id);
    if (requireEnabled && !c.enabled) return null;
    final key = await apiKey(id);
    if (c.spec.needsKey && key.isEmpty) return null;
    if (c.effectiveBase.isEmpty || c.effectiveModel.isEmpty) return null;
    return LlmClient(
      spec: c.spec,
      label: c.effectiveLabel,
      baseUrl: c.effectiveBase,
      apiKey: key,
      model: c.effectiveModel,
      client: httpClient,
    );
  }

  Future<List<LlmClient>> activeClients() async {
    final out = <LlmClient>[];
    for (final id in order) {
      final c = await client(id);
      if (c != null) out.add(c);
    }
    if (suite.localEnabled) {
      // A stock Ollama or LM Studio preset is not evidence of a running service.
      // Preserve explicitly configured providers, then try the verified local engine.
      final beforeDefault = out.indexWhere((c) =>
        (c.spec.id == 'ollama' || c.spec.id == 'lmstudio') &&
        config(c.spec.id).baseUrl.trim().isEmpty && config(c.spec.id).model.trim().isEmpty);
      out.insert(beforeDefault < 0 ? out.length : beforeDefault, LlmClient(
        spec: providerById('ollama')!, label: suite.localLabel,
        baseUrl: suite.localBase, apiKey: '', model: suite.localModel, client: httpClient ?? suite.localClient(),
      ));
    }
    return out;
  }

  Future<bool> get available async => (await activeClients()).isNotEmpty;

  Future<String> chat(List<ChatMsg> messages, {double temperature = 0.3, int maxTokens = 2500}) async {
    final clients = await activeClients();
    if (clients.isEmpty) throw AiException('还没有可用的大模型：请在 设置 › 大模型 里启用一家并填写 API Key。');
    final errors = <String>[];
    for (final c in clients) {
      try {
        final r = await c.chat(messages, temperature: temperature, maxTokens: maxTokens);
        lastProvider = c.label;
        return r;
      } on AiException catch (e) {
        errors.add(e.message);
      }
    }
    throw AiException('大模型调用都没有成功：\n${errors.join('\n')}');
  }

  /// 要求返回 JSON；解析失败也换下一家。
  Future<Object> chatJson(List<ChatMsg> messages, {double temperature = 0.2, int maxTokens = 3000}) async {
    final clients = await activeClients();
    if (clients.isEmpty) throw AiException('还没有可用的大模型：请在 设置 › 大模型 里启用一家并填写 API Key。');
    final errors = <String>[];
    for (final c in clients) {
      try {
        final r = await c.chat(messages, temperature: temperature, maxTokens: maxTokens, json: true);
        final j = extractJson(r);
        if (j != null) {
          lastProvider = c.label;
          return j;
        }
        errors.add('${c.label} 的回复不是 JSON');
      } on AiException catch (e) {
        errors.add(e.message);
      }
    }
    throw AiException('大模型调用都没有成功：\n${errors.join('\n')}');
  }

  /// 设置页“测试”。
  Future<String> test(String id) async {
    final c = await client(id, requireEnabled: false);
    if (c == null) throw AiException('请先填写 API Key 和模型');
    final r = await c.chat(const [ChatMsg.user('用一句话回答：1+1 等于几？')], maxTokens: 60);
    return '${c.label}（${c.model}）可用：${firstLine(r, max: 40)}';
  }

  Future<List<String>> models(String id) async {
    final c = config(id);
    final key = await apiKey(id);
    if (c.effectiveBase.isEmpty) throw AiException('请先填写接口地址');
    final client = LlmClient(
      spec: c.spec,
      label: c.effectiveLabel,
      baseUrl: c.effectiveBase,
      apiKey: key,
      model: c.effectiveModel,
      client: httpClient,
    );
    return client.listModels();
  }

  /// 连接码里带上的大模型设置（含 API Key），让手机扫码后不用再填。
  Future<Map<String, dynamic>> exportForConnection() async {
    final providers = <String, dynamic>{};
    for (final id in order) {
      final c = config(id);
      final key = await apiKey(id);
      if (!c.enabled && key.isEmpty) continue;
      providers[id] = {...c.toJson(), if (key.isNotEmpty) 'key': key};
    }
    return {'order': order, 'providers': providers};
  }

  Future<int> importFromConnection(Map<String, dynamic> m) async {
    var n = 0;
    for (final e in asMap(m['providers']).entries) {
      if (providerById(e.key) == null) continue;
      final v = asMap(e.value);
      saveProvider(
        ProviderConfig(
          id: e.key,
          enabled: v['enabled'] == true,
          baseUrl: asStr(v['base_url']),
          model: asStr(v['model']),
          label: asStr(v['label']),
        ),
      );
      if (asStr(v['key']).isNotEmpty) await setApiKey(e.key, asStr(v['key']));
      n++;
    }
    final order = [for (final e in asList(m['order'])) asStr(e)];
    if (order.isNotEmpty) saveOrder(order);
    return n;
  }
}
