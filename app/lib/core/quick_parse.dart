import 'model.dart';
import 'repeat.dart';
import 'util.dart';

/// 速记时的约定写法：开头的符号或“问：”之类定类型，正文里的“周五前”“12月10日”之类定截止日。
///
///  * `?` `？` 问：      → 问题
///  * `!` `！` 决定：    → 决定（“理由：…”“，因为…”之后的部分记为理由）
///  * `>` `》` `[]` 待办：TODO → 行动（第一个 @人物 作负责人）
///  * `*` 想法：         → 想法
///  * 成果： 里程碑：    → 成果
///
/// 行动里写“每周五”“每两周三”“每月5号”“每天”“每个工作日”会设成周期行动（完成后自动排下一次）。
class QuickParse {
  const QuickParse({required this.body, this.kind, this.due = '', this.dueText = '', this.rationale = '', this.repeat = ''});

  /// 去掉类型前缀后的正文（日期原样保留，读起来不缺字）。
  final String body;

  /// 前缀指定的类型；没有前缀为 null。
  final Kind? kind;

  /// 截止日 yyyy-MM-dd；没识别到为空。
  final String due;

  /// 识别出截止日的原文，例如“周五前”。
  final String dueText;
  final String rationale;

  /// 周期（repeatRules 的键）；只对行动生效。
  final String repeat;

  bool get hasHint => kind != null || due.isNotEmpty || rationale.isNotEmpty || (repeat.isNotEmpty && kind == Kind.action);

  /// 给输入框下方的提示：识别为 行动 · 截止 12月11日（周五）
  String hint() {
    final parts = <String>[
      if (kind != null) '识别为${kind!.label}',
      if (due.isNotEmpty) '截止 ${describeDay(due)}',
      if (repeat.isNotEmpty && kind == Kind.action) '${repeatLabel(repeat)}重复',
      if (rationale.isNotEmpty) '理由已分开',
    ];
    return parts.join(' · ');
  }
}

const _symbolPrefixes = <String, Kind>{
  '?': Kind.question,
  '？': Kind.question,
  '!': Kind.decision,
  '！': Kind.decision,
  '>': Kind.action,
  '》': Kind.action,
  '→': Kind.action,
  '[]': Kind.action,
  '[ ]': Kind.action,
  '【】': Kind.action,
  '☐': Kind.action,
  '*': Kind.idea,
  '＊': Kind.idea,
};

const _wordPrefixes = <String, Kind>{
  '待问': Kind.question,
  '问题': Kind.question,
  '问': Kind.question,
  '决定': Kind.decision,
  '决策': Kind.decision,
  '结论': Kind.decision,
  '待办': Kind.action,
  '行动': Kind.action,
  '任务': Kind.action,
  'todo': Kind.action,
  '想法': Kind.idea,
  '思路': Kind.idea,
  'idea': Kind.idea,
  '成果': Kind.milestone,
  '里程碑': Kind.milestone,
  '记录': Kind.note,
};

final _wordPrefixRe = RegExp('^(${_wordPrefixes.keys.join('|')})\\s*[：:]\\s*', caseSensitive: false);
final _todoRe = RegExp(r'^todo\s+', caseSensitive: false);
final _rationaleRe = RegExp(r'(?:\s*(?:理由|原因)\s*[：:]|[，,。；;]\s*因为)');

QuickParse parseQuick(String text, {DateTime? now, bool detectDue = true}) {
  var body = text.trim();
  Kind? kind;
  final w = _wordPrefixRe.firstMatch(body);
  if (w != null) {
    kind = _wordPrefixes[w.group(1)!.toLowerCase()];
    body = body.substring(w.end);
  } else if (_todoRe.hasMatch(body)) {
    kind = Kind.action;
    body = body.replaceFirst(_todoRe, '');
  } else {
    // 长的先比（“[ ]”在“[]”前）
    final keys = _symbolPrefixes.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
    for (final k in keys) {
      if (body.startsWith(k) && body.length > k.length) {
        kind = _symbolPrefixes[k];
        body = body.substring(k.length).trimLeft();
        break;
      }
    }
  }
  var rationale = '';
  if (kind == Kind.decision) {
    final m = _rationaleRe.firstMatch(body);
    if (m != null && m.start > 0) {
      rationale = body.substring(m.end).trim().replaceAll(RegExp(r'^[：:，,\s]+'), '');
      body = body.substring(0, m.start).trim();
      if (rationale.isEmpty) rationale = '';
    }
  }
  var due = '', dueText = '', repeat = '';
  if (detectDue) {
    final r = findRepeat(body, now: now);
    final d = findDueDate(body, now: now);
    if (r != null) {
      repeat = r.$1;
      due = fmtDate(r.$2);
      dueText = r.$3;
    } else if (d != null) {
      due = fmtDate(d.$1);
      dueText = d.$2;
    }
  }
  return QuickParse(body: body, kind: kind, due: due, dueText: dueText, rationale: rationale, repeat: repeat);
}

// ───────────────────────── 中文日期 ─────────────────────────

const _weekNames = ['一', '二', '三', '四', '五', '六', '日'];

