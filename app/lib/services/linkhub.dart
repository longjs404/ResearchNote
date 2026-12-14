import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/model.dart';
import '../core/notes.dart';
import '../core/papers.dart';
import '../core/repo.dart';
import '../core/util.dart';
import 'settings.dart';

/// 和 LitDesk、HydroSpeak、ReviewMe、InterviewMate 联动：同一台电脑上通过联动目录交换 JSON，再用链接互相打开。
/// 协议见 docs/LINKAGE.md。ResearchNote 一侧：
/// - 写 researchnote/papers.json（文献讨论记录，LitDesk 对比表的“组会讨论”一栏读它）和每月活动记录（ReviewMe 复盘汇总）；
/// - 读 inbox/researchnote：LitDesk 的笔记和对比结论、要问的问题、行动、InterviewMate 的同传记录；
/// - 发条目给别的软件：好句子进 HydroSpeak 句子本，行动、决定、会议纪要和日志进 ReviewMe；
/// - 读 litdesk/library.json、litdesk/comparisons.json（文献页显示 LitDesk 状态和对比）、reviewme/plan.json（首页本周重点）；
/// - 处理 researchnote://paper、meeting、entry、search 链接。
const linkAppId = 'researchnote';
const researchNoteAccepts = ['note', 'comparison', 'question', 'action', 'transcript'];

/// 联动目录里各软件的名字。
const linkAppNames = {
  'litdesk': 'LitDesk',
  'hydrospeak': 'HydroSpeak',
  'reviewme': 'ReviewMe',
  'interviewmate': 'InterviewMate',
  'researchnote': 'ResearchNote',
};

/// 别人发来的条目用的来源（origin），导出讨论记录时不再发回去。
const linkOrigins = {'litdesk', 'hydrospeak', 'reviewme', 'interviewmate', 'linkhub'};

String defaultLinkHubDir() {
  final env = Platform.environment;
  final home = env['USERPROFILE'] ?? env['HOME'] ?? Directory.systemTemp.path;
  return p.join(home, 'Documents', 'LinkHub');
}

/// 带时区的本地时间：2026-12-11T12:06:00+08:00。
String isoLocal(DateTime t) {
  final d = t.toLocal();
  final off = d.timeZoneOffset;
  final m = off.inMinutes.abs();
  return '${fmtDate(d)}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}${off.isNegative ? '-' : '+'}${two(m ~/ 60)}:${two(m % 60)}';
}

String _cleanDoi(String doi) => normalizeDoiLoose(doi);

/// 标题规整：小写，只留字母、数字和汉字。
String titleKey(String t) => t.toLowerCase().replaceAll(RegExp(r'[^a-z0-9一-鿿]+'), '');

/// researchnote:// 链接。
String entryLink(String id) => 'researchnote://entry?id=${Uri.encodeQueryComponent(id)}';

String meetingLink(String id) => 'researchnote://meeting?id=${Uri.encodeQueryComponent(id)}';

/// 用 InterviewMate 同传这场会：会议模式，记录名用会议标题，结束后逐句记录发回这场会议（协议第 9 节）。
String interviewMateStartLink(Meeting m) =>
    'interviewmate://start?mode=meeting&title=${Uri.encodeComponent(m.displayTitle)}&meeting=${Uri.encodeComponent(m.id)}';

/// 文字里的别的软件的链接（litdesk://、reviewme://、hydrospeak://、interviewmate://）。
final _appLinkRe = RegExp(r'\b(litdesk|reviewme|hydrospeak|interviewmate)://[^\s)）\]】>"，。；]+', caseSensitive: false);

List<String> appLinksIn(String text) => [for (final m in _appLinkRe.allMatches(text)) m.group(0)!];

/// 链接是哪个软件的名字。
String appOfLink(String link) => linkAppNames[Uri.tryParse(link)?.scheme.toLowerCase() ?? ''] ?? '';

/// 一段文字主要是英文（拉丁字母比汉字多，且至少有三个词）。
bool isMostlyEnglish(String s) {
  final latin = RegExp(r'[A-Za-z]').allMatches(s).length;
  final cjk = RegExp(r'[一-鿿]').allMatches(s).length;
  return latin >= 12 && latin > cjk * 3 && RegExp(r'[A-Za-z]+').allMatches(s).length >= 3;
}

/// 协议第 4 节的文献引用。
class PaperRef {
  PaperRef({this.doi = '', this.enlId, this.title = '', this.firstAuthor = '', this.year, this.journal = '', this.citation = ''});

  factory PaperRef.fromJson(Map<String, dynamic> m) => PaperRef(
    doi: asStr(m['doi']),
    enlId: m['enl_id'] is int ? m['enl_id'] as int : int.tryParse(asStr(m['enl_id'])),
    title: asStr(m['title']),
    firstAuthor: asStr(m['first_author']),
    year: m['year'] is int ? m['year'] as int : int.tryParse(asStr(m['year'])),
    journal: asStr(m['journal']),
    citation: asStr(m['citation']),
  );

  factory PaperRef.of(Paper p) => PaperRef(
    doi: p.doi,
    enlId: int.tryParse(p.endnote.trim()),
    title: p.title,
    firstAuthor: p.authorList.firstOrNull ?? '',
    year: p.year > 0 ? p.year : null,
    journal: p.venue,
  );

  final String doi, title, firstAuthor, journal, citation;
  final int? enlId, year;

  Map<String, Object?> toJson() => {
    if (doi.isNotEmpty) 'doi': _cleanDoi(doi),
    'enl_id': ?enlId,
    if (title.isNotEmpty) 'title': title,
    if (firstAuthor.isNotEmpty) 'first_author': firstAuthor,
    'year': ?year,
    if (journal.isNotEmpty) 'journal': journal,
    if (citation.isNotEmpty) 'citation': citation,
  };

