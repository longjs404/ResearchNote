import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/papers.dart';
import '../core/util.dart';

/// 按 DOI 从 Crossref 查文献信息（标题、作者、年份、期刊）。查不到或没网返回 null。
Future<PaperFields?> fetchCrossref(String doi, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(
          Uri.parse('https://api.crossref.org/works/${Uri.encodeComponent(doi.trim())}'),
          headers: {'User-Agent': 'ResearchNote/1.1 (https://github.com/longjs404/ResearchNote)'},
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) return null;
    return parseCrossref(asMap(jsonDecode(utf8.decode(r.bodyBytes))));
  } on SocketException {
    return null;
  } on TimeoutException {
    return null;
  } on FormatException {
    return null;
  } on http.ClientException {
    return null;
  } finally {
    if (client == null) c.close();
  }
}
