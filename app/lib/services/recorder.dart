import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ai/media.dart';
import '../core/model.dart';
import '../core/notes.dart';
import '../core/util.dart';
import 'audio.dart';
import 'native.dart';

/// 语音速记还没转写时的正文。
const voicePlaceholder = '🎤 语音速记（待转写）';

/// 会议录音和语音速记：录音时记下的每条记录都标上在录音里的位置，事后点一下就能从那一刻开始听。
class RecordingController extends ChangeNotifier {
  RecordingController({
    required this.notes,
    required this.media,
    required this.native,
    required this.tempDir,
    required this.attach,
    required this.fileOf,
    required this.deviceId,
  });

  final Notes notes;
  final MediaService media;
  final NativeBridge native;
  final String tempDir;
  final Future<String> Function(String owner, Uint8List bytes, String name) attach;
  final Future<File?> Function(Attachment a) fileOf;
  final String deviceId;

  final AudioRecorderService _rec = AudioRecorderService();
  Timer? _ticker;

  /// 录音时每秒加一：显示时长的小部件单独听它，不让整个界面每秒重建。
  final ValueNotifier<int> tick = ValueNotifier(0);

  void _startTicker() => _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => tick.value++);

  // ───────────── 会议录音 ─────────────
  String? meetingId;
  String? recordingId;
  DateTime? _startedAt;
  DateTime? _pausedAt;
  Duration _pausedTotal = Duration.zero;
  bool get active => recordingId != null;
  bool get paused => _pausedAt != null;

  Duration get elapsed {
    final s = _startedAt;
    if (s == null) return Duration.zero;
    final end = _pausedAt ?? DateTime.now();
    return end.difference(s) - _pausedTotal;
  }

  /// 正在录 [meeting] 的话，新记录要带上的字段（录音 ID、位置）。
  Map<String, Object?> anchorFields(String meeting) =>
      active && meetingId == meeting ? {'audio': recordingId, 'audio_ms': elapsed.inMilliseconds} : const {};

  Future<void> start(String meeting) async {
    if (active || memoRecording) throw StateError('已经在录音');
    final id = notes.store.newId();
    await _rec.start('$tempDir${Platform.pathSeparator}meeting_$id', long: true);
    notes.createRecording(meeting: meeting, id: id);
    meetingId = meeting;
    recordingId = id;
    _startedAt = DateTime.now();
    _pausedAt = null;
    _pausedTotal = Duration.zero;
    final title = notes.repo.meeting(meeting)?.displayTitle ?? '会议';
    unawaited(native.startRecordingService('正在录音：$title', '锁屏后也会继续录；点这里回到会议'));
    _startTicker();
    notifyListeners();
  }

  Future<void> pause() async {
    if (!active || paused) return;
    await _rec.pause();
    _pausedAt = DateTime.now();
    notifyListeners();
  }

  Future<void> resume() async {
    if (!active || !paused) return;
    await _rec.resume();
    _pausedTotal += DateTime.now().difference(_pausedAt!);
    _pausedAt = null;
    notifyListeners();
  }

  /// 停止并保存；录完自动转写（设置里可关）。返回录音 ID。
  Future<String?> stop() async {
    final id = recordingId;
    if (id == null) return null;
    final dur = elapsed.inMilliseconds;
    final started = _startedAt ?? DateTime.now();
    _ticker?.cancel();
    _ticker = null;
    File? f;
    try {
      f = await _rec.stop();
    } finally {
      recordingId = null;
      meetingId = null;
      _startedAt = null;
      _pausedAt = null;
      unawaited(native.stopRecordingService());
      notifyListeners();
    }
    if (f == null) {
      notes.deleteRecording(id);
      return null;
    }
    final ext = f.path.split('.').last;
    final bytes = await f.readAsBytes();
    final att = await attach(id, bytes, '录音 ${fmtDate(started)} ${two(started.hour)}${two(started.minute)}.$ext');
    notes.finishRecording(id, att: att, durationMs: dur);
    try {
      f.deleteSync();
    } catch (_) {}
    if (media.asrAuto && await media.asrReady) unawaited(transcribe(id));
    return id;
  }

  Future<void> cancel() async {
    final id = recordingId;
    _ticker?.cancel();
    _ticker = null;
    await _rec.cancel();
    recordingId = null;
    meetingId = null;
    _startedAt = null;
    unawaited(native.stopRecordingService());
    if (id != null) notes.deleteRecording(id);
    notifyListeners();
  }

  /// 导入别处录好的音频（手机自带录音机分享过来、或电脑上选文件）。
  Future<String> importAudio(String meeting, Uint8List bytes, String name, {int durationMs = 0}) async {
    final id = notes.createRecording(meeting: meeting);
    final att = await attach(id, bytes, name);
    notes.finishRecording(id, att: att, durationMs: durationMs);
    if (media.asrAuto && await media.asrReady) unawaited(transcribe(id));
    return id;
  }

  // ───────────── 转写 ─────────────

  /// 正在转写的录音 → 进度文字。
  final Map<String, String> progress = {};

  Future<void> transcribe(String recordingId) async {
    if (progress.containsKey(recordingId)) return;
    final r = notes.repo.recording(recordingId);
    if (r == null || r.att.isEmpty) return;
    final a = notes.store.rawRow(ET.attachment, r.att);
    if (a == null) return;
    progress[recordingId] = '准备中…';
    notes.setRecordingStatus(recordingId, 'running');
    notifyListeners();
    try {
      final f = await fileOf(Attachment(a));
      if (f == null) throw MediaException('录音文件还没同步到这台设备');
      final lines = await media.transcribe(
        f,
        long: true,
        progress: (s) {
          progress[recordingId] = s;
          notifyListeners();
        },
      );
      notes.setTranscript(recordingId, lines, asr: media.asrLabel);
    } on MediaException catch (e) {
      notes.setRecordingStatus(recordingId, 'failed', error: e.message);
    } catch (e) {
      notes.setRecordingStatus(recordingId, 'failed', error: '$e');
    } finally {
      progress.remove(recordingId);
      notifyListeners();
    }
  }

  bool _mine(String etype, String id) => notes.store.opsOf(etype, id).firstOrNull?.device == deviceId;

  /// 补转写：本机录的、还没转写的录音和语音速记（联网后、启动时调用）。
  Future<void> transcribePending() async {
    if (!media.asrAuto || !await media.asrReady) return;
    for (final r in notes.repo.untranscribed()) {
      if (_mine(ET.recording, r.id)) await transcribe(r.id);
    }
    for (final r in notes.store.db.select(
      "SELECT id FROM entries WHERE deleted = 0 AND origin = 'voice' AND body = ?",
      [voicePlaceholder],
    )) {
      final id = r['id'] as String;
      if (_mine(ET.entry, id)) await transcribeMemo(id);
    }
  }

  // ───────────── 语音速记 ─────────────
  bool memoRecording = false;
  DateTime? memoStarted;
  Timer? _memoLimit;

  Future<void> startMemo() async {
    if (active || memoRecording) throw StateError('已经在录音');
    await _rec.start('$tempDir${Platform.pathSeparator}memo_${DateTime.now().millisecondsSinceEpoch}');
    memoRecording = true;
    memoStarted = DateTime.now();
    _startTicker();
    // 百炼短语音识别最长 5 分钟
    _memoLimit = Timer(const Duration(minutes: 4, seconds: 50), () => notifyListeners());
    notifyListeners();
  }

  bool get memoTooLong =>
      memoStarted != null && DateTime.now().difference(memoStarted!) > const Duration(minutes: 4, seconds: 50);

  Future<void> cancelMemo() async {
    if (!memoRecording) return;
    await _rec.cancel();
    _endMemo();
  }

  void _endMemo() {
    memoRecording = false;
    memoStarted = null;
    _memoLimit?.cancel();
    if (!active) {
      _ticker?.cancel();
      _ticker = null;
    }
    notifyListeners();
  }

  /// 停止语音速记：马上存成一条记录（离线也行），音频作附件；能转写就转成文字。返回记录 ID。
  Future<String?> stopMemo({Kind kind = Kind.idea, String meeting = '', String section = ''}) async {
    if (!memoRecording) return null;
    final started = memoStarted ?? DateTime.now();
    final f = await _rec.stop();
    _endMemo();
    if (f == null) return null;
    final id = notes.addEntry(kind: kind, body: voicePlaceholder, meeting: meeting, section: section, origin: 'voice');
    final bytes = await f.readAsBytes();
    await attach(
      id,
      bytes,
      '语音 ${fmtDate(started)} ${two(started.hour)}${two(started.minute)}${two(started.second)}.wav',
    );
    try {
      f.deleteSync();
    } catch (_) {}
    if (await media.asrReady) unawaited(transcribeMemo(id));
    return id;
  }

  final Set<String> _memoBusy = {};

  Future<void> transcribeMemo(String entryId) async {
    if (!_memoBusy.add(entryId)) return;
    notifyListeners();
    try {
      final att = notes.repo.attachments(entryId).where((a) => a.mime.startsWith('audio/')).firstOrNull;
      if (att == null) return;
      final f = await fileOf(att);
      if (f == null) return;
      final lines = await media.transcribe(f);
      final text = lines.map((l) => l.text).join(' ').trim();
      final e = notes.repo.entry(entryId);
      if (e == null || text.isEmpty) return;
      if (e.body == voicePlaceholder) {
        // 转写出来的文字也按速记约定识别：“问：…”“周五前…”
        final kindNow = e.kind;
        notes.updateBody(entryId, text);
        final quick = notes.repo.entry(entryId);
        if (quick != null && kindNow == Kind.idea && text.startsWith(RegExp(r'[?？]|问[：:]'))) {
          notes.setKind(entryId, Kind.question);
        }
      } else {
        notes.updateBody(entryId, '${e.body}\n（语音）$text');
      }
    } on MediaException {
      // 下次联网再试
    } finally {
      _memoBusy.remove(entryId);
      notifyListeners();
    }
  }

  bool memoBusy(String entryId) => _memoBusy.contains(entryId);

  @override
  void dispose() {
    _ticker?.cancel();
    _memoLimit?.cancel();
    tick.dispose();
    _rec.dispose();
    super.dispose();
  }
}
