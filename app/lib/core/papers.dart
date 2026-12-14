import 'dart:convert';

import 'package:xml/xml.dart';

import 'model.dart';
import 'notes.dart';
import 'util.dart';

/// 文献导入：EndNote 导出的 XML、RIS，以及 BibTeX；Crossref 查询结果；导出给 LitDesk 的讨论记录。
/// 每条文献返回 papers 表的字段（title、authors、year、venue、doi、url、endnote、citekey、abstract、tags）。
typedef PaperFields = Map<String, Object?>;

String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

int _year(String s) => int.tryParse(RegExp(r'(1[89]|20)\d{2}').firstMatch(s)?.group(0) ?? '') ?? 0;

/// 按内容判断格式并解析。
List<PaperFields> parsePapers(String text) {
  final t = text.trimLeft();
  if (t.startsWith('<')) return parseEndNoteXml(t);
  if (RegExp(r'^\s*@\w+\s*[{(]', multiLine: true).hasMatch(t)) return parseBibtex(t);
  if (RegExp(r'^TY  - ', multiLine: true).hasMatch(t)) return parseRis(t);
  // 一行一个 DOI 也行
  final dois = findDois(t);
  return [
    for (final d in dois) {'doi': d},
  ];
}

List<PaperFields> parseRis(String text) {
  final out = <PaperFields>[];
  var cur = <String, List<String>>{};
  void flush() {
    if (cur.isEmpty) return;
    String first(List<String> keys) {
      for (final k in keys) {
        final v = cur[k];
        if (v != null && v.isNotEmpty && v.first.trim().isNotEmpty) return v.first.trim();
      }
      return '';
    }

    final authors = [...?cur['AU'], ...?cur['A1']].map((a) => a.trim()).where((a) => a.isNotEmpty).toList();
    final f = <String, Object?>{
      'title': _clean(first(['TI', 'T1', 'CT'])),
      'authors': authors.join('; '),
      'year': _year(first(['PY', 'Y1', 'DA'])),
      'venue': _clean(first(['JO', 'JF', 'T2', 'JA', 'BT', 'J2'])),
      'doi': normalizeDoiLoose(first(['DO'])),
      'url': first(['UR', 'L2']),
      'endnote': first(['ID', 'AN']),
      'abstract': first(['AB', 'N2']),
      'tags': [...?cur['KW']].map((k) => k.trim().replaceAll(RegExp(r'\s+'), '_')).where((k) => k.isNotEmpty).join(' '),
    };
    if (asStr(f['title']).isNotEmpty || asStr(f['doi']).isNotEmpty) out.add(f);
    cur = {};
  }

  String? lastTag;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final m = RegExp(r'^([A-Z][A-Z0-9])  -\s?(.*)$').firstMatch(raw);
    if (m == null) {
      // 续行（摘要换行）
      if (lastTag != null && raw.trim().isNotEmpty && cur[lastTag] != null) {
        final list = cur[lastTag]!;
        list[list.length - 1] = '${list.last} ${raw.trim()}';
      }
      continue;
    }
    final tag = m.group(1)!, value = m.group(2)!;
    if (tag == 'ER') {
      flush();
      lastTag = null;
      continue;
    }
    if (tag == 'TY') cur = {};
    cur.putIfAbsent(tag, () => []).add(value);
    lastTag = tag;
  }
  flush();
  return out;
}

