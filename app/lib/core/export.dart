import 'dart:convert';

import 'package:archive/archive.dart';

import '../sync/blobs.dart';
import 'model.dart';
import 'notes.dart';
import 'repo.dart';
import 'store.dart';
import 'util.dart';

/// 导出成好读的 Markdown，以及完整备份（全部改动 + 附件）和恢复。
class Exporter {
  Exporter(this.notes, this.blobs);

  final Notes notes;
  final BlobStore blobs;

  Map<String, String> get _persons => {for (final p in notes.repo.persons()) p.id: p.name};

  String _entryLine(Entry e, Map<String, String> persons, {bool withDate = false}) {
    final who = e.speaker.isNotEmpty ? '**${persons[e.speaker] ?? '?'}**：' : '';
    final tag = switch (e.kind) {
      Kind.note => '',
      Kind.idea => '〔我的想法〕',
      Kind.question => '〔问题·${e.statusText}〕',
      Kind.decision => '〔决定〕',
      Kind.action => '〔行动·${e.statusText}〕',
      Kind.answer => '〔答〕',
      Kind.milestone => '〔成果·${e.statusText}〕',
    };
    final extra = [
      if (e.owner.isNotEmpty) '负责人：${persons[e.owner] ?? '?'}',
      if (e.due.isNotEmpty) '截止：${e.due}',
      if (withDate) fmtDate(e.createdTime),
    ];
    final b = StringBuffer('- $tag$who${e.body.trim().replaceAll('\n', '\n  ')}');
    if (extra.isNotEmpty) b.write('（${extra.join('，')}）');
    if (e.rationale.isNotEmpty) b.write('\n  - 理由：${e.rationale.trim().replaceAll('\n', '\n    ')}');
    if (e.kind == Kind.question) {
      for (final a in notes.repo.answersOf(e.id)) {
        final by = a.speaker.isNotEmpty ? '${persons[a.speaker] ?? '?'}：' : '';
        b.write('\n  - 答（${fmtDate(a.createdTime)}）：$by${a.body.trim()}');
      }
    }
    return b.toString();
  }

  /// 一场会议的 Markdown。[onlyIds] 不为空时只导出这些条目（对外纪要）。
  String meeting(String meetingId, {Set<String>? onlyIds, bool includeIdeas = true}) {
    final m = notes.repo.meeting(meetingId);
    if (m == null) return '';
    final persons = _persons;
    var entries = notes.repo.entriesOfMeeting(meetingId);
    if (onlyIds != null) entries = entries.where((e) => onlyIds.contains(e.id)).toList();
    if (!includeIdeas) entries = entries.where((e) => e.kind != Kind.idea).toList();
    final b = StringBuffer('# ${m.displayTitle}\n\n');
    b.writeln('- 类型：${m.mtype}');
    b.writeln('- 时间：${fmtDateTime(m.startTime)}');
    if (m.location.isNotEmpty) b.writeln('- 地点：${m.location}');
    final att = notes.repo.attendees(m.id).map((id) => persons[id] ?? '?').join('、');
    if (att.isNotEmpty) b.writeln('- 参会：$att');
    final proj = notes.repo.meetingProjects(m.id).map((id) => notes.repo.projectPath(id)).join('；');
    if (proj.isNotEmpty) b.writeln('- 项目：$proj');
    b.writeln();
    if (onlyIds == null && m.summary.trim().isNotEmpty) {
      b.writeln('## 摘要\n\n${m.summary.trim()}\n');
    }
    final sections = m.sections;
    final used = <String>{};
    for (final s in sections) {
      final list = entries.where((e) => e.section == s.id).toList();
      if (list.isEmpty) continue;
      used.add(s.id);
      b.writeln('## ${s.name}\n');
      for (final e in list) {
        b.writeln(_entryLine(e, persons));
      }
      b.writeln();
    }
    final rest = entries.where((e) => !used.contains(e.section)).toList();
    if (rest.isNotEmpty) {
      if (sections.isNotEmpty) b.writeln('## 其他\n');
      for (final e in rest) {
        b.writeln(_entryLine(e, persons));
      }
      b.writeln();
    }
    final decisions = entries.where((e) => e.kind == Kind.decision).toList();
    final actions = entries.where((e) => e.kind == Kind.action).toList();
    if (onlyIds != null && (decisions.isNotEmpty || actions.isNotEmpty)) {
      if (decisions.isNotEmpty) {
        b.writeln('## 决定汇总\n');
        for (final e in decisions) {
          b.writeln('- ${e.body.trim()}${e.rationale.isEmpty ? '' : '（理由：${e.rationale.trim()}）'}');
        }
        b.writeln();
      }
      if (actions.isNotEmpty) {
        b.writeln('## 行动项\n\n| 事项 | 负责人 | 截止 |\n|---|---|---|');
        for (final e in actions) {
          b.writeln('| ${e.body.trim().replaceAll('\n', ' ')} | ${persons[e.owner] ?? ''} | ${e.due} |');
        }
        b.writeln();
      }
    }
    return b.toString();
  }

