import 'model.dart';
import 'store.dart';
import 'util.dart';

/// 记录筛选条件（搜索页、人物页、项目页、各分区共用）。
class EntryFilter {
  const EntryFilter({
    this.text = '',
    this.kinds = const {},
    this.statuses = const {},
    this.personIds = const {},
    this.projectIds = const {},
    this.includeSubprojects = true,
    this.meetingId,
    this.from,
    this.to,
    this.onlyOpen = false,
    this.onlyStandalone = false,
    this.ownerIds = const {},
    this.limit = 500,
  });

  final String text;
  final Set<Kind> kinds;
  final Set<String> statuses;
  final Set<String> personIds;
  final Set<String> projectIds;
  final bool includeSubprojects;
  final String? meetingId;
  final DateTime? from;
  final DateTime? to;
  final bool onlyOpen;
  final bool onlyStandalone;
  final Set<String> ownerIds;
  final int limit;

  bool get isEmpty =>
      text.trim().isEmpty &&
      kinds.isEmpty &&
      statuses.isEmpty &&
      personIds.isEmpty &&
      projectIds.isEmpty &&
      meetingId == null &&
      from == null &&
      to == null &&
      !onlyOpen &&
      ownerIds.isEmpty;

  EntryFilter copyWith({
    String? text,
    Set<Kind>? kinds,
    Set<String>? statuses,
    Set<String>? personIds,
    Set<String>? projectIds,
    bool? includeSubprojects,
    String? meetingId,
    DateTime? from,
    DateTime? to,
    bool clearDates = false,
    bool? onlyOpen,
    Set<String>? ownerIds,
  }) =>
      EntryFilter(
        text: text ?? this.text,
        kinds: kinds ?? this.kinds,
        statuses: statuses ?? this.statuses,
        personIds: personIds ?? this.personIds,
        projectIds: projectIds ?? this.projectIds,
        includeSubprojects: includeSubprojects ?? this.includeSubprojects,
        meetingId: meetingId ?? this.meetingId,
        from: clearDates ? null : (from ?? this.from),
        to: clearDates ? null : (to ?? this.to),
        onlyOpen: onlyOpen ?? this.onlyOpen,
        onlyStandalone: onlyStandalone,
        ownerIds: ownerIds ?? this.ownerIds,
        limit: limit,
      );

  Map<String, dynamic> toJson() => {
        if (text.isNotEmpty) 'text': text,
        if (kinds.isNotEmpty) 'kinds': [for (final k in kinds) k.name],
        if (statuses.isNotEmpty) 'statuses': statuses.toList(),
        if (personIds.isNotEmpty) 'persons': personIds.toList(),
        if (projectIds.isNotEmpty) 'projects': projectIds.toList(),
        if (from != null) 'from': fmtDate(from!),
        if (to != null) 'to': fmtDate(to!),
        if (onlyOpen) 'open': true,
      };

  static EntryFilter fromJson(Map<String, dynamic> m) => EntryFilter(
        text: asStr(m['text']),
        kinds: {for (final k in asList(m['kinds'])) Kind.parse(asStr(k))},
        statuses: {for (final s in asList(m['statuses'])) asStr(s)},
        personIds: {for (final s in asList(m['persons'])) asStr(s)},
        projectIds: {for (final s in asList(m['projects'])) asStr(s)},
        from: parseDay(asStr(m['from'])),
        to: parseDay(asStr(m['to'])),
        onlyOpen: m['open'] == true,
      );
}

/// 读数据的地方：各页面需要的查询。
class Repo {
  Repo(this.store);

  final NoteStore store;

  // ───────────────────────── 项目 ─────────────────────────

  List<Project> projects({bool includeArchived = true}) => [
        for (final r in store.db.select(
            'SELECT * FROM projects WHERE deleted = 0 ${includeArchived ? '' : 'AND archived = 0'} ORDER BY sort, created'))
          Project(Map.of(r)),
      ];

  Project? project(String id) {
    final r = store.rawRow(ET.project, id);
    return r == null ? null : Project(r);
  }

  /// 项目及其全部下级。
  Set<String> withDescendants(Iterable<String> ids) {
    final all = projects();
    final children = <String, List<String>>{};
    for (final p in all) {
      children.putIfAbsent(p.parent, () => []).add(p.id);
    }
    final out = <String>{};
    void walk(String id) {
      if (!out.add(id)) return;
      for (final c in children[id] ?? const <String>[]) {
        walk(c);
      }
    }

    ids.forEach(walk);
    return out;
  }

