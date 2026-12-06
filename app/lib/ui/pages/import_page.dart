import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/quick_parse.dart';
import '../../core/util.dart';
import '../common.dart';
import '../theme.dart';
import '../widgets/ai_tools.dart';

Future<void> openImport(BuildContext context, {String meeting = '', String initialText = ''}) => Navigator.of(context)
    .push(
      MaterialPageRoute<void>(
        builder: (_) => ImportPage(meeting: meeting, initialText: initialText),
      ),
    );

/// 粘贴导入：别处记的笔记按行导入（? ! > 写法照样识别），或者把聊天记录、邮件、会议软件纪要交给 AI 整理。
class ImportPage extends StatefulWidget {
  const ImportPage({super.key, this.meeting = '', this.initialText = ''});

  final String meeting;
  final String initialText;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  late final _ctl = TextEditingController(text: widget.initialText);

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (t.isNotEmpty) _ctl.text = _ctl.text.isEmpty ? t : '${_ctl.text}\n$t';
  }

  void _importLines(List<ImportLine> lines) {
    final app = appOf(context, listen: false);
    var n = 0;
    app.store.db.tx(() {
      for (final l in lines) {
        final id = app.notes.addQuick(
          l.parse.kind == null ? l.parse.body : _raw(l.parse),
          kind: Kind.note,
          meeting: widget.meeting,
          origin: 'import',
        );
        app.notes.linkDoisIn(id, l.parse.body);
        for (final a in l.answers) {
          app.notes.addAnswer(id, a, meeting: widget.meeting);
        }
        n++;
      }
    });
    toast(context, widget.meeting.isEmpty ? '已导入 $n 条（没有 @人物、#项目 的在收件箱里）' : '已导入 $n 条');
    Navigator.pop(context);
  }

  /// 已解析的一行 → 交给 addQuick 再解析一遍的原文（保留类型前缀）。
  static String _raw(QuickParse p) {
    final prefix = switch (p.kind) {
      Kind.question => '? ',
      Kind.decision => '! ',
      Kind.action => '> ',
      Kind.idea => '* ',
      Kind.milestone => '成果：',
      _ => '',
    };
    return '$prefix${p.body}${p.rationale.isEmpty ? '' : '，因为${p.rationale}'}';
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lines = parseBatch(_ctl.text);
    final m = widget.meeting.isEmpty ? null : app.repo.meeting(widget.meeting);
    final b = Theme.of(context).brightness;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(m == null ? '粘贴导入' : '导入到：${m.displayTitle}')),
      body: MaxWidth(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '每行一条。开头写 ? 是问题、! 是决定、> 是待办、* 是想法；“答：…”接在问题下一行作为答案；'
              '“周五前”“12月10日”自动设截止日。也可以把聊天记录、邮件、会议软件导出的纪要整段贴进来交给 AI 整理。',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _ctl,
              minLines: 8,
              maxLines: 18,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: '? 雨量站日累计用哪个时区\n答：北京时间\n> @林老师 周五前给观测数据\n! 暂不调整模型参数，因为验证期太短',
                suffixIcon: IconButton(tooltip: '粘贴', onPressed: _paste, icon: const Icon(Icons.content_paste)),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: lines.isEmpty ? null : () => _importLines(lines),
                  icon: const Icon(Icons.playlist_add),
                  label: Text('按行导入 ${lines.length} 条'),
                ),
                OutlinedButton.icon(
                  onPressed: _ctl.text.trim().isEmpty
                      ? null
                      : () async {
                          final n = await extractFromText(
                            context,
                            _ctl.text,
                            source: '粘贴的文字（聊天记录、邮件或纪要）',
                            meeting: widget.meeting,
                            origin: 'import',
                          );
                          if (n > 0 && context.mounted) Navigator.pop(context);
                        },
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('让 AI 整理'),
                ),
                if (m != null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final files = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['m4a', 'mp3', 'wav', 'aac', 'amr', 'ogg', 'flac', 'mp4'],
                      );
                      if (files.isEmpty || !context.mounted) return;
                      final f = files.first;
                      final bytes = await f.readAsBytes();
                      await app.recorder.importAudio(m.id, bytes, f.name);
                      if (context.mounted) {
                        toast(context, '已导入录音${app.media.asrAuto ? '，有转写服务时会自动转写' : ''}');
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.audio_file_outlined),
                    label: const Text('导入录音文件'),
                  ),
              ],
            ),
            if (lines.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('预览', style: Theme.of(context).textTheme.titleSmall),
              for (final l in lines.take(200))
                ListTile(
                  dense: true,
                  leading: Icon(
                    kindIcon(l.parse.kind ?? Kind.note),
                    color: kindColor(l.parse.kind ?? Kind.note, b),
                    size: 20,
                  ),
                  title: Text(l.parse.body),
                  subtitle: Text(
                    [
                      (l.parse.kind ?? Kind.note).label,
                      if (l.parse.due.isNotEmpty && (l.parse.kind == Kind.action || l.parse.kind == Kind.milestone))
                        '截止 ${describeDay(l.parse.due)}',
                      if (l.parse.rationale.isNotEmpty) '理由：${l.parse.rationale}',
                      for (final a in l.answers) '答：$a',
                    ].join(' · '),
                  ),
                ),
              if (lines.length > 200) Text('……共 ${lines.length} 条', style: TextStyle(color: scheme.outline)),
            ],
            const SizedBox(height: 24),
            Text(
              '提示：${fmtDate(DateTime.now())} 之前在纸上或别的软件里记的，也可以这样搬进来；原来的日期写在行里即可。',
              style: TextStyle(fontSize: 12, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
