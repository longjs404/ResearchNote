import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/util.dart';
import '../common.dart';
import '../widgets/qr_view.dart';

/// 本机 Hub（Windows）：让这台电脑经 Tailscale 给手机和其他电脑提供同步，并与 OSS 镜像。
class HubSettingsPage extends StatefulWidget {
  const HubSettingsPage({super.key});

  @override
  State<HubSettingsPage> createState() => _HubSettingsPageState();
}

class _HubSettingsPageState extends State<HubSettingsPage> {
  final _port = TextEditingController();
  bool _lan = true;
  bool _mirror = true;
  bool _loaded = false;
  String _token = '';

  Future<String> _code() async {
    final app = appOf(context, listen: false);
    return app.hub!.connectionCode(
      extra: {'llm': await app.llm.exportForConnection(), 'media': app.media.exportForConnection()},
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final hub = app.hub;
    if (hub == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('只有 Windows 电脑可以运行 Hub'));
    if (!_loaded) {
      _loaded = true;
      _port.text = '${hub.port}';
      _lan = hub.allowLan;
      _mirror = hub.mirrorOss;
      hub.token().then((t) {
        if (mounted) setState(() => _token = t);
      });
    }
    return Scaffold(
      appBar: AppBar(title: const Text('本机 Hub')),
      body: MaxWidth(
        width: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Card(
              child: ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('两种运行方式'),
                subtitle: Text(
                  '1）在这里开启：ResearchNote 开着时 Hub 就在运行。\n'
                  '2）24 小时运行：把发布包里的 ResearchNoteHub.exe 放到口袋盘那台电脑上，双击运行，'
                  '会自动打开它的管理页（浏览器里 http://127.0.0.1:端口/admin）：运行状态、连接码和二维码、'
                  '改端口、连过的设备、存储用量、OSS 镜像、开机自启都在那里设置。'
                  '两种方式默认用同一个端口，同时开时把其中一个换个端口。',
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('在这台电脑上运行 Hub'),
              subtitle: Text(
                hub.running
                    ? '运行中 · 端口 ${hub.port} · 已处理 ${hub.requests} 个请求${hub.lastClient.isEmpty ? '' : ' · 最近来自 ${hub.lastClient}'}'
                    : (hub.error ?? '未运行'),
              ),
              value: hub.running,
              onChanged: (v) => guarded(
                context,
                () => hub.saveConfig(
                  enabled: v,
                  port: int.tryParse(_port.text) ?? 8765,
                  allowLan: _lan,
                  mirrorOss: _mirror,
                ),
              ),
            ),
            TextField(
              controller: _port,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '端口'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('允许同一局域网直连'),
              subtitle: const Text('关闭后只接受 Tailscale 和本机的连接'),
              value: _lan,
              onChanged: (v) => setState(() => _lan = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('与 OSS 互相镜像'),
              subtitle: Text(
                app.sync.ossEnabled
                    ? '只开 OSS 的手机也能同步到这里${hub.lastMirrorAt == null ? '' : '；上次 ${fmtShort(hub.lastMirrorAt!)}：${hub.lastMirror}'}'
                    : '需要先在 设置 › 同步 里填写 OSS',
              ),
              value: _mirror,
              onChanged: (v) => setState(() => _mirror = v),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => guarded(
                  context,
                  () => hub.saveConfig(
                    enabled: hub.running || hub.enabled,
                    port: int.tryParse(_port.text) ?? 8765,
                    allowLan: _lan,
                    mirrorOss: _mirror,
                  ),
                ),
                child: const Text('应用设置'),
              ),
            ),
            const Divider(height: 32),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('令牌'),
              subtitle: SelectableText(_token),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: '复制',
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _token));
                      toast(context, '已复制令牌');
                    },
                  ),
                  IconButton(
                    tooltip: '换一个（其他设备要重新连接）',
                    icon: const Icon(Icons.refresh),
                    onPressed: () async {
                      if (!await confirm(context, '更换令牌', '更换后，其他设备要重新扫码或粘贴连接码。')) return;
                      await hub.resetToken();
                      final t = await hub.token();
                      if (mounted) setState(() => _token = t);
                    },
                  ),
                ],
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('这台电脑的地址'),
              subtitle: Text(hub.addresses.isEmpty ? '没有找到 Tailscale 地址：请确认 Tailscale 已登录' : hub.addresses.join('\n')),
            ),
            if (hub.running)
              FutureBuilder<String>(
                future: _code(),
                builder: (c, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Column(
                        children: [
                          const Text('手机扫码（设置 › 同步 › 扫码连接），或复制连接码到另一台电脑：'),
                          const SizedBox(height: 8),
                          QrView(snap.data!, size: 240),
                          TextButton.icon(
                            icon: const Icon(Icons.copy),
                            label: const Text('复制连接码'),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: snap.data!));
                              toast(context, '已复制连接码（含令牌、OSS 和口令，等同密码）');
                            },
                          ),
                        ],
                      ),
              ),
            if (hub.log.isNotEmpty) ...[
              const Divider(height: 32),
              Text('Hub 日志', style: Theme.of(context).textTheme.titleSmall),
              for (final l in hub.log.take(30)) Text(l, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
