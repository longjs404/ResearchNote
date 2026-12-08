import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/ics.dart';
import '../core/notes.dart';
import '../core/util.dart';
import 'native.dart';
import 'settings.dart';

/// 把会议、行动截止日、成果节点同步到手机自带的日历（安卓）。
/// 系统日历的提醒在荣耀、华为等手机上更可靠；日程在 ResearchNote 里改，日历里跟着变。
class CalendarSync {
  CalendarSync(this.settings, this.native);

  final LocalSettings settings;
  final NativeBridge native;
  String status = '';
  bool _busy = false;

  static bool get supported => !kIsWeb && Platform.isAndroid;

  Map<String, dynamic> get _cfg => settings.section('calendar_sync');
  bool get enabled => _cfg['enabled'] == true && calendarId > 0;
  int get calendarId => asInt(_cfg['calendar']);
  String get calendarName => asStr(_cfg['calendar_name']);

  Map<String, int> get _ids => {for (final e in asMap(_cfg['events']).entries) e.key: asInt(e.value)};

  void _save(Map<String, dynamic> changes) => settings.setSection('calendar_sync', {..._cfg, ...changes});

  void choose(int id, String name) => _save({'enabled': true, 'calendar': id, 'calendar_name': name});

  /// 关闭同步，并删掉已经写进系统日历的事件。
  Future<void> disable() async {
    final ids = _ids.values.toList();
    _save({'enabled': false, 'events': <String, int>{}});
    await native.deleteCalendarEvents(ids);
    status = '已关闭，删掉了日历里的 ${ids.length} 个日程';
  }

  /// 按最新数据同步一次：新增、更新、删掉不再需要的。
  Future<String> sync(Notes notes, {int meetingReminder = 15}) async {
    if (!supported || !enabled || _busy) return status;
    if (!await native.calendarPermission()) {
      status = '没有日历权限：请在 设置 › 提醒 里重新打开日历同步';
      return status;
    }
    _busy = true;
    try {
      final now = DateTime.now();
      final events = calendarEvents(notes, now: now);
      final old = _ids;
      final payload = <Map<String, Object?>>[];
      for (final e in events) {
        final allDay = e.allDay.isNotEmpty;
        final day = allDay ? parseDay(e.allDay) : null;
        if (allDay && day == null) continue;
        payload.add({
          'key': e.uid,
          'eventId': old[e.uid],
          'title': e.title,
          'description': '${e.description}${e.description.isEmpty ? '' : '\n\n'}（来自 ResearchNote，在应用里修改会自动同步）',
          'location': e.location,
          'begin': allDay ? day! : e.start!,
          'end': allDay ? day!.add(const Duration(days: 1)) : e.end!,
          'allDay': allDay,
          // 全天事件提前 15 小时 = 前一天上午 9 点；会议按提醒设置提前几分钟
          'reminder': allDay ? 900 : meetingReminder,
        });
      }
      final ids = await native.upsertCalendarEvents(calendarId, payload);
      final keep = {for (final p in payload) p['key'] as String};
      final stale = [
        for (final e in old.entries)
          if (!keep.contains(e.key)) e.value,
      ];
      await native.deleteCalendarEvents(stale);
      _save({'events': ids, 'last': now.millisecondsSinceEpoch});
      status = '已同步 ${ids.length} 个日程到“$calendarName”（${fmtTime(now)}）';
      return status;
    } catch (e) {
      status = '同步到日历失败：$e';
      return status;
    } finally {
      _busy = false;
    }
  }
}
