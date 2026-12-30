import 'dart:io';

import 'package:longjs_linkhub/sync_delay_tile.dart';
import 'package:longjs_linkhub/managed_oss.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rn_sync/rn_sync.dart';
import 'package:longjs_linkhub/pairing.dart';

import '../../core/util.dart';
import '../../sync/engine.dart';
import '../common.dart';
import '../scan_page.dart';
import '../widgets/qr_view.dart';

/// 同步设置：阿里云 OSS、经 Tailscale 连接的 Hub、端到端加密口令、连接码。
class SyncSettingsPage extends StatefulWidget {
  const SyncSettingsPage({super.key});

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  final _endpoint = TextEditingController();
  final _bucket = TextEditingController();
  final _akId = TextEditingController();
  final _akSecret = TextEditingController();
  final _prefix = TextEditingController();
  final _hubUrls = TextEditingController();
  final _hubToken = TextEditingController();
  final _pass = TextEditingController();
  bool _ossOn = false;
  bool _hubOn = false;
  bool _autoBlobs = true;
  bool _showSecrets = false;
  bool _loaded = false;
  List<DeviceInfo>? _devices;

  void _load() {
    if (_loaded) return;
    _loaded = true;
    final s = appOf(context, listen: false).sync;
    final o = s.oss;
    _endpoint.text = o?.endpoint ?? '';
    _bucket.text = o?.bucket ?? '';
    _akId.text = o?.accessKeyId ?? '';
    _akSecret.text = o?.accessKeySecret ?? '';
    _prefix.text = o?.prefix ?? 'researchnote/';
    _hubUrls.text = s.hubUrls.join('\n');
    _hubToken.text = s.hubToken;
    _pass.text = s.passphrase;
    _ossOn = s.ossEnabled;
    _hubOn = s.hubEnabled;
    _autoBlobs = s.autoDownloadBlobs;
  }

  OssConfig? get _oss => OssConfig.fromJson({
    'endpoint': _endpoint.text,
    'bucket': _bucket.text,
    'access_key_id': _akId.text,
    'access_key_secret': _akSecret.text,
    'prefix': _prefix.text,
  });

  Future<void> _save({bool quiet = false}) async {
    final app = appOf(context, listen: false);
    if (_ossOn && _oss == null) {
      toast(context, 'OSS 设置不完整：Endpoint（如 oss-cn-beijing.aliyuncs.com）、Bucket、AccessKey 都要填');
      return;
    }
    final urls = splitHubUrls(_hubUrls.text);
    if (_hubOn && (urls.isEmpty || _hubToken.text.trim().isEmpty)) {
      toast(context, 'Hub 设置不完整：地址和令牌都要填');
      return;
    }
    if (_pass.text.isNotEmpty && _pass.text.length < 6) {
      toast(context, '加密口令至少 6 个字符');
      return;
    }
    await app.sync.saveConfig(
      ossEnabled: _ossOn,
      oss: _oss,
      hubEnabled: _hubOn,
      hubUrls: urls,
      hubToken: _hubToken.text.trim(),
      passphrase: _pass.text,
      autoDownloadBlobs: _autoBlobs,
    );
    if (!quiet && mounted) toast(context, '已保存。要获取其他设备的更新，请点立即同步');
  }

  Future<void> _applyCode(String code) async {
    final app = appOf(context, listen: false);
    final info = ConnectionCode.parse(code);
    if (info.extra['target'] == 'reviewme') throw const FormatException('请使用 ResearchNote 的二维码');
    if (!await confirmPair(context, 'ResearchNote', info.hubUrls,
        storage: info.oss != null, extra: info.extra.containsKey('llm') || info.passphrase.isNotEmpty)) {
      return;
    }
    if (!mounted) return;
    await app.sync.applyConnection(info);
    var llm = 0;
    if (info.extra['llm'] is Map) llm = await app.llm.importFromConnection(asMap(info.extra['llm']));
    if (info.extra['media'] is Map) app.media.importFromConnection(asMap(info.extra['media']));
    _loaded = false;
    if (!mounted) return;
    setState(_load);
    toast(
      context,
      [
        if (info.hasHub) 'Hub ${info.hubUrls.length} 个地址',
        if (info.oss != null) 'OSS',
        if (info.passphrase.isNotEmpty) '加密口令',
        if (llm > 0) '$llm 家大模型',
      ].join('、').let((s) => s.isEmpty ? '连接码里没有可用的设置' : '已导入：$s'),
    );
  }