  /// 链接参数：doi、enl、title（协议第 9 节）。
  String query() => [
    if (doi.isNotEmpty) 'doi=${Uri.encodeQueryComponent(_cleanDoi(doi))}',
    if (enlId != null) 'enl=$enlId',
    if (title.isNotEmpty) 'title=${Uri.encodeQueryComponent(title)}',
  ].join('&');

  /// 和这篇文献是不是同一篇（协议第 4 节的规则）。
  bool matches(Paper p) {
    final d = _cleanDoi(doi);
    if (d.isNotEmpty && p.doi.isNotEmpty) return d == _cleanDoi(p.doi);
    if (enlId != null && p.endnote.trim().isNotEmpty) return '$enlId' == p.endnote.trim();
    final k = titleKey(title);
    return k.length >= 8 && k == titleKey(p.title);
  }
}

/// 按 DOI、EndNote 记录号、规整后的标题依次找 ResearchNote 里的文献。
Paper? findPaper(Notes notes, {String doi = '', int? enlId, String title = ''}) {
  final repo = notes.repo;
  final d = _cleanDoi(doi);
  if (d.isNotEmpty) {
    final hit = repo.paperByDoi(d);
    if (hit != null) return hit;
  }
  final all = repo.papers();
  if (enlId != null) {
    for (final p in all) {
      if (p.endnote.trim() == '$enlId') return p;
    }
  }
  final k = titleKey(title);
  if (k.length >= 8) {
    for (final p in all) {
      if (titleKey(p.title) == k) return p;
    }
  }
  return null;
}

/// 按名字或别名找人物（不分大小写）。
String? findPersonByName(Notes notes, String name) {
  final n = name.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
  if (n.isEmpty) return null;
  for (final p in notes.repo.persons(includeArchived: false)) {
    if (p.name.toLowerCase() == n || p.aliasList.any((a) => a.toLowerCase() == n)) return p.id;
  }
  return null;
}

/// LitDesk 文献目录里的一篇。
class LitDeskPaper {
  LitDeskPaper(this.raw);

  final Map<String, dynamic> raw;

  String get uid => asStr(raw['uid']);
  String get doi => _cleanDoi(asStr(raw['doi']));
  int? get enlId => raw['enl_id'] is int ? raw['enl_id'] as int : int.tryParse(asStr(raw['enl_id']));
  String get title => asStr(raw['title']);
  List<String> get authors => [for (final a in asList(raw['authors'])) asStr(a)].where((a) => a.isNotEmpty).toList();
  int get year => asInt(raw['year']);
  String get journal => asStr(raw['journal']);
  String get citation => asStr(raw['citation']);
  String get label => asStr(raw['label']);
  String get link => asStr(raw['link']);
  String get readnum => asStr(raw['readnum']);
  bool get read => raw['read'] == true;
  bool get hasMd => raw['has_md'] == true;
  bool get hasPdf => raw['has_pdf'] == true;

  /// 第一作者姓 + 年份。
  String get short {
    final first = authors.firstOrNull ?? '';
    final family = first.contains(',') ? first.split(',').first.trim() : first.split(' ').last;
    return [if (family.isNotEmpty) '$family${authors.length > 1 ? ' 等' : ''}', if (year > 0) '$year'].join(' ');
  }

  /// 存进 ResearchNote 文献库时的字段。
  Map<String, Object?> toPaperFields() => {
    'title': title,
    'authors': authors.join('; '),
    'year': year,
    'venue': journal,
    'doi': doi,
    'endnote': enlId == null ? '' : '$enlId',
  };

  PaperRef get ref => PaperRef(doi: doi, enlId: enlId, title: title, firstAuthor: authors.firstOrNull ?? '', year: year > 0 ? year : null, journal: journal, citation: citation);
}

class LitDeskLibrary {
  LitDeskLibrary(this.papers, this.updated, this.mtime) {
    for (final x in papers) {
      if (x.doi.isNotEmpty) _byDoi[x.doi] = x;
      if (x.enlId != null) _byEnl[x.enlId!] = x;
      final k = titleKey(x.title);
      if (k.length >= 8) _byTitle[k] = x;
    }
  }

  final List<LitDeskPaper> papers;
  final String updated;
  final DateTime mtime;
  final _byDoi = <String, LitDeskPaper>{}, _byTitle = <String, LitDeskPaper>{};
  final _byEnl = <int, LitDeskPaper>{};

  LitDeskPaper? match(Paper p) =>
      (p.doi.isEmpty ? null : _byDoi[_cleanDoi(p.doi)]) ??
      (int.tryParse(p.endnote.trim()) == null ? null : _byEnl[int.parse(p.endnote.trim())]) ??
      _byTitle[titleKey(p.title)];

  /// 按标题、作者、期刊、年份、DOI、记录号搜（空格分开的几个词都要出现）。
  List<LitDeskPaper> search(String q, {int limit = 50}) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    final out = <LitDeskPaper>[];
    for (final x in papers) {
      final hay = '${x.title} ${x.authors.join(' ')} ${x.journal} ${x.year} ${x.doi} #${x.enlId ?? ''} ${x.label}'.toLowerCase();
      if (words.every(hay.contains)) {
        out.add(x);
        if (out.length >= limit) break;
      }
    }
    return out;
  }
}

/// LitDesk 的一个对比（litdesk/comparisons.json）。
class LitDeskComparison {
  LitDeskComparison(this.raw);

  final Map<String, dynamic> raw;

