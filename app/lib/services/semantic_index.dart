import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../ai/media.dart';
import '../core/db.dart';
import '../core/model.dart';
import '../core/notes.dart';
import '../core/repo.dart';
import '../core/util.dart';

/// 语义检索：每条记录算一个向量存在本机（不同步，换设备会重新算），按意思找相近的记录。
/// 设了“不发给 AI”的记录不会被送去算向量。
class SemanticIndex extends ChangeNotifier {
  SemanticIndex(this.db, this.notes, this.media);

  final AppDatabase db;
  final Notes notes;
  final MediaService media;

  bool busy = false;
  int done = 0;
  int total = 0;
  String status = '';
  bool _ready = false;

  void _ensure() {
    if (_ready) return;
    db.exec(
      'CREATE TABLE IF NOT EXISTS emb(eid TEXT PRIMARY KEY, model TEXT NOT NULL, hash TEXT NOT NULL, vec BLOB NOT NULL)',
    );
    _ready = true;
  }

  String get _model => '${media.embed.provider}/${media.embed.model}';

  int get indexedCount {
    _ensure();
    return asInt(db.select('SELECT COUNT(*) AS n FROM emb WHERE model = ?', [_model]).first['n']);
  }

  String textOf(Entry e) {
    final b = StringBuffer('${e.kind.label}：${e.body}');
    if (e.rationale.isNotEmpty) b.write('；理由：${e.rationale}');
    if (e.kind == Kind.question) {
      for (final a in notes.repo.answersOf(e.id)) {
        b.write('；答：${a.body}');
      }
    }
    return b.toString();
  }

  static Uint8List _pack(List<double> v) {
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = norm == 0 ? 1 : math.sqrt(norm);
    final f = Float32List(v.length);
    for (var i = 0; i < v.length; i++) {
      f[i] = v[i] / norm;
    }
    return f.buffer.asUint8List();
  }

  static Float32List _unpack(Object? blob) {
    final b = blob is Uint8List ? blob : Uint8List.fromList(List<int>.from(blob as List));
    return Float32List.view(Uint8List.fromList(b).buffer);
  }

  static double _dot(Float32List a, Float32List b) {
    final n = math.min(a.length, b.length);
    var s = 0.0;
    for (var i = 0; i < n; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  /// 补算新记录、改过的记录的向量，删掉已删除或不许发送的记录的向量。返回本次算了多少条。
  Future<int> update({int max = 3000}) async {
    if (busy || !await media.embedReady) return 0;
    _ensure();
    busy = true;
    status = '正在整理…';
    notifyListeners();
    try {
      final model = _model;
      final all = notes.repo.entries(const EntryFilter(limit: 100000));
      final allowed = notes.aiFilter(all);
      final have = {
        for (final r in db.select('SELECT eid, hash FROM emb WHERE model = ?', [model]))
          r['eid'] as String: r['hash'] as String,
      };
      final keep = {for (final e in allowed) e.id};
      final stale = have.keys.where((id) => !keep.contains(id)).toList();
      for (final id in stale) {
        db.exec('DELETE FROM emb WHERE eid = ?', [id]);
      }
      db.exec('DELETE FROM emb WHERE model != ?', [model]);
      final todo = <(Entry, String, String)>[];
      for (final e in allowed) {
        final t = textOf(e);
        final h = textHash(t);
        if (have[e.id] != h) todo.add((e, t, h));
        if (todo.length >= max) break;
      }
      total = todo.length;
      done = 0;
      for (var i = 0; i < todo.length; i += 10) {
        final batch = todo.skip(i).take(10).toList();
        final vecs = await media.embedTexts([for (final b in batch) b.$2]);
        db.tx(() {
          for (var j = 0; j < batch.length; j++) {
            db.exec(
              'INSERT INTO emb(eid, model, hash, vec) VALUES(?, ?, ?, ?) ON CONFLICT(eid) DO UPDATE SET model = excluded.model, '
              'hash = excluded.hash, vec = excluded.vec',
              [batch[j].$1.id, model, batch[j].$3, _pack(vecs[j])],
            );
          }
        });
        done += batch.length;
        status = '已算 $done / $total';
        notifyListeners();
      }
      status = todo.isEmpty ? '已是最新（$indexedCount 条）' : '完成：新算了 ${todo.length} 条';
      return todo.length;
    } on MediaException catch (e) {
      status = e.message;
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  List<(Entry, double)> _rank(Float32List q, {int k = 30, double minScore = 0.25, String? exclude}) {
    final scored = <(String, double)>[];
    for (final r in db.select('SELECT eid, vec FROM emb WHERE model = ?', [_model])) {
      final id = r['eid'] as String;
      if (id == exclude) continue;
      final s = _dot(q, _unpack(r['vec']));
      if (s >= minScore) scored.add((id, s));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final out = <(Entry, double)>[];
    for (final (id, s) in scored) {
      final e = notes.repo.entry(id);
      if (e != null && !e.deleted) out.add((e, s));
      if (out.length >= k) break;
    }
    return out;
  }

  /// 按意思找：返回（记录，相似度），从高到低。
  Future<List<(Entry, double)>> search(String query, {int k = 30}) async {
    _ensure();
    if (query.trim().isEmpty) return const [];
    final v = await media.embedTexts([query.trim()]);
    return _rank(Float32List.view(_pack(v.first).buffer), k: k);
  }

  /// 和某条记录意思相近的记录（不调网络，用已算好的向量）。
  List<(Entry, double)> similarTo(String eid, {int k = 6}) {
    _ensure();
    final r = db.select('SELECT vec FROM emb WHERE eid = ? AND model = ?', [eid, _model]);
    if (r.isEmpty) return const [];
    return _rank(_unpack(r.first['vec']), k: k, minScore: 0.45, exclude: eid);
  }

  void clear() {
    _ensure();
    db.exec('DELETE FROM emb');
    status = '';
    notifyListeners();
  }
}
