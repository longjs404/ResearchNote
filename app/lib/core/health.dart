import 'model.dart';
import 'notes.dart';
import 'util.dart';

/// 数据体检的一项。
class HealthIssue {
  const HealthIssue(this.title, this.detail, {this.count = 0, this.fixable = false, this.level = 1});

  final String title;
  final String detail;
  final int count;
  final bool fixable;

  /// 0 = 信息，1 = 提醒，2 = 需要处理
  final int level;
}

class HealthReport {
  HealthReport(this.issues, this.stats);

  final List<HealthIssue> issues;
  final Map<String, int> stats;

  bool get clean => issues.every((i) => i.level == 0);
}

Set<String> _liveIds(Notes notes) {
  final ids = <String>{};
  for (final t in const ['entries', 'meetings', 'persons', 'projects', 'papers', 'recordings']) {
    for (final r in notes.store.db.select('SELECT id FROM $t WHERE deleted = 0')) {
      ids.add(r['id'] as String);
    }
  }
  return ids;
}

/// 体检：失效的关联、会议已删除的记录、孤立的答案、本机缺失的附件、编辑冲突、重名人物、没录完的录音。
HealthReport checkHealth(Notes notes, {required bool Function(String sha) hasBlob}) {
  final db = notes.store.db;
  final repo = notes.repo;
  final live = _liveIds(notes);
  final issues = <HealthIssue>[];

  final dangling = [
    for (final r in db.select('SELECT src, dst FROM links WHERE active = 1'))
      if (!live.contains(r['src']) || !live.contains(r['dst'])) r,
  ].length;
  if (dangling > 0) {
    issues.add(HealthIssue('失效的关联', '指向已删除的记录、会议、人物或项目；不影响使用，修复后列表更干净', count: dangling, fixable: true));
  }
  final orphanEntries = [
    for (final r in db.select("SELECT id, meeting FROM entries WHERE deleted = 0 AND meeting != ''"))
      if (!live.contains(r['meeting'])) r['id'] as String,
  ];
  if (orphanEntries.isNotEmpty) {
    issues.add(HealthIssue('所在会议已删除的记录', '修复后变成随手记，内容不丢', count: orphanEntries.length, fixable: true, level: 2));
  }
  final orphanAnswers = [
    for (final r in db.select("SELECT id, parent FROM entries WHERE deleted = 0 AND kind = 'answer'"))
      if (!live.contains(r['parent'])) r['id'] as String,
  ];
  if (orphanAnswers.isNotEmpty) {
    issues.add(HealthIssue('找不到问题的答案', '对应的问题已删除；修复后改为普通记录', count: orphanAnswers.length, fixable: true));
  }
  final missing = repo.allAttachments().where((a) => !hasBlob(a.sha)).length;
  if (missing > 0) {
    issues.add(HealthIssue('本机还没有的附件', '在别的设备上添加的附件，打开时会自动下载；也可以在 设置 › 同步 里一次下载全部', count: missing, level: 0));
  }
  final conflicts = repo.conflicts().length;
  if (conflicts > 0) {
    issues.add(HealthIssue('编辑冲突', '两台设备改了同一段文字，两个版本都保留着；到 设置 › 数据 › 冲突 里合并', count: conflicts, level: 2));
  }
  final byName = <String, int>{};
  for (final p in repo.persons()) {
    final k = p.name.trim().toLowerCase();
    if (k.isNotEmpty) byName[k] = (byName[k] ?? 0) + 1;
  }
  final dupNames = byName.values.where((n) => n > 1).length;
  if (dupNames > 0) {
    issues.add(HealthIssue('重名的人物', '可能是同一个人建了两份档案：在人物页 › 更多 › 合并到…', count: dupNames, level: 0));
  }
  final now = DateTime.now().millisecondsSinceEpoch;
  final broken = [
    for (final r in db.select("SELECT id, started FROM recordings WHERE deleted = 0 AND att = ''"))
      if (now - asInt(r['started']) > const Duration(hours: 12).inMilliseconds) r['id'] as String,
  ];
  if (broken.isNotEmpty) {
    issues.add(HealthIssue('没有保存成功的录音', '录音中途退出了应用，没有音频；修复后删除这些空记录', count: broken.length, fixable: true));
  }
  final stats = {
    '改动记录': notes.store.opCount,
    '记录': asInt(db.select("SELECT COUNT(*) AS n FROM entries WHERE deleted = 0 AND kind != 'answer'").first['n']),
    '会议': asInt(db.select('SELECT COUNT(*) AS n FROM meetings WHERE deleted = 0').first['n']),
    '人物': asInt(db.select('SELECT COUNT(*) AS n FROM persons WHERE deleted = 0').first['n']),
    '项目': asInt(db.select('SELECT COUNT(*) AS n FROM projects WHERE deleted = 0').first['n']),
    '文献': asInt(db.select('SELECT COUNT(*) AS n FROM papers WHERE deleted = 0').first['n']),
    '附件': repo.allAttachments().length,
    '未上传的改动': notes.store.unpushedCount,
  };
  return HealthReport(issues, stats);
}

/// 修复能自动修的问题，返回处理了多少处。
int fixHealth(Notes notes) {
  final db = notes.store.db;
  final store = notes.store;
  final live = _liveIds(notes);
  var n = 0;
  db.tx(() {
    for (final r in db.select('SELECT src, rel, dst FROM links WHERE active = 1')) {
      if (!live.contains(r['src']) || !live.contains(r['dst'])) {
        store.setLink(r['src'] as String, r['rel'] as String, r['dst'] as String, active: false);
        n++;
      }
    }
    for (final r in db.select("SELECT id, meeting FROM entries WHERE deleted = 0 AND meeting != ''")) {
      if (!live.contains(r['meeting'])) {
        store.update(ET.entry, r['id'] as String, {'meeting': '', 'section': ''});
        n++;
      }
    }
    for (final r in db.select("SELECT id, parent FROM entries WHERE deleted = 0 AND kind = 'answer'")) {
      if (!live.contains(r['parent'])) {
        store.update(ET.entry, r['id'] as String, {'kind': Kind.note.name, 'parent': '', 'status': ''});
        n++;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final r in db.select("SELECT id, started FROM recordings WHERE deleted = 0 AND att = ''")) {
      if (now - asInt(r['started']) > const Duration(hours: 12).inMilliseconds) {
        store.delete(ET.recording, r['id'] as String);
        n++;
      }
    }
  });
  return n;
}
