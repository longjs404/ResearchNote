import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/util.dart';

/// 从别的应用“分享”过来的内容（安卓分享菜单）。
class SharedPayload {
  SharedPayload({this.text = '', this.subject = '', this.files = const []});

  final String text;
  final String subject;

  /// （文件名，MIME，内容）
  final List<(String, String, Uint8List)> files;

  bool get isEmpty => text.trim().isEmpty && files.isEmpty;

  static SharedPayload? fromMap(Object? v) {
    if (v is! Map) return null;
    final files = <(String, String, Uint8List)>[];
    for (final f in asList(v['files'])) {
      if (f is! Map) continue;
      final b = f['bytes'];
      if (b is Uint8List) files.add((asStr(f['name'], 'shared'), asStr(f['mime'], 'application/octet-stream'), b));
    }
    final p = SharedPayload(text: asStr(v['text']), subject: asStr(v['subject']), files: files);
    return p.isEmpty ? null : p;
  }
}

/// 安卓原生功能：接收分享、录音时的前台服务（锁屏后继续录）、防截屏。其它平台什么也不做。
class NativeBridge {
  NativeBridge() {
    if (_supported) _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('researchnote/native');

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  final _shares = StreamController<SharedPayload>.broadcast();

  Stream<SharedPayload> get shares => _shares.stream;

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'onShare') {
      final p = SharedPayload.fromMap(call.arguments);
      if (p != null) _shares.add(p);
    }
    return null;
  }

  /// 应用是被“分享”启动的话，取出分享的内容（只取一次）。
  Future<SharedPayload?> initialShare() async {
    if (!_supported) return null;
    try {
      return SharedPayload.fromMap(await _channel.invokeMethod<Object?>('getInitialShare'));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> startRecordingService(String title, String text) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('startRecordingService', {'title': title, 'text': text});
    } on PlatformException {
      // 起不来前台服务也能录，只是锁屏后可能中断
    } on MissingPluginException {
      return;
    }
  }

  Future<void> stopRecordingService() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('stopRecordingService');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  /// 防截屏、最近任务里不显示内容（应用锁打开时用）。
  Future<void> setSecure(bool on) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setSecure', {'on': on});
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  void dispose() => _shares.close();
}