  /// “研究方向 / 项目 / 子课题” 形式的路径。
  String projectPath(String id, {Map<String, Project>? cache}) {
    final map = cache ?? {for (final p in projects()) p.id: p};
    final names = <String>[];
    var cur = map[id];
    var guard = 0;
    while (cur != null && guard++ < 10) {
      names.insert(0, cur.name);
      cur = cur.parent.isEmpty ? null : map[cur.parent];
    }
    return names.join(' / ');
  }

  // ───────────────────────── 人物 ─────────────────────────

  List<Person> persons({bool includeArchived = true}) => [
        for (final r in store.db.select(
            'SELECT * FROM persons WHERE deleted = 0 ${includeArchived ? '' : 'AND archived = 0'} ORDER BY is_me DESC, name COLLATE NOCASE'))
          Person(Map.of(r)),
      ];

  Person? person(String id) {
    final r = store.rawRow(ET.person, id);
    return r == null ? null : Person(r);
  }

  Person? me() {
    final r = store.db.select('SELECT * FROM persons WHERE is_me = 1 AND deleted = 0 ORDER BY created LIMIT 1');
    return r.isEmpty ? null : Person(Map.of(r.first));
  }

  // ───────────────────────── 会议 ─────────────────────────

  List<Meeting> meetings({
    String text = '',
    String? mtype,
    String? personId,
    Set<String> projectIds = const {},
    DateTime? from,
    DateTime? to,
    int limit = 500,
  }) {
    final where = <String>['m.deleted = 0'];
    final args = <Object?>[];
    if (text.trim().isNotEmpty) {
      for (final w in text.trim().split(RegExp(r'\s+'))) {
        where.add('(m.title LIKE ? OR m.summary LIKE ? OR m.location LIKE ? OR EXISTS '
            '(SELECT 1 FROM entries e WHERE e.meeting = m.id AND e.deleted = 0 AND e.body LIKE ?))');
        args.addAll(['%$w%', '%$w%', '%$w%', '%$w%']);
      }
    }
    if (mtype != null && mtype.isNotEmpty) {
      where.add('m.mtype = ?');
      args.add(mtype);
    }
    if (personId != null) {
      where.add("EXISTS (SELECT 1 FROM links l WHERE l.src = m.id AND l.rel = 'attendee' AND l.active = 1 AND l.dst = ?)");
      args.add(personId);
    }
    if (projectIds.isNotEmpty) {
      final ids = withDescendants(projectIds).toList();
      where.add("EXISTS (SELECT 1 FROM links l WHERE l.src = m.id AND l.rel = 'project' AND l.active = 1 "
          "AND l.dst IN (${List.filled(ids.length, '?').join(',')}))");
      args.addAll(ids);
    }
    if (from != null) {
      where.add('m.start >= ?');
      args.add(DateTime(from.year, from.month, from.day).millisecondsSinceEpoch);
    }
    if (to != null) {
      where.add('m.start < ?');
      args.add(DateTime(to.year, to.month, to.day + 1).millisecondsSinceEpoch);
    }
    return [
      for (final r in store.db.select(
          'SELECT m.* FROM meetings m WHERE ${where.join(' AND ')} ORDER BY m.start DESC LIMIT ?', [...args, limit]))
        Meeting(Map.of(r)),
    ];
  }

  Meeting? meeting(String id) {
    final r = store.rawRow(ET.meeting, id);
    return r == null ? null : Meeting(r);
  }

  List<Meeting> liveMeetings() => [
        for (final r in store.db.select("SELECT * FROM meetings WHERE deleted = 0 AND status = 'live' ORDER BY start DESC"))
          Meeting(Map.of(r)),
      ];

  List<String> attendees(String meetingId) => store.linkTargets(meetingId, Rel.attendee);

  List<String> meetingProjects(String meetingId) => store.linkTargets(meetingId, Rel.project);

  List<String> agenda(String meetingId) => store.linkTargets(meetingId, Rel.agenda);

  /// 与某人、某项目有关的上一次会议（不含 [exclude]）。
  Meeting? lastMeetingWith({String? personId, String? projectId, String? exclude}) {
    final list = meetings(personId: personId, projectIds: projectId == null ? const {} : {projectId}, limit: 5);
    for (final m in list) {
      if (m.id != exclude) return m;
    }
    return null;
  }

  // ───────────────────────── 记录 ─────────────────────────

  Entry? entry(String id) {
    final r = store.rawRow(ET.entry, id);
    return r == null ? null : Entry(r);
  }

  List<Entry> entriesOfMeeting(String meetingId) => [
        for (final r in store.db.select(
            "SELECT * FROM entries WHERE meeting = ? AND deleted = 0 AND kind != 'answer' ORDER BY sort, created",
            [meetingId]))
          Entry(Map.of(r)),
      ];

