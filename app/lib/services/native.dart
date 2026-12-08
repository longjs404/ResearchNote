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

  /// 打开系统日历的“新建日程”（已填好）；没有日历应用返回 false。
  Future<bool> insertCalendarEvent({
    required String title,
    required DateTime begin,
    required DateTime end,
    bool allDay = false,
    String description = '',
    String location = '',
  }) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('insertCalendarEvent', {
            'title': title,
            'description': description,
            'location': location,
            'begin': _calMs(begin, allDay),
            'end': _calMs(end, allDay),
            'allDay': allDay,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 全天事件在系统日历里按 UTC 零点存。
  static int _calMs(DateTime t, bool allDay) =>
      allDay ? DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch : t.millisecondsSinceEpoch;

  Future<bool> calendarPermission({bool request = false}) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('calendarPermission', {'request': request}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 能写入的日历：（ID，名称，账户）
  Future<List<(int, String, String)>> listCalendars() async {
    if (!_supported) return const [];
    try {
      final list = await _channel.invokeMethod<List<Object?>>('listCalendars') ?? const [];
      return [
        for (final e in list)
          if (e is Map) (asInt(e['id']), asStr(e['name']), asStr(e['account'])),
      ];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// 写入或更新事件，返回 key → 系统事件 ID。
  Future<Map<String, int>> upsertCalendarEvents(int calendarId, List<Map<String, Object?>> events) async {
    if (!_supported || events.isEmpty) return const {};
    final r = await _channel.invokeMethod<Map<Object?, Object?>>('upsertCalendarEvents', {
      'calendarId': calendarId,
      'events': [
        for (final e in events)
          {
            ...e,
            'begin': _calMs(e['begin'] as DateTime, e['allDay'] == true),
            'end': _calMs(e['end'] as DateTime, e['allDay'] == true),
          },
      ],
    });
    return {for (final e in (r ?? const {}).entries) '${e.key}': asInt(e.value)};
  }

  Future<int> deleteCalendarEvents(List<int> ids) async {
    if (!_supported || ids.isEmpty) return 0;
    try {
      return await _channel.invokeMethod<int>('deleteCalendarEvents', {'ids': ids}) ?? 0;
    } on PlatformException {
      return 0;
    }
  }

  void dispose() => _shares.close();
}
