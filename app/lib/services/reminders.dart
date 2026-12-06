import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/model.dart';
import '../core/notes.dart';
import '../core/util.dart';
import 'settings.dart';

/// 提醒设置（每台设备自己的）。
class ReminderSettings {
  ReminderSettings(this.m);

  final Map<String, dynamic> m;

  bool get enabled => m['enabled'] == true;
  String get dueTime => asStr(m['due_time'], '09:00');
  bool get dayBefore => m['day_before'] != false;
  String get dayBeforeTime => asStr(m['day_before_time'], '20:00');
  int get meetingMinutes => asInt(m['meeting_minutes'], 15);
  bool get digest => m['digest'] != false;
  String get digestTime => asStr(m['digest_time'], '08:30');
}

class PlannedReminder {
  PlannedReminder(this.key, this.at, this.title, this.body, this.payload);

  final String key;
  final DateTime at;
  final String title;
  final String body;

  /// entry:ID、meeting:ID、today
  final String payload;

  int get id => key.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0x7fffffff);
}

(int, int) parseHm(String hhmm, (int, int) fallback) {
  final p = hhmm.split(':');
  if (p.length != 2) return fallback;
  final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
  if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) return fallback;
  return (h, m);
}

/// 会前简报的一行：待问几条、上次遗留几项。
String meetingBrief(Notes notes, Meeting m) {
  final repo = notes.repo;
  final persons = repo.attendees(m.id).toSet()..remove(repo.me()?.id);
  final projects = repo.meetingProjects(m.id).toSet();
  final q = repo.openQuestionsFor(personIds: persons, projectIds: projects).length;
  final a = repo
      .openActions()
      .where((e) => persons.contains(e.owner) || repo.entryPersons(e.id).any(persons.contains))
      .length;
  final agenda = repo
      .agenda(m.id)
      .map(repo.entry)
      .whereType<Entry>()
      .take(2)
      .map((e) => firstLine(e.body, max: 24))
      .join('；');
  return [if (q > 0) '待问 $q 条', if (a > 0) '相关未完成行动 $a 项', if (agenda.isNotEmpty) '议程：$agenda'].join(' · ');
}

