import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/llm.dart';
import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/ai_tools.dart';
import '../widgets/audio_ui.dart';
import '../widgets/entry_tile.dart';

Future<void> openTranscript(BuildContext context, String recordingId) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TranscriptPage(recordingId: recordingId)));

/// 一段录音：转写文字按时间排列，录音时记下的条目插在对应位置；点任何一句从那里开始听。
class TranscriptPage extends StatefulWidget {
  const TranscriptPage({super.key, required this.recordingId});

  final String recordingId;

  @override
  State<TranscriptPage> createState() => _TranscriptPageState();
}

class _TranscriptPageState extends State<TranscriptPage> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final r = app.repo.recording(widget.recordingId);
    if (r == null || asBool(r.raw['deleted'])) return Scaffold(appBar: AppBar(), body: const EmptyHint('录音已删除'));
    final m = app.repo.meeting(r.meeting);
    final scheme = Theme.of(context).colorScheme;
    final lines = r.transcript;
    final anchored = app.repo.entriesOfMeeting(r.meeting).where((e) => e.audio == r.id).toList();
    final progress = app.recorder.progress[r.id];
    final items = <(int, Object)>[
      for (final l in lines)
        if (_filter.isEmpty || l.text.contains(_filter)) (l.start, l),
      if (_filter.isEmpty)
        for (final e in anchored) (e.audioMs, e),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final status =
        progress ??
        switch (r.status) {
          'done' => '已转写 ${lines.length} 句${r.asr.isEmpty ? '' : '（${r.asr}）'}',
          'running' => '正在转写…',
          'failed' => '转写失败：${r.error}',
          _ => r.att.isEmpty ? '录音没有保存成功' : '还没转写',
        };
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('录音 ${fmtShort(fromMs(r.started))}'),
            Text(
              '${m?.displayTitle ?? ''} · ${fmtClock(Duration(milliseconds: r.duration))}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '从头播放',
            onPressed: () => playRecording(context, r.id),
            icon: const Icon(Icons.play_arrow),
          ),
          PopupMenuButton<String>(
            onSelected: (v) => _menu(v, r, m),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'transcribe',
                enabled: progress == null && r.att.isNotEmpty,
                child: Text(lines.isEmpty ? '转写成文字' : '重新转写'),
              ),
              PopupMenuItem(value: 'extract', enabled: lines.isNotEmpty, child: const Text('AI 从转写整理出决定、行动、问题')),
              PopupMenuItem(
                value: 'summary',
                enabled: lines.isNotEmpty && m != null,
                child: const Text('AI 根据转写写会议摘要'),
              ),
              PopupMenuItem(value: 'copy', enabled: lines.isNotEmpty, child: const Text('复制全文')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'delete', child: Text('删除这段录音')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: scheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                children: [
                  if (progress != null || r.status == 'running')
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  Expanded(
                    child: Text(
                      status,
                      style: TextStyle(color: r.status == 'failed' ? scheme.error : scheme.onSurfaceVariant),
                    ),
                  ),
                  if (lines.isNotEmpty)
                    SizedBox(
                      width: 160,
                      child: TextField(
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '在转写里找',
                          prefixIcon: Icon(Icons.search, size: 18),
                        ),
                        onChanged: (v) => setState(() => _filter = v.trim()),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? EmptyHint(
                    lines.isEmpty && r.status != 'done' ? '转写后，文字会按时间显示在这里，点一句就从那里开始听。\n录音时记下的条目也会插在对应的位置。' : '没有找到',
                  )
                : MaxWidth(
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (c, i) {
                        final it = items[i].$2;
                        if (it is Entry) {
                          return Container(
                            margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: EntryTile(it, showContext: false, dense: true),
                          );
                        }
                        final l = it as TranscriptLine;
                        return InkWell(
                          onTap: () => playRecording(context, r.id, fromMs: l.start),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 58,
                                  child: Text(
                                    fmtClock(Duration(milliseconds: l.start)),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.primary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        if (l.speaker.isNotEmpty)
                                          TextSpan(
                                            text: '${l.speaker}：',
                                            style: TextStyle(fontWeight: FontWeight.w600, color: scheme.tertiary),
                                          ),
                                        TextSpan(text: l.text),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
          const PlayerBar(),
        ],
      ),
    );
  }

  Future<void> _menu(String v, Recording r, Meeting? m) async {
    final app = appOf(context, listen: false);
    switch (v) {
      case 'transcribe':
        if (!await app.media.asrReady) {
          if (mounted) toast(context, '还没有选语音转写服务：请在 设置 › 大模型 › 看图与语音 里选择（推荐阿里云百炼，能分说话人）');
          return;
        }
        if (!mounted || !await confirmSend(context, '这段录音', app.media.asrLabel)) return;
        await app.recorder.transcribe(r.id);
        final after = app.repo.recording(r.id);
        if (mounted && after?.status == 'failed') toast(context, after!.error);
      case 'extract':
        await extractFromText(context, r.transcriptText, source: '会议录音转写', meeting: r.meeting, origin: 'transcript');
      case 'summary':
        if (m == null) return;
        await runAi(
          context,
          title: '根据转写写摘要',
          maxTokens: 3000,
          build: () {
            final base = meetingSummaryPrompt(app.notes, m, app.repo.entriesOfMeeting(m.id));
            final t = r.transcriptText;
            return [
              base.first,
              ChatMsg.user(
                '${base.last.content}\n\n另附会议录音转写（可能有识别错误，以记录为准）：\n'
                '${t.length > 20000 ? t.substring(0, 20000) : t}',
              ),
            ];
          },
          saveLabel: '存为会议摘要',
          onSave: (t) async => app.notes.updateMeeting(m.id, {'summary': t}),
        );
      case 'copy':
        await Clipboard.setData(ClipboardData(text: r.transcriptText));
        if (mounted) toast(context, '已复制');
      case 'delete':
        if (await confirm(context, '删除录音', '删除这段录音和它的转写？录音时记下的条目会保留。', ok: '删除', danger: true)) {
          app.notes.deleteRecording(r.id);
          if (mounted) Navigator.pop(context);
        }
    }
  }
}
