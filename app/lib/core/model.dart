import 'dart:convert';

import 'util.dart';

/// 实体类型。
abstract final class ET {
  static const project = 'project';
  static const person = 'person';
  static const meeting = 'meeting';
  static const entry = 'entry';
  static const link = 'link';
  static const attachment = 'attachment';
  static const template = 'template';
  static const setting = 'setting';
  static const view = 'view';
}

/// 字段类型。`mvr` 是长文本：保留每个版本，两台设备同时修改时能看到两个版本。
enum FT { text, int, real, bool, json, mvr }

class EntitySpec {
  const EntitySpec(this.type, this.table, this.fields);

  final String type;
  final String table;
  final Map<String, FT> fields;

  bool isMvr(String f) => fields[f] == FT.mvr;
}

/// 所有实体的字段。改动（op）只记录字段的新值；表结构由这里生成，加字段时老数据自动兼容。
const specs = <String, EntitySpec>{
  ET.project: EntitySpec(ET.project, 'projects', {
    'name': FT.text,
    'kind': FT.text, // area 研究方向 / project 项目 / sub 子课题
    'parent': FT.text,
    'status': FT.text, // active / paused / done
    'aliases': FT.text,
    'color': FT.int,
    'description': FT.mvr,
    'archived': FT.bool,
    'sort': FT.real,
    'created': FT.int,
    'deleted': FT.bool,
  }),
  ET.person: EntitySpec(ET.person, 'persons', {
    'name': FT.text,
    'aliases': FT.text,
    'role': FT.text,
    'org': FT.text,
    'title': FT.text,
    'email': FT.text,
    'phone': FT.text,
    'research': FT.text,
    'groups': FT.text,
    'met': FT.text,
    'notes': FT.mvr,
    'extra': FT.json,
    'is_me': FT.bool,
    'archived': FT.bool,
    'color': FT.int,
    'created': FT.int,
    'deleted': FT.bool,
  }),
  ET.meeting: EntitySpec(ET.meeting, 'meetings', {
    'title': FT.text,
    'mtype': FT.text,
    'start': FT.int,
    'ends': FT.int,
    'location': FT.text,
    'sections': FT.json,
    'summary': FT.mvr,
    'status': FT.text, // live / done
    'template': FT.text,
    'created': FT.int,
    'deleted': FT.bool,
  }),
  ET.entry: EntitySpec(ET.entry, 'entries', {
    'meeting': FT.text,
    'section': FT.text,
    'kind': FT.text,
    'body': FT.mvr,
    'speaker': FT.text,
    'status': FT.text,
    'owner': FT.text,
    'due': FT.text,
    'rationale': FT.mvr,
    'parent': FT.text,
    'resolved_at': FT.int,
    'done_at': FT.int,
    'share': FT.bool,
    'pinned': FT.bool,
    'filed': FT.bool,
    'sort': FT.real,
    'created': FT.int,
    'tags': FT.text,
    'origin': FT.text,
    'deleted': FT.bool,
  }),
  ET.link: EntitySpec(ET.link, 'links', {
    'src': FT.text,
    'rel': FT.text,
    'dst': FT.text,
    'active': FT.bool,
    'created': FT.int,
  }),
  ET.attachment: EntitySpec(ET.attachment, 'attachments', {
    'owner': FT.text,
    'name': FT.text,
    'mime': FT.text,
    'size': FT.int,
    'sha': FT.text,
    'created': FT.int,
    'deleted': FT.bool,
  }),
  ET.template: EntitySpec(ET.template, 'templates', {
    'name': FT.text,
    'mtype': FT.text,
    'sections': FT.json,
    'sort': FT.real,
    'deleted': FT.bool,
  }),
  ET.setting: EntitySpec(ET.setting, 'settings_synced', {
    'value': FT.json,
  }),
  ET.view: EntitySpec(ET.view, 'views', {
    'name': FT.text,
    'query': FT.json,
    'sort': FT.real,
    'deleted': FT.bool,
  }),
};

/// 关联类型。
abstract final class Rel {
  static const person = 'person'; // 记录 → 人物（@提到、问谁）
  static const project = 'project'; // 记录/会议 → 项目
  static const attendee = 'attendee'; // 会议 → 参会人
  static const agenda = 'agenda'; // 会议 → 带入议程的问题
  static const member = 'member'; // 人物 → 项目（参与成员）
}

String linkId(String src, String rel, String dst) => '$src|$rel|$dst';

/// 记录的性质。
enum Kind {
  note('记录', '发言、事实、讨论'),
  idea('想法', '我自己的想法'),
  question('问题', '还没问或还没解决的问题'),
  decision('决定', '会上作出的决定，附理由'),
  action('行动', '要做的事：负责人、截止日'),
  answer('答案', '问题的答复');