/// 未来 [days] 天要弹的提醒：截止当天和前一天、会议开始前、每日简报。按时间排序，最多 [max] 条。
List<PlannedReminder> planReminders(Notes notes, ReminderSettings s, DateTime now, {int days = 14, int max = 60}) {
  final repo = notes.repo;
  final out = <PlannedReminder>[];
  final today = DateTime(now.year, now.month, now.day);
  final end = today.add(Duration(days: days));
  final (dh, dm) = parseHm(s.dueTime, (9, 0));
  final (bh, bm) = parseHm(s.dayBeforeTime, (20, 0));
  for (final e in repo.dueBetween(today, end)) {
    final d = parseDay(e.due);
    if (d == null) continue;
    final what = firstLine(e.body, max: 60);
    final label = e.kind == Kind.milestone ? '成果节点' : '到期';
    final at = DateTime(d.year, d.month, d.day, dh, dm);
    if (at.isAfter(now)) out.add(PlannedReminder('due:${e.id}:${e.due}', at, '今天$label', what, 'entry:${e.id}'));
    if (s.dayBefore) {
      final b = DateTime(d.year, d.month, d.day - 1, bh, bm);
      if (b.isAfter(now)) out.add(PlannedReminder('pre:${e.id}:${e.due}', b, '明天$label', what, 'entry:${e.id}'));
    }
  }
  final meetings = [...repo.plannedMeetings(), ...repo.meetings(from: today, to: end, limit: 200).where((m) => m.live)];
  final seen = <String>{};
  for (final m in meetings) {
    if (!seen.add(m.id) || s.meetingMinutes <= 0) continue;
    final at = m.startTime.subtract(Duration(minutes: s.meetingMinutes));
    if (!at.isAfter(now) || at.isAfter(end)) continue;
    final brief = meetingBrief(notes, m);
    out.add(
      PlannedReminder(
        'meet:${m.id}:${m.start}',
        at,
        '${s.meetingMinutes} 分钟后：${m.displayTitle}',
        brief.isEmpty ? '点开看会前简报' : brief,
        'meeting:${m.id}',
      ),
    );
  }
  if (s.digest) {
    final (gh, gm) = parseHm(s.digestTime, (8, 30));
    for (var i = 0; i < days; i++) {
      final d = today.add(Duration(days: i));
      final at = DateTime(d.year, d.month, d.day, gh, gm);
      if (!at.isAfter(now)) continue;
      final due = repo.dueBetween(d, d).length;
      final overdue = i == 0 ? repo.overdue(now: d).length : 0;
      final ms = meetings.where((m) => sameDay(m.startTime, d)).length;
      if (due == 0 && overdue == 0 && ms == 0) continue;
      final body = [if (ms > 0) '$ms 场会', if (due > 0) '$due 项到期', if (overdue > 0) '$overdue 项已逾期'].join(' · ');
      out.add(PlannedReminder('digest:${fmtDate(d)}', at, '今日安排', body, 'today'));
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out.take(max).toList();
}

/// 系统通知：安卓用本地定时通知（不依赖推送服务）；Windows 未打包成 MSIX 的程序排不了可取消的定时通知，
/// 改为应用开着时每 30 秒检查一次，到点弹出（与 HydroSpeak 相同）。
class ReminderService {
  ReminderService(this.settings);

  final LocalSettings settings;
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  String status = '';
  Timer? _ticker;
  List<PlannedReminder> _plan = const [];
  final Set<String> _shown = {};
  DateTime _lastTick = DateTime.now();

  /// 点通知打开应用时回调（payload）。
  void Function(String payload)? onOpen;

  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  ReminderSettings get config => ReminderSettings(settings.section('reminders'));

  void save(Map<String, dynamic> changes) => settings.setSection('reminders', {...config.m, ...changes});

  Future<void> init() async {
    if (!supported || _ready) return;
    tzdata.initializeTimeZones();
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
    }
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'ResearchNote',
          appUserModelId: 'Longjs.ResearchNote',
          guid: '3c1f8a52-6d4e-4b9a-8f21-7e5d0c9b4a63',
        ),
      ),
      onDidReceiveNotificationResponse: (r) => onOpen?.call(r.payload ?? ''),
    );
    _ready = true;
  }

  Future<void> requestPermissions() async {
    if (!supported) return;
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
  }

  Future<String?> launchPayload() async {
    if (!supported) return null;
    await init();
    final d = await _plugin.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp == true ? d?.notificationResponse?.payload : null;
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'rn_reminders',
      '截止与会议提醒',
      channelDescription: '行动到期、会议开始前、每日安排',
      importance: Importance.high,
      priority: Priority.high,
    ),
    windows: WindowsNotificationDetails(),
  );

  /// 按最新数据重新排提醒。
  Future<void> reschedule(Notes notes) async {
    if (!supported) return;
    final s = config;
    if (!s.enabled) {
      if (_ready) await _plugin.cancelAll();
      _ticker?.cancel();
      _ticker = null;
      status = '提醒已关闭';
      return;
    }
    await init();
    final now = DateTime.now();
    _plan = planReminders(notes, s, now);
    if (Platform.isWindows) {
      _lastTick = now;
      _ticker ??= Timer.periodic(const Duration(seconds: 30), (_) => _tick());
      status = '电脑端：应用开着时到点弹出（共 ${_plan.length} 条待提醒）';
      return;
    }
    await _plugin.cancelAll();
    for (final r in _plan) {
      await _plugin.zonedSchedule(
        id: r.id,
        scheduledDate: tz.TZDateTime.from(r.at, tz.local),
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: r.title,
        body: r.body,
        payload: r.payload,
      );
    }
    status = '已安排 ${_plan.length} 条提醒（系统可能晚几分钟弹出）';
  }

  Future<void> _tick() async {
    final now = DateTime.now();
    for (final r in _plan) {
      if (r.at.isAfter(_lastTick.subtract(const Duration(seconds: 1))) && !r.at.isAfter(now) && _shown.add(r.key)) {
        await _plugin.show(id: r.id, title: r.title, body: r.body, payload: r.payload, notificationDetails: _details);
      }
    }
    _lastTick = now;
  }

  Future<void> showTest() async {
    if (!supported) return;
    await init();
    await _plugin.show(id: 1, title: 'ResearchNote 提醒测试', body: '能看到这条通知，说明提醒可以正常工作。', notificationDetails: _details);
  }

  void dispose() => _ticker?.cancel();
}
