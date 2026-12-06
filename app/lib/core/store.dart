import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'db.dart';
import 'hlc.dart';
import 'model.dart';
import 'util.dart';

/// 一次改动：某个实体的若干字段的新值。所有设备只追加改动，状态由改动推导，所以同步不会互相覆盖。
class Op {
  Op({
    required this.id,
    required this.device,
    required this.seq,
    required this.hlc,
    required this.etype,
    required this.eid,
    required this.fields,
    this.parents = const {},
  });

  factory Op.fromJson(Map<String, dynamic> m) => Op(
        id: asStr(m['i']),
        device: asStr(m['d']),
        seq: asInt(m['s']),
        hlc: asStr(m['h']),
        etype: asStr(m['t']),
        eid: asStr(m['e']),
        fields: asMap(m['f']),
        parents: {
          for (final e in asMap(m['p']).entries) e.key: [for (final x in asList(e.value)) asStr(x)],
        },
      );

  final String id;
  final String device;
  final int seq;
  final String hlc;
  final String etype;
  final String eid;
  final Map<String, Object?> fields;

  /// 长文本字段：这次修改是基于哪些版本（内容指纹）改的。
  final Map<String, List<String>> parents;

  Map<String, Object?> toJson() => {
        'i': id,
        'd': device,
        's': seq,
        'h': hlc,
        't': etype,
        'e': eid,
        'f': fields,
        if (parents.isNotEmpty) 'p': parents,
      };

  bool get valid => id.isNotEmpty && device.isNotEmpty && seq > 0 && hlc.isNotEmpty && eid.isNotEmpty;
}

/// 数据变化通知：哪些实体类型变了。
class StoreChange {
  const StoreChange(this.types, {this.remote = false});

  final Set<String> types;
  final bool remote;
}

/// 笔记数据的写入和投影。
class NoteStore {
  NoteStore(this.db, {required this.deviceId, this.clock = const Clock()}) {
    final r = db.select('SELECT MAX(seq) AS s FROM ops WHERE device = ?', [deviceId]);
    _seq = asInt(r.first['s']);
    final last = db.select('SELECT MAX(hlc) AS h FROM ops');
    hlc = HlcClock(deviceId, clock: clock, last: asStr(last.first['h']));
    final pv = int.tryParse(db.meta('projection_version') ?? '') ?? 0;
    if (pv != AppDatabase.projectionVersion) {
      rebuildProjections();
      db.setMeta('projection_version', '${AppDatabase.projectionVersion}');
    }
  }

  final AppDatabase db;
  final String deviceId;
  final Clock clock;
  late final HlcClock hlc;
  late int _seq;

  final _changes = StreamController<StoreChange>.broadcast(sync: true);

  Stream<StoreChange> get changes => _changes.stream;

  int get lastSeq => _seq;

  static final _rand = Random();

  /// 新 ID：按时间排序的 15 位字符（时间 + 随机数）。
  String newId() {
    final t = clock.nowMs().toRadixString(36).padLeft(9, '0');
    const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
    final r = List.generate(6, (_) => chars[_rand.nextInt(36)]).join();
    return '$t$r';
  }

  void _notify(Set<String> types, {bool remote = false}) {
    if (types.isEmpty) return;
    _changes.add(StoreChange(types, remote: remote));
  }

  // ───────────────────────── 写入 ─────────────────────────

  Op _write(String etype, String eid, Map<String, Object?> fields, {Map<String, List<String>> parents = const {}}) {
    if (!specs.containsKey(etype)) throw ArgumentError('未知实体类型 $etype');
    late Op op;
    db.tx(() {
      _seq++;
      op = Op(
        id: '$deviceId-$_seq',
        device: deviceId,
        seq: _seq,
        hlc: hlc.now(),
        etype: etype,
        eid: eid,
        fields: fields,
        parents: parents,
      );
      _insertOp(op, pushed: false);
      _project(op);
    });
    _notify({etype});
    return op;
  }

  /// 新建实体，返回 ID。
  String create(String etype, Map<String, Object?> fields, {String? id}) {
    final eid = id ?? newId();
    final spec = specs[etype]!;
    final parents = <String, List<String>>{
      for (final f in fields.keys)
        if (spec.isMvr(f)) f: const <String>[],
    };
    _write(etype, eid, fields, parents: parents);
    return eid;
  }