  const Kind(this.label, this.hint);

  final String label;
  final String hint;

  static Kind parse(String s) => Kind.values.firstWhere((k) => k.name == s, orElse: () => Kind.note);

  /// 速记时可选的类型（答案只在问题下面添加）。
  static const capture = [note, idea, question, decision, action];
}

/// 各类记录的状态。
class StatusDef {
  const StatusDef(this.key, this.label, {this.open = false});

  final String key;
  final String label;

  /// 算作“未解决/未完成”。
  final bool open;
}

const statusDefs = <Kind, List<StatusDef>>{
  Kind.question: [
    StatusDef('open', '待问', open: true),
    StatusDef('asked', '已问待答', open: true),
    StatusDef('resolved', '已解决'),
    StatusDef('dropped', '不再需要'),
  ],
  Kind.action: [
    StatusDef('todo', '待办', open: true),
    StatusDef('doing', '进行中', open: true),
    StatusDef('done', '已完成'),
    StatusDef('cancelled', '已取消'),
  ],
  Kind.decision: [
    StatusDef('active', '有效'),
    StatusDef('revised', '已调整'),
  ],
  Kind.idea: [
    StatusDef('new', '新想法', open: true),
    StatusDef('developing', '推进中', open: true),
    StatusDef('adopted', '已采纳'),
    StatusDef('parked', '搁置'),
  ],
};

String defaultStatus(Kind k) => statusDefs[k]?.first.key ?? '';

String statusLabel(Kind k, String s) =>
    statusDefs[k]?.firstWhere((d) => d.key == s, orElse: () => StatusDef(s, s)).label ?? s;

bool isOpenStatus(Kind k, String s) =>
    statusDefs[k]?.firstWhere((d) => d.key == s, orElse: () => StatusDef(s, s)).open ?? false;

List<String> openStatuses(Kind k) => [for (final d in statusDefs[k] ?? const <StatusDef>[]) if (d.open) d.key];

const projectKinds = {'area': '研究方向', 'project': '项目', 'sub': '子课题'};
const projectStatuses = {'active': '进行中', 'paused': '暂停', 'done': '已结题'};

/// 列表展示用的颜色（人物头像、项目标签）。
const palette = [
  0xFF1F5FC8, 0xFF0F9D8A, 0xFFD9822B, 0xFF8E44AD, 0xFFC0392B, 0xFF2E7D32,
  0xFF00838F, 0xFF6D4C41, 0xFFAD1457, 0xFF455A64, 0xFF5E35B1, 0xFF9E9D24,
];

int colorFor(String id) => palette[id.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff) % palette.length];

// ───────────────────────── 数据对象 ─────────────────────────

abstract class EntityRow {
  Map<String, Object?> get raw;

  String get id => asStr(raw['id']);

  bool get conflict => asBool(raw['conflict']);
}

class Project extends EntityRow {
  Project(this.raw);

  @override
  final Map<String, Object?> raw;

  String get name => asStr(raw['name']);
  String get kind => asStr(raw['kind'], 'project').isEmpty ? 'project' : asStr(raw['kind']);
  String get parent => asStr(raw['parent']);
  String get status => asStr(raw['status']).isEmpty ? 'active' : asStr(raw['status']);
  String get aliases => asStr(raw['aliases']);
  String get description => asStr(raw['description']);
  bool get archived => asBool(raw['archived']);
  double get sort => asDouble(raw['sort']);
  int get created => asInt(raw['created']);
  int get color => asInt(raw['color']) == 0 ? colorFor(id) : asInt(raw['color']);

  String get kindLabel => projectKinds[kind] ?? kind;

  List<String> get aliasList => splitList(aliases);
}

class Person extends EntityRow {
  Person(this.raw);

  @override
  final Map<String, Object?> raw;

  String get name => asStr(raw['name']);
  String get aliases => asStr(raw['aliases']);
  String get role => asStr(raw['role']);
  String get org => asStr(raw['org']);
  String get title => asStr(raw['title']);
  String get email => asStr(raw['email']);
  String get phone => asStr(raw['phone']);
  String get research => asStr(raw['research']);
  String get groups => asStr(raw['groups']);
  String get met => asStr(raw['met']);
  String get notes => asStr(raw['notes']);
  bool get isMe => asBool(raw['is_me']);
  bool get archived => asBool(raw['archived']);
  int get created => asInt(raw['created']);
  int get color => asInt(raw['color']) == 0 ? colorFor(id) : asInt(raw['color']);