/// “12月11日（周五）”，今天、明天、昨天用文字。
String describeDay(String key, {DateTime? now}) {
  final d = parseDay(key);
  if (d == null) return key;
  final t = now ?? DateTime.now();
  final today = DateTime(t.year, t.month, t.day);
  final diff = d.difference(today).inDays;
  final base = '${d.year == today.year ? '' : '${d.year}年'}${d.month}月${d.day}日（周${_weekNames[d.weekday - 1]}）';
  return switch (diff) {
    0 => '今天',
    1 => '明天 $base',
    2 => '后天 $base',
    -1 => '昨天 $base',
    _ => base,
  };
}

/// 中文数字（一到九十九）或阿拉伯数字。
int? cnNumber(String s) {
  final n = int.tryParse(s);
  if (n != null) return n;
  const digits = {'零': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9};
  if (s.isEmpty) return null;
  if (s.length == 1) return s == '十' ? 10 : digits[s];
  final i = s.indexOf('十');
  if (i < 0) return null;
  final tens = i == 0 ? 1 : digits[s.substring(0, i)];
  final ones = i == s.length - 1 ? 0 : digits[s.substring(i + 1)];
  if (tens == null || ones == null) return null;
  return tens * 10 + ones;
}

int _weekdayOf(String c) => switch (c) {
  '一' || '1' => 1,
  '二' || '2' => 2,
  '三' || '3' => 3,
  '四' || '4' => 4,
  '五' || '5' => 5,
  '六' || '6' => 6,
  _ => 7, // 日、天、7
};

DateTime _lastDayOfMonth(int y, int m) => DateTime(y, m + 1, 0);

/// 在一段文字里找截止日期：返回（日期，原文），找不到返回 null。取最早出现的那个说法。
(DateTime, String)? findDueDate(String text, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final today = DateTime(t.year, t.month, t.day);
  final found = <(int, int, DateTime)>[]; // (位置, 长度, 日期)
  void add(Match m, DateTime? d) {
    if (d != null) found.add((m.start, m.end - m.start, d));
  }

  DateTime? ymd(int y, int mo, int d) {
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    final r = DateTime(y, mo, d);
    return r.month == mo ? r : null;
  }

  /// 只写了月日：比今天早两个月以上的，算明年。
  DateTime? md(int mo, int d) {
    final r = ymd(today.year, mo, d);
    if (r == null) return null;
    return r.isBefore(today.subtract(const Duration(days: 60))) ? ymd(today.year + 1, mo, d) : r;
  }

  for (final m in RegExp(r'(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?').allMatches(text)) {
    add(m, ymd(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)));
  }
  for (final m in RegExp(
    r'(?<![\d年])(\d{1,2}|[一二三四五六七八九十]{1,3})\s*月\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[日号]',
  ).allMatches(text)) {
    final mo = cnNumber(m.group(1)!), d = cnNumber(m.group(2)!);
    if (mo != null && d != null) add(m, md(mo, d));
  }
  for (final m in RegExp(r'(?<![\d/])(\d{1,2})/(\d{1,2})(?=\s*(?:前|之前|以前|截止|交|完成))').allMatches(text)) {
    add(m, md(int.parse(m.group(1)!), int.parse(m.group(2)!)));
  }
  for (final m in RegExp(
    r'(本月|这个月|下个?月)?(?<![\d月/])(\d{1,2})\s*[日号](?=\s*(?:前|之前|以前|截止|$|[，,。；;\s]))',
  ).allMatches(text)) {
    final d = int.parse(m.group(2)!);
    final pre = m.group(1) ?? '';
    DateTime? r;
    if (pre.startsWith('下')) {
      r = ymd(today.year, today.month + 1, d) ?? (today.month == 12 ? ymd(today.year + 1, 1, d) : null);
      if (today.month == 12) r = ymd(today.year + 1, 1, d);
    } else {
      r = ymd(today.year, today.month, d);
      if (r != null && pre.isEmpty && r.isBefore(today.subtract(const Duration(days: 7)))) {
        r = today.month == 12 ? ymd(today.year + 1, 1, d) : ymd(today.year, today.month + 1, d);
      }
    }
    add(m, r);
  }
  for (final m in RegExp(r'大后天|后天|明天|明日|明早|明晚|今天|今日|今晚').allMatches(text)) {
    final w = m.group(0)!;
    final n = w == '大后天' ? 3 : (w == '后天' ? 2 : (w.startsWith('明') ? 1 : 0));
    add(m, today.add(Duration(days: n)));
  }
  for (final m in RegExp(r'(下下|下|本|这)?\s*(?:周|星期|礼拜)\s*([一二三四五六日天1-7])').allMatches(text)) {
    final pre = m.group(1) ?? '';
    final wd = _weekdayOf(m.group(2)!);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    DateTime r;
    if (pre == '下') {
      r = monday.add(Duration(days: 7 + wd - 1));
    } else if (pre == '下下') {
      r = monday.add(Duration(days: 14 + wd - 1));
    } else if (pre.isNotEmpty) {
      r = monday.add(Duration(days: wd - 1));
    } else {
      // 只写“周五”：今天或之后最近的那个周五
      final ahead = (wd - today.weekday) % 7;
      r = today.add(Duration(days: ahead));
    }
    add(m, r);
  }
  for (final m in RegExp(r'(\d{1,3}|[一二两三四五六七八九十]{1,3})\s*(天|个?星期|周|个月)\s*(?:后|之后|以后|内|之内|以内)').allMatches(text)) {
    final n = cnNumber(m.group(1)!);
    if (n == null) continue;
    final unit = m.group(2)!;
    add(
      m,
      unit == '天'
          ? today.add(Duration(days: n))
          : unit.endsWith('月')
          ? ymd(today.year, today.month + n, today.day) ?? _lastDayOfMonth(today.year, today.month + n)
          : today.add(Duration(days: 7 * n)),
    );
  }
  for (final m in RegExp(r'(下个?月|本月|这个月)?\s*月\s*(底|末|中)|(下个?月|本月|这个月)(底|末|中)').allMatches(text)) {
    final pre = m.group(1) ?? m.group(3) ?? '';
    final which = m.group(2) ?? m.group(4) ?? '底';
    final mo = pre.startsWith('下') ? today.month + 1 : today.month;
    add(m, which == '中' ? DateTime(today.year, mo, 15) : _lastDayOfMonth(today.year, mo));
  }
  for (final m in RegExp(r'(今年|年)\s*(底|末)|年前').allMatches(text)) {
    add(m, DateTime(today.year, 12, 31));
  }
  for (final m in RegExp(r'(?:这|本)?周末').allMatches(text)) {
    add(m, today.add(Duration(days: (6 - today.weekday) % 7)));
  }
  if (found.isEmpty) return null;
  found.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2));
  final f = found.first;
  // 带上紧跟的“前”“之前”，提示里更自然
  var end = f.$1 + f.$2;
  final tail = RegExp(r'^\s*(之前|以前|前)').firstMatch(text.substring(end));
  if (tail != null) end += tail.end;
  return (f.$3, text.substring(f.$1, end).trim());
}