  /// 某次会议里记下的答案（答案挂在别的问题下面，但来源是这次会议）。
  List<Entry> answersInMeeting(String meetingId) => [
        for (final r in store.db.select(
            "SELECT * FROM entries WHERE meeting = ? AND deleted = 0 AND kind = 'answer' ORDER BY created", [meetingId]))
          Entry(Map.of(r)),
      ];

  List<Entry> answersOf(String questionId) => [
        for (final r in store.db.select(
            "SELECT * FROM entries WHERE parent = ? AND deleted = 0 AND kind = 'answer' ORDER BY created", [questionId]))
          Entry(Map.of(r)),
      ];

  List<String> entryPersons(String entryId) => store.linkTargets(entryId, Rel.person);

  List<String> entryProjects(String entryId) => store.linkTargets(entryId, Rel.project);

  /// 收件箱：还没整理（没有归到会议、人物、项目）的随手记。
  List<Entry> inbox() => [
        for (final r in store.db
            .select("SELECT * FROM entries WHERE filed = 0 AND deleted = 0 AND kind != 'answer' ORDER BY created DESC"))
          Entry(Map.of(r)),
      ];

  int inboxCount() => asInt(store.db
      .select("SELECT COUNT(*) AS n FROM entries WHERE filed = 0 AND deleted = 0 AND kind != 'answer'")
      .first['n']);

  /// 按条件查记录。人物：@提到、发言人、负责人；项目：直接关联，或所在会议关联了该项目。
  List<Entry> entries(EntryFilter f) {
    final where = <String>['e.deleted = 0'];
    final args = <Object?>[];
    if (f.text.trim().isNotEmpty) {
      for (final w in f.text.trim().split(RegExp(r'\s+'))) {
        where.add('(e.body LIKE ? OR e.rationale LIKE ? OR e.tags LIKE ?)');
        args.addAll(['%$w%', '%$w%', '%$w%']);
      }
    }
    if (f.kinds.isNotEmpty) {
      where.add('e.kind IN (${List.filled(f.kinds.length, '?').join(',')})');
      args.addAll(f.kinds.map((k) => k.name));
    } else {
      where.add("e.kind != 'answer'");
    }
    if (f.statuses.isNotEmpty) {
      where.add('e.status IN (${List.filled(f.statuses.length, '?').join(',')})');
      args.addAll(f.statuses);
    }
    if (f.onlyOpen) {
      final open = {
        for (final k in (f.kinds.isEmpty ? const [Kind.question, Kind.action] : f.kinds)) ...openStatuses(k),
      };
      final kinds = f.kinds.isEmpty ? const [Kind.question, Kind.action] : f.kinds.toList();
      where.add('e.kind IN (${List.filled(kinds.length, '?').join(',')})');
      args.addAll(kinds.map((k) => k.name));
      if (open.isNotEmpty) {
        // 状态为空表示默认状态（第一个，都是“未解决”类）
        where.add("(e.status IN (${List.filled(open.length, '?').join(',')}) OR e.status = '')");
        args.addAll(open);
      }
    }
    if (f.personIds.isNotEmpty) {
      final ph = List.filled(f.personIds.length, '?').join(',');
      where.add("(e.speaker IN ($ph) OR e.owner IN ($ph) OR EXISTS (SELECT 1 FROM links l WHERE l.src = e.id "
          "AND l.rel = 'person' AND l.active = 1 AND l.dst IN ($ph)))");
      args
        ..addAll(f.personIds)
        ..addAll(f.personIds)
        ..addAll(f.personIds);
    }
    if (f.ownerIds.isNotEmpty) {
      where.add('e.owner IN (${List.filled(f.ownerIds.length, '?').join(',')})');
      args.addAll(f.ownerIds);
    }
    if (f.projectIds.isNotEmpty) {
      final ids = (f.includeSubprojects ? withDescendants(f.projectIds) : f.projectIds).toList();
      final ph = List.filled(ids.length, '?').join(',');
      where.add("(EXISTS (SELECT 1 FROM links l WHERE l.src = e.id AND l.rel = 'project' AND l.active = 1 AND l.dst IN ($ph)) "
          "OR (e.meeting != '' AND EXISTS (SELECT 1 FROM links l WHERE l.src = e.meeting AND l.rel = 'project' "
          'AND l.active = 1 AND l.dst IN ($ph))))');
      args
        ..addAll(ids)
        ..addAll(ids);
    }
    if (f.meetingId != null) {
      where.add('e.meeting = ?');
      args.add(f.meetingId);
    }
    if (f.onlyStandalone) where.add("e.meeting = ''");
    if (f.from != null) {
      where.add('e.created >= ?');
      args.add(DateTime(f.from!.year, f.from!.month, f.from!.day).millisecondsSinceEpoch);
    }
    if (f.to != null) {
      where.add('e.created < ?');
      args.add(DateTime(f.to!.year, f.to!.month, f.to!.day + 1).millisecondsSinceEpoch);
    }
    return [
      for (final r in store.db.select(
          'SELECT e.* FROM entries e WHERE ${where.join(' AND ')} ORDER BY e.created DESC LIMIT ?', [...args, f.limit]))
        Entry(Map.of(r)),
    ];
  }

