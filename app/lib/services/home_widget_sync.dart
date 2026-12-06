import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../core/model.dart';
import '../core/notes.dart';
import '../core/repo.dart';

/// 安卓桌面小组件显示的两行字。
Map<String, String> widgetData(Notes notes, {DateTime? now}) {
  final repo = notes.repo;
  final t = now ?? DateTime.now();
  final today = DateTime(t.year, t.month, t.day);
  final due = repo.dueBetween(today, today).length;
  final overdue = repo.overdue(now: today).length;
  final inbox = repo.inboxCount();
  final q = repo.entries(const EntryFilter(kinds: {Kind.question}, statuses: {'open'})).length;
  final live = repo.liveMeetings().firstOrNull;
  final planned = repo
      .plannedMeetings()
      .where((m) => m.startTime.year == t.year && m.startTime.month == t.month && m.startTime.day == t.day)
      .firstOrNull;
  return {
    'rn_line1': live != null
        ? '进行中：${live.displayTitle}'
        : planned != null
        ? '今天 ${planned.startTime.hour.toString().padLeft(2, '0')}:${planned.startTime.minute.toString().padLeft(2, '0')} ${planned.displayTitle}'
        : (overdue > 0 ? '有 $overdue 项已逾期' : '今天到期 $due 项'),
    'rn_line2': '到期 $due · 逾期 $overdue · 待问 $q · 收件箱 $inbox',
  };
}

/// 把最新数据写给桌面小组件并刷新（其它平台什么也不做）。
Future<void> updateHomeWidget(Notes notes) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    for (final e in widgetData(notes).entries) {
      await HomeWidget.saveWidgetData<String>(e.key, e.value);
    }
    await HomeWidget.updateWidget(qualifiedAndroidName: 'com.longjs.researchnote.ResearchNoteWidget');
  } on Exception {
    // 没放小组件或插件不可用时忽略
  }
}
