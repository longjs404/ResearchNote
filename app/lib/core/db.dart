import 'package:sqlite3/sqlite3.dart';

import 'model.dart';

/// 本地数据库。`ops` 表（所有改动）是唯一的“真相”，其余表都是由改动推导出来的投影，可随时重建。
class AppDatabase {
  AppDatabase._(this.raw, {required this.inMemory}) {
    _migrate();
  }

  factory AppDatabase.open(String path) => AppDatabase._(sqlite3.open(path), inMemory: false);

  factory AppDatabase.memory() => AppDatabase._(sqlite3.openInMemory(), inMemory: true);

  final Database raw;
  final bool inMemory;

  /// 投影的版本：改了投影规则或加了字段就加一，启动时自动从 ops 重建。
  /// 3：1.2 加了汇报人、汇报栏目、会议系列、开始日期——老版本收到这些字段时没有列可写，升级后重建才补得上。
  /// 4：1.4 加了记录的出处链接（ext）和周期（repeat）。
  static const projectionVersion = 4;

  static const _base = '''
CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ops(
  id TEXT PRIMARY KEY, device TEXT NOT NULL, seq INTEGER NOT NULL, hlc TEXT NOT NULL,
  etype TEXT NOT NULL, eid TEXT NOT NULL, body TEXT NOT NULL, pushed INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_ops_dev ON ops(device, seq);
CREATE INDEX IF NOT EXISTS ix_ops_ent ON ops(etype, eid);
CREATE INDEX IF NOT EXISTS ix_ops_unpushed ON ops(pushed, device);
CREATE TABLE IF NOT EXISTS textvers(
  etype TEXT NOT NULL, eid TEXT NOT NULL, field TEXT NOT NULL, op TEXT NOT NULL, hlc TEXT NOT NULL,
  hash TEXT NOT NULL, parents TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(op, field)
);
CREATE INDEX IF NOT EXISTS ix_textvers ON textvers(etype, eid, field);
CREATE TABLE IF NOT EXISTS blob_state(sha TEXT NOT NULL, remote TEXT NOT NULL, PRIMARY KEY(sha, remote));
''';

  static const _indexes = '''
CREATE INDEX IF NOT EXISTS ix_entries_meeting ON entries(meeting, sort);
CREATE INDEX IF NOT EXISTS ix_entries_kind ON entries(kind, status);
CREATE INDEX IF NOT EXISTS ix_entries_created ON entries(created);
CREATE INDEX IF NOT EXISTS ix_entries_parent ON entries(parent);
CREATE INDEX IF NOT EXISTS ix_entries_filed ON entries(filed, deleted);
CREATE INDEX IF NOT EXISTS ix_links_src ON links(src, rel);
CREATE INDEX IF NOT EXISTS ix_links_dst ON links(dst, rel);
CREATE INDEX IF NOT EXISTS ix_meetings_start ON meetings(start);
CREATE INDEX IF NOT EXISTS ix_projects_parent ON projects(parent);
CREATE INDEX IF NOT EXISTS ix_attachments_owner ON attachments(owner);
''';

  static String _colType(FT t) => switch (t) {
    FT.int || FT.bool => 'INTEGER NOT NULL DEFAULT 0',
    FT.real => 'REAL NOT NULL DEFAULT 0',
    _ => "TEXT NOT NULL DEFAULT ''",
  };

  void _migrate() {
    if (!inMemory) raw.execute('PRAGMA journal_mode=WAL');
    raw.execute('PRAGMA foreign_keys=OFF');
    raw.execute(_base);
    for (final spec in specs.values) {
      final cols = [
        'id TEXT PRIMARY KEY',
        for (final e in spec.fields.entries) '${e.key} ${_colType(e.value)}',
        "fv TEXT NOT NULL DEFAULT '{}'",
        "created_hlc TEXT NOT NULL DEFAULT ''",
        "updated_hlc TEXT NOT NULL DEFAULT ''",
        'conflict INTEGER NOT NULL DEFAULT 0',
      ];
      raw.execute('CREATE TABLE IF NOT EXISTS ${spec.table}(${cols.join(', ')})');
      // 新版本加的字段：给老表补上列
      final have = {for (final r in raw.select('PRAGMA table_info(${spec.table})')) r['name'] as String};
      for (final e in spec.fields.entries) {
        if (!have.contains(e.key)) raw.execute('ALTER TABLE ${spec.table} ADD COLUMN ${e.key} ${_colType(e.value)}');
      }
      for (final extra in const ['fv', 'created_hlc', 'updated_hlc', 'conflict']) {
        if (!have.contains(extra)) {
          final t = extra == 'conflict' ? 'INTEGER NOT NULL DEFAULT 0' : "TEXT NOT NULL DEFAULT ''";
          raw.execute('ALTER TABLE ${spec.table} ADD COLUMN $extra $t');
        }
      }
    }
    raw.execute(_indexes);
  }

  ResultSet select(String sql, [List<Object?> params = const []]) => raw.select(sql, params);

  void exec(String sql, [List<Object?> params = const []]) => raw.execute(sql, params);

  int _txDepth = 0;

  T tx<T>(T Function() body) {
    if (_txDepth > 0) return body();
    raw.execute('BEGIN');
    _txDepth++;
    try {
      final r = body();
      _txDepth--;
      raw.execute('COMMIT');
      return r;
    } catch (_) {
      _txDepth--;
      raw.execute('ROLLBACK');
      rethrow;
    }
  }

  String? meta(String k) {
    final r = raw.select('SELECT v FROM meta WHERE k = ?', [k]);
    return r.isEmpty ? null : r.first['v'] as String;
  }

  void setMeta(String k, String v) =>
      raw.execute('INSERT INTO meta(k, v) VALUES(?, ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v', [k, v]);

  void close() => raw.close();
}
