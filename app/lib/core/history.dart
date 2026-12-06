import 'dart:convert';

import 'model.dart';
import 'notes.dart';
import 'store.dart';
import 'util.dart';

/// 一次改动（历史版本页的一行）。
class HistoryItem {
  HistoryItem({required this.time, required this.device, required this.changes, required this.op});

  final DateTime time;
  final String device;

  /// （字段名称，新值的文字）
  final List<(String, String)> changes;
  final Op op;
}

const _entryFields = {
  'body': '正文',
  'kind': '类型',
  'status': '状态',
  'owner': '负责人',
  'due': '截止',
  'rationale': '理由',
  'speaker': '谁说的',
  'meeting': '所在会议',
  'section': '主题框',
  'tags': '标签',
  'share': '可分享',
  'pinned': '置顶',
  'filed': '已整理',
  'deleted': '删除',
  'parent': '所属问题',
  'supersedes': '取代',
  'noai': '不发给 AI',
  'en': '英文版',
  'resolved_at': '解决时间',
  'done_at': '完成时间',
  'audio': '录音',
  'audio_ms': '录音位置',
  'origin': '来源',
};

const _relLabels = {
  Rel.person: '人物',
  Rel.project: '项目',
  Rel.paper: '文献',
  Rel.attendee: '参会人',
  Rel.agenda: '议程',
  Rel.member: '成员',
};

/// 一条记录（或会议、人物、项目）的全部改动，新的在前；包括它发出的关联的增减。
List<HistoryItem> entityHistory(Notes notes, String etype, String id) {
  final store = notes.store;
  final repo = notes.repo;
  final names = <String, String>{};
  String nameOf(String id) => names.putIfAbsent(id, () {
        if (id.isEmpty) return '（无）';
        final p = repo.person(id);
        if (p != null) return p.name;
        final pr = repo.project(id);
        if (pr != null) return repo.projectPath(id);
        final m = repo.meeting(id);
        if (m != null) return m.displayTitle;
        final pa = repo.paper(id);
        if (pa != null) return pa.short;
        final e = repo.entry(id);
        if (e != null) return firstLine(e.body, max: 30);
        return id;
      });
  final kindNow = etype == ET.entry ? repo.entry(id)?.kind : null;

  String fmt(String field, Object? v) {
    switch (field) {
      case 'kind':
        return Kind.parse(asStr(v)).label;
      case 'status':
        return kindNow == null ? asStr(v) : statusLabel(kindNow, asStr(v));
      case 'owner' || 'speaker' || 'meeting' || 'parent' || 'supersedes':
        return nameOf(asStr(v));
      case 'share' || 'pinned' || 'filed' || 'noai':
        return asBool(v) ? '是' : '否';
      case 'deleted':
        return asBool(v) ? '已删除' : '已恢复';
      case 'resolved_at' || 'done_at' || 'created' || 'start' || 'ends':
        final ms = asInt(v);
        return ms == 0 ? '（清除）' : fmtDateTime(fromMs(ms));
      case 'audio_ms':
        final s = asInt(v) ~/ 1000;
        return '${s ~/ 60}:${two(s % 60)}';
    }
    final s = asStr(v);
    return s.isEmpty ? '（空）' : s;
  }

  final out = <HistoryItem>[];
  for (final op in store.opsOf(etype, id)) {
    final changes = <(String, String)>[
      for (final e in op.fields.entries)
        if (e.key != 'sort' && e.key != 'created') (_entryFields[e.key] ?? e.key, fmt(e.key, e.value)),
    ];
    if (changes.isNotEmpty) out.add(HistoryItem(time: _hlcTime(op.hlc), device: op.device, changes: changes, op: op));
  }
  // 这条记录发出的关联（@人物、#项目、文献）
  for (final r in store.db.select("SELECT body FROM ops WHERE etype = 'link' AND eid LIKE ? ORDER BY hlc", ['$id|%'])) {
    final op = _decode(asStr(r['body']));
    if (op == null) continue;
    final parts = op.eid.split('|');
    if (parts.length != 3 || parts[0] != id) continue;
    final active = op.fields.containsKey('active') ? asBool(op.fields['active']) : true;
    out.add(HistoryItem(
      time: _hlcTime(op.hlc),
      device: op.device,
      changes: [('${active ? '关联' : '取消关联'}${_relLabels[parts[1]] ?? parts[1]}', nameOf(parts[2]))],
      op: op,
    ));
  }
  out.sort((a, b) => b.op.hlc.compareTo(a.op.hlc));
  return out;
}

DateTime _hlcTime(String hlc) => fromMs(int.tryParse(hlc.split('-').first) ?? 0);

Op? _decode(String body) {
  try {
    final m = asMap(jsonDecode(body));
    return m.isEmpty ? null : Op.fromJson(m);
  } catch (_) {
    return null;
  }
}