  /// 修改字段。长文本字段默认“基于当前显示的版本”修改；冲突解决时传入全部版本的指纹。
  void update(String etype, String id, Map<String, Object?> fields, {Map<String, List<String>>? parents}) {
    if (fields.isEmpty) return;
    final spec = specs[etype]!;
    final row = rawRow(etype, id);
    final changed = <String, Object?>{};
    for (final e in fields.entries) {
      final cur = row?[e.key];
      final next = _toColumn(spec.fields[e.key], e.value);
      if (row == null || cur != next) changed[e.key] = e.value;
    }
    if (changed.isEmpty && parents == null) return;
    final p = <String, List<String>>{
      for (final f in (parents?.keys ?? const <String>[])) f: parents![f]!,
      for (final f in changed.keys)
        if (spec.isMvr(f) && !(parents?.containsKey(f) ?? false)) f: [textHash(asStr(row?[f]))],
    };
    _write(etype, id, changed.isEmpty ? {for (final f in parents!.keys) f: fields[f]} : changed, parents: p);
  }

  /// 用 [value] 解决某个长文本字段的冲突（新版本取代全部现存版本）。
  void resolveText(String etype, String id, String field, String value) {
    final heads = conflictHeads(etype, id, field);
    final row = rawRow(etype, id);
    final hashes = {textHash(asStr(row?[field])), for (final h in heads) h.hash}.toList();
    _write(etype, id, {field: value}, parents: {field: hashes});
  }

  void delete(String etype, String id) => update(etype, id, {'deleted': true});

  void restore(String etype, String id) => update(etype, id, {'deleted': false});

  /// 设置一条关联（例如 记录 → 人物）。
  void setLink(String src, String rel, String dst, {bool active = true}) {
    final id = linkId(src, rel, dst);
    final row = rawRow(ET.link, id);
    if (row == null) {
      if (!active) return;
      _write(ET.link, id, {'src': src, 'rel': rel, 'dst': dst, 'active': true, 'created': clock.nowMs()});
    } else if (asBool(row['active']) != active) {
      _write(ET.link, id, {'active': active});
    }
  }

  /// 把某类关联整体设成 [dsts]（多的加上，少的取消）。
  void setLinks(String src, String rel, Iterable<String> dsts) {
    final want = dsts.toSet();
    final have = linkTargets(src, rel).toSet();
    db.tx(() {
      for (final d in want.difference(have)) {
        setLink(src, rel, d);
      }
      for (final d in have.difference(want)) {
        setLink(src, rel, d, active: false);
      }
    });
  }

  List<String> linkTargets(String src, String rel) => [
        for (final r in db.select('SELECT dst FROM links WHERE src = ? AND rel = ? AND active = 1 ORDER BY created', [src, rel]))
          r['dst'] as String,
      ];

  List<String> linkSources(String dst, String rel) => [
        for (final r in db.select('SELECT src FROM links WHERE dst = ? AND rel = ? AND active = 1', [dst, rel]))
          r['src'] as String,
      ];

  /// 同步用的设置（会议类型列表、人物角色等），所有设备共用。
  Object? setting(String key) {
    final r = rawRow(ET.setting, key);
    final v = r?['value'];
    if (v is! String || v.isEmpty) return null;
    try {
      return jsonDecode(v);
    } catch (_) {
      return null;
    }
  }

  void setSetting(String key, Object? value) => update(ET.setting, key, {'value': value});

  // ───────────────────────── 投影 ─────────────────────────

  Map<String, Object?>? rawRow(String etype, String id) {
    final spec = specs[etype];
    if (spec == null) return null;
    final r = db.select('SELECT * FROM ${spec.table} WHERE id = ?', [id]);
    if (r.isEmpty) return null;
    return Map<String, Object?>.from(r.first);
  }

  static Object? _toColumn(FT? t, Object? v) {
    switch (t) {
      case FT.int:
        return asInt(v);
      case FT.bool:
        return asBool(v) ? 1 : 0;
      case FT.real:
        return asDouble(v);
      case FT.json:
        if (v == null) return '';
        return v is String ? v : jsonEncode(v);
      case FT.text:
      case FT.mvr:
        return asStr(v);
      case null:
        return v;
    }
  }

