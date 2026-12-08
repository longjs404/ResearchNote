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
  }) => EntryFilter(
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
      'SELECT * FROM projects WHERE deleted = 0 ${includeArchived ? '' : 'AND archived = 0'} ORDER BY sort, created',
    ))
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
      'SELECT * FROM persons WHERE deleted = 0 ${includeArchived ? '' : 'AND archived = 0'} ORDER BY is_me DESC, name COLLATE NOCASE',
    ))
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
        where.add(
          '(m.title LIKE ? OR m.summary LIKE ? OR m.location LIKE ? OR EXISTS '
          '(SELECT 1 FROM entries e WHERE e.meeting = m.id AND e.deleted = 0 AND e.body LIKE ?))',
        );
        args.addAll(['%$w%', '%$w%', '%$w%', '%$w%']);
      }
    }
    if (mtype != null && mtype.isNotEmpty) {
      where.add('m.mtype = ?');
      args.add(mtype);
    }
    if (personId != null) {
      where.add(
        "EXISTS (SELECT 1 FROM links l WHERE l.src = m.id AND l.rel = 'attendee' AND l.active = 1 AND l.dst = ?)",
      );
      args.add(personId);
    }
    if (projectIds.isNotEmpty) {
      final ids = withDescendants(projectIds).toList();
      where.add(
        "EXISTS (SELECT 1 FROM links l WHERE l.src = m.id AND l.rel = 'project' AND l.active = 1 "
        "AND l.dst IN (${List.filled(ids.length, '?').join(',')}))",
      );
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
        'SELECT m.* FROM meetings m WHERE ${where.join(' AND ')} ORDER BY m.start DESC LIMIT ?',
        [...args, limit],
      ))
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
      [meetingId],
    ))
      Entry(Map.of(r)),
  ];

  /// 某次会议里记下的答案（答案挂在别的问题下面，但来源是这次会议）。
  List<Entry> answersInMeeting(String meetingId) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE meeting = ? AND deleted = 0 AND kind = 'answer' ORDER BY created",
      [meetingId],
    ))
      Entry(Map.of(r)),
  ];

  List<Entry> answersOf(String questionId) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE parent = ? AND deleted = 0 AND kind = 'answer' ORDER BY created",
      [questionId],
    ))
      Entry(Map.of(r)),
  ];

  List<String> entryPersons(String entryId) => store.linkTargets(entryId, Rel.person);

  List<String> entryProjects(String entryId) => store.linkTargets(entryId, Rel.project);

  /// 收件箱：还没整理（没有归到会议、人物、项目）的随手记。
  List<Entry> inbox() => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE filed = 0 AND deleted = 0 AND kind != 'answer' ORDER BY created DESC",
    ))
      Entry(Map.of(r)),
  ];

  int inboxCount() => asInt(
    store.db
        .select("SELECT COUNT(*) AS n FROM entries WHERE filed = 0 AND deleted = 0 AND kind != 'answer'")
        .first['n'],
  );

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
      where.add(
        "(e.speaker IN ($ph) OR e.owner IN ($ph) OR EXISTS (SELECT 1 FROM links l WHERE l.src = e.id "
        "AND l.rel = 'person' AND l.active = 1 AND l.dst IN ($ph)))",
      );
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
      where.add(
        "(EXISTS (SELECT 1 FROM links l WHERE l.src = e.id AND l.rel = 'project' AND l.active = 1 AND l.dst IN ($ph)) "
        "OR (e.meeting != '' AND EXISTS (SELECT 1 FROM links l WHERE l.src = e.meeting AND l.rel = 'project' "
        'AND l.active = 1 AND l.dst IN ($ph))))',
      );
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
        'SELECT e.* FROM entries e WHERE ${where.join(' AND ')} ORDER BY e.created DESC LIMIT ?',
        [...args, f.limit],
      ))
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
    for (final r in store.db.select('SELECT * FROM attachments WHERE owner = ? AND deleted = 0 ORDER BY created', [
      ownerId,
    ]))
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

  // ───────────────────────── 文献 ─────────────────────────

  List<Paper> papers({String text = '', bool includeArchived = true}) {
    final where = <String>['deleted = 0', if (!includeArchived) 'archived = 0'];
    final args = <Object?>[];
    for (final w in text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
      where.add('(title LIKE ? OR authors LIKE ? OR doi LIKE ? OR venue LIKE ? OR tags LIKE ? OR endnote = ?)');
      args.addAll(['%$w%', '%$w%', '%$w%', '%$w%', '%$w%', w]);
    }
    return [
      for (final r in store.db.select('SELECT * FROM papers WHERE ${where.join(' AND ')} ORDER BY created DESC', args))
        Paper(Map.of(r)),
    ];
  }

  Paper? paper(String id) {
    final r = store.rawRow(ET.paper, id);
    return r == null ? null : Paper(r);
  }

  Paper? paperByDoi(String doi) {
    if (doi.trim().isEmpty) return null;
    final r = store.db.select('SELECT * FROM papers WHERE deleted = 0 AND lower(doi) = ? LIMIT 1', [
      doi.trim().toLowerCase(),
    ]);
    return r.isEmpty ? null : Paper(Map.of(r.first));
  }

  List<String> entryPapers(String id) => store.linkTargets(id, Rel.paper);

  /// 关联了这篇文献的记录（直接关联，或所在会议关联了它）。
  List<Entry> entriesOfPaper(String paperId) => [
    for (final r in store.db.select(
      "SELECT e.* FROM entries e WHERE e.deleted = 0 AND (EXISTS (SELECT 1 FROM links l WHERE l.src = e.id AND l.rel = 'paper' "
      "AND l.active = 1 AND l.dst = ?) OR (e.meeting != '' AND EXISTS (SELECT 1 FROM links l WHERE l.src = e.meeting "
      "AND l.rel = 'paper' AND l.active = 1 AND l.dst = ?))) ORDER BY e.created DESC",
      [paperId, paperId],
    ))
      Entry(Map.of(r)),
  ];

  List<Meeting> meetingsOfPaper(String paperId) => [
    for (final id in store.linkSources(paperId, Rel.paper))
      if (meeting(id) case final Meeting m when !asBool(m.raw['deleted'])) m,
  ];

  int paperDiscussionCount(String paperId) => asInt(
    store.db.select(
      "SELECT COUNT(*) AS n FROM links l JOIN entries e ON e.id = l.src WHERE l.rel = 'paper' AND l.active = 1 AND l.dst = ? AND e.deleted = 0",
      [paperId],
    ).first['n'],
  );

  // ───────────────────────── 录音 ─────────────────────────

  List<Recording> recordings(String meetingId) => [
    for (final r in store.db.select('SELECT * FROM recordings WHERE meeting = ? AND deleted = 0 ORDER BY started', [
      meetingId,
    ]))
      Recording(Map.of(r)),
  ];

  Recording? recording(String id) {
    final r = store.rawRow(ET.recording, id);
    return r == null ? null : Recording(r);
  }

  /// 已经录完、还没转写的录音（自动转写用）。
  List<Recording> untranscribed() => [
    for (final r in store.db.select(
      "SELECT * FROM recordings WHERE deleted = 0 AND att != '' AND status = '' ORDER BY started",
    ))
      Recording(Map.of(r)),
  ];

  /// 录音转写里含这些字的录音。
  List<Recording> searchTranscripts(String text, {int limit = 50}) {
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    return [
      for (final r in store.db.select(
        'SELECT * FROM recordings WHERE deleted = 0 AND ${words.map((_) => 'transcript LIKE ?').join(' AND ')} ORDER BY started DESC LIMIT ?',
        [...words.map((w) => '%$w%'), limit],
      ))
        Recording(Map.of(r)),
    ];
  }

  // ───────────────────────── 决定的调整链 ─────────────────────────

  Entry? supersededBy(String id) {
    final r = store.db.select('SELECT * FROM entries WHERE supersedes = ? AND deleted = 0 ORDER BY created LIMIT 1', [
      id,
    ]);
    return r.isEmpty ? null : Entry(Map.of(r.first));
  }

  /// 一个决定从最早到最新的全部版本。
  List<Entry> decisionChain(String id) {
    final seen = <String>{};
    var cur = entry(id);
    final back = <Entry>[];
    while (cur != null && seen.add(cur.id)) {
      back.insert(0, cur);
      cur = cur.supersedes.isEmpty ? null : entry(cur.supersedes);
    }
    var next = supersededBy(id);
    final chain = [...back];
    while (next != null && seen.add(next.id)) {
      chain.add(next);
      next = supersededBy(next.id);
    }
    return chain;
  }

  // ───────────────────────── 跟进 ─────────────────────────

  /// 计划中的会议（按时间先后）。
  List<Meeting> plannedMeetings() => [
    for (final r in store.db.select("SELECT * FROM meetings WHERE deleted = 0 AND status = 'planned' ORDER BY start"))
      Meeting(Map.of(r)),
  ];

  /// 截止日在 [from]～[to] 之间（含）、还没完成的行动和成果。
  List<Entry> dueBetween(DateTime from, DateTime to) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE deleted = 0 AND due != '' AND due >= ? AND due <= ? AND kind IN ('action', 'milestone') "
      "AND status IN ('', 'todo', 'doing', 'planned') ORDER BY due",
      [fmtDate(from), fmtDate(to)],
    ))
      Entry(Map.of(r)),
  ];

  /// 逾期未完成的行动和成果。
  List<Entry> overdue({DateTime? now}) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE deleted = 0 AND due != '' AND due < ? AND kind IN ('action', 'milestone') "
      "AND status IN ('', 'todo', 'doing', 'planned') ORDER BY due",
      [fmtDate(now ?? DateTime.now())],
    ))
      Entry(Map.of(r)),
  ];

  /// 等别人做的事：负责人不是我的未完成行动。
  List<Entry> waitingOnOthers(String meId) =>
      openActions().where((e) => e.owner.isNotEmpty && e.owner != meId).toList();

  static int _hlcMs(Object? hlc) => int.tryParse(asStr(hlc).split('-').first) ?? 0;

  /// 已问待答、超过 [days] 天没有动静的问题。
  List<Entry> staleAsked({int days = 14, DateTime? now}) {
    final cut = (now ?? DateTime.now()).subtract(Duration(days: days)).millisecondsSinceEpoch;
    return [
      for (final r in store.db.select(
        "SELECT * FROM entries WHERE deleted = 0 AND kind = 'question' AND status = 'asked'",
      ))
        if (_hlcMs(r['updated_hlc']) < cut) Entry(Map.of(r)),
    ];
  }

  /// 很久没动过的想法（新想法、推进中），首页偶尔翻出来看看。
  List<Entry> dormantIdeas({int days = 30, DateTime? now}) {
    final cut = (now ?? DateTime.now()).subtract(Duration(days: days)).millisecondsSinceEpoch;
    return [
      for (final r in store.db.select(
        "SELECT * FROM entries WHERE deleted = 0 AND kind = 'idea' AND status IN ('', 'new', 'developing') ORDER BY created",
      ))
        if (_hlcMs(r['updated_hlc']) < cut) Entry(Map.of(r)),
    ];
  }

  /// 设了联系频率、而且已经超过天数没见的人：（人物，上次会议，已过去天数）。
  List<(Person, Meeting?, int)> cadenceDue({DateTime? now}) {
    final t = now ?? DateTime.now();
    final out = <(Person, Meeting?, int)>[];
    for (final p in persons(includeArchived: false)) {
      if (p.cadence <= 0 || p.isMe) continue;
      final last = meetings(personId: p.id, limit: 3).where((m) => !m.planned).firstOrNull;
      final since = last == null ? 9999 : t.difference(last.startTime).inDays;
      if (since >= p.cadence) out.add((p, last, since));
    }
    out.sort((a, b) => (b.$3 - b.$1.cadence).compareTo(a.$3 - a.$1.cadence));
    return out;
  }

  /// 与某人有关的成果（学生的开题、中期、答辩，合作论文……）。
  List<Entry> milestonesFor({String? personId, String? projectId}) =>
      entries(EntryFilter(kinds: const {Kind.milestone}, personIds: {?personId}, projectIds: {?projectId}))..sort(
        (a, b) =>
            (a.due.isEmpty ? fmtDate(a.createdTime) : a.due).compareTo(b.due.isEmpty ? fmtDate(b.createdTime) : b.due),
      );

  /// 一段时间内记下的记录（报告用，含答案）。
  List<Entry> entriesBetween(DateTime from, DateTime to) => [
    for (final r in store.db.select(
      'SELECT * FROM entries WHERE deleted = 0 AND created >= ? AND created < ? ORDER BY created',
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    ))
      Entry(Map.of(r)),
  ];

  /// 一段时间内完成的行动、解决的问题、达成的成果（按完成时间算）。
  List<Entry> completedBetween(DateTime from, DateTime to) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE deleted = 0 AND ((kind IN ('action', 'milestone') AND done_at >= ? AND done_at < ?) "
      "OR (kind = 'question' AND resolved_at >= ? AND resolved_at < ?)) ORDER BY created",
      [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch, from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
    ))
      Entry(Map.of(r)),
  ];

  // ───────────────────────── 按人汇报 ─────────────────────────

  /// 某人在各次会议上的汇报（新的在前）。
  List<Entry> reportsOf(String personId, {int limit = 2000}) => [
    for (final r in store.db.select(
      'SELECT * FROM entries WHERE deleted = 0 AND reporter = ? ORDER BY created DESC LIMIT ?',
      [personId, limit],
    ))
      Entry(Map.of(r)),
  ];

  /// 某人上一次汇报（[exceptMeeting] 以外最近的一次）：（会议，那次的条目）。
  (Meeting, List<Entry>)? lastReport(String personId, {String exceptMeeting = ''}) {
    final r = store.db.select(
      "SELECT meeting FROM entries WHERE deleted = 0 AND reporter = ? AND meeting != ? AND meeting != '' "
      'ORDER BY created DESC LIMIT 1',
      [personId, exceptMeeting],
    );
    if (r.isEmpty) return null;
    final m = meeting(r.first['meeting'] as String);
    if (m == null) return null;
    return (m, entriesOfMeeting(m.id).where((e) => e.reporter == personId).toList());
  }

  // ───────────────────────── 由…转来 ─────────────────────────

  /// 这条是由哪几条转来的。
  List<Entry> derivedFrom(String id) => [for (final t in store.linkTargets(id, Rel.from)) ?entry(t)];

  /// 由这条转出去的后续（决定、行动、成果……）。
  List<Entry> followUps(String id) => [
    for (final s in store.linkSources(id, Rel.from))
      if (entry(s) case final Entry e when !e.deleted) e,
  ];

  // ───────────────────────── 每日日志 ─────────────────────────

  Entry? dailyNote(DateTime d) {
    final e = entry('day-${fmtDate(d)}');
    return e == null || e.deleted ? null : e;
  }

  /// 某天的活动：那天的会议、那天记下的、那天完成的。
  (List<Meeting>, List<Entry>, List<Entry>) dayActivity(DateTime d) {
    final from = DateTime(d.year, d.month, d.day), to = from.add(const Duration(days: 1));
    final ms = meetings(from: from, to: from, limit: 100);
    final created = entriesBetween(from, to).where((e) => e.origin != 'daily' && e.kind != Kind.answer).toList();
    final done = completedBetween(from, to);
    return (ms, created, done);
  }

  /// 写过日志的日子（新的在前）。
  List<Entry> dailyNotes({int limit = 400}) => [
    for (final r in store.db.select(
      "SELECT * FROM entries WHERE deleted = 0 AND origin = 'daily' ORDER BY id DESC LIMIT ?",
      [limit],
    ))
      Entry(Map.of(r)),
  ];

  /// 某个系列的会议（按时间先后）。
  List<Meeting> seriesMeetings(String seriesId) =>
      meetings(limit: 5000).where((m) => m.series == seriesId).toList()..sort((a, b) => a.start.compareTo(b.start));
}