  String person(String personId) {
    final p = notes.repo.person(personId);
    if (p == null) return '';
    final persons = _persons;
    final b = StringBuffer('# ${p.name}\n\n');
    for (final (k, v) in [
      ('角色', p.role),
      ('单位', p.org),
      ('职称', p.title),
      ('研究方向', p.research),
      ('邮箱', p.email),
      ('电话', p.phone),
      ('所在团队', p.groups),
      ('认识场合', p.met),
      ('别名', p.aliases),
    ]) {
      if (v.isNotEmpty) b.writeln('- $k：$v');
    }
    for (final e in p.extra) {
      b.writeln('- ${e.key}：${e.value}');
    }
    if (p.notes.isNotEmpty) b.writeln('\n## 档案备注\n\n${p.notes.trim()}');
    final meetings = notes.repo.meetings(personId: personId);
    if (meetings.isNotEmpty) {
      b.writeln('\n## 一起开过的会\n');
      for (final m in meetings) {
        b.writeln('- ${fmtDate(m.startTime)} ${m.displayTitle}');
      }
    }
    final entries = notes.repo.entries(EntryFilter(personIds: {personId}, limit: 100000));
    if (entries.isNotEmpty) {
      b.writeln('\n## 相关记录\n');
      for (final e in entries) {
        b.writeln(_entryLine(e, persons, withDate: true));
      }
    }
    return b.toString();
  }

  String project(String projectId) {
    final p = notes.repo.project(projectId);
    if (p == null) return '';
    final persons = _persons;
    final b = StringBuffer('# ${notes.repo.projectPath(projectId)}\n\n');
    b.writeln('- 类型：${p.kindLabel}');
    b.writeln('- 状态：${projectStatuses[p.status] ?? p.status}${p.archived ? '（已归档）' : ''}');
    if (p.description.isNotEmpty) b.writeln('\n${p.description.trim()}');
    final entries = notes.repo.entries(EntryFilter(projectIds: {projectId}, limit: 100000));
    final decisions = entries.where((e) => e.kind == Kind.decision).toList();
    if (decisions.isNotEmpty) {
      b.writeln('\n## 决策日志\n');
      for (final e in decisions) {
        b.writeln(_entryLine(e, persons, withDate: true));
      }
    }
    final others = entries.where((e) => e.kind != Kind.decision).toList();
    if (others.isNotEmpty) {
      b.writeln('\n## 记录\n');
      for (final e in others) {
        b.writeln(_entryLine(e, persons, withDate: true));
      }
    }
    return b.toString();
  }

