import 'dart:typed_data';

import 'docx.dart';
import 'model.dart';
import 'notes.dart';
import 'repo.dart';
import 'util.dart';

/// 审稿意见逐条回复。
///
/// 每条审稿意见存成一条“问题”：origin 为 review，带“审稿意见”标签，关联到这篇论文（类型为论文的课题）；
/// section 记“轮次|审稿人|分组”，sort 记原文顺序。回复是它下面的“答案”：正文写给审稿人的回复，
/// 理由（rationale）写稿件里改了什么、改在哪里。问题的状态对应回复进度：
/// 待问 = 待回复，已问待答 = 已起草，已解决 = 已定稿，不再需要 = 不单独回复（不进回复信）。
const reviewOrigin = 'review';
const reviewTag = '审稿意见';

const reviewStatusLabels = {'open': '待回复', 'asked': '已起草', 'resolved': '已定稿', 'dropped': '不单独回复'};

/// 从粘贴的审稿意见里拆出来的一条。
class ReviewComment {
  const ReviewComment(this.reviewer, this.text, {this.group = ''});

  final String reviewer;

  /// 审稿人自己分的组：Major comments、Minor comments、主要问题……没有就空。
  final String group;
  final String text;

  ReviewComment copyWith({String? reviewer, String? text, String? group}) =>
      ReviewComment(reviewer ?? this.reviewer, text ?? this.text, group: group ?? this.group);
}

/// 一条审稿意见在 section 字段里记的轮次、审稿人、分组。
class ReviewKey {
  const ReviewKey(this.round, this.reviewer, this.group);

  final int round;
  final String reviewer;
  final String group;

  static ReviewKey parse(String s) {
    final parts = s.split('|');
    return ReviewKey(
      int.tryParse(parts.first) ?? 1,
      parts.length > 1 ? parts[1] : '',
      parts.length > 2 ? parts.sublist(2).join('/') : '',
    );
  }

  String encode() => '$round|${reviewer.replaceAll('|', '/')}|${group.replaceAll('|', '/')}';
}

// ───────────────────────── 拆分 ─────────────────────────

const _cnNums = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9};

String _cnToArabic(String s) {
  if (RegExp(r'^\d+$').hasMatch(s)) return s;
  if (s == '十') return '10';
  if (s.length == 1) return '${_cnNums[s] ?? s}';
  if (s.startsWith('十')) return '${10 + (_cnNums[s.substring(1)] ?? 0)}';
  if (s.endsWith('十')) return '${(_cnNums[s[0]] ?? 0) * 10}';
  if (s.length == 3 && s[1] == '十') return '${(_cnNums[s[0]] ?? 0) * 10 + (_cnNums[s[2]] ?? 0)}';
  return s;
}

final _decoration = RegExp(r'^[\s#>*_]+|[\s*_]+$');

final _headRe = RegExp(
  r'^(?:(?:comments?|remarks|reports?)\s+(?:from|of|by)\s+(?:the\s+)?)?'
  r'(reviewers?|referees?|associate\s+editor|academic\s+editor|handling\s+editor|guest\s+editor|editor-in-chief|editor'
  r'|审稿人|审稿专家|评审专家|评审人|外审专家|编辑部|责任编辑|副主编|主编|编辑)'
  r'(?:\s*(?:#|no\.?|№|[:：])?\s*(\d{1,2}|[a-e](?![a-z])|[一二三四五六七八九十]{1,3}))?',
  caseSensitive: false,
);

final _headRest = RegExp(
  r"^(?:\s+|['’]s(?![a-z])|['’]|\(s\)|[（(][^）)\n]{0,60}[）)]|[-—–]"
  r'|(?:comments?|remarks?|reports?|responses?|suggestions?|concerns?|to|for|the|authors?)(?![a-z])'
  r'|的意见|意见|的|给作者)',
  caseSensitive: false,
);

