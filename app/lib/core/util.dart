import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 可替换的时钟：测试里用固定时间。
class Clock {
  const Clock();

  DateTime now() => DateTime.now();

  int nowMs() => now().millisecondsSinceEpoch;
}

class ManualClock extends Clock {
  ManualClock(this.current);

  DateTime current;

  @override
  DateTime now() => current;

  void advance(Duration d) => current = current.add(d);
}

Map<String, dynamic> asMap(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : <String, dynamic>{};

List<dynamic> asList(Object? v) => v is List ? v : const [];

String asStr(Object? v, [String fallback = '']) => v == null ? fallback : v.toString();

int asInt(Object? v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is bool) return v ? 1 : 0;
  return int.tryParse(asStr(v)) ?? fallback;
}

double asDouble(Object? v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  return double.tryParse(asStr(v)) ?? fallback;
}

bool asBool(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

/// 文本内容的短指纹（用来判断两次修改是否基于同一版本）。
String textHash(String s) => sha1.convert(utf8.encode(s)).toString().substring(0, 16);

String two(int v) => v.toString().padLeft(2, '0');

const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

String fmtDate(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

String fmtTime(DateTime d) => '${two(d.hour)}:${two(d.minute)}';

String fmtDateTime(DateTime d) => '${fmtDate(d)} ${fmtTime(d)}';

DateTime fromMs(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// 列表里用的简短日期：今天 14:30、昨天、12-03 周二、2025-12-03。
String fmtShort(DateTime d, {DateTime? now, bool withTime = true}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  final t = withTime ? ' ${fmtTime(d)}' : '';
  if (diff == 0) return '今天$t';
  if (diff == 1) return '昨天$t';
  if (diff == -1) return '明天$t';
  if (d.year == n.year) return '${two(d.month)}-${two(d.day)} 周${weekdays[d.weekday - 1]}$t';
  return fmtDate(d);
}

/// 截止日期（yyyy-MM-dd）转日期；格式不对返回 null。
DateTime? parseDay(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

String todayKey([DateTime? now]) => fmtDate(now ?? DateTime.now());

/// 截止日期的说明：今天到期、逾期 3 天、还有 2 天、12-20。
String dueLabel(String due, {DateTime? now}) {
  final d = parseDay(due);
  if (d == null) return due;
  final n = now ?? DateTime.now();
  final diff = d.difference(DateTime(n.year, n.month, n.day)).inDays;
  if (diff == 0) return '今天到期';
  if (diff < 0) return '逾期 ${-diff} 天';
  if (diff == 1) return '明天到期';
  if (diff <= 7) return '还有 $diff 天';
  return '${two(d.month)}-${two(d.day)} 到期';
}

bool isOverdue(String due, {DateTime? now}) {
  final d = parseDay(due);
  if (d == null) return false;
  final n = now ?? DateTime.now();
  return d.isBefore(DateTime(n.year, n.month, n.day));
}

/// 从大模型回复里取出 JSON（容忍 ```json 代码块和前后多余文字）。
Object? extractJson(String text) {
  var t = text.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  try {
    return jsonDecode(t);
  } catch (_) {}
  for (final pair in const [
    ['{', '}'],
    ['[', ']'],
  ]) {
    final a = t.indexOf(pair[0]);
    final b = t.lastIndexOf(pair[1]);
    if (a >= 0 && b > a) {
      try {
        return jsonDecode(t.substring(a, b + 1));
      } catch (_) {}
    }
  }
  return null;
}

/// 文件名：只保留字母（含中文）、数字、空格和 . _ -，过长截断。
String safeFileName(String s, {int max = 60}) {
  var out = s.replaceAll(RegExp(r'[^\p{L}\p{N} ._\-]', unicode: true), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (out.length > max) out = out.substring(0, max).trim();
  return out.isEmpty ? '未命名' : out;
}

/// 文本的第一行（列表标题用）。
String firstLine(String s, {int max = 80}) {
  final line = s.trim().split('\n').first.trim();
  return line.length > max ? '${line.substring(0, max)}…' : line;
}

String humanBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1024 * 1024 * 1024) return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// 逗号、顿号、分号或换行分隔的列表。
List<String> splitList(String s) =>
    s.split(RegExp(r'[,，、;；\n]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

/// 文字 → UTF-8 字节（导出文件用）。
List<int> utf8Bytes(String s) => utf8.encode(s);