  /// 全部数据导出成 Markdown 文件夹（zip）：会议、人物、项目、随手记，附件放在 attachments 里。
  Future<List<int>> allMarkdownZip() async {
    final a = Archive();
    final persons = _persons;
    final usedNames = <String>{};
    String unique(String path) {
      var p = path;
      var i = 2;
      while (!usedNames.add(p)) {
        p = path.replaceFirst(RegExp(r'\.md$'), ' ($i).md');
        i++;
      }
      return p;
    }

    for (final m in notes.repo.meetings(limit: 100000)) {
      final name = unique('会议/${fmtDate(m.startTime)} ${safeFileName(m.displayTitle)}.md');
      a.addFile(ArchiveFile.string(name, meeting(m.id)));
    }
    for (final p in notes.repo.persons()) {
      a.addFile(ArchiveFile.string(unique('人物/${safeFileName(p.name)}.md'), person(p.id)));
    }
    for (final p in notes.repo.projects()) {
      a.addFile(ArchiveFile.string(unique('项目/${safeFileName(notes.repo.projectPath(p.id).replaceAll(' / ', '-'))}.md'), project(p.id)));
    }
    final loose = notes.repo.entries(const EntryFilter(onlyStandalone: true, limit: 100000));
    if (loose.isNotEmpty) {
      final b = StringBuffer('# 随手记（不属于任何会议）\n\n');
      for (final e in loose) {
        b.writeln(_entryLine(e, persons, withDate: true));
      }
      a.addFile(ArchiveFile.string('随手记.md', b.toString()));
    }
    for (final att in notes.repo.allAttachments()) {
      final data = await blobs.read(att.sha);
      if (data != null) a.addFile(ArchiveFile.bytes(unique('附件/${att.sha.substring(0, 8)}-${safeFileName(att.name, max: 80)}'), data));
    }
    return ZipEncoder().encodeBytes(a);
  }

  /// 完整备份：全部改动（ops.jsonl，可恢复分类、关联、历史版本）+ 附件 + 当前数据快照（data.json，方便别的程序读）。
  Future<List<int>> backupZip(NoteStore store, {bool includeAudio = true}) async {
    final a = Archive();
    final ops = StringBuffer();
    var n = 0;
    for (final op in store.allOps()) {
      ops.writeln(jsonEncode(op.toJson()));
      n++;
    }
    a.addFile(ArchiveFile.string('ops.jsonl', ops.toString()));
    final snapshot = <String, dynamic>{};
    for (final spec in specs.values) {
      snapshot[spec.table] = [
        for (final r in store.db.select('SELECT * FROM ${spec.table}')) Map<String, Object?>.from(r)..remove('fv'),
      ];
    }
    a.addFile(ArchiveFile.string('data.json', const JsonEncoder.withIndent(' ').convert(snapshot)));
    var blobsN = 0;
    for (final att in notes.repo.allAttachments()) {
      if (!includeAudio && att.mime.startsWith('audio/')) continue;
      final data = await blobs.read(att.sha);
      if (data != null && a.findFile('blobs/${att.sha}') == null) {
        a.addFile(ArchiveFile.bytes('blobs/${att.sha}', data));
        blobsN++;
      }
    }
    a.addFile(ArchiveFile.string(
        'manifest.json',
        jsonEncode({
          'app': 'researchnote',
          'format': 1,
          'created': DateTime.now().toIso8601String(),
          'device': store.deviceId,
          'ops': n,
          'blobs': blobsN,
        })));
    return ZipEncoder().encodeBytes(a);
  }

  /// 从备份恢复：与现有数据合并（不会删除或覆盖已有内容），返回新增的改动条数。
  static Future<(int, int)> restore(NoteStore store, BlobStore blobs, List<int> zipBytes) async {
    final a = ZipDecoder().decodeBytes(zipBytes);
    final manifest = a.findFile('manifest.json');
    if (manifest == null || asMap(jsonDecode(utf8.decode(manifest.content)))['app'] != 'researchnote') {
      throw const FormatException('这不是 ResearchNote 的备份文件');
    }
    final opsFile = a.findFile('ops.jsonl');
    final ops = <Op>[];
    if (opsFile != null) {
      for (final line in const LineSplitter().convert(utf8.decode(opsFile.content))) {
        if (line.trim().isEmpty) continue;
        ops.add(Op.fromJson(asMap(jsonDecode(line))));
      }
    }
    var blobsN = 0;
    for (final f in a.files) {
      if (!f.isFile || !f.name.startsWith('blobs/')) continue;
      final sha = f.name.substring(6);
      if (!blobs.has(sha) && await blobs.write(sha, f.content)) blobsN++;
    }
    final added = store.importOps(ops);
    return (added, blobsN);
  }
}