/// 一行是不是审稿人标题（Reviewer #1、Referee 2 report、Reviewer: 1、审稿人一意见……）。
/// 是的话返回（审稿人、同一行冒号后面的正文）；不是返回 null。审稿人没写编号时 [number] 为 null。
({String kind, String? number, String rest})? reviewerHeader(String line) {
  final s = line.replaceAll(_decoration, '');
  if (s.isEmpty || s.length > 400) return null;
  final m = _headRe.matchAsPrefix(s);
  if (m == null) return null;
  var r = s.substring(m.end);
  while (true) {
    final mm = _headRest.matchAsPrefix(r);
    if (mm == null || mm.end == 0) break;
    r = r.substring(mm.end);
  }
  final String rest;
  if (RegExp(r'^[\s:：.。,，;；]*$').hasMatch(r)) {
    rest = '';
  } else if (RegExp(r'^\s*[:：]').hasMatch(r)) {
    rest = r.replaceFirst(RegExp(r'^\s*[:：]\s*'), '');
  } else {
    return null; // Reviewer 2 raised…… 这类是正文
  }
  final word = m.group(1)!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final kind = switch (word) {
    'reviewer' || 'reviewers' || 'referee' || 'referees' => 'Reviewer',
    'editor' || 'editor-in-chief' => 'Editor',
    '审稿人' || '审稿专家' || '评审专家' || '评审人' || '外审专家' => '审稿人',
    _ when RegExp(r'^[a-z]').hasMatch(word) =>
      word.split(' ').map((w) => w[0].toUpperCase() + w.substring(1)).join(' '),
    _ => word,
  };
  final n = m.group(2);
  return (kind: kind, number: n == null ? null : _cnToArabic(n.toUpperCase()), rest: rest);
}

final _groupRe = RegExp(
  r'^(?:(?:[A-D]|I{1,3}|IV|\d)[.)、．]\s*)?'
  r'((?:major|minor|general|specific|other|additional|technical|editorial|detailed|small|main)\s+'
  r'(?:comments?|issues?|concerns?|points?|remarks?|suggestions?|revisions?|questions?|corrections?)'
  r'|(?:主要|次要|具体|一般|其他|总体|细节|小|文字)(?:问题|意见|修改意见|建议|修改))\s*[:：.。]?$',
  caseSensitive: false,
);

/// 一行是不是分组标题（Major comments、Minor issues、主要问题……），是的话返回组名。
String? reviewGroupHeader(String line) {
  final s = line.replaceAll(_decoration, '');
  if (s.length > 60) return null;
  final m = _groupRe.matchAsPrefix(s);
  if (m == null) return null;
  final g = m.group(1)!;
  return RegExp(r'^[a-z]').hasMatch(g) ? g[0].toUpperCase() + g.substring(1) : g;
}

/// 不算意见的行：Comments to the Author 这类栏目名、分隔线、称呼和落款。
final _noise = RegExp(
  r"^(?:(?:reviewers?\(s\)['’]?\s*)?(?:comments?|remarks?)\s+(?:to|for)\s+(?:the\s+)?authors?\s*[:：.]?"
  r'|-{3,}|={3,}|_{3,}'
  r'|dear\s+[^\n]{0,60}?[,，:：]?|(?:yours\s+)?sincerely[,，]?|(?:best|kind|warm)\s+(?:regards|wishes)[,，]?'
  r'|尊敬的[^\n]{0,30}?[:：,，]?|此致|敬礼[!！]?)$',
  caseSensitive: false,
);

final _numItem = RegExp(
  r'^\s*(?:(?:comments?|points?|issues?|questions?|concerns?|Q|C)\s*#?\s*\d{1,3}\s*[:：.)、．\-]?'
  r'|R\d{1,2}[.\-]\d{1,3}\s*[:：.)、．]?'
  r'|[（(]\d{1,3}[）)]'
  r'|\d{1,3}\s*[.)、．](?!\d)'
  r'|\d{1,3}\s*[:：]'
  r'|第[一二三四五六七八九十\d]+[点条个])',
  caseSensitive: false,
);
final _numItem2 = RegExp(r'^\s*\d{1,2}\.\d{1,2}\.?\s+(?=[A-Z一-鿿"“‘(（])');
final _lineItem = RegExp(
  r'^\s*(?:(?:p(?:age)?\.?|pp\.?)\s*\d+\s*[,，;]?\s*)?'
  r'(?:l(?:ines?|l)?\.?\s*\d+(?:\s*[-–~,]\s*\d+)*|第\s*\d+\s*行|page\s*\d+)\s*[:：,，.)]',
  caseSensitive: false,
);
final _bullet = RegExp(r'^\s*[-•*·▪●◦]\s+');

bool _isNum(String l) => _numItem.hasMatch(l) || _numItem2.hasMatch(l);

bool _mostlyChinese(String s) {
  final cjk = RegExp(r'[一-鿿]').allMatches(s).length;
  final latin = RegExp(r'[A-Za-z]').allMatches(s).length;
  return cjk * 2 > latin;
}