  Future<void> _showCode() async {
    final app = appOf(context, listen: false);
    var withPass = true, withLlm = true;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) {
          return FutureBuilder<String>(
            future: () async {
              final extra = withLlm
                  ? {'llm': await app.llm.exportForConnection(), 'media': app.media.exportForConnection()}
                  : <String, dynamic>{};
              final hub = app.hub;
              if (hub != null && hub.running) return hub.connectionCode(includePassphrase: withPass, extra: extra);
              return ConnectionCode.encode(app.sync.connectionInfo(includePassphrase: withPass, extra: extra));
            }(),
            builder: (c, snap) {
              final code = snap.data ?? '';
              return AlertDialog(
                title: const Text('本机连接码'),
                content: SizedBox(
                  width: 420,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('在另一台设备的 设置 › 同步 里扫码或粘贴，即可一次填好 OSS、Hub 和口令。连接码等同密码，只发给自己的设备。'),
                        const SizedBox(height: 12),
                        if (code.isNotEmpty) QrView(code, size: 260),
                        CheckboxListTile(
                          value: withPass,
                          onChanged: (v) => setS(() => withPass = v ?? true),
                          title: const Text('包含加密口令'),
                        ),
                        CheckboxListTile(
                          value: withLlm,
                          onChanged: (v) => setS(() => withLlm = v ?? true),
                          title: const Text('包含大模型设置（含 API Key）'),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: code.isEmpty
                        ? null
                        : () {
                            Clipboard.setData(ClipboardData(text: code));
                            toast(context, '已复制连接码');
                          },
                    child: const Text('复制'),
                  ),
                  TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
                ],
              );
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final managed = app.sync.managed;
    if (managed != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('同步')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ManagedSyncPanel(
            profile: managed,
            enabled: app.sync.automatic,
            onSync: () => app.sync.syncNow(),
            status: app.sync.stateText,
          ),
        ]),
      );
    }
    _load();
    final s = app.sync;
    final hubHere = app.hub?.running ?? false;
    Widget secretField(TextEditingController c, String label, {String? helper}) => TextField(
      controller: c,
      obscureText: !_showSecrets,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        suffixIcon: IconButton(
          icon: Icon(_showSecrets ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => _showSecrets = !_showSecrets),
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('同步'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: _save, child: const Text('保存')),
          ),
        ],
      ),
      body: MaxWidth(
        width: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(s.stateText),
                subtitle: Text('本机：${s.deviceName}。离线时照常记录。同一条记录在两台设备上同时修改会保留两个版本。'),
              ),
            ),
            SyncDelayTile(
              enabled: app.settings.autoSync,
              minutes: app.settings.syncMinutes,
              onChanged: (enabled, minutes) {
                app.settings.autoSync = enabled;
                app.settings.syncMinutes = minutes;
                app.sync.start();
                setState(() {});
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.sync),
              onPressed: s.hasRemotes && !s.running ? () => s.syncNow() : null,
              label: const Text('立即同步'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.content_paste),
                  label: const Text('粘贴连接码'),
                  onPressed: () async {
                    final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
                    if (!context.mounted) return;
                    final code = ConnectionCode.looksLike(clip)
                        ? clip
                        : await promptText(context, '粘贴连接码', hint: 'RN1.…', multiline: true);
                    if (code != null && code.trim().isNotEmpty && context.mounted) {
                      await guarded(context, () => _applyCode(code));
                    }
                  },
                ),
                if (Platform.isAndroid)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('扫码填写地址和端口'),
                    onPressed: () async {
                      final code = await Navigator.of(context)
                          .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
                      if (code != null && context.mounted) await guarded(context, () => _applyCode(code));
                    },
                  ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code),
                  label: const Text('显示本机连接码'),
                  onPressed: _showCode,
                ),
              ],
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('阿里云 OSS'),
              subtitle: const Text('可跨网络同步。用只能访问这个存储桶的 RAM 子账号 AccessKey'),
              value: _ossOn,
              onChanged: (v) => setState(() => _ossOn = v),
            ),
            if (_ossOn) ...[
              TextField(
                controller: _endpoint,
                decoration: const InputDecoration(labelText: 'Endpoint', hintText: 'oss-cn-beijing.aliyuncs.com'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _bucket,
                decoration: const InputDecoration(labelText: 'Bucket 名称'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _akId,
                decoration: const InputDecoration(labelText: 'AccessKey ID'),
              ),
              const SizedBox(height: 8),
              secretField(_akSecret, 'AccessKey Secret'),
              const SizedBox(height: 8),
              TextField(
                controller: _prefix,
                decoration: const InputDecoration(labelText: '存放路径前缀', helperText: '不同用途用不同前缀；默认 researchnote/'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: BusyButton(
                  label: '测试 OSS',
                  icon: Icons.network_check,
                  onPressed: () async {
                    await _save(quiet: true);
                    if (!context.mounted) return;
                    final r = await guarded(context, () => app.sync.test('oss'));
                    if (r != null && context.mounted) toast(context, r);
                  },
                ),
              ),
            ],
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hub（经 Tailscale 中转）'),
              subtitle: Text(
                hubHere ? '这台电脑正在运行 Hub，直接读写本机 Hub 数据' : '连到 24 小时开机的电脑上的 ResearchNote Hub；数据存在自己的电脑上，Hub 可与 OSS 互相镜像',
              ),
              value: _hubOn || hubHere,
              onChanged: hubHere ? null : (v) => setState(() => _hubOn = v),
            ),
            if (_hubOn && !hubHere) ...[
              TextField(
                controller: _hubUrls,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Hub 地址（每行一个，按顺序尝试）',
                  hintText: '100.101.102.103:8765\nmy-pc.tail1234.ts.net',
                ),
              ),
              const SizedBox(height: 8),
              secretField(_hubToken, 'Hub 令牌'),
              Align(
                alignment: Alignment.centerLeft,
                child: BusyButton(
                  label: '测试 Hub',
                  icon: Icons.network_check,
                  onPressed: () async {
                    await _save(quiet: true);
                    if (!context.mounted) return;
                    final r = await guarded(context, () => app.sync.test('hub'));
                    if (r != null && context.mounted) toast(context, r);
                  },
                ),
              ),
            ],
            const Divider(height: 32),
            Text('端到端加密', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            const Text('设了口令，OSS 和 Hub 上只存密文，阿里云看不到笔记内容。所有设备要用同一个口令；口令忘了数据无法从云端恢复（本机数据不受影响）。'),
            const SizedBox(height: 8),
            secretField(_pass, '加密口令（留空表示不加密）'),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自动下载附件'),
              subtitle: const Text('电脑上建议打开；手机上关闭则打开附件时再下载'),
              value: _autoBlobs,
              onChanged: (v) => setState(() => _autoBlobs = v),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('本机名称'),
              subtitle: Text(s.deviceName),
              trailing: const Icon(Icons.edit),
              onTap: () async {
                final n = await promptText(context, '本机名称', initial: s.deviceName);
                if (n != null && n.trim().isNotEmpty) {
                  app.settings.deviceName = n.trim();
                  app.engine.deviceName = n.trim();
                  setState(() {});
                }
              },
            ),
            const Divider(height: 32),
            Row(
              children: [
                Text('已登记的设备', style: Theme.of(context).textTheme.titleSmall),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    final d = await app.sync.devices();
                    if (mounted) setState(() => _devices = d);
                  },
                  child: const Text('刷新'),
                ),
              ],
            ),
            if (_devices != null)
              for (final d in _devices!)
                ListTile(
                  dense: true,
                  leading: Icon(d.platform == 'android' ? Icons.phone_android : Icons.computer),
                  title: Text('${d.name}${d.id == app.store.deviceId ? '（本机）' : ''}'),
                  subtitle: Text('最近同步 ${fmtShort(fromMs(d.lastSync))} · ${d.seq} 条改动'),
                ),
            if (s.log.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('同步记录', style: Theme.of(context).textTheme.titleSmall),
              for (final l in s.log) Text(l, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