  bool _insertOp(Op op, {required bool pushed}) {
    db.exec(
      'INSERT OR IGNORE INTO ops(id, device, seq, hlc, etype, eid, body, pushed) VALUES(?, ?, ?, ?, ?, ?, ?, ?)',
      [op.id, op.device, op.seq, op.hlc, op.etype, op.eid, jsonEncode(op.toJson()), pushed ? 1 : 0],
    );
    return db.raw.updatedRows > 0;
  }

  void _project(Op op) {
    final spec = specs[op.etype];
    if (spec == null) return; // 新版本的实体类型：只保存改动，升级后重建即可
    final row = rawRow(op.etype, op.eid);
    final fv = row == null ? <String, dynamic>{} : asMap(_json(asStr(row['fv'])));
    final updates = <String, Object?>{};
    var touchedMvr = false;
    for (final e in op.fields.entries) {
      final t = spec.fields[e.key];
      if (t == null) continue;
      if (t == FT.mvr) {
        touchedMvr = true;
        final value = asStr(e.value);
        db.exec(
          'INSERT OR IGNORE INTO textvers(etype, eid, field, op, hlc, hash, parents, value) VALUES(?, ?, ?, ?, ?, ?, ?, ?)',
          [op.etype, op.eid, e.key, op.id, op.hlc, textHash(value), jsonEncode(op.parents[e.key] ?? const []), value],
        );
      }
      final cur = asStr(fv[e.key]);
      if (cur.isEmpty || op.hlc.compareTo(cur) > 0) {
        updates[e.key] = _toColumn(t, e.value);
        fv[e.key] = op.hlc;
      }
    }
    if (row == null) {
      final cols = ['id', ...updates.keys, 'fv', 'created_hlc', 'updated_hlc'];
      final vals = [op.eid, ...updates.values, jsonEncode(fv), op.hlc, op.hlc];
      db.exec('INSERT INTO ${spec.table}(${cols.join(', ')}) VALUES(${List.filled(cols.length, '?').join(', ')})', vals);
    } else {
      // 收到改动的先后顺序因设备而异：创建时间取最早、更新时间取最晚，结果才与顺序无关
      final upd = asStr(row['updated_hlc']);
      final crt = asStr(row['created_hlc']);
      final sets = [...updates.keys.map((k) => '$k = ?'), 'fv = ?', 'updated_hlc = ?', 'created_hlc = ?'];
      final vals = [
        ...updates.values,
        jsonEncode(fv),
        op.hlc.compareTo(upd) > 0 ? op.hlc : upd,
        crt.isEmpty || op.hlc.compareTo(crt) < 0 ? op.hlc : crt,
        op.eid,
      ];
      db.exec('UPDATE ${spec.table} SET ${sets.join(', ')} WHERE id = ?', vals);
    }
    if (touchedMvr) _refreshConflict(spec, op.eid);
  }

  void _refreshConflict(EntitySpec spec, String eid) {
    var conflict = false;
    for (final f in spec.fields.entries) {
      if (f.value != FT.mvr) continue;
      if (conflictHeads(spec.type, eid, f.key).isNotEmpty) {
        conflict = true;
        break;
      }
    }
    db.exec('UPDATE ${spec.table} SET conflict = ? WHERE id = ?', [conflict ? 1 : 0, eid]);
  }