/// 把一段里的硬换行接起来（从 PDF、邮件里复制的常见情况），保留空行分段和小标号（a)、(i)、- ……）开头的行。
String _unwrap(List<String> lines) {
  final paras = <String>[];
  var cur = StringBuffer();
  void end() {
    final t = cur.toString().trim();
    if (t.isNotEmpty) paras.add(t);
    cur = StringBuffer();
  }

  final sub = RegExp(r'^\s*(?:[(（]?[a-z][)）.]|[(（]?(?:i{1,3}|iv|v|vi{1,3})[)）.]|[-•*·▪●◦]\s|\d{1,2}[.)、]\s?)', caseSensitive: false);
  for (final raw in lines) {
    final l = raw.trim();
    if (l.isEmpty) {
      end();
      continue;
    }
    final prev = cur.toString();
    if (prev.isEmpty) {
      cur.write(l);
    } else if (sub.hasMatch(l)) {
      cur.write('\n$l');
    } else {
      final a = prev[prev.length - 1];
      final b = l[0];
      final cjk = RegExp(r'[一-鿿，。；：、）】]');
      final noSpace = a == '-' || cjk.hasMatch(a) || cjk.hasMatch(b);
      cur.write(noSpace ? l : ' $l');
    }
  }
  end();
  return paras.join('\n\n');
}

/// 去掉开头的编号（1.、(2)、Comment 3:、第四点），只留意见本身；行号（Line 45:）是内容，保留。
String _stripMarker(String text, bool Function(String) style) {
  if (style == _isNum) {
    final m = _numItem.matchAsPrefix(text) ?? _numItem2.matchAsPrefix(text);
    if (m != null) return text.substring(m.end).trimLeft();
  } else if (style == _bullet.hasMatch) {
    return text.replaceFirst(_bullet, '');
  }
  return text;
}

List<String> _splitItems(List<String> lines) {
  bool Function(String)? style;
  if (lines.where(_isNum).length >= 2) {
    style = _isNum;
  } else if (lines.where(_lineItem.hasMatch).length >= 2) {
    style = _lineItem.hasMatch;
  } else if (lines.where(_bullet.hasMatch).length >= 2) {
    style = _bullet.hasMatch;
  }
  final groups = <List<String>>[];
  if (style != null) {
    var cur = <String>[];
    for (final l in lines) {
      if (style(l) && cur.any((x) => x.trim().isNotEmpty)) {
        groups.add(cur);
        cur = [];
      }
      cur.add(l);
    }
    groups.add(cur);
  } else {
    var cur = <String>[];
    for (final l in lines) {
      if (l.trim().isEmpty) {
        if (cur.isNotEmpty) groups.add(cur);
        cur = [];
      } else {
        cur.add(l);
      }
    }
    if (cur.isNotEmpty) groups.add(cur);
  }
  return [
    for (final g in groups)
      if (g.any((x) => x.trim().isNotEmpty))
        _unwrap([
          style == null ? g.first : _stripMarker(g.firstWhere((x) => x.trim().isNotEmpty).trimLeft(), style),
          ...(style == null ? g.skip(1) : g.skipWhile((x) => x.trim().isEmpty).skip(1)),
        ]),
  ].where((s) => s.trim().isNotEmpty).toList();
}

/// 把粘贴的审稿意见拆成一条条：先按审稿人标题（Reviewer #1、Referee 2、审稿人一……）分开，
/// 再按分组标题（Major comments、主要问题……），最后按编号、行号（Line 45:）、项目符号或空行分条。
/// 第一个审稿人标题之前的文字算编辑的；全文没有审稿人标题时都算 [defaultReviewer]。
List<ReviewComment> splitReviewComments(String text, {String defaultReviewer = ''}) {
  final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final chinese = _mostlyChinese(text);
  final hasHeader = lines.any((l) => reviewerHeader(l) != null);
  final fallback = defaultReviewer.isNotEmpty ? defaultReviewer : (chinese ? '审稿人1' : 'Reviewer 1');
  var reviewer = hasHeader ? (chinese ? '编辑' : 'Editor') : fallback;
  var group = '';
  var cur = <String>[];
  var autoNo = 0;
  final usedNumbers = <String>{};
  final out = <ReviewComment>[];
  void flush() {
    if (cur.any((l) => l.trim().isNotEmpty)) {
      for (final t in _splitItems(cur)) {
        out.add(ReviewComment(reviewer, t, group: group));
      }
    }
    cur = [];
  }

  for (final raw in lines) {
    if (_noise.hasMatch(raw.replaceAll(_decoration, ''))) continue;
    final h = reviewerHeader(raw);
    if (h != null) {
      flush();
      group = '';
      final reviewerKind = h.kind == 'Reviewer' || h.kind == '审稿人';
      var no = h.number;
      if (no == null && reviewerKind) {
        // 没写编号的审稿人依次编号（跳过已经用过的号）
        do {
          autoNo++;
        } while (usedNumbers.contains('$autoNo'));
        no = '$autoNo';
      }
      if (no != null) usedNumbers.add(no);
      reviewer = no == null ? h.kind : (h.kind == '审稿人' ? '审稿人$no' : '${h.kind} $no');
      if (h.rest.isNotEmpty) cur.add(h.rest);
      continue;
    }
    final g = reviewGroupHeader(raw);
    if (g != null) {
      flush();
      group = g;
      continue;
    }
    cur.add(raw);
  }
  flush();
  return out;
}