/// BibTeX：@article{key, title = {...}, author = "A and B", year = 2020, ...}
List<PaperFields> parseBibtex(String text) {
  final out = <PaperFields>[];
  var i = 0;
  while (true) {
    final at = text.indexOf('@', i);
    if (at < 0) break;
    final open = text.indexOf(RegExp(r'[{(]'), at);
    if (open < 0) break;
    final type = text.substring(at + 1, open).trim().toLowerCase();
    // 找到配对的右括号
    var depth = 0, j = open;
    for (; j < text.length; j++) {
      final c = text[j];
      if (c == '{' || c == '(') depth++;
      if (c == '}' || c == ')') {
        depth--;
        if (depth == 0) break;
      }
    }
    final inner = text.substring(open + 1, j.clamp(open + 1, text.length));
    i = j + 1;
    if (type == 'comment' || type == 'string' || type == 'preamble') continue;
    final comma = inner.indexOf(',');
    final key = comma < 0 ? inner.trim() : inner.substring(0, comma).trim();
    final fields = _bibFields(comma < 0 ? '' : inner.substring(comma + 1));
    String g(String k) => _clean((fields[k] ?? '').replaceAll(RegExp(r'[{}]'), ''));
    final authors = g('author')
        .split(RegExp(r'\s+and\s+', caseSensitive: false))
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty);
    final f = <String, Object?>{
      'title': g('title'),
      'authors': authors.join('; '),
      'year': _year(g('year').isEmpty ? g('date') : g('year')),
      'venue': g('journal').isNotEmpty ? g('journal') : (g('booktitle').isNotEmpty ? g('booktitle') : g('publisher')),
      'doi': normalizeDoiLoose(g('doi')),
      'url': g('url'),
      'citekey': key,
      'abstract': g('abstract'),
      'tags': g('keywords')
          .split(RegExp(r'[;,]'))
          .map((k) => k.trim().replaceAll(RegExp(r'\s+'), '_'))
          .where((k) => k.isNotEmpty)
          .join(' '),
    };
    if (asStr(f['title']).isNotEmpty || asStr(f['doi']).isNotEmpty) out.add(f);
  }
  return out;
}

Map<String, String> _bibFields(String s) {
  final out = <String, String>{};
  var i = 0;
  while (i < s.length) {
    final m = RegExp(r'\s*([A-Za-z_\-]+)\s*=\s*').matchAsPrefix(s, i);
    if (m == null) {
      i++;
      continue;
    }
    final name = m.group(1)!.toLowerCase();
    i = m.end;
    if (i >= s.length) break;
    String value;
    if (s[i] == '{') {
      var depth = 0, j = i;
      for (; j < s.length; j++) {
        if (s[j] == '{') depth++;
        if (s[j] == '}') {
          depth--;
          if (depth == 0) break;
        }
      }
      value = s.substring(i + 1, j.clamp(i + 1, s.length));
      i = j + 1;
    } else if (s[i] == '"') {
      final j = s.indexOf('"', i + 1);
      value = s.substring(i + 1, j < 0 ? s.length : j);
      i = j < 0 ? s.length : j + 1;
    } else {
      final j = s.indexOf(',', i);
      value = s.substring(i, j < 0 ? s.length : j).trim();
      i = j < 0 ? s.length : j;
    }
    out[name] = value;
    final c = s.indexOf(',', i);
    i = c < 0 ? s.length : c + 1;
  }
  return out;
}

/// EndNote 导出的 XML（文件 › 导出 › XML）。保留记录号（rec-number），以后能和 EndNote / LitDesk 对上。
List<PaperFields> parseEndNoteXml(String text) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(text);
  } catch (_) {
    return const [];
  }
  String txt(XmlElement? e) => e == null ? '' : _clean(e.innerText);
  final out = <PaperFields>[];
  for (final r in doc.findAllElements('record')) {
    XmlElement? one(String name) => r.findAllElements(name).firstOrNull;
    final authors = [for (final a in r.findAllElements('authors').expand((x) => x.findElements('author'))) txt(a)]
        .where((a) => a.isNotEmpty)
        .toList();
    final titles = r.findAllElements('titles').firstOrNull;
    final urls = [for (final u in r.findAllElements('url')) txt(u)].where((u) => u.isNotEmpty).toList();
    final f = <String, Object?>{
      'title': txt(titles?.findElements('title').firstOrNull),
      'authors': authors.join('; '),
      'year': _year(txt(one('year'))),
      'venue': txt(titles?.findElements('secondary-title').firstOrNull).isNotEmpty
          ? txt(titles?.findElements('secondary-title').firstOrNull)
          : txt(one('full-title')),
      'doi': normalizeDoiLoose(txt(one('electronic-resource-num'))),
      'url': urls.firstOrNull ?? '',
      'endnote': txt(one('rec-number')),
      'abstract': txt(one('abstract')),
      'tags': [for (final k in r.findAllElements('keyword')) txt(k).replaceAll(RegExp(r'\s+'), '_')]
          .where((k) => k.isNotEmpty)
          .join(' '),
    };
    if (asStr(f['title']).isNotEmpty || asStr(f['doi']).isNotEmpty) out.add(f);
  }
  return out;
}

