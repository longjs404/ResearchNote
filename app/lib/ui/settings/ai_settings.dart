import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/llm.dart';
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
        child: ListView(padding: const EdgeInsets.all(12), children: [
          const Text('用于会议摘要、会前简报、收件箱整理、英文问法、纪要润色、问笔记。启用一家或几家，填 API Key；'
              '调用时按下面的顺序尝试，失败自动换下一家。模型名常有更新，可点“获取模型列表”选择。'),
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
          if (enabled.isNotEmpty) ...[
            const SectionHeader('使用顺序', padding: EdgeInsets.fromLTRB(0, 12, 0, 4)),
            Card(
              child: Column(children: [
                for (var i = 0; i < enabled.length; i++)
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                    title: Text(llm.config(enabled[i]).effectiveLabel),
                    subtitle: Text(llm.config(enabled[i]).effectiveModel),
                    trailing: Wrap(children: [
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
                    ]),
                  ),
              ]),
            ),
          ],
          for (final g in groups.entries) ...[
            SectionHeader(g.key, padding: const EdgeInsets.fromLTRB(0, 16, 0, 4)),
            for (final p in g.value) _ProviderTile(spec: p, hasKey: (_keys[p.id] ?? '').isNotEmpty, onKey: (k) => setState(() => _keys[p.id] = k)),
          ],
        ]),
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
        subtitle: Text([
          c.effectiveModel.isEmpty ? '未选模型' : c.effectiveModel,
          if (spec.needsKey) widget.hasKey ? '已填 Key' : '未填 Key',
        ].join(' · ')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (spec.note.isNotEmpty) Align(alignment: Alignment.centerLeft, child: Text(spec.note, style: Theme.of(context).textTheme.bodySmall)),
          const SizedBox(height: 8),
          if (spec.custom) ...[
            TextField(controller: _label, decoration: const InputDecoration(labelText: '名称')),
            const SizedBox(height: 8),
          ],
          if (spec.needsKey || spec.custom)
            TextField(
              controller: _key,
              obscureText: !_show,
              decoration: InputDecoration(
                labelText: spec.keyHint,
                suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => _show = !_show)),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _base,
            decoration: InputDecoration(labelText: '接口地址（留空用默认）', hintText: spec.baseUrl.isEmpty ? 'https://…/v1' : spec.baseUrl),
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
                    builder: (c) => ListView(shrinkWrap: true, children: [
                      for (final m in models) ListTile(dense: true, title: Text(m), onTap: () => Navigator.pop(c, m)),
                    ]),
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
          Wrap(spacing: 8, children: [
            FilledButton(onPressed: () async {
              await _save(llm);
              if (context.mounted) toast(context, '已保存');
            }, child: const Text('保存')),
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
          ]),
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