/// 大模型拆分的结果（JSON：{"items":[{"reviewer":"Reviewer 1","group":"Major comments","text":"…"}]}）。
List<ReviewComment> parseReviewJson(Object? json) {
  final items = json is Map ? asList(json['items']) : (json is List ? json : const []);
  return [
    for (final i in items)
      if (i is Map && asStr(i['text']).trim().isNotEmpty)
        ReviewComment(
          asStr(i['reviewer']).trim().isEmpty ? 'Reviewer 1' : asStr(i['reviewer']).trim(),
          asStr(i['text']).trim(),
          group: asStr(i['group']).trim(),
        ),
  ];
}

// ───────────────────────── 存取 ─────────────────────────

/// 编号前缀：Reviewer 2、审稿人2 用 2，编辑用 E（副主编 AE），都没有就按出现顺序。
String reviewerPrefix(String reviewer, int index) {
  final r = reviewer.trim();
  final m = RegExp(r'(\d+)$').firstMatch(r);
  if (m != null) return m.group(1)!;
  if (RegExp(r'associate\s+editor|副主编', caseSensitive: false).hasMatch(r)) return 'AE';
  if (RegExp(r'editor|编辑|主编', caseSensitive: false).hasMatch(r)) return 'E';
  return '$index';
}

/// 回复页上的一条：审稿意见、当前回复、编号（审稿人编号.条目序号，例如 2.3、E.1）。
class ReviewItem {
  ReviewItem(this.comment, this.response, this.key, this.prefix, this.no);

  final Entry comment;

  /// 最近的一条答案（回复正文 + 修改说明）。
  final Entry? response;
  final ReviewKey key;

  /// 审稿人编号（reviewerPrefix）。
  final String prefix;
  final int no;

  String get label => '$prefix.$no';
  String get status => comment.status;
  String get statusLabel => reviewStatusLabels[comment.status] ?? comment.statusText;
  String get responseText => response?.body ?? '';
  String get changes => response?.rationale ?? '';
  bool get finished => comment.status == 'resolved';
  bool get skipped => comment.status == 'dropped';
}

/// 一篇论文的审稿意见和回复。
class Rebuttal {
  Rebuttal(this.notes, this.projectId);

  final Notes notes;
  final String projectId;

  Repo get _repo => notes.repo;

  List<Entry> _comments() => [
    for (final e in _repo.entries(
      EntryFilter(kinds: const {Kind.question}, projectIds: {projectId}, includeSubprojects: false, limit: 100000),
    ))
      if (e.origin == reviewOrigin) e,
  ];

  /// 有哪些轮次（从 1 开始，升序）。
  List<int> rounds() => ({for (final e in _comments()) ReviewKey.parse(e.section).round}.toList()..sort());

  int get latestRound => rounds().lastOrNull ?? 1;

  /// 某一轮（不给就是全部）的意见，按审稿人出现顺序和原文顺序，编号 审稿人序号.条目序号。
  List<ReviewItem> items({int? round}) {
    final list = _comments()
        .map((e) => (e, ReviewKey.parse(e.section)))
        .where((x) => round == null || x.$2.round == round)
        .toList()
      ..sort((a, b) {
        final r = a.$2.round.compareTo(b.$2.round);
        if (r != 0) return r;
        final s = a.$1.sort.compareTo(b.$1.sort);
        return s != 0 ? s : a.$1.created.compareTo(b.$1.created);
      });
    final prefixes = <String, String>{};
    final counts = <String, int>{};
    final out = <ReviewItem>[];
    for (final (e, k) in list) {
      final rk = '${k.round}|${k.reviewer}';
      final prefix = prefixes.putIfAbsent(
        rk,
        () => reviewerPrefix(k.reviewer, prefixes.keys.where((x) => x.startsWith('${k.round}|')).length + 1),
      );
      final n = counts[rk] = (counts[rk] ?? 0) + 1;
      final answers = _repo.answersOf(e.id);
      out.add(ReviewItem(e, answers.lastOrNull, k, prefix, n));
    }
    return out;
  }