  int get id => asInt(raw['id']);
  String get name => asStr(raw['name']);
  String get updated => asStr(raw['updated']);
  String get summary => asStr(raw['summary_md']);
  String get link => asStr(raw['link']).isNotEmpty ? asStr(raw['link']) : 'litdesk://compare?id=$id';
  List<PaperRef> get refs => [for (final r in asList(raw['papers'])) if (r is Map) PaperRef.fromJson(asMap(r))];
}

/// ReviewMe 的本周计划（reviewme/plan.json）。
class ReviewMePlan {
  ReviewMePlan(this.raw);

  final Map<String, dynamic> raw;

  String get today => asStr(raw['today']);
  Map<String, dynamic> get week => asMap(raw['week']);
  String get weekPeriod => asStr(week['period']);
  int get weekDone => asInt(week['done']);
  int get weekTotal => asInt(week['total']);
  List<Map<String, dynamic>> get weekItems => [for (final x in asList(week['items'])) if (x is Map) asMap(x)];
  List<Map<String, dynamic>> get goals => [for (final x in asList(raw['goals'])) if (x is Map) asMap(x)];
  List<Map<String, dynamic>> get habits => [for (final x in asList(raw['habits'])) if (x is Map) asMap(x)];

  /// 今天要做、还没做完的。
  List<Map<String, dynamic>> get todayOpen => weekItems.where((x) => x['today'] == true && x['done'] != true).toList();

  /// 本周还没做完的。
  List<Map<String, dynamic>> get weekOpen => weekItems.where((x) => x['done'] != true).toList();

  bool get isEmpty => weekItems.isEmpty && goals.isEmpty && habits.isEmpty;
}

/// 链接要打开的东西：paper、meeting、entry（id 是记录 ID）、search（id 是搜索词）。
typedef LinkTarget = ({String kind, String id});

class LinkHubService extends ChangeNotifier {
  LinkHubService({required this.settings, required this.notes, this.appVersion = ''});

  final LocalSettings settings;
  final Notes notes;
  String appVersion;

  /// 收到链接后要打开的文献或会议（外壳页面监听）。
  final _opens = StreamController<LinkTarget>.broadcast();
  Stream<LinkTarget> get opens => _opens.stream;

  Timer? _timer, _debounce;
  bool _dirty = true;
  String _lastPapers = '';
  final _lastActivity = <String, String>{};
  LitDeskLibrary? _library;
  (DateTime, List<LitDeskComparison>)? _comparisons;
  (DateTime, ReviewMePlan?)? _plan;
  (DateTime, Map<String, Map<String, dynamic>>)? _apps;
  String _lastRegister = '';
  DateTime? _registeredAt;
  String lastError = '';
  DateTime? lastWrite;
  int imported = 0;

  /// 这次运行发出去的条数。
  int sent = 0;

  bool get enabled => settings.get<bool>('linkage_enabled', Platform.isWindows);
  set enabled(bool v) {
    settings.set('linkage_enabled', v);
    if (v) start();
    notifyListeners();
  }

  String get dir {
    final d = settings.get<String>('linkage_dir', '').trim();
    return d.isEmpty ? defaultLinkHubDir() : d;
  }

  set dir(String v) {
    settings.set('linkage_dir', v.trim());
    _lastPapers = '';
    _lastActivity.clear();
    _library = null;
    _comparisons = null;
    _plan = null;
    _apps = null;
    _lastRegister = '';
    _dirty = true;
    tick();
  }

  // ───────────────────────── 文件 ─────────────────────────

  String _path(String rel) => p.joinAll([dir, ...rel.split('/')]);

  /// 先写 .tmp 再改名（协议第 1 节）。
  void writeJson(String rel, Object data) {
    final f = File(_path(rel));
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
    if (f.existsSync()) f.deleteSync();
    tmp.renameSync(f.path);
  }

