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
  static const paper = 'paper';
  static const recording = 'recording';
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
    'start_date': FT.text, // 起止日期 yyyy-MM-dd
    'end_date': FT.text,
    'funding': FT.text, // 经费来源、基金号
    'noai': FT.bool, // 不发给大模型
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
    'cadence': FT.int, // 希望多少天至少见一次（0 = 不提醒）
    'noai': FT.bool,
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
    'status': FT.text, // planned 计划中 / live 进行中 / done 已结束
    'template': FT.text,
    'noai': FT.bool,
    'reporters': FT.json, // 按顺序汇报的人（人物 ID）
    'report_boxes': FT.json, // 每人汇报下的小框：进展、问题讨论、疑惑……
    'series': FT.text, // 所属的会议系列（每周组会等）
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
    'reporter': FT.text, // 记下这条时正在汇报的人（按人汇报的会议）
    'start': FT.text, // 计划开始日期 yyyy-MM-dd（甘特图用）
    'audio': FT.text, // 记下这条时正在录的录音（recording ID）
    'audio_ms': FT.int, // 在录音里的位置（毫秒）
    'supersedes': FT.text, // 调整后的决定 → 被它取代的旧决定
    'noai': FT.bool,
    'en': FT.text, // 英文版（翻译后保存）
    'ext': FT.text, // 别的软件里的出处（litdesk://…、reviewme://…），联动收进来的条目带着
    'repeat': FT.text, // 周期行动：daily / weekdays / weekly / biweekly / monthly / monthend；完成后自动排下一次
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
  ET.setting: EntitySpec(ET.setting, 'settings_synced', {'value': FT.json}),
  ET.view: EntitySpec(ET.view, 'views', {'name': FT.text, 'query': FT.json, 'sort': FT.real, 'deleted': FT.bool}),
  ET.paper: EntitySpec(ET.paper, 'papers', {
    'title': FT.text,
    'authors': FT.text,
    'year': FT.int,
    'venue': FT.text,
    'doi': FT.text,
    'url': FT.text,
    'endnote': FT.text, // EndNote 记录号（Record Number）
    'citekey': FT.text,
    'abstract': FT.mvr,
    'note': FT.mvr,
    'tags': FT.text,
    'archived': FT.bool,
    'created': FT.int,
    'deleted': FT.bool,
  }),
  ET.recording: EntitySpec(ET.recording, 'recordings', {
    'meeting': FT.text,
    'att': FT.text, // 音频附件 ID
    'started': FT.int,
    'duration': FT.int,
    'transcript': FT.json, // [{s, e, t, k}] 毫秒、文字、说话人
    'status': FT.text, // '' 未转写 / running / done / failed
    'error': FT.text,
    'asr': FT.text, // 用哪家转写的
    'created': FT.int,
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
  static const paper = 'paper'; // 记录/会议 → 文献
  static const from = 'from'; // 记录 → 记录：由哪条转来（问题 → 决定 → 行动 → 成果）
}

String linkId(String src, String rel, String dst) => '$src|$rel|$dst';

/// 记录的性质。
enum Kind {
  note('记录', '发言、事实、讨论'),
  idea('想法', '我自己的想法'),
  question('问题', '还没问或还没解决的问题'),
  decision('决定', '会上作出的决定，附理由'),
  action('行动', '要做的事：负责人、截止日'),
  answer('答案', '问题的答复'),
  milestone('成果', '论文、基金、开题答辩等成果和里程碑');

  const Kind(this.label, this.hint);

  final String label;
  final String hint;

  static Kind parse(String s) => Kind.values.firstWhere((k) => k.name == s, orElse: () => Kind.note);

  /// 速记时可选的类型（答案只在问题下面添加）。
  static const capture = [note, idea, question, decision, action];

  /// 可以手动选的全部类型。
  static const selectable = [note, idea, question, decision, action, milestone];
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
  Kind.decision: [StatusDef('active', '有效'), StatusDef('revised', '已调整')],
  Kind.idea: [
    StatusDef('new', '新想法', open: true),
    StatusDef('developing', '推进中', open: true),
    StatusDef('adopted', '已采纳'),
    StatusDef('parked', '搁置'),
  ],
  Kind.milestone: [StatusDef('planned', '计划中', open: true), StatusDef('achieved', '已达成'), StatusDef('dropped', '已放弃')],
};

String defaultStatus(Kind k) => statusDefs[k]?.first.key ?? '';

String statusLabel(Kind k, String s) =>
    statusDefs[k]?.firstWhere((d) => d.key == s, orElse: () => StatusDef(s, s)).label ?? s;

bool isOpenStatus(Kind k, String s) =>
    statusDefs[k]?.firstWhere((d) => d.key == s, orElse: () => StatusDef(s, s)).open ?? false;

List<String> openStatuses(Kind k) => [
  for (final d in statusDefs[k] ?? const <StatusDef>[])
    if (d.open) d.key,
];

const projectKinds = {'area': '研究方向', 'project': '项目', 'sub': '子课题', 'paper': '论文'};
const projectStatuses = {'active': '进行中', 'paused': '暂停', 'done': '已结题'};

/// 论文（写作中的稿件）的进度：构思 → 写作 → 投稿 → 审稿 → 修改 → 录用 → 发表。
const manuscriptStatuses = {
  'idea': '构思',
  'writing': '写作中',
  'internal': '内部修改',
  'submitted': '已投稿',
  'review': '审稿中',
  'revision': '返修',
  'accepted': '已录用',
  'published': '已发表',
  'dropped': '放弃',
};

/// 项目状态的文字（论文用写作进度）。
String projectStatusLabel(String kind, String status) =>
    (kind == 'paper' ? manuscriptStatuses[status] : projectStatuses[status]) ?? projectStatuses[status] ?? status;

/// 某类课题可选的状态。
Map<String, String> statusesForProjectKind(String kind) => kind == 'paper' ? manuscriptStatuses : projectStatuses;

/// 按人汇报时每人名下的默认小框。
const defaultReportBoxes = [
  Section('rb_progress', '进展'),
  Section('rb_problem', '问题讨论'),
  Section('rb_doubt', '疑惑'),
  Section('rb_advice', '建议'),
  Section('rb_next', '下一步'),
];

/// 列表展示用的颜色（人物头像、项目标签）。
const palette = [
  0xFF1F5FC8,
  0xFF0F9D8A,
  0xFFD9822B,
  0xFF8E44AD,
  0xFFC0392B,
  0xFF2E7D32,
  0xFF00838F,
  0xFF6D4C41,
  0xFFAD1457,
  0xFF455A64,
  0xFF5E35B1,
  0xFF9E9D24,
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
  String get startDate => asStr(raw['start_date']);
  String get endDate => asStr(raw['end_date']);
  String get funding => asStr(raw['funding']);
  bool get noai => asBool(raw['noai']);

  String get kindLabel => projectKinds[kind] ?? kind;
  String get statusLabel => projectStatusLabel(kind, status);
  bool get isManuscript => kind == 'paper';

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
  int get cadence => asInt(raw['cadence']);
  bool get noai => asBool(raw['noai']);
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
  bool get planned => status == 'planned';
  bool get noai => asBool(raw['noai']);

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

  String get series => asStr(raw['series']);

  /// 按顺序汇报的人。
  List<String> get reporters {
    final v = raw['reporters'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : const [];
    return [
      for (final e in list)
        if (asStr(e).isNotEmpty) asStr(e),
    ];
  }

  /// 每人汇报下的小框（没设就用默认的进展、问题讨论、疑惑、建议、下一步）。
  List<Section> get reportBoxes {
    final v = raw['report_boxes'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : const [];
    final out = [
      for (final e in list)
        if (e is Map && asStr(e['id']).isNotEmpty) Section(asStr(e['id']), asStr(e['name'])),
    ];
    return out.isEmpty ? defaultReportBoxes : out;
  }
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
  String get audio => asStr(raw['audio']);
  int get audioMs => asInt(raw['audio_ms']);
  String get reporter => asStr(raw['reporter']);
  String get start => asStr(raw['start']);
  String get supersedes => asStr(raw['supersedes']);
  bool get noai => asBool(raw['noai']);
  String get en => asStr(raw['en']);
  String get ext => asStr(raw['ext']);
  String get repeat => asStr(raw['repeat']);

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

class Paper extends EntityRow {
  Paper(this.raw);

  @override
  final Map<String, Object?> raw;

  String get title => asStr(raw['title']);
  String get authors => asStr(raw['authors']);
  int get year => asInt(raw['year']);
  String get venue => asStr(raw['venue']);
  String get doi => asStr(raw['doi']);
  String get url => asStr(raw['url']);
  String get endnote => asStr(raw['endnote']);
  String get citekey => asStr(raw['citekey']);
  String get abstract => asStr(raw['abstract']);
  String get note => asStr(raw['note']);
  String get tags => asStr(raw['tags']);
  bool get archived => asBool(raw['archived']);
  int get created => asInt(raw['created']);

  List<String> get authorList =>
      authors.split(RegExp(r'\s*;\s*|\s+and\s+')).map((a) => a.trim()).where((a) => a.isNotEmpty).toList();

  /// 第一作者姓氏 + 年份，例如 “Immerzeel 2020”“Long 等 2024”。
  String get short {
    final list = authorList;
    final first = list.firstOrNull ?? '';
    final family = first.contains(',')
        ? first.split(',').first.trim()
        : (RegExp(r'[一-鿿]').hasMatch(first) || !first.contains(' ') ? first : first.split(' ').last);
    final y = year > 0 ? ' $year' : '';
    if (family.isEmpty) return title.isEmpty ? (doi.isEmpty ? '未命名文献' : doi) : firstLine(title, max: 30);
    return '$family${list.length > 1 ? ' 等' : ''}$y';
  }

  String get display => title.isEmpty ? short : '$short · ${firstLine(title, max: 60)}';
}

/// 录音转写里的一句。
class TranscriptLine {
  const TranscriptLine(this.start, this.end, this.text, {this.speaker = ''});

  final int start;
  final int end;
  final String text;
  final String speaker;

  Map<String, Object> toJson() => {'s': start, 'e': end, 't': text, if (speaker.isNotEmpty) 'k': speaker};

  static TranscriptLine fromJson(Map<String, dynamic> m) =>
      TranscriptLine(asInt(m['s']), asInt(m['e']), asStr(m['t']), speaker: asStr(m['k']));
}

class Recording extends EntityRow {
  Recording(this.raw);

  @override
  final Map<String, Object?> raw;

  String get meeting => asStr(raw['meeting']);
  String get att => asStr(raw['att']);
  int get started => asInt(raw['started']);
  int get duration => asInt(raw['duration']);
  String get status => asStr(raw['status']);
  String get error => asStr(raw['error']);
  String get asr => asStr(raw['asr']);
  int get created => asInt(raw['created']);

  List<TranscriptLine> get transcript {
    final v = raw['transcript'];
    final list = v is String && v.isNotEmpty ? asList(_tryJson(v)) : const [];
    return [
      for (final e in list)
        if (e is Map) TranscriptLine.fromJson(asMap(e)),
    ];
  }

  String get transcriptText => transcript.map((l) => l.speaker.isEmpty ? l.text : '${l.speaker}：${l.text}').join('\n');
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