  /// 进度：（总数、已定稿、已起草、待回复）——不单独回复的不算。
  ({int total, int done, int drafted, int open}) progress({int? round}) {
    final list = items(round: round).where((x) => !x.skipped).toList();
    return (
      total: list.length,
      done: list.where((x) => x.status == 'resolved').length,
      drafted: list.where((x) => x.status == 'asked').length,
      open: list.where((x) => x.status == 'open').length,
    );
  }

  /// 存入拆好的意见，返回新记录的 ID。
  List<String> importComments(List<ReviewComment> list, {required int round}) {
    final ids = <String>[];
    final base = notes.store.clock.nowMs().toDouble();
    notes.store.db.tx(() {
      for (final (i, c) in list.indexed) {
        if (c.text.trim().isEmpty) continue;
        ids.add(
          notes.addEntry(
            kind: Kind.question,
            body: c.text.trim(),
            section: ReviewKey(round, c.reviewer.trim(), c.group.trim()).encode(),
            projects: {projectId},
            tags: reviewTag,
            filed: true,
            origin: reviewOrigin,
            extra: {'sort': base + i},
          ),
        );
      }
    });
    return ids;
  }

  /// 写回复和修改说明（null 表示不改）。第一次写会新建答案，意见从“待回复”变成“已起草”；
  /// 两样都清空时删掉答案、退回待回复。
  void setResponse(String commentId, {String? response, String? changes}) {
    final c = _repo.entry(commentId);
    if (c == null || c.deleted) return;
    final a = _repo.answersOf(commentId).lastOrNull;
    final body = (response ?? a?.body ?? '').trim();
    final ch = (changes ?? a?.rationale ?? '').trim();
    notes.store.db.tx(() {
      if (a == null) {
        if (body.isEmpty && ch.isEmpty) return;
        notes.addEntry(
          kind: Kind.answer,
          body: body,
          rationale: ch,
          parent: commentId,
          filed: true,
          origin: reviewOrigin,
        );
      } else if (body.isEmpty && ch.isEmpty) {
        notes.deleteEntry(a.id);
        if (c.status != 'dropped') notes.setStatus(commentId, 'open');
        return;
      } else {
        if (body != a.body.trim()) notes.updateBody(a.id, body);
        if (ch != a.rationale.trim()) notes.updateEntry(a.id, {'rationale': ch});
      }
      if (c.status == 'open') notes.setStatus(commentId, 'asked');
    });
  }

  /// 定稿、退回起草、不单独回复。
  void setStatus(String commentId, String status) => notes.setStatus(commentId, status);

  /// 为这条意见加一项修改任务（行动，关联这篇论文，并链接到意见）。
  String addTask(String commentId, String body, {String due = ''}) =>
      notes.derive(commentId, Kind.action, body, due: due);

  /// 这条意见转出的修改任务。
  List<Entry> tasksOf(String commentId) => [
    for (final e in _repo.followUps(commentId))
      if (e.kind == Kind.action) e,
  ];

  // ───────────────────────── 回复信 ─────────────────────────

  _LetterText _texts(bool zh) => zh ? _zh : _en;

  /// 回复信（Markdown）：按审稿人、分组列出每条意见、回复和修改。不单独回复的不列。
  String letterMarkdown({int? round, bool chinese = false}) {
    final t = _texts(chinese);
    final p = _repo.project(projectId);
    final b = StringBuffer('# ${t.title}\n\n');
    if (p != null) b.writeln('**${p.name}**\n');
    final r = round ?? latestRound;
    if (r > 1) b.writeln('${t.round(r)}\n');
    b.writeln('${t.opening}\n');
    String? lastReviewer;
    String? lastGroup;
    for (final x in items(round: r)) {
      if (x.skipped) continue;
      if (x.key.reviewer != lastReviewer) {
        b.writeln('## ${t.reviewer(x)}\n');
        lastReviewer = x.key.reviewer;
        lastGroup = null;
      }
      if (x.key.group.isNotEmpty && x.key.group != lastGroup) {
        b.writeln('### ${x.key.group}\n');
      }
      lastGroup = x.key.group;
      b.writeln('**${t.comment} ${x.label}**\n');
      b.writeln('${x.comment.body.trim().split('\n').map((l) => l.isEmpty ? '>' : '> $l').join('\n')}\n');
      b.writeln('**${t.response} ${x.label}**\n');
      b.writeln('${x.responseText.trim().isEmpty ? t.pending : x.responseText.trim()}\n');
      if (x.changes.trim().isNotEmpty) b.writeln('*${t.changes}*\n\n${x.changes.trim()}\n');
    }
    return b.toString();
  }

