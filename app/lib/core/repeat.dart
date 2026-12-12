import 'util.dart';

/// 周期行动：每周交周报、每两周组会汇报、每月报销……完成一次后自动排好下一次。
const repeatRules = {
  'daily': '每天',
  'weekdays': '每个工作日',
  'weekly': '每周',
  'biweekly': '每两周',
  'monthly': '每月',
  'monthend': '每月底',
};

String repeatLabel(String rule) => repeatRules[rule] ?? '';

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// [from] 之后的下一次（不含 [from] 当天）。每月按同一天，没有这一天的月份取月底。
DateTime nextRepeat(String rule, DateTime from, {int anchorDay = 0}) {
  final d = _day(from);
  switch (rule) {
    case 'daily':
      return d.add(const Duration(days: 1));
    case 'weekdays':
      var n = d.add(const Duration(days: 1));
      while (n.weekday > 5) {
        n = n.add(const Duration(days: 1));
      }
      return n;
    case 'weekly':
      return d.add(const Duration(days: 7));
    case 'biweekly':
      return d.add(const Duration(days: 14));
    case 'monthly':
      final day = anchorDay > 0 ? anchorDay : d.day;
      final last = DateTime(d.year, d.month + 2, 0).day;
      return DateTime(d.year, d.month + 1, day > last ? last : day);
    case 'monthend':
      final end = DateTime(d.year, d.month + 1, 0);
      return d.isBefore(end) ? end : DateTime(d.year, d.month + 2, 0);
  }
  return d.add(const Duration(days: 7));
}

/// 完成一次后，下一次的截止日：从这一次的截止日（没有就从今天）往后推，推到今天或以后。
String nextDue(String rule, String due, {DateTime? now}) {
  final today = _day(now ?? DateTime.now());
  final base = parseDay(due) ?? today;
  var next = nextRepeat(rule, base, anchorDay: base.day);
  var guard = 0;
  while (next.isBefore(today) && guard++ < 2000) {
    next = nextRepeat(rule, next, anchorDay: base.day);
  }
  return fmtDate(next);
}

/// 速记里的周期写法：每天、每个工作日、每周五、每两周三、每月5号、每月底。返回（规则，第一次的日期，原文）。
(String, DateTime, String)? findRepeat(String text, {DateTime? now}) {
  final today = _day(now ?? DateTime.now());
  final daily = RegExp(r'每一?[天日]').firstMatch(text);
  if (daily != null) return ('daily', today, daily.group(0)!);
  final work = RegExp(r'每个?工作日').firstMatch(text);
  if (work != null) {
    var d = today;
    while (d.weekday > 5) {
      d = d.add(const Duration(days: 1));
    }
    return ('weekdays', d, work.group(0)!);
  }
  final week = RegExp(r'(每(?:两|2|隔一?)个?(?:周|星期|礼拜)|隔周|每个?(?:周|星期|礼拜))\s*([一二三四五六日天1-7])?').firstMatch(text);
  if (week != null) {
    final bi = RegExp(r'^(?:每(?:两|2|隔)|隔周)').hasMatch(week.group(1)!);
    final wdText = week.group(2);
    var d = today;
    if (wdText != null) {
      final wd = switch (wdText) {
        '一' || '1' => 1,
        '二' || '2' => 2,
        '三' || '3' => 3,
        '四' || '4' => 4,
        '五' || '5' => 5,
        '六' || '6' => 6,
        _ => 7,
      };
      d = today.add(Duration(days: (wd - today.weekday) % 7));
    }
    return (bi ? 'biweekly' : 'weekly', d, week.group(0)!.trim());
  }
  final monthEnd = RegExp(r'每(?:个)?月(?:底|末)').firstMatch(text);
  if (monthEnd != null) return ('monthend', DateTime(today.year, today.month + 1, 0), monthEnd.group(0)!);
  final month = RegExp(r'每(?:个)?月\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[日号]').firstMatch(text);
  if (month != null) {
    final n = _cn(month.group(1)!);
    if (n != null && n >= 1 && n <= 31) {
      DateTime pick(int y, int m) {
        final last = DateTime(y, m + 1, 0).day;
        return DateTime(y, m, n > last ? last : n);
      }

      var d = pick(today.year, today.month);
      if (d.isBefore(today)) d = pick(today.year, today.month + 1);
      return ('monthly', d, month.group(0)!);
    }
  }
  return null;
}

int? _cn(String s) {
  final n = int.tryParse(s);
  if (n != null) return n;
  const digits = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9};
  if (s.length == 1) return s == '十' ? 10 : digits[s];
  final i = s.indexOf('十');
  if (i < 0) return null;
  final tens = i == 0 ? 1 : digits[s.substring(0, i)];
  final ones = i == s.length - 1 ? 0 : digits[s.substring(i + 1)];
  if (tens == null || ones == null) return null;
  return tens * 10 + ones;
}
