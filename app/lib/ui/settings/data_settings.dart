import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/export.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../../core/ics.dart';
import '../common.dart';
import '../widgets/files.dart';
import 'more_settings.dart';
import '../entry_page.dart';
import '../pages/meeting_page.dart';
import '../pages/person_page.dart';
import '../pages/projects_page.dart';
import '../widgets/entry_tile.dart';

/// 数据：导出可读笔记、完整备份与恢复、回收站、冲突、修复。
class DataSettingsPage extends StatelessWidget {
  const DataSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final counts = app.repo.counts();
    final conflicts = app.repo.conflicts();
    return Scaffold(
      appBar: AppBar(title: const Text('数据')),
      body: MaxWidth(
        width: 720,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.storage),
                title: Text(
                  '${counts['meetings']} 场会议 · ${counts['entries']} 条记录 · ${counts['persons']} 位人物 · '
                  '${counts['projects']} 个课题 · ${counts['attachments']} 个附件',
                ),
                subtitle: Text(
                  '${app.store.opCount} 条改动历史 · 数据文件夹：${app.paths.dataDir}${app.paths.portable ? '（免安装版）' : ''}',
                ),
                onTap: Platform.isWindows ? () => launchUrl(Uri.file(app.paths.dataDir)) : null,
              ),
            ),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.health_and_safety_outlined),
                    title: const Text('数据体检'),
                    subtitle: const Text('查找失效的关联、缺失的附件、冲突，一键修复'),
                    onTap: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HealthPage())),
                  ),
                  ListTile(
                    leading: const Icon(Icons.tag),
                    title: const Text('标签管理'),
                    subtitle: const Text('改名、合并、删除标签'),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TagsPage())),
                  ),
                ],
              ),
            ),
            const SectionHeader('自动备份'),
            const BackupSection(),
            const SectionHeader('导出与备份'),
            ListTile(
              leading: const Icon(Icons.event_available_outlined),
              title: const Text('导出日历（.ics）'),
              subtitle: const Text('未完成行动的截止日、成果节点和今后的会议，导入 Outlook、手机日历'),
              onTap: () => openBytes(context, 'ResearchNote 日程.ics', utf8Bytes(buildIcs(calendarEvents(app.notes)))),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('导出为 Markdown（zip）'),
              subtitle: const Text('会议、人物、项目、随手记各一个文件，附件一并导出；任何文本编辑器都能打开'),
              onTap: () => guarded(context, () async {
                final bytes = await app.exporter.allMarkdownZip();
                final uri = await FilePicker.saveFile(
                  fileName: 'ResearchNote 笔记 ${fmtDate(DateTime.now())}.zip',
                  bytes: Uint8List.fromList(bytes),
                  mimeType: 'application/zip',
                );
                if (uri != null && context.mounted) toast(context, '已导出（${humanBytes(bytes.length)}）');
              }),
            ),
            ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: const Text('完整备份'),
              subtitle: const Text('全部改动历史 + 附件 + 当前数据（data.json）；分类、关联、历史版本都能恢复'),
              onTap: () => guarded(context, () async {
                final bytes = await app.exporter.backupZip(app.store);
                final uri = await FilePicker.saveFile(
                  fileName: 'ResearchNote 备份 ${fmtDate(DateTime.now())}.zip',
                  bytes: Uint8List.fromList(bytes),
                  mimeType: 'application/zip',
                );
                if (uri != null && context.mounted) toast(context, '已备份（${humanBytes(bytes.length)}）');
              }),
            ),
            ListTile(
              leading: const Icon(Icons.restore),
              title: const Text('从备份恢复'),
              subtitle: const Text('与现有数据合并，不会删除或覆盖已有内容；恢复后会同步到其他设备'),
              onTap: () => guarded(context, () async {
                final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['zip']);
                if (f == null) return;
                final (ops, blobs) = await Exporter.restore(app.store, app.blobs, await f.readAsBytes());
                if (context.mounted) toast(context, '已恢复：新增 $ops 条改动、$blobs 个附件');
                await app.sync.syncNow();
              }),
            ),
            SectionHeader('冲突（${conflicts.length}）'),
            if (conflicts.isEmpty) const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('没有冲突。')),
            for (final (type, id, title) in conflicts)
              ListTile(
                leading: const Icon(Icons.call_split),
                title: Text(title.isEmpty ? '（无标题）' : title),
                subtitle: Text({ET.entry: '记录', ET.meeting: '会议', ET.person: '人物', ET.project: '课题'}[type] ?? type),
                onTap: () {
                  switch (type) {
                    case ET.entry:
                      openEntry(context, id);
                    case ET.meeting:
                      showConflict(context, ET.meeting, id, 'summary');
                    case ET.person:
                      openPerson(context, id);
                    case ET.project:
                      openProject(context, id);
                  }
                },
              ),
            const SectionHeader('回收站'),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('已删除的记录和会议'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrashPage())),
            ),
            const SectionHeader('修复'),
            ListTile(
              leading: const Icon(Icons.build_outlined),
              title: const Text('从改动历史重建数据'),
              subtitle: const Text('列表显示异常时使用；不会丢数据'),
              onTap: () async {
                if (!await confirm(context, '重建', '根据全部改动历史重新生成数据表？')) return;
                app.store.rebuildProjections();
                if (context.mounted) toast(context, '已重建');
              },
            ),
          ],
        ),
      ),
    );
  }
}

class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final meetings = app.repo.deletedMeetings();
    final entries = app.repo.deletedEntries();
    return Scaffold(
      appBar: AppBar(title: const Text('回收站')),
      body: MaxWidth(
        child: ListView(
          children: [
            if (meetings.isEmpty && entries.isEmpty) const EmptyHint('回收站是空的', icon: Icons.delete_outline),
            if (meetings.isNotEmpty) const SectionHeader('会议'),
            for (final m in meetings)
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text(m.displayTitle),
                subtitle: Text(fmtShort(m.startTime)),
                trailing: TextButton(onPressed: () => app.store.restore(ET.meeting, m.id), child: const Text('恢复')),
                onTap: () => openMeeting(context, m.id),
              ),
            if (entries.isNotEmpty) const SectionHeader('记录'),
            for (final e in entries)
              EntryTile(
                e,
                dense: true,
                onTap: () => app.notes.restoreEntry(e.id),
                leading: IconButton(
                  tooltip: '恢复',
                  icon: const Icon(Icons.restore),
                  onPressed: () => app.notes.restoreEntry(e.id),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
