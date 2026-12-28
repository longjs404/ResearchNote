import 'package:material_ui/material_ui.dart';
import 'package:longjs_linkhub/model_card.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/llm.dart';
import '../../ai/media.dart';
import '../../ai/providers.dart';
import '../common.dart';

/// 大模型设置：多家备选，按顺序使用，前一家失败自动换下一家。API Key 只存在本机安全存储里。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  final Map<String, String> _keys = {};

  @override
  void initState() {
    super.initState();
    final llm = appOf(context, listen: false).llm;
    for (final p in llmProviders) {
      llm.apiKey(p.id).then((k) {
        if (mounted && k.isNotEmpty) setState(() => _keys[p.id] = k);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final llm = app.llm;
    final order = llm.order;
    final enabled = order.where((id) => llm.config(id).enabled).toList();
    final groups = <String, List<ProviderSpec>>{};
    for (final p in llmProviders) {
      groups.putIfAbsent(p.group, () => []).add(p);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('大模型')),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const ModelCard(),
            const Text(
              '用于会议摘要、会前简报、收件箱整理、英文问法、纪要润色、问笔记。启用一家或几家，填 API Key；'
              '调用时按下面的顺序尝试，失败自动换下一家。模型名常有更新，可点“获取模型列表”选择。',
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('发送前确认'),
              subtitle: const Text('每次调用前显示要发送的内容和服务商'),
              value: llm.confirmBeforeSend,
              onChanged: (v) => setState(() => llm.setOptions(confirm: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('会议摘要包含“我的想法”'),
              subtitle: const Text('默认不发送个人想法'),
              value: llm.includeIdeas,
              onChanged: (v) => setState(() => llm.setOptions(includeIdeas: v)),
            ),
            const SectionHeader('看图与语音、语义检索', padding: EdgeInsets.fromLTRB(0, 12, 0, 4)),
            _MediaSection(keys: _keys),
            if (enabled.isNotEmpty) ...[
              const SectionHeader('使用顺序', padding: EdgeInsets.fromLTRB(0, 12, 0, 4)),
              Card(
                child: Column(
                  children: [
                    for (var i = 0; i < enabled.length; i++)
                      ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 12,
                          child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
                        ),
                        title: Text(llm.config(enabled[i]).effectiveLabel),
                        subtitle: Text(llm.config(enabled[i]).effectiveModel),
                        trailing: Wrap(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_upward, size: 18),
                              onPressed: i == 0
                                  ? null
                                  : () {
                                      final o = List.of(order);
                                      final a = o.indexOf(enabled[i]), b = o.indexOf(enabled[i - 1]);
                                      o[a] = enabled[i - 1];
                                      o[b] = enabled[i];
                                      setState(() => llm.saveOrder(o));
                                    },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            for (final g in groups.entries) ...[
              SectionHeader(g.key, padding: const EdgeInsets.fromLTRB(0, 16, 0, 4)),
              for (final p in g.value)
                _ProviderTile(
                  spec: p,
                  hasKey: (_keys[p.id] ?? '').isNotEmpty,
                  onKey: (k) => setState(() => _keys[p.id] = k),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProviderTile extends StatefulWidget {
  const _ProviderTile({required this.spec, required this.hasKey, required this.onKey});

  final ProviderSpec spec;
  final bool hasKey;
  final ValueChanged<String> onKey;

  @override
  State<_ProviderTile> createState() => _ProviderTileState();
}

class _ProviderTileState extends State<_ProviderTile> {
  final _key = TextEditingController();
  final _base = TextEditingController();
  final _model = TextEditingController();
  final _label = TextEditingController();
  bool _loaded = false;
  bool _show = false;

  ProviderConfig _cfg(LlmService llm) => llm.config(widget.spec.id);

  Future<void> _load(LlmService llm) async {
    if (_loaded) return;
    _loaded = true;
    final c = _cfg(llm);
    _base.text = c.baseUrl;
    _model.text = c.model;
    _label.text = c.label;
    _key.text = await llm.apiKey(widget.spec.id);
  }

  Future<void> _save(LlmService llm, {bool? enabled}) async {
    final c = _cfg(llm)
      ..baseUrl = _base.text.trim()
      ..model = _model.text.trim()
      ..label = _label.text.trim();
    if (enabled != null) c.enabled = enabled;
    llm.saveProvider(c);
    await llm.setApiKey(widget.spec.id, _key.text);
    widget.onKey(_key.text.trim());
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final llm = app.llm;
    final spec = widget.spec;
    final c = _cfg(llm);
    return Card(
      child: ExpansionTile(
        onExpansionChanged: (open) {
          if (open) _load(llm).then((_) => setState(() {}));
        },
        leading: Switch(
          value: c.enabled,
          onChanged: (v) async {
            await _load(llm);
            await _save(llm, enabled: v);
          },
        ),
        title: Text(c.effectiveLabel),
        subtitle: Text(
          [
            c.effectiveModel.isEmpty ? '未选模型' : c.effectiveModel,
            if (spec.needsKey) widget.hasKey ? '已填 Key' : '未填 Key',
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (spec.note.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(spec.note, style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: 8),
          if (spec.custom) ...[
            TextField(
              controller: _label,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 8),
          ],
          if (spec.needsKey || spec.custom)
            TextField(
              controller: _key,
              obscureText: !_show,
              decoration: InputDecoration(
                labelText: spec.keyHint,
                suffixIcon: IconButton(
                  icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _base,
            decoration: InputDecoration(
              labelText: '接口地址（留空用默认）',
              hintText: spec.baseUrl.isEmpty ? 'https://…/v1' : spec.baseUrl,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _model,
            decoration: InputDecoration(
              labelText: '模型（留空用默认）',
              hintText: spec.model.isEmpty ? '点右边按钮获取模型列表' : spec.model,
              suffixIcon: IconButton(
                tooltip: '获取模型列表',
                icon: const Icon(Icons.list),
                onPressed: () async {
                  await _save(llm);
                  if (!context.mounted) return;
                  final models = await guarded(context, () => llm.models(spec.id));
                  if (models == null || !context.mounted) return;
                  if (models.isEmpty) {
                    toast(context, '没有返回模型');
                    return;
                  }
                  final m = await showPanel<String>(
                    context,
                    title: '选择模型（${models.length}）',
                    builder: (c) => ListView(
                      shrinkWrap: true,
                      children: [
                        for (final m in models) ListTile(dense: true, title: Text(m), onTap: () => Navigator.pop(c, m)),
                      ],
                    ),
                  );
                  if (m != null) {
                    _model.text = m;
                    await _save(llm);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: () async {
                  await _save(llm);
                  if (context.mounted) toast(context, '已保存');
                },
                child: const Text('保存'),
              ),
              BusyButton(
                label: '测试',
                icon: Icons.play_arrow,
                onPressed: () async {
                  await _save(llm);
                  if (!context.mounted) return;
                  final r = await guarded(context, () => llm.test(spec.id));
                  if (r != null && context.mounted) toast(context, r);
                },
              ),
              if (_docUrl(spec.id) != null)
                TextButton(onPressed: () => launchUrl(Uri.parse(_docUrl(spec.id)!)), child: const Text('去申请 API Key')),
            ],
          ),
        ],
      ),
    );
  }

  static String? _docUrl(String id) => const {
    'deepseek': 'https://platform.deepseek.com/api_keys',
    'dashscope': 'https://bailian.console.aliyun.com/',
    'zhipu': 'https://open.bigmodel.cn/usercenter/apikeys',
    'moonshot': 'https://platform.moonshot.cn/console/api-keys',
    'doubao': 'https://console.volcengine.com/ark',
    'qianfan': 'https://console.bce.baidu.com/qianfan/',
    'hunyuan': 'https://console.cloud.tencent.com/tokenhub',
    'spark': 'https://console.xfyun.cn/services/cbm',
    'xfmaas': 'https://maas.xfyun.cn/modelService',
    'minimax': 'https://platform.minimaxi.com/',
    'siliconflow': 'https://cloud.siliconflow.cn/account/ak',
    'openrouter': 'https://openrouter.ai/keys',
    'openai': 'https://platform.openai.com/api-keys',
    'anthropic': 'https://console.anthropic.com/settings/keys',
    'gemini': 'https://aistudio.google.com/apikey',
    'mistral': 'https://console.mistral.ai/api-keys',
    'xai': 'https://console.x.ai/',
    'groq': 'https://console.groq.com/keys',
    'ollama': 'https://ollama.com/download',
    'lmstudio': 'https://lmstudio.ai/',
  }[id];
}

/// 看图模型、语音转写、向量模型：从已填 Key 的服务商里选。
class _MediaSection extends StatefulWidget {
  const _MediaSection({required this.keys});

  final Map<String, String> keys;

  @override
  State<_MediaSection> createState() => _MediaSectionState();
}

class _MediaSectionState extends State<_MediaSection> {
  Future<void> _choose(String what) async {
    final app = appOf(context, listen: false);
    final media = app.media;
    final defaults = switch (what) {
      'vision' => visionDefaults,
      'asr' => asrDefaults,
      _ => embedDefaults,
    };
    final current = switch (what) {
      'vision' => media.vision,
      'asr' => media.asr,
      _ => media.embed,
    };
    final candidates = [
      for (final id in defaults.keys)
        if (providerById(id) case final ProviderSpec spec when !spec.needsKey || (widget.keys[id] ?? '').isNotEmpty)
          spec,
    ];
    final picked = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(switch (what) {
          'vision' => '看图（白板、幻灯片识别）',
          'asr' => '语音转写（会议录音、语音速记）',
          _ => '向量模型（按意思找、相似记录）',
        }),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(c, ''), child: const Text('不用')),
          for (final p in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, p.id),
              child: Text('${p.label}${(defaults[p.id] ?? '').isEmpty ? '' : '（${defaults[p.id]}）'}'),
            ),
          if (candidates.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('先在下面给支持这项功能的服务商填上 API Key（例如阿里云百炼、智谱、OpenAI、硅基流动）'),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    var model = '';
    if (picked.isNotEmpty) {
      final suggestion = picked == current.provider && current.model.isNotEmpty
          ? current.model
          : (defaults[picked] ?? '');
      final m = await promptText(
        context,
        '模型名',
        initial: suggestion,
        hint: what == 'vision' && suggestion.isEmpty ? '留空用这家的聊天模型' : '以服务商的模型列表为准',
      );
      if (m == null || !mounted) return;
      model = m.trim();
    }
    setState(() {
      switch (what) {
        case 'vision':
          media.setVision(picked, model);
        case 'asr':
          media.setAsr(picked, model);
        default:
          media.setEmbed(picked, model);
      }
    });
  }

  String _label(MediaChoice c) =>
      c.isSet ? '${providerById(c.provider)?.label ?? c.provider} · ${c.model.isEmpty ? '聊天模型' : c.model}' : '未设置';

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final media = app.media;
    final sem = app.semantic;
    return ListenableBuilder(
      listenable: sem,
      builder: (context, _) => Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('看图'),
              subtitle: Text('${_label(media.vision)}\n拍白板、幻灯片、手写笔记，转成文字并整理出条目'),
              isThreeLine: true,
              onTap: () => _choose('vision'),
            ),
            ListTile(
              leading: const Icon(Icons.graphic_eq),
              title: const Text('语音转写'),
              subtitle: Text('${_label(media.asr)}\n推荐阿里云百炼：长录音用 paraformer-v2（时间戳、分说话人），语音速记用千问识别'),
              isThreeLine: true,
              onTap: () => _choose('asr'),
            ),
            if (media.asr.isSet) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Text('语言'),
                    const SizedBox(width: 12),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: const [
                        ButtonSegment(value: 'auto', label: Text('中英混合')),
                        ButtonSegment(value: 'zh', label: Text('中文')),
                        ButtonSegment(value: 'en', label: Text('英文')),
                      ],
                      selected: {media.asrLang},
                      onSelectionChanged: (v) => setState(() => media.setAsrOptions(lang: v.first)),
                    ),
                  ],
                ),
              ),
              SwitchListTile(
                title: const Text('录完自动转写'),
                subtitle: const Text('只在录音的那台设备上转写，不会重复花钱'),
                value: media.asrAuto,
                onChanged: (v) => setState(() => media.setAsrOptions(auto: v)),
              ),
              if (media.asr.provider == 'dashscope')
                SwitchListTile(
                  title: const Text('区分说话人'),
                  subtitle: const Text('转写里标出“说话人1、说话人2”'),
                  value: media.asrDiarize,
                  onChanged: (v) => setState(() => media.setAsrOptions(diarize: v)),
                ),
            ],
            ListTile(
              leading: const Icon(Icons.psychology_alt_outlined),
              title: const Text('语义检索'),
              subtitle: Text(
                '${_label(media.embed)}\n${media.embed.isSet ? '已算 ${sem.indexedCount} 条 · ${sem.status}' : '按意思找记录、显示相似记录、问笔记找得更准'}',
              ),
              isThreeLine: true,
              onTap: () => _choose('embed'),
              trailing: media.embed.isSet
                  ? (sem.busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : IconButton(
                            tooltip: '现在更新',
                            icon: const Icon(Icons.refresh),
                            onPressed: () => guarded(context, () async {
                              final n = await sem.update();
                              if (context.mounted) toast(context, n == 0 ? '已是最新' : '新算了 $n 条');
                            }),
                          ))
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
