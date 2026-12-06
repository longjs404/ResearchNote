import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/files.dart';
import '../widgets/entry_tile.dart';

/// 导出对外纪要：默认只是个人笔记，手动勾选可分享的条目（默认勾选标了“可分享”的，想法默认不选）。
class MinutesPage extends StatefulWidget {
  const MinutesPage({super.key, required this.meetingId});

  final String meetingId;

  @override
  State<MinutesPage> createState() => _MinutesPageState();
}

class _MinutesPageState extends State<MinutesPage> {
  Set<String>? _sel;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final m = app.repo.meeting(widget.meetingId);
    if (m == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('会议不存在'));
    final entries = app.repo.entriesOfMeeting(m.id);
    final sel = _sel ??= {
      for (final e in entries)
        if (e.share) e.id,
    };
    final md = app.exporter.meeting(m.id, onlyIds: sel, includeIdeas: true);

    void persist() {
      for (final e in entries) {
        if (e.share != sel.contains(e.id)) app.notes.updateEntry(e.id, {'share': sel.contains(e.id)});
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('导出纪要')),
      body: MaxWidth(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '勾选要写进纪要的条目（${sel.length}/${entries.length}）。“我的想法”默认不选；勾选状态会记住。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => setState(
                    () => sel
                      ..clear()
                      ..addAll(entries.where((e) => e.kind != Kind.idea).map((e) => e.id)),
                  ),
                  child: const Text('全选（不含想法）'),
                ),
                TextButton(
                  onPressed: () => setState(
                    () => sel
                      ..clear()
                      ..addAll(entries.where((e) => e.kind == Kind.decision || e.kind == Kind.action).map((e) => e.id)),
                  ),
                  child: const Text('只选决定和行动'),
                ),
                TextButton(onPressed: () => setState(sel.clear), child: const Text('全不选')),
              ],
            ),
            for (final e in entries)
              EntryTile(
                e,
                showContext: false,
                dense: true,
                leading: Checkbox(
                  value: sel.contains(e.id),
                  onChanged: (v) => setState(() => v == true ? sel.add(e.id) : sel.remove(e.id)),
                ),
                onTap: () => setState(() => sel.contains(e.id) ? sel.remove(e.id) : sel.add(e.id)),
              ),
            const Divider(height: 24),
            Text('预览', style: Theme.of(context).textTheme.titleSmall),
            Card(
              child: Padding(padding: const EdgeInsets.all(12), child: SelectableText(md)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('复制'),
                  onPressed: () {
                    persist();
                    Clipboard.setData(ClipboardData(text: md));
                    toast(context, '已复制纪要');
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.share),
                  label: const Text('分享'),
                  onPressed: () {
                    persist();
                    SharePlus.instance.share(ShareParams(text: md, subject: m.displayTitle));
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.save_alt),
                  label: const Text('保存为 .md'),
                  onPressed: () => guarded(context, () async {
                    persist();
                    final uri = await FilePicker.saveFile(
                      fileName: '${fmtDate(m.startTime)} ${safeFileName(m.displayTitle)} 纪要.md',
                      bytes: Uint8List.fromList(utf8.encode(md)),
                      mimeType: 'text/markdown',
                    );
                    if (uri != null && context.mounted) toast(context, '已保存');
                  }),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('AI 写成正式纪要'),
                  onPressed: () {
                    persist();
                    runAi(
                      context,
                      title: '正式纪要',
                      build: () => minutesPrompt(app.notes, m, entries.where((e) => sel.contains(e.id)).toList()),
                    );
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('导出 Word'),
                  onPressed: () {
                    persist();
                    final bytes = app.exporter.meetingDocx(m.id, only: sel);
                    final name = '${fmtDate(m.startTime)} ${safeFileName(m.displayTitle)} 纪要.docx';
                    if (isWide(context)) {
                      openBytes(context, name, bytes);
                    } else {
                      saveBytes(
                        context,
                        name,
                        bytes,
                        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
                      );
                    }
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.mail_outline),
                  label: const Text('AI 会后邮件'),
                  onPressed: () {
                    persist();
                    runAi(
                      context,
                      title: '会后邮件',
                      build: () => minutesEmailPrompt(app.notes, m, entries.where((e) => sel.contains(e.id)).toList()),
                    );
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.translate),
                  label: const Text('AI 英文纪要'),
                  onPressed: () {
                    persist();
                    runAi(
                      context,
                      title: 'English minutes',
                      build: () =>
                          minutesPrompt(app.notes, m, entries.where((e) => sel.contains(e.id)).toList(), english: true),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