/// Crossref 的 /works/{doi} 返回 → 文献字段。
PaperFields parseCrossref(Map<String, dynamic> json) {
  final m = asMap(json['message']);
  String first(Object? v) => v is List && v.isNotEmpty ? asStr(v.first) : asStr(v);
  final authors = [
    for (final a in asList(m['author']))
      [asStr(asMap(a)['given']), asStr(asMap(a)['family'])].where((s) => s.isNotEmpty).join(' '),
  ].where((s) => s.isNotEmpty).toList();
  final parts = asList(asMap(m['issued'])['date-parts']);
  final year = parts.isNotEmpty && asList(parts.first).isNotEmpty ? asInt(asList(parts.first).first) : 0;
  final abs = asStr(m['abstract']).replaceAll(RegExp(r'<[^>]+>'), ' ');
  return {
    'title': _clean(first(m['title'])),
    'authors': authors.join('; '),
    'year': year,
    'venue': _clean(first(m['container-title'])),
    'doi': normalizeDoiLoose(asStr(m['DOI'])),
    'url': asStr(m['URL']),
    if (abs.trim().isNotEmpty) 'abstract': _clean(abs),
  };
}

/// 一条文献的引用格式（作者. 年份. 标题. 期刊. DOI）。
String citation(Paper p) {
  final parts = [
    if (p.authors.isNotEmpty) p.authors.replaceAll('; ', ', '),
    if (p.year > 0) '${p.year}',
    if (p.title.isNotEmpty) p.title,
    if (p.venue.isNotEmpty) p.venue,
    if (p.doi.isNotEmpty) 'https://doi.org/${p.doi}',
  ];
  return '${parts.join('. ')}.';
}

/// 导出给 LitDesk（或别的文献工具）读：每篇文献在 ResearchNote 里被讨论过的记录。按 DOI 或 EndNote 记录号对应。
String litDeskExport(Notes notes, {DateTime? now}) {
  final repo = notes.repo;
  final persons = {for (final p in repo.persons()) p.id: p.name};
  final list = <Map<String, Object?>>[];
  for (final p in repo.papers()) {
    // 从 LitDesk 等软件发来的笔记和对比结论不再导出回去（发来的问题、行动是在这里跟进的，照常导出）
    final entries = [
      for (final e in repo.entriesOfPaper(p.id))
        if (!(e.kind == Kind.note && const {'litdesk', 'hydrospeak', 'reviewme', 'interviewmate', 'linkhub'}.contains(e.origin))) e,
    ];
    list.add({
      'id': p.id,
      'title': p.title,
      'authors': p.authors,
      'year': p.year,
      'venue': p.venue,
      'doi': p.doi,
      'endnote_record': p.endnote,
      'citekey': p.citekey,
      'url': p.url,
      'tags': p.tags,
      'note': p.note,
      'discussions': [
        for (final e in entries)
          {
            'date': fmtDate(e.createdTime),
            'kind': e.kind.label,
            if (statusDefs.containsKey(e.kind)) 'status': e.statusText,
            'text': e.body,
            if (e.rationale.isNotEmpty) 'rationale': e.rationale,
            if (e.speaker.isNotEmpty) 'speaker': persons[e.speaker] ?? '',
            if (e.meeting.isNotEmpty) 'meeting': repo.meeting(e.meeting)?.displayTitle ?? '',
            'people': [for (final id in repo.entryPersons(e.id)) persons[id] ?? ''],
            'projects': [for (final id in repo.entryProjects(e.id)) repo.projectPath(id)],
            'answers': [for (final a in repo.answersOf(e.id)) a.body],
          },
      ],
    });
  }
  return const JsonEncoder.withIndent('  ').convert({
    'format': 'researchnote-papers',
    'version': 1,
    'exported': (now ?? DateTime.now()).toIso8601String(),
    'papers': list,
  });
}
