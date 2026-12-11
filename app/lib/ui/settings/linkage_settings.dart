import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/util.dart';
import '../common.dart';

/// 和 LitDesk、HydroSpeak、ReviewMe 联动（同一台电脑，Windows）。
class LinkageSettingsPage extends StatelessWidget {
  const LinkageSettingsPage({super.key});

  static const _names = {'litdesk': 'LitDesk（文献）', 'hydrospeak': 'HydroSpeak（专业英语）', 'reviewme': 'ReviewMe（复盘）'};

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final hub = app.linkhub;
    final apps = hub.enabled ? hub.apps() : const <String, Map<String, dynamic>>{};
    final lib = hub.enabled ? hub.library : null;
    return Scaffold(
      appBar: AppBar(title: const Text('联动 LitDesk、HydroSpeak、ReviewMe')),
      body: MaxWidth(
        width: 720,
        child: ListView(
          children: [
            SwitchListTile(
              title: const Text('开启联动'),
              subtitle: const Text('几个软件通过同一个本机文件夹交换文献讨论记录、活动和收件箱条目；手机上的数据随同步过来'),
              value: hub.enabled,
              onChanged: (v) => hub.enabled = v,
            ),
            if (hub.enabled) ...[
              ListTile(
                title: const Text('联动目录'),
                subtitle: SelectableText(hub.dir),
                trailing: Wrap(
                  children: [
                    TextButton(
                      onPressed: () async {
                        final uri = await FilePicker.pickDirectory(dialogTitle: '选择联动目录（几个软件设成同一个）');
                        if (uri != null && uri.scheme == 'file') hub.dir = uri.toFilePath();
                      },
                      child: const Text('更改'),
                    ),
                    TextButton(
                      onPressed: () {
                        Directory(hub.dir).createSync(recursive: true);
                        launchUrl(Uri.directory(hub.dir));
                      },
                      child: const Text('打开'),
                    ),
                  ],
                ),
              ),
              for (final e in _names.entries)
                ListTile(
                  dense: true,
                  leading: Icon(apps.containsKey(e.key) ? Icons.check_circle : Icons.radio_button_unchecked, color: apps.containsKey(e.key) ? Colors.green : null),
                  title: Text(e.value),
                  subtitle: Text(apps.containsKey(e.key) ? '已登记 ${asStr(apps[e.key]!['app_version'])}' : '还没有在这个目录登记（装好并打开一次就会登记）'),
                ),
              ListTile(
                dense: true,
                title: const Text('LitDesk 文献目录'),
                subtitle: Text(lib == null ? '还没有读到' : '${lib.papers.length} 篇（${lib.updated.length >= 16 ? lib.updated.substring(0, 16).replaceFirst('T', ' ') : lib.updated}）'),
              ),
              ListTile(
                dense: true,
                title: const Text('自动写出'),
                subtitle: Text([
                  '文献讨论记录（LitDesk 对比表的“组会讨论”一栏读它）和每月活动（ReviewMe 复盘汇总）',
                  if (hub.lastWrite != null) '上次 ${fmtTime(hub.lastWrite!)}',
                  if (hub.imported > 0) '本次运行收到 ${hub.imported} 条',
                  if (hub.lastError.isNotEmpty) '出错：${hub.lastError}',
                ].join('；')),
                trailing: TextButton(
                  onPressed: () {
                    hub.markDirty();
                    hub.tick();
                    toast(context, '已写出并检查收件箱');
                  },
                  child: const Text('立即写出'),
                ),
              ),
              if (Platform.isWindows)
                SwitchListTile(
                  title: const Text('登记 researchnote:// 链接'),
                  subtitle: const Text('LitDesk 等软件里点链接时打开 ResearchNote 并定位到文献或会议（下次启动生效）'),
                  value: app.settings.get<bool>('linkage_register_links', true),
                  onChanged: (v) {
                    app.settings.set('linkage_register_links', v);
                    hub.markDirty();
                  },
                ),
            ],
          ],
        ),
      ),
    );
  }
}
