import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/model.dart';
import '../common.dart';
import 'ai_settings.dart';
import 'data_settings.dart';
import 'hub_settings.dart';
import 'lists_settings.dart';
import 'sync_settings.dart';

const appVersion = '1.0.0';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final me = app.repo.me();
    void go(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: MaxWidth(
        width: 720,
        child: ListView(children: [
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(me?.name ?? '我'),
            subtitle: const Text('我的名字（行动的默认负责人、我的发言）'),
            trailing: const Icon(Icons.edit),
            onTap: () async {
              final n = await promptText(context, '我的名字', initial: me?.name ?? '');
              if (n != null && n.trim().isNotEmpty && me != null) app.notes.updatePerson(me.id, {'name': n.trim()});
            },
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('同步'),
            subtitle: Text(app.sync.stateText),
            onTap: () => go(const SyncSettingsPage()),
          ),
          if (app.hub != null)
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('本机 Hub（Tailscale 中转）'),
              subtitle: Text(app.hub!.running ? '运行中' : '未运行'),
              onTap: () => go(const HubSettingsPage()),
            ),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('大模型'),
            subtitle: const Text('DeepSeek、通义千问、智谱、Kimi、豆包、文心、混元、星火…多家备选'),
            onTap: () => go(const AiSettingsPage()),
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('会议类型、人物角色、模板'),
            onTap: () => go(const ListsSettingsPage()),
          ),
          ListTile(
            leading: const Icon(Icons.storage_outlined),
            title: const Text('数据：导出、备份、恢复、回收站'),
            onTap: () => go(const DataSettingsPage()),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined),
            title: const Text('外观'),
            trailing: DropdownButton<String>(
              value: app.settings.themeMode,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 'system', child: Text('跟随系统')),
                DropdownMenuItem(value: 'light', child: Text('浅色')),
                DropdownMenuItem(value: 'dark', child: Text('深色')),
              ],
              onChanged: (v) {
                if (v == null) return;
                app.settings.themeMode = v;
                app.refresh();
              },
            ),
          ),
          if (Platform.isWindows)
            const ListTile(
              leading: Icon(Icons.keyboard_outlined),
              title: Text('快捷键'),
              subtitle: Text('Ctrl+K 搜索 · Ctrl+N 新会议 · Ctrl+I 记想法 · Ctrl+Q 记问题 · Ctrl+J 记一笔 · 会议里回车保存、Shift+回车换行'),
            ),
          AboutListTile(
            icon: const Icon(Icons.info_outline),
            applicationName: 'ResearchNote',
            applicationVersion: appVersion,
            applicationLegalese: '个人科研会议笔记本 · 手机与电脑同步 · 数据存在自己的设备、OSS 和 Hub 上',
            aboutBoxChildren: [
              TextButton(
                onPressed: () => launchUrl(Uri.parse('https://github.com/longjs404/ResearchNote')),
                child: const Text('github.com/longjs404/ResearchNote'),
              ),
              Text('本机设备号：${app.store.deviceId}'),
              Text('改动历史：${app.store.opCount} 条 · 类型：${Kind.values.map((k) => k.label).join('、')}'),
            ],
          ),
        ]),
      ),
    );
  }
}
