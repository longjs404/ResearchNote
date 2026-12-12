import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/util.dart';
import '../common.dart';

/// 和 LitDesk、HydroSpeak、ReviewMe、InterviewMate 联动（同一台电脑，Windows）。
class LinkageSettingsPage extends StatelessWidget {
  const LinkageSettingsPage({super.key});

  static const _names = {
    'litdesk': 'LitDesk（文献）',
    'hydrospeak': 'HydroSpeak（专业英语）',
    'reviewme': 'ReviewMe（复盘与计划）',
    'interviewmate': 'InterviewMate（会议同传）',
  };

  /// 每个软件和 ResearchNote 之间来回的东西。
  static const _what = {
    'litdesk': '读它的文献库和对比，文献页显示已读、要点和对比；收它发来的笔记、对比结论和问题',
    'hydrospeak': '记录的英文版、会前英语准备的句子发到它的句子本；文献页可以跳去精读',
    'reviewme': '行动加入它的计划，决定进它的决定日志，会议纪要和科研日志记入当天复盘；首页显示它的本周重点',
    'interviewmate': '会议页直接开始它的同传，议程和背景发到它的知识库；同传结束后逐句记录回到对应的会议',
  };

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final hub = app.linkhub;
    final apps = hub.enabled ? hub.apps() : const <String, Map<String, dynamic>>{};
    final lib = hub.enabled ? hub.library : null;
    final comps = hub.enabled ? hub.comparisons : const [];
    final plan = hub.enabled ? hub.plan : null;
    return Scaffold(
      appBar: AppBar(title: const Text('联动其他软件')),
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
                  leading: Icon(
                    apps.containsKey(e.key) ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: apps.containsKey(e.key) ? Colors.green : null,
                  ),
                  title: Text(e.value),
                  subtitle: Text(
                    '${apps.containsKey(e.key) ? '已登记 ${asStr(apps[e.key]!['app_version'])}' : '还没有在这个目录登记（装好并在它的设置里开启联动）'}\n${_what[e.key]}',
                  ),
                  isThreeLine: true,
                ),
              ListTile(
                dense: true,
                title: const Text('读到的'),
                subtitle: Text([
                  lib == null ? 'LitDesk 文献库：还没有读到' : 'LitDesk 文献库 ${lib.papers.length} 篇（${_time(lib.updated)}）',
                  'LitDesk 对比 ${comps.length} 个',
                  plan == null ? 'ReviewMe 本周计划：还没有读到' : 'ReviewMe 本周计划 ${plan.weekDone}/${plan.weekTotal}',
                ].join('\n')),
              ),
              ListTile(
                dense: true,
                title: const Text('自动写出'),
                subtitle: Text([
                  '文献讨论记录（LitDesk 对比表的“组会讨论”一栏读它）和每月活动（ReviewMe 复盘汇总：会议、文献讨论、完成的事项、科研日志、解答的问题）',
                  if (hub.lastWrite != null) '上次 ${fmtTime(hub.lastWrite!)}',
                  if (hub.imported > 0) '本次运行收到 ${hub.imported} 条',
                  if (hub.sent > 0) '发出 ${hub.sent} 条',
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
                  subtitle: const Text('别的软件里点链接时打开 ResearchNote 并定位到文献、会议或记录（下次启动生效）'),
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

  static String _time(String iso) => iso.length >= 16 ? iso.substring(0, 16).replaceFirst('T', ' ') : iso;
}