  /// 回复信（Word）：意见用深蓝色，回复正常字，修改说明用小一号灰字。
  Uint8List letterDocx({int? round, bool chinese = false}) {
    final t = _texts(chinese);
    final p = _repo.project(projectId);
    final r = round ?? latestRound;
    final blocks = <DocBlock>[
      DocHeading(t.title, level: 0),
      if (p != null) DocPara(p.name, bold: true),
      if (r > 1) DocPara(t.round(r), small: true, color: '666666'),
      DocPara(t.opening),
    ];
    String? lastReviewer;
    String? lastGroup;
    for (final x in items(round: r)) {
      if (x.skipped) continue;
      if (x.key.reviewer != lastReviewer) {
        blocks.add(DocHeading(t.reviewer(x)));
        lastReviewer = x.key.reviewer;
        lastGroup = null;
      }
      if (x.key.group.isNotEmpty && x.key.group != lastGroup) blocks.add(DocHeading(x.key.group, level: 2));
      lastGroup = x.key.group;
      blocks
        ..add(DocPara('${t.comment} ${x.label}', bold: true, color: '1F4E79'))
        ..add(DocPara(x.comment.body.trim(), color: '1F4E79'))
        ..add(DocPara('${t.response} ${x.label}', bold: true))
        ..add(DocPara(x.responseText.trim().isEmpty ? t.pending : x.responseText.trim()));
      if (x.changes.trim().isNotEmpty) {
        blocks
          ..add(DocPara(t.changes, bold: true, small: true, color: '555555'))
          ..add(DocPara(x.changes.trim(), small: true, color: '555555'));
      }
    }
    return buildDocx(blocks, title: '${t.title} ${p?.name ?? ''}'.trim());
  }
}

class _LetterText {
  const _LetterText({
    required this.title,
    required this.opening,
    required this.comment,
    required this.response,
    required this.changes,
    required this.pending,
    required this.roundWord,
    required this.chinese,
  });

  final String title;
  final String opening;
  final String comment;
  final String response;
  final String changes;
  final String pending;
  final String roundWord;
  final bool chinese;

  String round(int r) => chinese ? '第 $r 轮修改' : '$roundWord $r';

  String reviewer(ReviewItem x) {
    final name = x.key.reviewer.trim();
    if (name.isNotEmpty) return name;
    return chinese ? '审稿人${x.prefix}' : 'Reviewer ${x.prefix}';
  }
}

const _en = _LetterText(
  title: 'Response to Reviewers',
  opening:
      'We thank the editor and the reviewers for their careful reading and constructive comments. '
      'We have revised the manuscript accordingly. Each comment is followed below by our response and the corresponding changes in the manuscript.',
  comment: 'Comment',
  response: 'Response',
  changes: 'Changes in the manuscript',
  pending: '[Response pending]',
  roundWord: 'Revision round',
  chinese: false,
);

const _zh = _LetterText(
  title: '审稿意见回复',
  opening: '感谢编辑和各位审稿专家的细致审阅和宝贵意见。我们据此逐条修改了稿件，下面依次列出每条意见、我们的回复和稿件中相应的修改。',
  comment: '意见',
  response: '回复',
  changes: '稿件修改',
  pending: '【待回复】',
  roundWord: '',
  chinese: true,
);

/// 意见主要是中文（回复信、AI 回复用中文）。
bool reviewIsChinese(String s) => _mostlyChinese(s);

/// 某篇论文还没定稿的审稿意见数（稿件看板、课题页提示用）。
int openReviewCount(Repo repo, String projectId) => [
  for (final e in repo.entries(
    EntryFilter(kinds: const {Kind.question}, projectIds: {projectId}, includeSubprojects: false, onlyOpen: true, limit: 100000),
  ))
    if (e.origin == reviewOrigin) e,
].length;
