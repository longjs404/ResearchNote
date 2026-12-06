import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';

String fmtClock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600;
  return h > 0 ? '$h:${two((s ~/ 60) % 60)}:${two(s % 60)}' : '${two(s ~/ 60)}:${two(s % 60)}';
}

/// 播放某段录音，从 [fromMs] 开始。
Future<void> playRecording(BuildContext context, String recordingId, {int fromMs = 0}) async {
  final app = appOf(context, listen: false);
  final r = app.repo.recording(recordingId);
  if (r == null || r.att.isEmpty) {
    toast(context, r == null ? '找不到这段录音' : '这段录音没有保存成功');
    return;
  }
  final a = app.store.rawRow(ET.attachment, r.att);
  if (a == null) {
    toast(context, '录音文件不见了');
    return;
  }
  final f = await app.attachmentFile(Attachment(a));
  if (!context.mounted) return;
  if (f == null) {
    toast(context, '录音还没同步到这台设备（连上同步后再试）');
    return;
  }
  await guarded(context, () => app.player.play(f, from: Duration(milliseconds: fromMs < 0 ? 0 : fromMs)));
}

/// 跳到记下这条时的录音位置（提前 3 秒，听到上下文）。
Future<void> playAnchor(BuildContext context, Entry e) => playRecording(context, e.audio, fromMs: e.audioMs - 3000);

/// 底部的播放条：正在听录音时出现。
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final player = appOf(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        if (player.currentPath == null) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Material(
          color: scheme.secondaryContainer,
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                IconButton(
                  tooltip: player.playing ? '暂停' : '继续',
                  onPressed: player.toggle,
                  icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
                ),
                IconButton(
                  tooltip: '后退 10 秒',
                  onPressed: () => player.seek(player.position - const Duration(seconds: 10)),
                  icon: const Icon(Icons.replay_10),
                ),
                IconButton(
                  tooltip: '前进 10 秒',
                  onPressed: () => player.seek(player.position + const Duration(seconds: 10)),
                  icon: const Icon(Icons.forward_10),
                ),
                Text(fmtClock(player.position), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                const Spacer(),
                IconButton(tooltip: '关闭', onPressed: player.close, icon: const Icon(Icons.close)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 开始或停止某次会议的录音。
Future<void> toggleMeetingRecording(BuildContext context, String meetingId) async {
  final app = appOf(context, listen: false);
  final rec = app.recorder;
  if (rec.active) {
    if (rec.meetingId != meetingId) {
      toast(context, '另一场会议正在录音，请先停止那边');
      return;
    }
    final id = await guarded(context, rec.stop);
    if (!context.mounted) return;
    if (id == null) {
      toast(context, '没有录到声音');
    } else {
      final auto = app.media.asrAuto && await app.media.asrReady;
      if (context.mounted) toast(context, auto ? '录音已保存，正在转写…' : '录音已保存；在 设置 › 大模型 › 看图与语音 里选好转写服务后可以转成文字');
    }
    return;
  }
  if (rec.memoRecording) {
    toast(context, '正在录语音速记');
    return;
  }
  await guarded(context, () => rec.start(meetingId));
  if (context.mounted && rec.active) toast(context, '开始录音：这期间记下的每条都会标上录音位置，事后点 ▶ 能回听');
}

/// 会议页顶部的录音条。
class RecordingBanner extends StatelessWidget {
  const RecordingBanner({super.key, required this.meetingId});

  final String meetingId;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final rec = app.recorder;
    if (!rec.active || rec.meetingId != meetingId) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(
          children: [
            Icon(rec.paused ? Icons.pause_circle : Icons.fiber_manual_record, color: scheme.error, size: 18),
            const SizedBox(width: 8),
            ValueListenableBuilder<int>(
              valueListenable: rec.tick,
              builder: (_, _, _) => Text(
                '${rec.paused ? '已暂停' : '正在录音'} ${fmtClock(rec.elapsed)}',
                style: TextStyle(color: scheme.onErrorContainer, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ),
            const Spacer(),
            TextButton(onPressed: rec.paused ? rec.resume : rec.pause, child: Text(rec.paused ? '继续' : '暂停')),
            FilledButton.tonal(onPressed: () => toggleMeetingRecording(context, meetingId), child: const Text('停止并保存')),
          ],
        ),
      ),
    );
  }
}

/// 别的页面上的小录音条（录音进行中，点一下回到那场会议）。
class GlobalRecordingChip extends StatelessWidget {
  const GlobalRecordingChip({super.key, required this.onOpen});

  final void Function(String meetingId) onOpen;

  @override
  Widget build(BuildContext context) {
    final rec = appOf(context).recorder;
    if (!rec.active) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return ActionChip(
      avatar: Icon(Icons.fiber_manual_record, color: scheme.error, size: 16),
      label: ValueListenableBuilder<int>(
        valueListenable: rec.tick,
        builder: (_, _, _) => Text('录音中 ${fmtClock(rec.elapsed)}'),
      ),
      onPressed: () => onOpen(rec.meetingId!),
    );
  }
}

/// 语音速记：按一下开始，说完点“完成”；马上存成一条记录，能转写就自动转成文字。
Future<String?> voiceMemo(
  BuildContext context, {
  Kind kind = Kind.idea,
  String meeting = '',
  String section = '',
}) async {
  final app = appOf(context, listen: false);
  final rec = app.recorder;
  if (rec.active) {
    toast(context, '会议正在录音：直接打字记，录音里都有');
    return null;
  }
  final ok = await guarded(context, () async {
    await rec.startMemo();
    return true;
  });
  if (ok != true || !context.mounted) return null;
  var closing = false;
  final done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => ListenableBuilder(
      listenable: Listenable.merge([rec, rec.tick]),
      builder: (c, _) {
        final secs = rec.memoStarted == null ? 0 : DateTime.now().difference(rec.memoStarted!).inSeconds;
        if (rec.memoTooLong && !closing) {
          closing = true;
          scheduleMicrotask(() => Navigator.of(c).pop(true));
        }
        return AlertDialog(
          title: Row(
            children: [
              Icon(Icons.mic, color: Theme.of(c).colorScheme.error),
              const SizedBox(width: 8),
              Text('正在录音 ${fmtClock(Duration(seconds: secs))}'),
            ],
          ),
          content: Text(
            '说完点“完成”：先存成一条${kind.label}，联网时自动转成文字。\n'
            '可以用“问：…”“周五前…”这样说，类型和截止日会自动识别。最长 5 分钟。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('完成')),
          ],
        );
      },
    ),
  );
  if (done != true) {
    await rec.cancelMemo();
    return null;
  }
  if (!context.mounted) {
    await rec.stopMemo(kind: kind, meeting: meeting, section: section);
    return null;
  }
  final id = await guarded(context, () => rec.stopMemo(kind: kind, meeting: meeting, section: section));
  if (id != null && context.mounted) {
    final ready = await app.media.asrReady;
    if (context.mounted) toast(context, ready ? '已保存，正在转成文字…' : '已保存语音；选好语音转写服务后会自动转成文字');
  }
  return id;
}
