import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/model.dart';
import '../core/notes.dart';
import '../core/papers.dart';
import '../core/util.dart';
import 'settings.dart';

/// 和 LitDesk、HydroSpeak、ReviewMe 联动：同一台电脑上通过联动目录交换 JSON，再用链接互相打开。
/// 协议见 docs/LINKAGE.md。ResearchNote 一侧：
/// - 写 researchnote/papers.json（文献讨论记录，LitDesk 对比表的“组会讨论”一栏读它）和每月活动记录（ReviewMe 复盘汇总）；
/// - 读 inbox/researchnote 里 LitDesk 发来的笔记和对比结论，放进收件箱并关联文献；
/// - 读 litdesk/library.json，文献页可以“在 LitDesk 打开”；
/// - 处理 researchnote://paper、researchnote://meeting 链接。
const linkAppId = 'researchnote';
const researchNoteAccepts = ['note', 'comparison'];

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

/// LitDesk 文献目录里的一篇。
class LitDeskPaper {
  LitDeskPaper(this.raw);

  final Map<String, dynamic> raw;

  String get doi => _cleanDoi(asStr(raw['doi']));
  int? get enlId => raw['enl_id'] is int ? raw['enl_id'] as int : int.tryParse(asStr(raw['enl_id']));
  String get title => asStr(raw['title']);
  String get link => asStr(raw['link']);
  String get readnum => asStr(raw['readnum']);
  bool get read => raw['read'] == true;
  bool get hasMd => raw['has_md'] == true;
  bool get hasPdf => raw['has_pdf'] == true;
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
}

/// 链接要打开的东西。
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
  String lastError = '';
  DateTime? lastWrite;
  int imported = 0;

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

  // ───────────────────────── 登记 ─────────────────────────

  void register() => writeJson('apps/$linkAppId.json', {
    'format': 'linkhub-app',
    'version': 1,
    'app': linkAppId,
    'name': 'ResearchNote',
    'app_version': appVersion,
    'scheme': 'researchnote',
    'updated': isoLocal(DateTime.now()),
    'accepts': researchNoteAccepts,
  });

  /// 已登记的软件（apps/*.json）。
  Map<String, Map<String, dynamic>> apps() {
    final d = Directory(_path('apps'));
    if (!d.existsSync()) return {};
    final out = <String, Map<String, dynamic>>{};
    for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
      final m = readJson('apps/${p.basename(f.path)}');
      if (m != null && m['format'] == 'linkhub-app') out[asStr(m['app'])] = m;
    }
    return out;
  }

  bool hasApp(String app) => apps().containsKey(app);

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

  /// 某月的活动：会议、文献讨论、完成的事项（协议第 7 节）。按 id 去重，同一条重写不会重复。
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
        'link': 'researchnote://meeting?id=${m.id}',
      });
    }
    for (final e in repo.entriesBetween(from, to)) {
      if (e.origin == 'litdesk') continue;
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
      if (e.kind != Kind.action && e.kind != Kind.milestone) continue;
      add(fromMs(e.doneAt), {'id': 'todo-${e.id}', 'kind': 'todo_done', 'title': clipText(e.body, 80), 'detail': e.kind.label, 'count': 1});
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

  /// 导入 inbox/researchnote 里的条目：笔记和对比结论进收件箱并关联文献；处理完移到 done/，不认识的移到 failed/。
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
          _importItem(m);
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

  String _importItem(Map<String, dynamic> m) {
    final from = asStr(m['from']);
    final title = asStr(m['title']).trim(), text = asStr(m['text']).trim(), link = asStr(m['link']).trim();
    final appName = const {'litdesk': 'LitDesk', 'hydrospeak': 'HydroSpeak', 'reviewme': 'ReviewMe'}[from] ?? from;
    final body = [
      if (title.isNotEmpty) title,
      if (text.isNotEmpty) text,
      [if (appName.isNotEmpty) '来自 $appName', if (link.isNotEmpty) link].join('：'),
    ].join('\n\n');
    final id = notes.addEntry(
      kind: Kind.note,
      body: body,
      origin: from.isEmpty ? 'linkhub' : from,
      tags: [appName.replaceAll(' ', ''), if (asStr(m['kind']) == 'comparison') '文献对比'].join(' '),
    );
    for (final r in (m['refs'] is List ? m['refs'] as List : const [])) {
      final ref = PaperRef.fromJson(asMap(r));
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
    // 关联了文献也先留在收件箱，等自己看过再归档
    notes.store.update(ET.entry, id, {'filed': false});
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

  // ───────────────────────── LitDesk 文献目录 ─────────────────────────

  LitDeskLibrary? get library {
    final f = File(_path('litdesk/library.json'));
    if (!f.existsSync()) return _library = null;
    final mt = f.lastModifiedSync();
    if (_library != null && _library!.mtime == mt) return _library;
    final m = readJson('litdesk/library.json');
    if (m == null || m['format'] != 'litdesk-library') return _library;
    return _library = LitDeskLibrary(
      [for (final x in (m['papers'] is List ? m['papers'] as List : const [])) LitDeskPaper(asMap(x))],
      asStr(m['updated']),
      mt,
    );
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

  // ───────────────────────── 链接 ─────────────────────────

  /// researchnote://paper?doi=…&enl=…&title=…、researchnote://meeting?id=…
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