  /// 自定义字段 [{k, v}]。
  List<MapEntry<String, String>> get extra {
    final v = raw['extra'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : const [];
    return [
      for (final e in list)
        if (e is Map) MapEntry(asStr(e['k']), asStr(e['v'])),
    ];
  }

  List<String> get aliasList => splitList(aliases);

  String get initial => name.isEmpty ? '?' : String.fromCharCodes(name.runes.take(name.runes.first < 0x2E80 ? 2 : 1));

  String get subtitle => [role, org, title].where((s) => s.isNotEmpty).join(' · ');
}

class Section {
  const Section(this.id, this.name);

  final String id;
  final String name;

  Map<String, String> toJson() => {'id': id, 'name': name};
}

class Meeting extends EntityRow {
  Meeting(this.raw);

  @override
  final Map<String, Object?> raw;

  String get title => asStr(raw['title']);
  String get mtype => asStr(raw['mtype']);
  int get start => asInt(raw['start']);
  int get ends => asInt(raw['ends']);
  String get location => asStr(raw['location']);
  String get summary => asStr(raw['summary']);
  String get status => asStr(raw['status']).isEmpty ? 'live' : asStr(raw['status']);
  String get template => asStr(raw['template']);
  int get created => asInt(raw['created']);
  bool get live => status == 'live';

  DateTime get startTime => fromMs(start == 0 ? created : start);

  List<Section> get sections {
    final v = raw['sections'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : const [];
    return [
      for (final e in list)
        if (e is Map && asStr(e['id']).isNotEmpty) Section(asStr(e['id']), asStr(e['name'])),
    ];
  }

  String get displayTitle => title.isNotEmpty ? title : '${mtype.isEmpty ? '会议' : mtype} ${fmtDate(startTime)}';
}

class Entry extends EntityRow {
  Entry(this.raw);

  @override
  final Map<String, Object?> raw;

  String get meeting => asStr(raw['meeting']);
  String get section => asStr(raw['section']);
  Kind get kind => Kind.parse(asStr(raw['kind']));
  String get body => asStr(raw['body']);
  String get speaker => asStr(raw['speaker']);
  String get status => asStr(raw['status']).isEmpty ? defaultStatus(kind) : asStr(raw['status']);
  String get owner => asStr(raw['owner']);
  String get due => asStr(raw['due']);
  String get rationale => asStr(raw['rationale']);
  String get parent => asStr(raw['parent']);
  int get resolvedAt => asInt(raw['resolved_at']);
  int get doneAt => asInt(raw['done_at']);
  bool get share => asBool(raw['share']);
  bool get pinned => asBool(raw['pinned']);
  bool get filed => asBool(raw['filed']);
  double get sort => asDouble(raw['sort']);
  int get created => asInt(raw['created']);
  String get tags => asStr(raw['tags']);
  String get origin => asStr(raw['origin']);
  bool get deleted => asBool(raw['deleted']);

  DateTime get createdTime => fromMs(created);

  bool get open => isOpenStatus(kind, status);

  String get statusText => statusLabel(kind, status);

  List<String> get tagList => tags.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
}

class Attachment extends EntityRow {
  Attachment(this.raw);

  @override
  final Map<String, Object?> raw;

  String get owner => asStr(raw['owner']);
  String get name => asStr(raw['name']);
  String get mime => asStr(raw['mime']);
  int get size => asInt(raw['size']);
  String get sha => asStr(raw['sha']);
  int get created => asInt(raw['created']);

  bool get isImage => mime.startsWith('image/');
}

class Template extends EntityRow {
  Template(this.raw);

  @override
  final Map<String, Object?> raw;

  String get name => asStr(raw['name']);
  String get mtype => asStr(raw['mtype']);
  double get sort => asDouble(raw['sort']);

  List<String> get sections {
    final v = raw['sections'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : (v is List ? v : const []);
    return [for (final e in list) asStr(e)];
  }

  bool get builtin => id.startsWith('builtin:');
}

class SavedView extends EntityRow {
  SavedView(this.raw);

  @override
  final Map<String, Object?> raw;

  String get name => asStr(raw['name']);

  Map<String, dynamic> get query {
    final v = raw['query'];
    return v is String && v.isNotEmpty ? asMap(_tryJson(v)) : <String, dynamic>{};
  }
}

/// 一个长文本字段的某个版本。
class TextVersion {
  const TextVersion({
    required this.op,
    required this.hlc,
    required this.hash,
    required this.parents,
    required this.value,
    required this.device,
  });

  final String op;
  final String hlc;
  final String hash;
  final List<String> parents;
  final String value;
  final String device;

  DateTime get time => fromMs(int.tryParse(hlc.split('-').first) ?? 0);
}

Object? _tryJson(String s) {
  try {
    return jsonDecode(s);
  } catch (_) {
    return null;
  }
}
