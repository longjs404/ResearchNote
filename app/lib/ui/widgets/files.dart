import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../core/ics.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';

/// 另存为（电脑上弹保存对话框，手机上用系统的“保存到”）。
Future<void> saveBytes(BuildContext context, String fileName, List<int> bytes, String mime) async {
  await guarded(context, () async {
    final uri = await FilePicker.saveFile(
      fileName: safeFileName(fileName, max: 120),
      bytes: Uint8List.fromList(bytes),
      mimeType: mime,
    );
    if (uri != null && context.mounted) toast(context, '已保存（${humanBytes(bytes.length)}）');
  });
}

/// 用系统默认程序打开（.ics 交给日历、.docx 交给 Word）。
Future<void> openBytes(BuildContext context, String fileName, List<int> bytes) async {
  final app = appOf(context, listen: false);
  await guarded(context, () async {
    final dir = Directory(app.paths.exportsDir)..createSync(recursive: true);
    final f = File(p.join(dir.path, safeFileName(fileName, max: 120)));
    await f.writeAsBytes(bytes, flush: true);
    final r = await OpenFilex.open(f.path);
    if (r.type != ResultType.done && context.mounted) {
      toast(context, '没有能打开 ${p.extension(fileName)} 的程序：文件在 ${f.path}');
    }
  });
}

/// 把一场会议加入系统日历：安卓打开日历的“新建日程”（填好标题、时间、地点、参会人和议程），电脑上用 .ics。
Future<void> addMeetingToCalendar(BuildContext context, Meeting m) async {
  final app = appOf(context, listen: false);
  final ev = meetingEvent(app.notes, m);
  if (Platform.isAndroid) {
    final ok = await app.native.insertCalendarEvent(
      title: ev.title,
      begin: ev.start!,
      end: ev.end!,
      description: ev.description,
      location: ev.location,
    );
    if (!ok && context.mounted) toast(context, '没有找到系统日历应用');
    return;
  }
  if (context.mounted) {
    await openBytes(context, '${safeFileName(m.displayTitle)}.ics', utf8Bytes(meetingIcs(app.notes, m)));
  }
}

/// 把一条行动或成果的截止日加入系统日历（全天日程）。
Future<void> addDueToCalendar(BuildContext context, Entry e) async {
  final app = appOf(context, listen: false);
  final day = parseDay(e.due);
  if (day == null) {
    toast(context, '先设一个截止日');
    return;
  }
  final title = '${e.kind == Kind.milestone ? '成果' : '截止'}：${firstLine(e.body, max: 60)}';
  if (Platform.isAndroid) {
    final ok = await app.native.insertCalendarEvent(
      title: title,
      begin: day,
      end: day.add(const Duration(days: 1)),
      allDay: true,
      description: e.body,
    );
    if (!ok && context.mounted) toast(context, '没有找到系统日历应用');
    return;
  }
  final ics = buildIcs([IcsEvent(uid: 'due-${e.id}', title: title, description: e.body, allDay: e.due)]);
  if (context.mounted) await openBytes(context, '${safeFileName(firstLine(e.body, max: 30))}.ics', utf8Bytes(ics));
}

/// 导出全部日程（.ics）：电脑上直接用 Outlook / 日历打开；手机上发给邮箱、微信或能导入 .ics 的日历。
/// 手机更推荐在 设置 › 提醒 里打开“同步到手机日历”。
Future<void> exportCalendar(BuildContext context) async {
  final app = appOf(context, listen: false);
  final bytes = utf8Bytes(buildIcs(calendarEvents(app.notes)));
  if (Platform.isAndroid) {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: 'text/calendar', name: 'ResearchNote 日程.ics')],
        fileNameOverrides: const ['ResearchNote 日程.ics'],
        text: '手机日历打不开 .ics 时，可以在 ResearchNote 的 设置 › 提醒 里打开“同步到手机日历”。',
      ),
    );
    return;
  }
  if (context.mounted) await openBytes(context, 'ResearchNote 日程.ics', bytes);
}