  Map<String, dynamic>? readJson(String rel) {
    final f = File(_path(rel));
    if (!f.existsSync()) return null;
    try {
      var s = f.readAsStringSync();
      if (s.startsWith('﻿')) s = s.substring(1);
      return asMap(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  DateTime? _mtime(String rel) {
    try {
      final f = File(_path(rel));
      return f.existsSync() ? f.lastModifiedSync() : null;
    } catch (_) {
      return null;
    }
  }

  // ───────────────────────── 登记 ─────────────────────────

  /// 登记自己（apps/researchnote.json）。内容没变时一小时才刷新一次时间，不每分钟重写。
  void register({bool force = false}) {
    final body = {
      'format': 'linkhub-app',
      'version': 1,
      'app': linkAppId,
      'name': 'ResearchNote',
      'app_version': appVersion,
      'scheme': 'researchnote',
      'accepts': researchNoteAccepts,
    };
    final key = jsonEncode(body);
    final now = DateTime.now();
    final fresh = _registeredAt != null && now.difference(_registeredAt!) < const Duration(hours: 1);
    if (!force && key == _lastRegister && fresh && File(_path('apps/$linkAppId.json')).existsSync()) return;
    writeJson('apps/$linkAppId.json', {...body, 'updated': isoLocal(now)});
    _lastRegister = key;
    _registeredAt = now;
  }

  /// 已登记的软件（apps/*.json）。按文件夹的修改时间缓存，界面上频繁调用也不每次读盘。
  Map<String, Map<String, dynamic>> apps() {
    final d = Directory(_path('apps'));
    if (!d.existsSync()) return {};
    DateTime stamp;
    try {
      stamp = d.statSync().modified;
    } catch (_) {
      stamp = DateTime.now();
    }
    final cached = _apps;
    if (cached != null && cached.$1 == stamp) return cached.$2;
    final out = <String, Map<String, dynamic>>{};
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      final m = readJson('apps/${p.basename(f.path)}');
      if (m != null && m['format'] == 'linkhub-app') out[asStr(m['app'])] = m;
    }
    _apps = (stamp, out);
    return out;
  }

  bool hasApp(String app) => enabled && apps().containsKey(app);

  /// 那个软件登记过、并且收这种条目（决定显示哪些“发送到…”）。
  bool canSend(String app, String kind) {
    if (!enabled) return false;
    final a = apps()[app];
    return a != null && asList(a['accepts']).map(asStr).contains(kind);
  }

  // ───────────────────────── 发给别的软件 ─────────────────────────

  static final _rand = Random.secure();

  /// 发一条给别的软件（写到联动目录的 inbox 里对方的文件夹），返回文件路径。
  /// [id] 不给就随机；同一份资料要让对方覆盖旧的（例如 InterviewMate 知识库）时给固定的 id。
  String send({
    required String to,
    required String kind,
    required String title,
    String text = '',
    List<PaperRef> refs = const [],
    String link = '',
    Map<String, Object?> extra = const {},
    String? id,
    DateTime? now,
  }) {
    final t = (now ?? DateTime.now()).toLocal();
    const hex = '0123456789abcdef';
    final rand = List.generate(12, (_) => hex[_rand.nextInt(16)]).join();
    final stamp = '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
    final rel = 'inbox/$to/$stamp-$linkAppId-${rand.substring(0, 6)}.json';
    writeJson(rel, {
      'format': 'linkhub-item',
      'version': 1,
      'id': id ?? rand,
      'from': linkAppId,
      'to': to,
      'created': isoLocal(t),
      'kind': kind,
      'title': title,
      'text': text,
      'refs': [for (final r in refs) r.toJson()],
      'link': link,
      'extra': extra,
    });
    sent++;
    notifyListeners();
    return _path(rel);
  }

  List<PaperRef> _refsOf(String entryId) => [
    for (final id in notes.repo.entryPapers(entryId))
      if (notes.repo.paper(id) case final Paper x) PaperRef.of(x),
  ];

  /// 记录的出处：会议名（日期）· 课题。
  String sourceOf(Entry e) {
    final repo = notes.repo;
    final m = e.meeting.isEmpty ? null : repo.meeting(e.meeting);
    final projects = [for (final id in repo.entryProjects(e.id)) ?repo.project(id)?.name];
    return [
      if (m != null) '${m.displayTitle}（${fmtDate(m.startTime)}）' else fmtDate(e.createdTime),
      if (projects.isNotEmpty) projects.join('、'),
    ].join(' · ');
  }

  /// 这条记录能发给 HydroSpeak 的英文句子：有英文版用英文版，正文本身是英文就用正文。
  String englishOf(Entry e) => e.en.trim().isNotEmpty ? e.en.trim() : (isMostlyEnglish(e.body) ? e.body.trim() : '');

  /// 好句子进 HydroSpeak 句子本：英文是原句，中文作译文。
  String sendSentence({
    required String english,
    String chinese = '',
    String section = '',
    String note = '',
    List<PaperRef> refs = const [],
    String link = '',
  }) => send(
    to: 'hydrospeak',
    kind: 'sentence',
    title: firstLine(english, max: 60),
    text: english.trim(),
    refs: refs,
    link: link,
    extra: {'translation': chinese.trim(), 'section': section, 'note': note},
  );

  String sendEntrySentence(Entry e) {
    final en = englishOf(e);
    return sendSentence(
      english: en,
      chinese: e.en.trim().isNotEmpty ? e.body : '',
      section: sourceOf(e),
      note: e.speaker.isEmpty ? '' : (notes.repo.person(e.speaker)?.name ?? ''),
      refs: _refsOf(e.id),
      link: entryLink(e.id),
    );
  }

  /// 一项行动进 ReviewMe 的计划（ReviewMe 收件箱里确认后加入）。period 取 day、week、month。
  String sendTask(Entry e, {String period = 'week'}) {
    final title = firstLine(e.body, max: 80);
    final text = [
      if (e.body.trim() != title) e.body.trim(),
      '来自 ResearchNote：${sourceOf(e)}',
    ].join('\n\n');
    return send(
      to: 'reviewme',
      kind: 'task',
      title: title,
      text: text,
      refs: _refsOf(e.id),
      link: entryLink(e.id),
      extra: {'due': e.due, 'period': period, 'goal': ''},
    );
  }

  /// 一个决定进 ReviewMe 的决定日志：text 写理由，到 [reviewDate] 回看。
  String sendDecision(Entry e, {double confidence = 0.7, String reviewDate = ''}) => send(
    to: 'reviewme',
    kind: 'decision',
    title: firstLine(e.body, max: 80),
    text: [
      if (e.rationale.trim().isNotEmpty) e.rationale.trim() else e.body.trim(),
      '来自 ResearchNote：${sourceOf(e)}',
    ].join('\n\n'),
    refs: _refsOf(e.id),
    link: entryLink(e.id),
    extra: {'confidence': confidence, 'review_date': reviewDate},
  );

  /// 记入 ReviewMe 某天（或某期）的复盘。
  String sendReviewNote({required String title, required String text, required DateTime date, String period = 'day', String link = '', List<PaperRef> refs = const []}) =>
      send(to: 'reviewme', kind: 'review_note', title: title, text: text, refs: refs, link: link, extra: {'date': fmtDate(date), 'period': period});

  /// 会前背景：会议、参会人、课题、要谈的问题（有英文版的带上）、这些课题最近的决定。
  /// 发给 InterviewMate 的知识库，同传时 AI 回答和表达助手参考；设了不发给 AI 的记录、人物、课题不写。
  String meetingBrief(Meeting m) {
    final repo = notes.repo;
    final people = [
      for (final id in repo.attendees(m.id))
        if (repo.person(id) case final Person x when !x.noai && !x.isMe) x.name,
    ];
    final projectIds = repo.meetingProjects(m.id);
    final projects = [
      for (final id in projectIds)
        if (repo.project(id) case final Project x when !x.noai) x.name,
    ];
    final agenda = notes.aiFilter([
      for (final id in repo.agenda(m.id))
        if (repo.entry(id) case final Entry e when !e.deleted) e,
    ]);
    final decisions = projectIds.isEmpty
        ? const <Entry>[]
        : notes.aiFilter(
            repo.entries(EntryFilter(kinds: const {Kind.decision}, projectIds: projectIds.toSet(), limit: 8)),
          );
    final b = StringBuffer('# ${m.displayTitle}\n\n');
    b.writeln('- 时间：${fmtDateTime(m.startTime)}');
    if (m.mtype.isNotEmpty) b.writeln('- 类型：${m.mtype}');
    if (people.isNotEmpty) b.writeln('- 参会人：${people.join('、')}');
    if (projects.isNotEmpty) b.writeln('- 课题：${projects.join('、')}');
    if (agenda.isNotEmpty) {
      b.writeln('\n## 要谈的事\n');
      for (final (i, e) in agenda.indexed) {
        b.writeln('${i + 1}. ${e.body.trim().replaceAll('\n', ' ')}');
        if (e.en.trim().isNotEmpty) b.writeln('   ${e.en.trim().replaceAll('\n', ' ')}');
      }
    }
    if (decisions.isNotEmpty) {
      b.writeln('\n## 课题里最近的决定\n');
      for (final e in decisions) {
        final why = e.rationale.trim().isEmpty ? '' : '（${clipText(e.rationale, 120)}）';
        b.writeln('- ${fmtDate(e.createdTime)} ${e.body.trim().replaceAll('\n', ' ')}$why');
      }
    }
    return b.toString();
  }

  /// 会前背景发到 InterviewMate 知识库；同一场会 id 固定，再发一次覆盖旧的。
  String sendMeetingBrief(Meeting m) => send(
    to: 'interviewmate',
    kind: 'note',
    id: 'researchnote-meeting-${m.id}',
    title: '会前背景：${m.displayTitle}',
    text: meetingBrief(m),
    link: meetingLink(m.id),
    extra: {'meeting': m.id},
  );

  /// 会议纪要（不经过大模型）：摘要、决定、行动、没解决的问题。
  String meetingDigest(Meeting m) {
    final repo = notes.repo;
    String name(String id) => repo.person(id)?.name ?? '';
    final entries = repo.entriesOfMeeting(m.id);
    final att = repo.attendees(m.id).map(name).where((s) => s.isNotEmpty).toList();
    final minutes = m.ends > m.start && m.start > 0 ? ((m.ends - m.start) / 60000).round() : 0;
    final b = StringBuffer('${m.mtype.isEmpty ? '会议' : m.mtype}，${fmtDateTime(m.startTime)}${minutes > 0 ? '，$minutes 分钟' : ''}');
    if (att.isNotEmpty) b.write('，参会：${att.join('、')}');
    b.writeln();
    if (m.summary.trim().isNotEmpty) b.writeln('\n${m.summary.trim()}');
    void part(String title, Iterable<String> lines) {
      final list = lines.toList();
      if (list.isEmpty) return;
      b.writeln('\n$title：');
      for (final l in list) {
        b.writeln('- $l');
      }
    }

    part('决定', [
      for (final e in entries.where((e) => e.kind == Kind.decision))
        '${firstLine(e.body, max: 120)}${e.rationale.trim().isEmpty ? '' : '（理由：${firstLine(e.rationale, max: 80)}）'}',
    ]);
    part('行动', [
      for (final e in entries.where((e) => e.kind == Kind.action))
        '${firstLine(e.body, max: 120)}${[if (e.owner.isNotEmpty) name(e.owner), if (e.due.isNotEmpty) '${e.due} 截止'].where((s) => s.isNotEmpty).map((s) => '（$s）').join()}',
    ]);
    part('没解决的问题', [
      for (final e in entries.where((e) => e.kind == Kind.question && e.open)) firstLine(e.body, max: 120),
    ]);
    if (m.summary.trim().isEmpty) {
      part('要点', [
        for (final e in entries.where((e) => e.kind == Kind.note || e.kind == Kind.milestone).take(8)) firstLine(e.body, max: 120),
      ]);
    }
    return b.toString().trim();
  }

  String sendMeetingReview(Meeting m) => sendReviewNote(
    title: m.displayTitle,
    text: meetingDigest(m),
    date: m.startTime,
    link: meetingLink(m.id),
    refs: [
      for (final id in notes.repo.entriesOfMeeting(m.id).expand((e) => notes.repo.entryPapers(e.id)).toSet())
        if (notes.repo.paper(id) case final Paper x) PaperRef.of(x),
    ],
  );

  // ───────────────────────── 文献讨论记录 ─────────────────────────

  /// 有变化时重写 researchnote/papers.json，返回是否写了。
  bool exportPapers({bool force = false}) {
    final text = litDeskExport(notes);
    final body = text.replaceFirst(RegExp(r'"exported": "[^"]*",?\s*'), '');
    if (!force && body == _lastPapers && File(_path('researchnote/papers.json')).existsSync()) return false;
    final f = File(_path('researchnote/papers.json'));
    f.parent.createSync(recursive: true);
    final tmp = File('${f.path}.tmp')..writeAsStringSync(text);
    if (f.existsSync()) f.deleteSync();
    tmp.renameSync(f.path);
    _lastPapers = body;
    return true;
  }

  // ───────────────────────── 活动记录 ─────────────────────────

  /// 某月的活动：会议、文献讨论、完成的事项、科研日志、得到解答的问题（协议第 7 节）。按 id 去重，同一条重写不会重复。
  Map<String, List<Map<String, Object?>>> activityOf(DateTime month) {
    final repo = notes.repo;
    final from = DateTime(month.year, month.month), to = DateTime(month.year, month.month + 1);
    final days = <String, List<Map<String, Object?>>>{};
    void add(DateTime t, Map<String, Object?> item) => days.putIfAbsent(fmtDate(t), () => []).add({'time': isoLocal(t), ...item});
    for (final m in repo.meetings(from: from, to: to, limit: 2000)) {
      if (m.planned) continue;
      final t = m.startTime;
      if (t.isBefore(from) || !t.isBefore(to)) continue;
      add(t, {
        'id': 'meeting-${m.id}',
        'kind': 'meeting',
        'title': m.displayTitle,
        'detail': m.mtype,
        'minutes': m.ends > m.start && m.start > 0 ? ((m.ends - m.start) / 60000).round() : null,
        'count': 1,
        'link': meetingLink(m.id),
      });
    }
    for (final e in repo.entriesBetween(from, to)) {
      if (linkOrigins.contains(e.origin) || e.origin == 'daily') continue;
      final papers = [for (final id in repo.entryPapers(e.id)) ?repo.paper(id)];
      if (papers.isEmpty) continue;
      add(e.createdTime, {
        'id': 'discussion-${e.id}',
        'kind': 'discussion',
        'title': papers.map((x) => x.short).join('、'),
        'detail': clipText(e.body, 120),
        'count': 1,
        'refs': [for (final x in papers) PaperRef.of(x).toJson()],
        'link': 'researchnote://paper?${PaperRef.of(papers.first).query()}',
      });
    }
    for (final e in repo.completedBetween(from, to)) {
      if (e.kind == Kind.question && e.origin == 'review') continue; // 审稿意见逐条定稿，不一条条报给复盘
      if (e.kind == Kind.question) {
        final answers = repo.answersOf(e.id);
        add(fromMs(e.resolvedAt), {
          'id': 'answer-${e.id}',
          'kind': 'question_resolved',
          'title': clipText(e.body, 80),
          'detail': answers.isEmpty ? '' : clipText(answers.last.body, 160),
          'count': 1,
          'link': entryLink(e.id),
        });
        continue;
      }
      if (e.kind != Kind.action && e.kind != Kind.milestone) continue;
      add(fromMs(e.doneAt), {
        'id': 'todo-${e.id}',
        'kind': 'todo_done',
        'title': clipText(e.body, 80),
        'detail': e.kind.label,
        'count': 1,
        'link': entryLink(e.id),
      });
    }
    for (final e in repo.dailyNotes(limit: 400)) {
      final day = parseDay(e.id.replaceFirst('day-', ''));
      if (day == null || day.isBefore(from) || !day.isBefore(to) || e.body.trim().isEmpty) continue;
      final t = sameDay(e.createdTime, day) ? e.createdTime : DateTime(day.year, day.month, day.day, 21);
      add(t, {
        'id': 'daily-${fmtDate(day)}',
        'kind': 'daily_log',
        'title': firstLine(e.body, max: 60),
        'detail': clipText(e.body, 200),
        'count': 1,
        'link': entryLink(e.id),
      });
    }
    for (final list in days.values) {
      list.sort((a, b) => asStr(a['time']).compareTo(asStr(b['time'])));
    }
    return days;
  }

  /// 重写本月（每月头几天也重写上个月）的活动文件，内容没变就不写。
  int writeActivity({DateTime? now}) {
    final t = now ?? DateTime.now();
    final months = [DateTime(t.year, t.month), if (t.day <= 3) DateTime(t.year, t.month - 1)];
    var n = 0;
    for (final m in months) {
      final key = '${m.year}-${two(m.month)}';
      final days = activityOf(m);
      final body = jsonEncode(days);
      final rel = 'activity/$linkAppId/$key.json';
      if (_lastActivity[key] == body && File(_path(rel)).existsSync()) continue;
      if (days.isEmpty && !File(_path(rel)).existsSync()) {
        _lastActivity[key] = body;
        continue;
      }
      writeJson(rel, {'format': 'linkhub-activity', 'version': 1, 'app': linkAppId, 'month': key, 'updated': isoLocal(t), 'days': days});
      _lastActivity[key] = body;
      n++;
    }
    return n;
  }

  // ───────────────────────── 收件箱 ─────────────────────────

  /// 导入 inbox/researchnote 里的条目；处理完移到 done/，不认识的移到 failed/。
  int importInbox() {
    final d = Directory(_path('inbox/$linkAppId'));
    if (!d.existsSync()) return 0;
    final files = d.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    var n = 0;
    for (final f in files) {
      String? error;
      try {
        var s = f.readAsStringSync();
        if (s.startsWith('﻿')) s = s.substring(1);
        final m = asMap(jsonDecode(s));
        if (m['format'] != 'linkhub-item' || m['version'] != 1) {
          error = '不认识的格式：${m['format']} ${m['version']}';
        } else if (!researchNoteAccepts.contains(asStr(m['kind']))) {
          error = 'ResearchNote 不接收 ${m['kind']}';
        } else {
          importItem(m);
          n++;
        }
      } catch (e) {
        error = '$e';
      }
      _moveAway(f, error);
    }
    _cleanDone();
    if (n > 0) {
      imported += n;
      notifyListeners();
    }
    return n;
  }

  /// 导入一条，返回新记录的 ID。
  String importItem(Map<String, dynamic> m) {
    final from = asStr(m['from']);
    final kind = asStr(m['kind']);
    final title = asStr(m['title']).trim(), text = asStr(m['text']).trim(), link = asStr(m['link']).trim();
    final extra = asMap(m['extra']);
    final appName = linkAppNames[from] ?? from;
    final tag = appName.replaceAll(' ', '');
    final origin = from.isEmpty ? 'linkhub' : from;
    final refs = [for (final r in asList(m['refs'])) if (r is Map) PaperRef.fromJson(asMap(r))];
    late String id;
    notes.store.db.tx(() {
      switch (kind) {
        case 'question':
          final person = findPersonByName(notes, asStr(extra['person']));
          id = notes.addEntry(
            kind: Kind.question,
            body: text.isNotEmpty ? text : title,
            origin: origin,
            tags: tag,
            persons: {?person},
            extra: {'ext': link},
          );
        case 'action':
          final due = parseDay(asStr(extra['due'])) == null ? '' : asStr(extra['due']);
          final ownerName = asStr(extra['owner']);
          final owner = ownerName.isEmpty ? notes.meId : (findPersonByName(notes, ownerName) ?? '');
          id = notes.addEntry(
            kind: Kind.action,
            body: [if (title.isNotEmpty) title, if (text.isNotEmpty && text != title) text].join('\n\n'),
            owner: owner,
            due: due,
            origin: origin,
            tags: tag,
            filed: false,
            extra: {'ext': link},
          );
        case 'transcript':
          final meeting = _meetingForTranscript(title, extra);
          id = notes.addEntry(
            kind: Kind.note,
            body: [title.isEmpty ? '会议逐句记录（$appName）' : '$title（$appName 逐句记录）', text].join('\n\n'),
            meeting: meeting,
            origin: origin,
            tags: '$tag 逐句记录',
            filed: true,
            extra: {'ext': link},
          );
        default: // note、comparison
          final body = [
            if (title.isNotEmpty) title,
            if (text.isNotEmpty) text,
            [if (appName.isNotEmpty) '来自 $appName', if (link.isNotEmpty) link].join('：'),
          ].join('\n\n');
          id = notes.addEntry(
            kind: Kind.note,
            body: body,
            origin: origin,
            tags: [tag, if (kind == 'comparison') '文献对比'].join(' '),
            extra: {'ext': link},
          );
      }
      for (final ref in refs) {
        final paperId = findPaper(notes, doi: ref.doi, enlId: ref.enlId, title: ref.title)?.id ??
            notes.addPaper({
              'title': ref.title,
              'doi': ref.doi,
              'year': ref.year ?? 0,
              'authors': ref.firstAuthor,
              'venue': ref.journal,
              'endnote': ref.enlId == null ? '' : '${ref.enlId}',
            });
        notes.linkPaper(id, paperId);
      }
      // 笔记和对比结论关联了文献也先留在收件箱，等自己看过再归档
      if (kind == 'note' || kind == 'comparison') notes.store.update(ET.entry, id, {'filed': false});
    });
    return id;
  }

  /// 同传记录放进哪场会议：指定的会议 → 时间重叠的会议 → 新建一场已结束的会议。
  String _meetingForTranscript(String title, Map<String, dynamic> extra) {
    final repo = notes.repo;
    final given = asStr(extra['meeting']);
    if (given.isNotEmpty && repo.meeting(given) != null) return given;
    final started = DateTime.tryParse(asStr(extra['started']))?.toLocal();
    final ended = DateTime.tryParse(asStr(extra['ended']))?.toLocal() ?? started;
    if (started == null) {
      final live = repo.liveMeetings().firstOrNull;
      if (live != null) return live.id;
      return notes.createMeeting(title: title.isEmpty ? '英文会议' : title, mtype: '其他');
    }
    const slack = Duration(minutes: 15);
    Meeting? best;
    var bestGap = 1 << 62;
    for (final m in repo.meetings(from: started.subtract(const Duration(days: 1)), to: ended!, limit: 200)) {
      final s = m.startTime;
      final e = m.ends > m.start ? fromMs(m.ends) : (m.live ? DateTime.now() : s.add(const Duration(hours: 2)));
      if (!s.isBefore(ended.add(slack)) || !e.isAfter(started.subtract(slack))) continue;
      final gap = s.difference(started).inSeconds.abs();
      if (gap < bestGap) {
        best = m;
        bestGap = gap;
      }
    }
    if (best != null) return best.id;
    final id = notes.createMeeting(title: title.isEmpty ? '英文会议 ${fmtDate(started)}' : title, mtype: '其他', start: started);
    notes.updateMeeting(id, {'status': 'done', 'ends': (ended.isAfter(started) ? ended : started).millisecondsSinceEpoch});
    return id;
  }

  void _moveAway(File f, String? error) {
    final dest = Directory(p.join(f.parent.path, error == null ? 'done' : 'failed'))..createSync(recursive: true);
    final target = p.join(dest.path, p.basename(f.path));
    try {
      if (File(target).existsSync()) File(target).deleteSync();
      f.renameSync(target);
      if (error != null) File(p.setExtension(target, '.error.txt')).writeAsStringSync(error);
    } catch (_) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }

  void _cleanDone() {
    final d = Directory(_path('inbox/$linkAppId/done'));
    if (!d.existsSync()) return;
    final cutoff = DateTime.now().subtract(const Duration(days: 30));
    for (final f in d.listSync().whereType<File>()) {
      try {
        if (f.lastModifiedSync().isBefore(cutoff)) f.deleteSync();
      } catch (_) {}
    }
  }

  // ───────────────────────── 读别的软件 ─────────────────────────

  LitDeskLibrary? get library {
    final mt = _mtime('litdesk/library.json');
    if (mt == null) return _library = null;
    if (_library != null && _library!.mtime == mt) return _library;
    final m = readJson('litdesk/library.json');
    if (m == null || m['format'] != 'litdesk-library') return _library;
    return _library = LitDeskLibrary(
      [for (final x in asList(m['papers'])) if (x is Map) LitDeskPaper(asMap(x))],
      asStr(m['updated']),
      mt,
    );
  }

  /// LitDesk 的对比（litdesk/comparisons.json）。
  List<LitDeskComparison> get comparisons {
    final mt = _mtime('litdesk/comparisons.json');
    if (mt == null) return const [];
    if (_comparisons != null && _comparisons!.$1 == mt) return _comparisons!.$2;
    final m = readJson('litdesk/comparisons.json');
    final list = m == null || m['format'] != 'litdesk-comparisons'
        ? const <LitDeskComparison>[]
        : [for (final x in asList(m['items'])) if (x is Map) LitDeskComparison(asMap(x))];
    _comparisons = (mt, list);
    return list;
  }

  /// 包含这篇文献的 LitDesk 对比。
  List<LitDeskComparison> comparisonsOf(Paper paper) => [
    for (final c in comparisons)
      if (c.refs.any((r) => r.matches(paper))) c,
  ];

  /// ReviewMe 的本周计划；没开联动、ReviewMe 没写或格式不认识时为 null。
  ReviewMePlan? get plan {
    if (!enabled) return null;
    final mt = _mtime('reviewme/plan.json');
    if (mt == null) return null;
    if (_plan != null && _plan!.$1 == mt) return _plan!.$2;
    final m = readJson('reviewme/plan.json');
    final plan = m == null || m['format'] != 'reviewme-plan' || asInt(m['version']) != 1 ? null : ReviewMePlan(m);
    _plan = (mt, plan);
    return plan;
  }

  /// 在 LitDesk 打开这篇的链接；LitDesk 没登记时返回 null。
  String? litDeskLink(Paper paper) {
    if (!enabled) return null;
    final hit = library?.match(paper);
    if (hit != null && hit.link.isNotEmpty) return hit.link;
    if (!hasApp('litdesk')) return null;
    final q = PaperRef.of(paper).query();
    return q.isEmpty ? null : 'litdesk://paper?$q';
  }

  /// 在 HydroSpeak 精读这篇的链接；HydroSpeak 没登记或这篇没有 DOI 和记录号时返回 null。
  String? hydroSpeakLink(Paper paper) {
    if (!hasApp('hydrospeak')) return null;
    final ref = PaperRef.of(paper);
    final q = [
      if (ref.enlId != null) 'enl=${ref.enlId}',
      if (ref.doi.isNotEmpty) 'doi=${Uri.encodeQueryComponent(_cleanDoi(ref.doi))}',
      if (ref.title.isNotEmpty) 'title=${Uri.encodeQueryComponent(ref.title)}',
    ];
    return ref.enlId == null && ref.doi.isEmpty ? null : 'hydrospeak://paper?${q.join('&')}';
  }

  // ───────────────────────── 链接 ─────────────────────────

  /// researchnote://paper?doi=…&enl=…&title=…、meeting?id=…、entry?id=…、search?q=…
  LinkTarget? resolveLink(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || u.scheme.toLowerCase() != 'researchnote') return null;
    final action = (u.host.isNotEmpty ? u.host : u.pathSegments.firstOrNull ?? '').toLowerCase();
    final q = u.queryParameters;
    switch (action) {
      case 'paper':
        final hit = findPaper(notes, doi: q['doi'] ?? '', enlId: int.tryParse(q['enl'] ?? ''), title: q['title'] ?? '');
        if (hit != null) return (kind: 'paper', id: hit.id);
        if ((q['title'] ?? '').isEmpty && (q['doi'] ?? '').isEmpty) return null;
        // 还没讨论过的文献：先建一条，方便马上记讨论
        return (
          kind: 'paper',
          id: notes.addPaper({'title': q['title'] ?? '', 'doi': q['doi'] ?? '', 'endnote': q['enl'] ?? ''}),
        );
      case 'meeting':
        final id = q['id'] ?? '';
        return notes.repo.meeting(id) == null ? null : (kind: 'meeting', id: id);
      case 'entry':
        final id = q['id'] ?? '';
        // 科研日志（day-2026-12-11）还没写也能打开那天
        if (id.startsWith('day-') && parseDay(id.substring(4)) != null) return (kind: 'entry', id: id);
        return notes.repo.entry(id) == null ? null : (kind: 'entry', id: id);
      case 'search':
        return (kind: 'search', id: q['q'] ?? '');
    }
    return null;
  }

  /// 外壳还没开始监听时收到的链接（软件是被链接启动的），外壳启动后用 [takePending] 取走。
  LinkTarget? _pending;

  LinkTarget? takePending() {
    final t = _pending;
    _pending = null;
    return t;
  }

  void handleLink(String url) {
    final t = resolveLink(url);
    if (t == null) return;
    if (_opens.hasListener) {
      _opens.add(t);
    } else {
      _pending = t;
    }
  }

  // ───────────────────────── 定时 ─────────────────────────

  /// 数据有变化：过几秒写一次讨论记录和活动。
  void markDirty() {
    _dirty = true;
    if (!enabled || _timer == null) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 5), tick);
  }

  void start() {
    if (!enabled) return;
    _timer ??= Timer.periodic(const Duration(seconds: 60), (_) => tick());
    tick();
  }

  /// 登记、导入收件箱、需要时写讨论记录和活动。出错不影响别的功能，只记下错误。
  void tick() {
    if (!enabled) return;
    try {
      register();
      importInbox();
      if (_dirty) {
        _dirty = false;
        exportPapers();
        writeActivity();
      }
      lastWrite = DateTime.now();
      lastError = '';
    } catch (e) {
      lastError = '$e';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    _opens.close();
    super.dispose();
  }
}

String clipText(String s, int n) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= n ? t : '${t.substring(0, n)}…';
}