/// 粘贴的多行文字 → 一条条记录（每行一条；紧跟在问题后面、以“答：”开头的行作为它的答案）。
class ImportLine {
  ImportLine(this.parse, {this.answers = const []});

  final QuickParse parse;
  final List<String> answers;
}

List<ImportLine> parseBatch(String text, {DateTime? now}) {
  final out = <ImportLine>[];
  for (var raw in text.split(RegExp(r'\r?\n'))) {
    raw = raw.trim();
    if (raw.isEmpty) continue;
    // 去掉 Markdown 列表符号和编号（但保留 “[ ]” 待办写法）
    raw = raw.replaceFirst(RegExp(r'^(?:[-•·]\s+|\d{1,3}[.、)）]\s*)'), '').trim();
    if (raw.isEmpty) continue;
    final ans = RegExp(r'^(?:答|回答|答复|A)\s*[：:]\s*(.+)$').firstMatch(raw);
    if (ans != null && out.isNotEmpty && out.last.parse.kind == Kind.question) {
      final last = out.removeLast();
      out.add(ImportLine(last.parse, answers: [...last.answers, ans.group(1)!.trim()]));
      continue;
    }
    out.add(ImportLine(parseQuick(raw, now: now)));
  }
  return out;
}

/// 两段文字的相似度（0～1）：中文按两字切、英文按词，算 Jaccard。查重复问题用。
double textSimilarity(String a, String b) {
  Set<String> grams(String s) {
    final t = s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');
    final out = <String>{};
    for (final m in RegExp(r'[a-z0-9]+').allMatches(t)) {
      out.add(m.group(0)!);
    }
    final cjk = t.replaceAll(RegExp(r'[a-z0-9]+'), ' ');
    for (final part in cjk.split(' ')) {
      if (part.length == 1) out.add(part);
      for (var i = 0; i + 2 <= part.length; i++) {
        out.add(part.substring(i, i + 2));
      }
    }
    return out;
  }

  final ga = grams(a), gb = grams(b);
  if (ga.isEmpty || gb.isEmpty) return 0;
  final inter = ga.intersection(gb).length;
  return inter / (ga.length + gb.length - inter);
}

/// 和 [text] 很像的几条（相似度从高到低）。
List<(Entry, double)> similarEntries(
  String text,
  Iterable<Entry> pool, {
  double threshold = 0.38,
  int limit = 3,
  String? exclude,
}) {
  final out = <(Entry, double)>[];
  if (text.trim().length < 4) return out;
  for (final e in pool) {
    if (e.id == exclude) continue;
    final s = textSimilarity(text, e.body);
    if (s >= threshold) out.add((e, s));
  }
  out.sort((a, b) => b.$2.compareTo(a.$2));
  return out.take(limit).toList();
}

/// 方便调试：解析结果的单行描述。
String describeParse(QuickParse p) =>
    '${p.kind?.name ?? '-'}|${p.body}|${p.due}|${p.rationale}|${p.dueText}${p.repeat.isEmpty ? '' : '|${p.repeat}'}';