  /// 新建会议时：与这些人、这些项目有关的未决问题（待问、已问待答）。
  List<Entry> openQuestionsFor({Set<String> personIds = const {}, Set<String> projectIds = const {}}) {
    if (personIds.isEmpty && projectIds.isEmpty) return const [];
    final out = <String, Entry>{};
    if (personIds.isNotEmpty) {
      for (final e in entries(EntryFilter(kinds: const {Kind.question}, onlyOpen: true, personIds: personIds))) {
        out[e.id] = e;
      }
    }
    if (projectIds.isNotEmpty) {
      for (final e in entries(EntryFilter(kinds: const {Kind.question}, onlyOpen: true, projectIds: projectIds))) {
        out[e.id] = e;
      }
    }
    return out.values.toList()..sort((a, b) => b.created.compareTo(a.created));
  }

  /// 未完成的行动（[ownerId] 为空表示所有人）。
  List<Entry> openActions({String? ownerId}) {
    final list = entries(EntryFilter(kinds: const {Kind.action}, onlyOpen: true, ownerIds: {?ownerId}));
    list.sort((a, b) {
      if (a.due.isEmpty != b.due.isEmpty) return a.due.isEmpty ? 1 : -1;
      final c = a.due.compareTo(b.due);
      return c != 0 ? c : b.created.compareTo(a.created);
    });
    return list;
  }

  // ───────────────────────── 附件、模板、视图 ─────────────────────────

  List<Attachment> attachments(String ownerId) => [
        for (final r in store.db
            .select('SELECT * FROM attachments WHERE owner = ? AND deleted = 0 ORDER BY created', [ownerId]))
          Attachment(Map.of(r)),
      ];

  List<Attachment> allAttachments() => [
        for (final r in store.db.select('SELECT * FROM attachments WHERE deleted = 0')) Attachment(Map.of(r)),
      ];

  List<Template> userTemplates() => [
        for (final r in store.db.select('SELECT * FROM templates WHERE deleted = 0 ORDER BY sort, name'))
          Template(Map.of(r)),
      ];

  List<SavedView> views() => [
        for (final r in store.db.select('SELECT * FROM views WHERE deleted = 0 ORDER BY sort, name')) SavedView(Map.of(r)),
      ];

  // ───────────────────────── 维护 ─────────────────────────

  /// 有冲突版本的记录、会议、人物、项目。
  List<(String, String, String)> conflicts() {
    final out = <(String, String, String)>[];
    for (final r in store.db.select('SELECT id, body FROM entries WHERE conflict = 1 AND deleted = 0')) {
      out.add((ET.entry, r['id'] as String, firstLine(r['body'] as String)));
    }
    for (final r in store.db.select('SELECT id, title FROM meetings WHERE conflict = 1 AND deleted = 0')) {
      out.add((ET.meeting, r['id'] as String, r['title'] as String));
    }
    for (final r in store.db.select('SELECT id, name FROM persons WHERE conflict = 1 AND deleted = 0')) {
      out.add((ET.person, r['id'] as String, r['name'] as String));
    }
    for (final r in store.db.select('SELECT id, name FROM projects WHERE conflict = 1 AND deleted = 0')) {
      out.add((ET.project, r['id'] as String, r['name'] as String));
    }
    return out;
  }

  /// 回收站：已删除的会议和记录。
  List<Entry> deletedEntries() => [
        for (final r in store.db.select('SELECT * FROM entries WHERE deleted = 1 ORDER BY updated_hlc DESC LIMIT 300'))
          Entry(Map.of(r)),
      ];

  List<Meeting> deletedMeetings() => [
        for (final r in store.db.select('SELECT * FROM meetings WHERE deleted = 1 ORDER BY updated_hlc DESC LIMIT 100'))
          Meeting(Map.of(r)),
      ];

  Map<String, int> counts() {
    int n(String sql) => asInt(store.db.select(sql).first['n']);
    return {
      'meetings': n('SELECT COUNT(*) AS n FROM meetings WHERE deleted = 0'),
      'entries': n("SELECT COUNT(*) AS n FROM entries WHERE deleted = 0 AND kind != 'answer'"),
      'persons': n('SELECT COUNT(*) AS n FROM persons WHERE deleted = 0'),
      'projects': n('SELECT COUNT(*) AS n FROM projects WHERE deleted = 0'),
      'attachments': n('SELECT COUNT(*) AS n FROM attachments WHERE deleted = 0'),
    };
  }
}
