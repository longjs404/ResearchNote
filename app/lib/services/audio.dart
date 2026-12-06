import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

/// 录音：会议录音用 AAC（.m4a，一小时约 20 MB），不支持时退回 WAV；语音速记用 16 kHz WAV（短，识别最稳）。
/// 插件用到时才创建，测试里不会碰到。
class AudioRecorderService {
  AudioRecorder? _recorder;

  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  bool recording = false;
  bool paused = false;
  String? path;

  Future<bool> hasPermission() => _rec.hasPermission();

  /// 开始录到 [basePath]（不含扩展名）；返回实际文件路径。
  Future<String> start(String basePath, {bool long = false}) async {
    if (recording) throw StateError('已经在录音');
    if (!await _rec.hasPermission()) throw Exception('没有麦克风权限：请在系统设置里允许 ResearchNote 使用麦克风');
    var aac = false;
    if (long) {
      try {
        aac = await _rec.isEncoderSupported(AudioEncoder.aacLc);
      } catch (_) {
        aac = false;
      }
    }
    final p = '$basePath.${aac ? 'm4a' : 'wav'}';
    final config = aac
        ? const RecordConfig(
            encoder: AudioEncoder.aacLc,
            sampleRate: 44100,
            numChannels: 1,
            bitRate: 48000,
            autoGain: true,
            noiseSuppress: true,
          )
        : const RecordConfig(
            encoder: AudioEncoder.wav,
            sampleRate: 16000,
            numChannels: 1,
            autoGain: true,
            noiseSuppress: true,
          );
    await _rec.start(config, path: p);
    path = p;
    recording = true;
    paused = false;
    return p;
  }

  Future<void> pause() async {
    if (!recording || paused) return;
    await _rec.pause();
    paused = true;
  }

  Future<void> resume() async {
    if (!recording || !paused) return;
    await _rec.resume();
    paused = false;
  }

  /// 停止，返回录好的文件（没有录到返回 null）。
  Future<File?> stop() async {
    if (!recording) return null;
    final p = await _rec.stop() ?? path;
    recording = false;
    paused = false;
    if (p == null) return null;
    final f = File(p);
    return f.existsSync() && f.lengthSync() > 0 ? f : null;
  }

  Future<void> cancel() async {
    if (recording) await _rec.cancel();
    recording = false;
    paused = false;
  }

  /// 音量（dBFS，-160～0）。
  Stream<double> levels() => _rec.onAmplitudeChanged(const Duration(milliseconds: 200)).map((a) => a.current);

  void dispose() => _recorder?.dispose();
}

/// 播放录音：从某个位置开始播（点记录旁的小喇叭，跳到记下它的那一刻）。
class AudioPlayerService extends ChangeNotifier {
  AudioPlayer? _audio;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<void>? _endSub;

  AudioPlayer get _player {
    final a = _audio;
    if (a != null) return a;
    final p = AudioPlayer();
    _posSub = p.onPositionChanged.listen((d) {
      position = d;
      notifyListeners();
    });
    _endSub = p.onPlayerComplete.listen((_) {
      playing = false;
      notifyListeners();
    });
    return _audio = p;
  }

  bool playing = false;
  String? currentPath;
  Duration position = Duration.zero;

  Future<void> play(File file, {Duration from = Duration.zero}) async {
    await _player.stop();
    currentPath = file.path;
    playing = true;
    notifyListeners();
    await _player.play(DeviceFileSource(file.path), position: from);
  }

  Future<void> seek(Duration to) async {
    if (_audio == null) return;
    await _player.seek(to);
  }

  Future<void> toggle() async {
    if (_audio == null) return;
    if (playing) {
      await _player.pause();
      playing = false;
    } else {
      await _player.resume();
      playing = true;
    }
    notifyListeners();
  }

  Future<void> stop() async {
    if (_audio == null) return;
    await _player.stop();
    playing = false;
    notifyListeners();
  }

  /// 停止并收起播放条。
  Future<void> close() async {
    await stop();
    currentPath = null;
    position = Duration.zero;
    notifyListeners();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _endSub?.cancel();
    _audio?.dispose();
    super.dispose();
  }
}