  static Object? _json(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// 某个长文本字段的全部版本（按时间先后）。
  List<TextVersion> textVersions(String etype, String id, String field) => [
        for (final r in db.select(
            'SELECT op, hlc, hash, parents, value FROM textvers WHERE etype = ? AND eid = ? AND field = ? ORDER BY hlc',
            [etype, id, field]))
          TextVersion(
            op: r['op'] as String,
            hlc: r['hlc'] as String,
            hash: r['hash'] as String,
            parents: [for (final x in asList(_json(r['parents'] as String))) asStr(x)],
            value: r['value'] as String,
            device: (r['op'] as String).split('-').first,
          ),
      ];

  /// 与当前版本并存、没有被后来的修改取代的其他版本（即冲突版本）。
  List<TextVersion> conflictHeads(String etype, String id, String field) {
    final vs = textVersions(etype, id, field);
    if (vs.length < 2) return const [];
    final winner = vs.last;
    final out = <String, TextVersion>{};
    for (var i = 0; i < vs.length - 1; i++) {
      final v = vs[i];
      if (v.hash == winner.hash) continue;
      var superseded = false;
      for (var j = i + 1; j < vs.length; j++) {
        if (vs[j].parents.contains(v.hash)) {
          superseded = true;
          break;
        }
      }
      if (!superseded) out[v.hash] = v;
    }
    return out.values.toList();
  }

  /// 导入别的设备的改动（去重；顺序无关）。返回新增条数。
  int importOps(Iterable<Op> ops) {
    final types = <String>{};
    var added = 0;
    db.tx(() {
      for (final op in ops) {
        if (!op.valid) continue;
        if (op.device == deviceId && op.seq > _seq) _seq = op.seq; // 从备份恢复到同一台设备
        if (!_insertOp(op, pushed: true)) continue;
        hlc.observe(op.hlc);
        _project(op);
        types.add(op.etype);
        added++;
      }
    });
    _notify(types, remote: true);
    return added;
  }

  /// 从全部改动重建投影（升级、修复用）。
  void rebuildProjections() {
    db.tx(() {
      for (final spec in specs.values) {
        db.exec('DELETE FROM ${spec.table}');
      }
      db.exec('DELETE FROM textvers');
      final stmt = db.raw.prepare('SELECT body FROM ops ORDER BY hlc');
      try {
        for (final r in stmt.select()) {
          final m = _json(r['body'] as String);
          if (m is Map) _project(Op.fromJson(asMap(m)));
        }
      } finally {
        stmt.close();
      }
    });
    _notify(specs.keys.toSet());
  }

  // ───────────────────────── 同步支持 ─────────────────────────

  List<Op> opsOfDevice(String device, int fromSeq, int toSeq) => [
        for (final r in db.select('SELECT body FROM ops WHERE device = ? AND seq >= ? AND seq <= ? ORDER BY seq',
            [device, fromSeq, toSeq]))
          Op.fromJson(asMap(_json(r['body'] as String))),
      ];

  /// 某台设备的改动从第 1 条起连续收到了第几条。
  int knownSeq(String device) {
    if (device == deviceId) return _seq;
    var k = int.tryParse(db.meta('known:$device') ?? '') ?? 0;
    final start = k;
    for (final r in db.select('SELECT seq FROM ops WHERE device = ? AND seq > ? ORDER BY seq', [device, k])) {
      final s = r['seq'] as int;
      if (s == k + 1) {
        k = s;
      } else if (s > k + 1) {
        break;
      }
    }
    if (k != start) db.setMeta('known:$device', '$k');
    return k;
  }

  /// 本地存有哪些设备的改动。
  List<String> knownDevices() => [for (final r in db.select('SELECT DISTINCT device FROM ops')) r['device'] as String];

  void markPushed(int upToSeq) =>
      db.exec('UPDATE ops SET pushed = 1 WHERE device = ? AND seq <= ? AND pushed = 0', [deviceId, upToSeq]);

  int get unpushedCount =>
      asInt(db.select('SELECT COUNT(*) AS n FROM ops WHERE device = ? AND pushed = 0', [deviceId]).first['n']);

  /// 有本机改动还没推到任何远端的实体。
  Set<String> unsyncedEntityIds() =>
      {for (final r in db.select('SELECT DISTINCT eid FROM ops WHERE device = ? AND pushed = 0', [deviceId])) r['eid'] as String};

  int get opCount => asInt(db.select('SELECT COUNT(*) AS n FROM ops').first['n']);

  /// 某个实体的全部改动，按时间顺序（历史版本用）。
  List<Op> opsOf(String etype, String eid) => [
        for (final r in db.select('SELECT body FROM ops WHERE etype = ? AND eid = ? ORDER BY hlc', [etype, eid]))
          if (_json(r['body'] as String) case final Map<dynamic, dynamic> m) Op.fromJson(asMap(m)),
      ];

  /// 全部改动（备份用），按时间顺序。
  Iterable<Op> allOps() sync* {
    final stmt = db.raw.prepare('SELECT body FROM ops ORDER BY hlc');
    try {
      for (final r in stmt.select()) {
        final m = _json(r['body'] as String);
        if (m is Map) yield Op.fromJson(asMap(m));
      }
    } finally {
      stmt.close();
    }
  }

  void dispose() => _changes.close();
}
