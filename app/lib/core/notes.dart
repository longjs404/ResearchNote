import 'mentions.dart';
import 'model.dart';
import 'quick_parse.dart';
import 'repeat.dart';
import 'repo.dart';
import 'store.dart';
import 'templates.dart';
import 'util.dart';

/// 笔记的业务操作：界面只调用这里，不直接拼字段。
class Notes {
  Notes(this.store) : repo = Repo(store);

  final NoteStore store;
  final Repo repo;

  int get _now => store.clock.nowMs();

  // ───────────────────────── 我 ─────────────────────────

  /// 确保有一个代表“我”的人物（行动的默认负责人、我的发言）。
  String ensureMe({String name = '我'}) {
    final me = repo.me();
    if (me != null) return me.id;
    return store.create(ET.person, {'name': name, 'is_me': true, 'role': '本人', 'created': _now});
  }

  String get meId => ensureMe();

  // ───────────────────────── 项目 ─────────────────────────

  String createProject({
    required String name,
    String kind = 'project',
    String parent = '',
    String aliases = '',
    String description = '',
    String status = '',
  }) {
    if (status.isEmpty) status = kind == 'paper' ? 'writing' : 'active';
    final siblings = repo.projects().where((p) => p.parent == parent).toList();
    final sort = siblings.isEmpty ? 1.0 : siblings.map((p) => p.sort).reduce((a, b) => a > b ? a : b) + 1;
    return store.create(ET.project, {
      'name': name.trim(),
      'kind': kind,
      'parent': parent,
      'aliases': aliases,
      'description': description,
      'status': status,
      'sort': sort,
      'created': _now,
    });
  }

  void updateProject(String id, Map<String, Object?> fields) {
    if (fields.containsKey('parent')) {
      final p = asStr(fields['parent']);
      // 不能把项目移到它自己的下级里
      if (p == id || (p.isNotEmpty && repo.withDescendants({id}).contains(p))) fields.remove('parent');
    }
    store.update(ET.project, id, fields);
  }

  void archiveProject(String id, bool archived) => store.update(ET.project, id, {'archived': archived});

  // ───────────────────────── 人物 ─────────────────────────

  String createPerson({required String name, String role = '', String org = '', String aliases = ''}) =>
      store.create(ET.person, {'name': name.trim(), 'role': role, 'org': org, 'aliases': aliases, 'created': _now});

  void updatePerson(String id, Map<String, Object?> fields) => store.update(ET.person, id, fields);

  void archivePerson(String id, bool archived) => store.update(ET.person, id, {'archived': archived});

  // ───────────────────────── 会议 ─────────────────────────

  String createMeeting({
    String title = '',
    String mtype = '组会',
    DateTime? start,
    String location = '',
    List<String> sections = const [],
    String template = '',
    Set<String> attendees = const {},
    Set<String> projects = const {},
    Set<String> agenda = const {},
    bool planned = false,
  }) {
    final secs = [
      for (final s in sections)
        if (s.trim().isNotEmpty) Section(store.newId(), s.trim()).toJson(),
    ];
    late String id;
    store.db.tx(() {
      id = store.create(ET.meeting, {
        'title': title.trim(),
        'mtype': mtype,
        'start': (start ?? store.clock.now()).millisecondsSinceEpoch,
        'location': location,
        'sections': secs,
        'status': planned ? 'planned' : 'live',
        'template': template,
        'created': _now,
      });
      store.setLinks(id, Rel.attendee, attendees);
      store.setLinks(id, Rel.project, projects);
      store.setLinks(id, Rel.agenda, agenda);
    });
    return id;
  }

  void updateMeeting(String id, Map<String, Object?> fields) => store.update(ET.meeting, id, fields);

  void setSections(String meetingId, List<Section> sections) => store.update(ET.meeting, meetingId, {
    'sections': [for (final s in sections) s.toJson()],
  });

  String addSection(String meetingId, String name) {
    final m = repo.meeting(meetingId);
    if (m == null) return '';
    final s = Section(store.newId(), name.trim());
    setSections(meetingId, [...m.sections, s]);
    return s.id;
  }

  void endMeeting(String id, {bool ended = true}) =>
      store.update(ET.meeting, id, {'status': ended ? 'done' : 'live', if (ended) 'ends': _now});

  void setAttendees(String meetingId, Set<String> ids) => store.setLinks(meetingId, Rel.attendee, ids);

  void setMeetingProjects(String meetingId, Set<String> ids) => store.setLinks(meetingId, Rel.project, ids);

  void addAgenda(String meetingId, Iterable<String> questionIds) {
    for (final q in questionIds) {
      store.setLink(meetingId, Rel.agenda, q);
    }
  }

  void removeAgenda(String meetingId, String questionId) =>
      store.setLink(meetingId, Rel.agenda, questionId, active: false);

  void deleteMeeting(String id) => store.delete(ET.meeting, id);

  // ───────────────────────── 记录 ─────────────────────────

  /// 新增一条记录。正文里的 @人物、#项目 自动关联；不在会议里、也没关联人物和项目的进收件箱。
  String addEntry({
    required Kind kind,
    required String body,
    String meeting = '',
    String section = '',
    String speaker = '',
    String owner = '',
    String due = '',
    String rationale = '',
    String parent = '',
    Set<String> persons = const {},
    Set<String> projects = const {},
    String tags = '',
    bool? filed,
    String origin = '',
    bool share = false,
    Map<String, Object?> extra = const {},
  }) {
    final m = parseMentions(body, repo.persons(), repo.projects());
    final allPersons = {...persons, ...m.personIds};
    final allProjects = {...projects, ...m.projectIds};
    final allTags = {...tags.split(RegExp(r'\s+')).where((t) => t.isNotEmpty), ...m.tags}.join(' ');
    double sort = _now.toDouble();
    if (meeting.isNotEmpty) {
      final r = store.db.select('SELECT MAX(sort) AS s FROM entries WHERE meeting = ?', [meeting]);
      final maxSort = asDouble(r.first['s']);
      if (maxSort >= sort) sort = maxSort + 1;
    }
    late String id;
    store.db.tx(() {
      id = store.create(ET.entry, {
        'kind': kind.name,
        'body': body.trim(),
        'meeting': meeting,
        'section': section,
        'speaker': speaker,
        'owner': owner,
        'due': due,
        if (rationale.isNotEmpty) 'rationale': rationale,
        'parent': parent,
        'status': defaultStatus(kind),
        'tags': allTags,
        'filed': filed ?? (meeting.isNotEmpty || parent.isNotEmpty || allPersons.isNotEmpty || allProjects.isNotEmpty),
        'origin': origin,
        'share': share,
        'sort': sort,
        'created': _now,
        ...extra,
      });
      store.setLinks(id, Rel.person, allPersons);
      store.setLinks(id, Rel.project, allProjects);
    });
    return id;
  }

  /// 改正文：新出现的 @人物、#项目 自动补上关联（已有的关联不会因为删掉文字而取消）。
  void updateBody(String id, String body) {
    final e = repo.entry(id);
    if (e == null) return;
    final m = parseMentions(body, repo.persons(), repo.projects());
    store.db.tx(() {
      final tags = {...e.tagList, ...m.tags}.join(' ');
      store.update(ET.entry, id, {'body': body, if (tags != e.tags) 'tags': tags});
      for (final p in m.personIds) {
        store.setLink(id, Rel.person, p);
      }
      for (final p in m.projectIds) {
        store.setLink(id, Rel.project, p);
      }
      if (!e.filed && (m.personIds.isNotEmpty || m.projectIds.isNotEmpty)) {
        store.update(ET.entry, id, {'filed': true});
      }
    });
  }

  void updateEntry(String id, Map<String, Object?> fields) => store.update(ET.entry, id, fields);

  /// 改类型：状态换成新类型的默认状态。
  void setKind(String id, Kind kind) {
    final e = repo.entry(id);
    if (e == null || e.kind == kind) return;
    store.update(ET.entry, id, {'kind': kind.name, 'status': defaultStatus(kind)});
  }

  /// 改状态，并记下解决或完成的时间。周期行动完成时自动排好下一次。
  void setStatus(String id, String status) {
    final e = repo.entry(id);
    if (e == null) return;
    final fields = <String, Object?>{'status': status};
    if (e.kind == Kind.question) fields['resolved_at'] = status == 'resolved' ? _now : 0;
    if (e.kind == Kind.action) fields['done_at'] = status == 'done' ? _now : 0;
    if (e.kind == Kind.milestone) fields['done_at'] = status == 'achieved' ? _now : 0;
    store.db.tx(() {
      store.update(ET.entry, id, fields);
      if (e.kind == Kind.action && status == 'done' && e.repeat.isNotEmpty) nextOccurrence(e);
    });
  }

  /// 周期行动的下一次：沿用正文、负责人、人物、课题、文献，截止日往后推一个周期，并链接到这一次。
  /// ID 由这一次的 ID 和新截止日决定，两台设备同时完成、或者取消再完成，都不会排出两条。返回新记录的 ID。
  String nextOccurrence(Entry e) {
    final due = nextDue(e.repeat, e.due, now: store.clock.now());
    final root = e.id.contains('~') ? e.id.substring(0, e.id.indexOf('~')) : e.id;
    final id = '$root~$due';
    if (store.rawRow(ET.entry, id) != null) return id;
    store.db.tx(() {
      store.create(ET.entry, {
        'kind': Kind.action.name,
        'body': e.body,
        'owner': e.owner,
        'due': due,
        'repeat': e.repeat,
        'status': defaultStatus(Kind.action),
        'tags': e.tags,
        'filed': true,
        'origin': 'repeat',
        'noai': e.noai,
        'sort': _now.toDouble(),
        'created': _now,
      }, id: id);
      store.setLinks(id, Rel.person, repo.entryPersons(e.id).toSet());
      store.setLinks(id, Rel.project, repo.entryProjects(e.id).toSet());
      store.setLinks(id, Rel.paper, repo.entryPapers(e.id).toSet());
      store.setLink(id, Rel.from, e.id);
    });
    return id;
  }

  /// 设置关联的人物和项目；只要有了归属就移出收件箱。
  void setEntryLinks(String id, {Set<String>? persons, Set<String>? projects}) {
    store.db.tx(() {
      if (persons != null) store.setLinks(id, Rel.person, persons);
      if (projects != null) store.setLinks(id, Rel.project, projects);
      final e = repo.entry(id);
      if (e != null && !e.filed && ((persons?.isNotEmpty ?? false) || (projects?.isNotEmpty ?? false))) {
        store.update(ET.entry, id, {'filed': true});
      }
    });
  }

  void markFiled(String id, {bool filed = true}) => store.update(ET.entry, id, {'filed': filed});

  /// 在问题下面记答案。可以注明答案出自哪次会议、谁答的；默认把问题标为已解决。
  String addAnswer(String questionId, String body, {String meeting = '', String speaker = '', bool resolve = true}) {
    late String id;
    store.db.tx(() {
      id = addEntry(kind: Kind.answer, body: body, meeting: meeting, speaker: speaker, parent: questionId, filed: true);
      setStatus(questionId, resolve ? 'resolved' : 'asked');
    });
    return id;
  }

  /// 把记录挪到某次会议（或从会议里拿出来）、某个主题框。
  void moveEntry(String id, {String? meeting, String? section}) => store.update(ET.entry, id, {
    'meeting': ?meeting,
    'section': ?section,
    if (meeting != null && meeting.isNotEmpty) 'filed': true,
  });

  void deleteEntry(String id) => store.delete(ET.entry, id);

  void restoreEntry(String id) => store.restore(ET.entry, id);

  // ───────────────────────── 附件 ─────────────────────────

  String addAttachment({
    required String owner,
    required String name,
    required String mime,
    required int size,
    required String sha,
  }) => store.create(ET.attachment, {
    'owner': owner,
    'name': name,
    'mime': mime,
    'size': size,
    'sha': sha,
    'created': _now,
  });

  // ───────────────────────── 同步设置：类型、角色、模板、视图 ─────────────────────────

  List<String> meetingTypes() {
    final v = store.setting('meeting_types');
    final list = v is List ? [for (final e in v) asStr(e)].where((e) => e.isNotEmpty).toList() : <String>[];
    return list.isEmpty ? List.of(builtinMeetingTypes) : list;
  }

  void setMeetingTypes(List<String> types) => store.setSetting('meeting_types', types);

  List<String> personRoles() {
    final v = store.setting('person_roles');
    final list = v is List ? [for (final e in v) asStr(e)].where((e) => e.isNotEmpty).toList() : <String>[];
    return list.isEmpty ? List.of(builtinPersonRoles) : list;
  }

  void setPersonRoles(List<String> roles) => store.setSetting('person_roles', roles);

  /// 内置模板 + 自己建的模板（自己建的同名模板排在前面）。
  List<Template> templates() => [...repo.userTemplates(), ...builtinTemplates];

  String saveTemplate({String? id, required String name, required String mtype, required List<String> sections}) {
    final fields = {'name': name.trim(), 'mtype': mtype, 'sections': sections, 'sort': 0.0};
    if (id == null || id.startsWith('builtin:')) return store.create(ET.template, fields);
    store.update(ET.template, id, fields);
    return id;
  }

  void deleteTemplate(String id) {
    if (!id.startsWith('builtin:')) store.delete(ET.template, id);
  }

  String saveView(String name, EntryFilter filter) =>
      store.create(ET.view, {'name': name.trim(), 'query': filter.toJson(), 'sort': _now.toDouble()});

  void deleteView(String id) => store.delete(ET.view, id);

  // ───────────────────────── 按人汇报 ─────────────────────────

  /// 设置汇报顺序。
  void setReporters(String meetingId, List<String> personIds) =>
      store.update(ET.meeting, meetingId, {'reporters': personIds.toSet().toList()});

  /// 加一位汇报人（已在名单里就不动），同时加为参会人。
  void addReporter(String meetingId, String personId) {
    final m = repo.meeting(meetingId);
    if (m == null || personId.isEmpty) return;
    store.db.tx(() {
      if (!m.reporters.contains(personId)) setReporters(meetingId, [...m.reporters, personId]);
      if (!repo.attendees(meetingId).contains(personId)) store.setLink(meetingId, Rel.attendee, personId);
    });
  }

  void setReportBoxes(String meetingId, List<Section> boxes) => store.update(ET.meeting, meetingId, {
    'report_boxes': [for (final b in boxes) b.toJson()],
  });

  /// 下一位汇报人：名单里排在 [current] 后面的；名单走完了就从还没汇报的参会人里取。
  String? nextReporter(String meetingId, String current) {
    final m = repo.meeting(meetingId);
    if (m == null) return null;
    final list = m.reporters;
    final i = list.indexOf(current);
    if (i >= 0 && i + 1 < list.length) return list[i + 1];
    final reported = {...list, for (final e in repo.entriesOfMeeting(meetingId)) e.reporter};
    final me = repo.me()?.id;
    return repo.attendees(meetingId).where((p) => p != me && !reported.contains(p)).firstOrNull;
  }

  // ───────────────────────── 由…转来 ─────────────────────────

  /// 从一条记录转出新的一条（问题 → 决定、决定 → 行动、想法 → 行动、行动 → 成果……），人物和项目沿用，并互相链接。
  String derive(
    String sourceId,
    Kind kind,
    String body, {
    String meeting = '',
    String owner = '',
    String due = '',
    String rationale = '',
  }) {
    final src = repo.entry(sourceId);
    late String id;
    store.db.tx(() {
      id = addEntry(
        kind: kind,
        body: body,
        meeting: meeting,
        owner: owner,
        due: due,
        rationale: rationale,
        persons: src == null ? const {} : repo.entryPersons(sourceId).toSet(),
        projects: src == null ? const {} : repo.entryProjects(sourceId).toSet(),
        filed: true,
      );
      store.setLink(id, Rel.from, sourceId);
    });
    return id;
  }

  // ───────────────────────── 每日日志 ─────────────────────────

  static String dailyId(DateTime d) => 'day-${fmtDate(d)}';

  /// 写某天的日志（每天一条，两台设备写的是同一条；同时改了会保留两个版本）。
  void setDailyNote(DateTime day, String text) {
    final id = dailyId(day);
    final old = repo.entry(id);
    if (old != null) {
      if (old.deleted) store.update(ET.entry, id, {'deleted': false});
      updateBody(id, text);
      return;
    }
    final now = store.clock.now();
    final isToday = fmtDate(day) == fmtDate(now);
    store.create(ET.entry, {
      'kind': Kind.note.name,
      'body': text,
      'tags': '日志',
      'filed': true,
      'origin': 'daily',
      'status': '',
      'sort': 0.0,
      'created': isToday ? _now : DateTime(day.year, day.month, day.day, 21).millisecondsSinceEpoch,
    }, id: id);
  }

  // ───────────────────────── 会议系列与汇报轮值 ─────────────────────────

  List<MeetingSeries> meetingSeries() => [
    for (final e in asList(store.setting('meeting_series')))
      if (e is Map) MeetingSeries.fromJson(asMap(e)),
  ];

  void saveSeries(MeetingSeries s) {
    final list = [
      for (final x in meetingSeries())
        if (x.id != s.id) x,
      s,
    ];
    store.setSetting('meeting_series', [for (final x in list) x.toJson()]);
  }

  void deleteSeries(String id) => store.setSetting('meeting_series', [
    for (final x in meetingSeries())
      if (x.id != id) x.toJson(),
  ]);

  MeetingSeries? seriesById(String id) => meetingSeries().where((s) => s.id == id).firstOrNull;

  /// 系列里接下来要汇报的人：接着上一次会议最后一位汇报人往下轮。
  List<String> nextPresenters(MeetingSeries s, {List<String> previous = const []}) {
    final r = s.rotation;
    if (r.isEmpty) return const [];
    final k = s.perMeeting <= 0 ? r.length : (s.perMeeting > r.length ? r.length : s.perMeeting);
    var start = 0;
    for (var i = previous.length - 1; i >= 0; i--) {
      final idx = r.indexOf(previous[i]);
      if (idx >= 0) {
        start = (idx + 1) % r.length;
        break;
      }
    }
    return [for (var j = 0; j < k; j++) r[(start + j) % r.length]];
  }

  /// 按系列安排接下来 [count] 次会议（已经排好的不重复），汇报人按轮值表排。返回新建的会议 ID。
  List<String> planSeries(String seriesId, {int count = 4, DateTime? from}) {
    final s = seriesById(seriesId);
    if (s == null) return const [];
    final now = from ?? store.clock.now();
    final existing = repo.meetings(limit: 5000).where((m) => m.series == seriesId).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final futureDays = {
      for (final m in existing)
        if (!m.startTime.isBefore(now)) fmtDate(m.startTime),
    };
    var previous = existing.isEmpty ? const <String>[] : existing.last.reporters;
    final out = <String>[];
    var t = now;
    var guard = 0;
    while (futureDays.length + out.length < count && guard++ < 400) {
      final next = s.nextAfter(t);
      t = next.add(const Duration(minutes: 1));
      if (futureDays.contains(fmtDate(next))) continue;
      final presenters = nextPresenters(s, previous: previous);
      late String id;
      store.db.tx(() {
        id = createMeeting(
          title: s.name,
          mtype: s.mtype,
          start: next,
          location: s.location,
          attendees: {...s.attendees, ...presenters},
          projects: s.projects.toSet(),
          planned: true,
        );
        store.update(ET.meeting, id, {'series': s.id, if (presenters.isNotEmpty) 'reporters': presenters});
      });
      previous = presenters.isEmpty ? previous : presenters;
      out.add(id);
    }
    return out;
  }

  // ───────────────────────── 速记约定写法 ─────────────────────────

  /// 速记：识别前缀（? ! > * 问：决定：待办：…）、截止日（周五前、12月10日）、理由；行动的负责人取第一个 @人物。
  String addQuick(
    String text, {
    Kind kind = Kind.note,
    String meeting = '',
    String section = '',
    String speaker = '',
    String owner = '',
    String due = '',
    Set<String> persons = const {},
    Set<String> projects = const {},
    bool? filed,
    String origin = '',
    Map<String, Object?> extra = const {},
    DateTime? now,
  }) {
    // 日期按存储的时钟算（平时就是当前时间；测试里是固定时间），“周五前”才不会随运行日期变
    final q = parseQuick(text, now: now ?? store.clock.now());
    final k = q.kind ?? kind;
    final body = q.body.isEmpty ? text.trim() : q.body;
    var who = owner;
    if (k == Kind.action && who.isEmpty) {
      final m = parseMentions(body, repo.persons(), repo.projects());
      if (m.personIds.isNotEmpty) who = m.personIds.first;
    }
    final withDue = k == Kind.action || k == Kind.milestone;
    return addEntry(
      kind: k,
      body: body,
      meeting: meeting,
      section: section,
      speaker: k == Kind.idea ? '' : speaker,
      owner: k == Kind.action ? who : '',
      due: withDue ? (due.isNotEmpty ? due : q.due) : '',
      rationale: k == Kind.decision ? q.rationale : '',
      persons: persons,
      projects: projects,
      filed: filed,
      origin: origin,
      extra: {...extra, if (k == Kind.action && q.repeat.isNotEmpty) 'repeat': q.repeat},
    );
  }

  // ───────────────────────── 计划中的会议 ─────────────────────────

  /// 计划中的会议开始了：改为进行中，开始时间改成现在。
  void startPlannedMeeting(String id) => store.update(ET.meeting, id, {'status': 'live', 'start': _now});

  // ───────────────────────── 决定的调整 ─────────────────────────

  /// 调整一个决定：新建一条决定（记下取代了哪条），旧的标为“已调整”，关联的人物和项目沿用。
  String reviseDecision(String oldId, {required String body, String rationale = '', String meeting = ''}) {
    final old = repo.entry(oldId);
    late String id;
    store.db.tx(() {
      id = addEntry(
        kind: Kind.decision,
        body: body,
        rationale: rationale,
        meeting: meeting,
        persons: repo.entryPersons(oldId).toSet(),
        projects: repo.entryProjects(oldId).toSet(),
        filed: true,
        extra: {'supersedes': oldId},
      );
      if (old != null) store.update(ET.entry, oldId, {'status': 'revised'});
    });
    return id;
  }

  // ───────────────────────── 合并 ─────────────────────────

  /// 把 [dropId] 合并进 [keepId]：关联、答案、文献并过去，正文不同就接在后面，然后删掉 [dropId]。
  void mergeEntries(String keepId, String dropId) {
    final keep = repo.entry(keepId), drop = repo.entry(dropId);
    if (keep == null || drop == null || keepId == dropId) return;
    store.db.tx(() {
      for (final rel in const [Rel.person, Rel.project, Rel.paper]) {
        for (final dst in store.linkTargets(dropId, rel)) {
          store.setLink(keepId, rel, dst);
        }
      }
      for (final a in repo.answersOf(dropId)) {
        store.update(ET.entry, a.id, {'parent': keepId});
      }
      final fields = <String, Object?>{};
      if (drop.body.trim().isNotEmpty &&
          drop.body.trim() != keep.body.trim() &&
          !keep.body.contains(drop.body.trim())) {
        fields['body'] = '${keep.body}\n（合并）${drop.body.trim()}';
      }
      final tags = {...keep.tagList, ...drop.tagList}.join(' ');
      if (tags != keep.tags) fields['tags'] = tags;
      if (fields.isNotEmpty) store.update(ET.entry, keepId, fields);
      for (final m in store.linkSources(dropId, Rel.agenda)) {
        store.setLink(m, Rel.agenda, keepId);
        store.setLink(m, Rel.agenda, dropId, active: false);
      }
      store.delete(ET.entry, dropId);
    });
  }

  /// 把人物 [dropId] 合并进 [keepId]（同一个人建了两份档案）：所有关联、发言人、负责人改过去，名字记为别名。
  void mergePersons(String keepId, String dropId) {
    final keep = repo.person(keepId), drop = repo.person(dropId);
    if (keep == null || drop == null || keepId == dropId || drop.isMe) return;
    store.db.tx(() {
      for (final r in store.db.select('SELECT src, rel, dst FROM links WHERE active = 1 AND (src = ? OR dst = ?)', [
        dropId,
        dropId,
      ])) {
        final src = r['src'] as String, rel = r['rel'] as String, dst = r['dst'] as String;
        store.setLink(src, rel, dst, active: false);
        store.setLink(src == dropId ? keepId : src, rel, dst == dropId ? keepId : dst);
      }
      for (final r in store.db.select('SELECT id, speaker, owner FROM entries WHERE speaker = ? OR owner = ?', [
        dropId,
        dropId,
      ])) {
        store.update(ET.entry, r['id'] as String, {
          if (r['speaker'] == dropId) 'speaker': keepId,
          if (r['owner'] == dropId) 'owner': keepId,
        });
      }
      final aliases = {...keep.aliasList, drop.name, ...drop.aliasList}..remove(keep.name);
      final fields = <String, Object?>{'aliases': aliases.join(', ')};
      for (final f in const ['org', 'title', 'email', 'phone', 'research', 'role', 'met']) {
        if (asStr(keep.raw[f]).isEmpty && asStr(drop.raw[f]).isNotEmpty) fields[f] = drop.raw[f];
      }
      if (drop.notes.trim().isNotEmpty) {
        fields['notes'] = keep.notes.trim().isEmpty ? drop.notes : '${keep.notes}\n\n${drop.notes}';
      }
      store.update(ET.person, keepId, fields);
      store.delete(ET.person, dropId);
    });
  }

  // ───────────────────────── 标签 ─────────────────────────

  Map<String, int> tagCounts() {
    final out = <String, int>{};
    for (final r in store.db.select("SELECT tags FROM entries WHERE deleted = 0 AND tags != ''")) {
      for (final t in asStr(r['tags']).split(RegExp(r'\s+'))) {
        if (t.isNotEmpty) out[t] = (out[t] ?? 0) + 1;
      }
    }
    return out;
  }

  /// 标签改名（[to] 为空表示删掉这个标签）；返回改了多少条。
  int renameTag(String from, String to) {
    final target = to.trim().replaceAll(RegExp(r'^#'), '').replaceAll(RegExp(r'\s+'), '_');
    var n = 0;
    store.db.tx(() {
      for (final r in store.db.select("SELECT id, tags FROM entries WHERE deleted = 0 AND tags != ''")) {
        final tags = asStr(r['tags']).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
        if (!tags.contains(from)) continue;
        final next = <String>{
          for (final t in tags)
            if (t == from) target else t,
        }..remove('');
        store.update(ET.entry, r['id'] as String, {'tags': next.join(' ')});
        n++;
      }
    });
    return n;
  }

  // ───────────────────────── 文献 ─────────────────────────

  String addPaper(Map<String, Object?> fields) {
    final doi = normalizeDoiLoose(asStr(fields['doi']));
    if (doi.isNotEmpty) {
      final old = repo.paperByDoi(doi);
      if (old != null) {
        final fill = <String, Object?>{
          for (final e in fields.entries)
            if (e.key != 'doi' && asStr(e.value).isNotEmpty && asStr(e.value) != '0' && _blank(old.raw[e.key]))
              e.key: e.value,
        };
        if (fill.isNotEmpty) store.update(ET.paper, old.id, fill);
        return old.id;
      }
    }
    return store.create(ET.paper, {...fields, 'doi': doi, 'created': _now});
  }

  static bool _blank(Object? v) => v == null || asStr(v).isEmpty || asStr(v) == '0';

  void updatePaper(String id, Map<String, Object?> fields) => store.update(ET.paper, id, fields);

  void deletePaper(String id) => store.delete(ET.paper, id);

  void linkPaper(String src, String paperId, {bool active = true}) {
    store.setLink(src, Rel.paper, paperId, active: active);
    if (active) {
      final e = repo.entry(src);
      if (e != null && !e.filed) store.update(ET.entry, src, {'filed': true});
    }
  }

  /// 正文里出现的 DOI 自动建文献并关联；返回新关联的文献 ID。
  List<String> linkDoisIn(String entryId, String text) {
    final out = <String>[];
    for (final doi in findDois(text)) {
      final id = addPaper({'doi': doi});
      if (!store.linkTargets(entryId, Rel.paper).contains(id)) {
        linkPaper(entryId, id);
        out.add(id);
      }
    }
    return out;
  }

  // ───────────────────────── 录音 ─────────────────────────

  String createRecording({required String meeting, String? id, int? started}) => store.create(ET.recording, {
    'meeting': meeting,
    'started': started ?? _now,
    'status': '',
    'created': _now,
  }, id: id);

  void finishRecording(String id, {required String att, required int durationMs}) =>
      store.update(ET.recording, id, {'att': att, 'duration': durationMs});

  void setTranscript(String id, List<TranscriptLine> lines, {String asr = ''}) => store.update(ET.recording, id, {
    'transcript': [for (final l in lines) l.toJson()],
    'status': 'done',
    'error': '',
    'asr': asr,
  });

  void setRecordingStatus(String id, String status, {String error = ''}) =>
      store.update(ET.recording, id, {'status': status, 'error': error});

  void deleteRecording(String id) => store.delete(ET.recording, id);

  // ───────────────────────── 职业阶段 ─────────────────────────

  List<CareerStage> careerStages() {
    final v = store.setting('career_stages');
    final list = [
      for (final e in asList(v))
        if (e is Map) CareerStage.fromJson(asMap(e)),
    ];
    list.sort((a, b) => a.from.compareTo(b.from));
    return list;
  }

  void setCareerStages(List<CareerStage> stages) =>
      store.setSetting('career_stages', [for (final s in stages) s.toJson()]);

  /// 某天所处的阶段。
  CareerStage? stageAt(DateTime d) {
    final key = fmtDate(d);
    CareerStage? hit;
    for (final s in careerStages()) {
      if (s.from.isNotEmpty && key.compareTo(s.from) < 0) continue;
      if (s.to.isNotEmpty && key.compareTo(s.to) > 0) continue;
      hit = s;
    }
    return hit;
  }

  // ───────────────────────── 大模型隐私 ─────────────────────────

  /// 这条记录能不能发给大模型：记录、所在会议、关联的人物或项目任何一个设了“不发给 AI”就不能。
  bool aiAllowed(Entry e, {Map<String, bool>? cache}) {
    if (e.noai) return false;
    final c = cache ?? <String, bool>{};
    bool blocked(String etype, String id) =>
        c.putIfAbsent('$etype:$id', () => asBool(store.rawRow(etype, id)?['noai']));
    if (e.meeting.isNotEmpty && blocked(ET.meeting, e.meeting)) return false;
    for (final p in repo.entryPersons(e.id)) {
      if (blocked(ET.person, p)) return false;
    }
    if (e.speaker.isNotEmpty && blocked(ET.person, e.speaker)) return false;
    for (final p in repo.entryProjects(e.id)) {
      if (blocked(ET.project, p)) return false;
    }
    if (e.meeting.isNotEmpty) {
      for (final p in repo.meetingProjects(e.meeting)) {
        if (blocked(ET.project, p)) return false;
      }
    }
    return true;
  }

  /// 去掉不能发给大模型的记录。
  List<Entry> aiFilter(Iterable<Entry> entries) {
    final cache = <String, bool>{};
    return [
      for (final e in entries)
        if (aiAllowed(e, cache: cache)) e,
    ];
  }

  // ───────────────────────── 重复问题 ─────────────────────────

  /// 和这段文字很像的未解决问题。
  List<(Entry, double)> similarOpenQuestions(String text, {String? exclude}) => similarEntries(
    text,
    repo.entries(const EntryFilter(kinds: {Kind.question}, onlyOpen: true, limit: 2000)),
    exclude: exclude,
  );
}

/// 职业阶段：博士、博后、研究员……按日期自动归属，写年度总结和阶段总结时用。
class CareerStage {
  const CareerStage({required this.id, required this.name, this.org = '', this.from = '', this.to = ''});

  final String id;
  final String name;
  final String org;

  /// 起止日期 yyyy-MM-dd；结束为空表示至今。
  final String from;
  final String to;

  String get label => org.isEmpty ? name : '$name · $org';

  String get range => '${from.isEmpty ? '…' : from} ～ ${to.isEmpty ? '至今' : to}';

  Map<String, String> toJson() => {'id': id, 'name': name, 'org': org, 'from': from, 'to': to};

  static CareerStage fromJson(Map<String, dynamic> m) => CareerStage(
    id: asStr(m['id']),
    name: asStr(m['name']),
    org: asStr(m['org']),
    from: asStr(m['from']),
    to: asStr(m['to']),
  );

  CareerStage copyWith({String? name, String? org, String? from, String? to}) =>
      CareerStage(id: id, name: name ?? this.name, org: org ?? this.org, from: from ?? this.from, to: to ?? this.to);
}

final _doiRe = RegExp(r'\b(10\.\d{4,9}/[^\s"<>，。；、（）()\[\]【】]+)', caseSensitive: false);

/// 文字里的 DOI（去掉结尾的标点）。
List<String> findDois(String text) {
  final out = <String>{};
  for (final m in _doiRe.allMatches(text)) {
    var d = m.group(1)!.replaceAll(RegExp(r'[.,;:!?…]+$'), '');
    if (d.length > 7) out.add(d.toLowerCase());
  }
  return out.toList();
}

/// DOI 统一成小写、去掉 https://doi.org/ 前缀。
String normalizeDoiLoose(String s) {
  var d = s.trim();
  d = d.replaceFirst(RegExp(r'^(?:https?://)?(?:dx\.)?doi\.org/', caseSensitive: false), '');
  d = d.replaceFirst(RegExp(r'^doi:\s*', caseSensitive: false), '');
  return d.toLowerCase();
}

/// 会议系列：每周组会、每两周一对一……固定时间、参会人、项目和汇报轮值表。
class MeetingSeries {
  const MeetingSeries({
    required this.id,
    required this.name,
    this.mtype = '组会',
    this.weekday = 1,
    this.time = '09:00',
    this.everyWeeks = 1,
    this.minutes = 90,
    this.location = '',
    this.attendees = const [],
    this.projects = const [],
    this.rotation = const [],
    this.perMeeting = 0,
    this.anchor = '',
  });

  final String id;
  final String name;
  final String mtype;

  /// 1 = 周一 … 7 = 周日
  final int weekday;
  final String time;
  final int everyWeeks;
  final int minutes;
  final String location;
  final List<String> attendees;
  final List<String> projects;

  /// 轮流汇报的顺序。
  final List<String> rotation;

  /// 每次几个人汇报（0 = 全部）。
  final int perMeeting;

  /// 隔周开会时，从哪一周算起（yyyy-MM-dd）。
  final String anchor;

  (int, int) get hm {
    final p = time.split(':');
    final h = int.tryParse(p.first) ?? 9, m = p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0;
    return (h.clamp(0, 23), m.clamp(0, 59));
  }

  String get describe =>
      '${everyWeeks == 1 ? '每周' : '每 $everyWeeks 周'}${weekdays[(weekday - 1).clamp(0, 6)]} $time'
      '${rotation.isEmpty ? '' : ' · ${perMeeting <= 0 ? '全员' : '每次 $perMeeting 人'}轮流汇报'}';

  /// [after] 之后的下一次会议时间。
  DateTime nextAfter(DateTime after) {
    final (h, m) = hm;
    var d = DateTime(after.year, after.month, after.day, h, m);
    while (d.weekday != weekday || !d.isAfter(after) || !_onCycle(d)) {
      d = DateTime(d.year, d.month, d.day + 1, h, m);
    }
    return d;
  }

  bool _onCycle(DateTime d) {
    if (everyWeeks <= 1) return true;
    final a = parseDay(anchor) ?? DateTime(2026, 1, 5);
    final weeks = DateTime(d.year, d.month, d.day).difference(DateTime(a.year, a.month, a.day)).inDays ~/ 7;
    return weeks % everyWeeks == 0;
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'mtype': mtype,
    'weekday': weekday,
    'time': time,
    'every_weeks': everyWeeks,
    'minutes': minutes,
    'location': location,
    'attendees': attendees,
    'projects': projects,
    'rotation': rotation,
    'per_meeting': perMeeting,
    'anchor': anchor,
  };

  static MeetingSeries fromJson(Map<String, dynamic> m) => MeetingSeries(
    id: asStr(m['id']),
    name: asStr(m['name']),
    mtype: asStr(m['mtype'], '组会'),
    weekday: asInt(m['weekday'], 1).clamp(1, 7),
    time: asStr(m['time'], '09:00'),
    everyWeeks: asInt(m['every_weeks'], 1).clamp(1, 8),
    minutes: asInt(m['minutes'], 90),
    location: asStr(m['location']),
    attendees: [for (final e in asList(m['attendees'])) asStr(e)],
    projects: [for (final e in asList(m['projects'])) asStr(e)],
    rotation: [for (final e in asList(m['rotation'])) asStr(e)],
    perMeeting: asInt(m['per_meeting']),
    anchor: asStr(m['anchor']),
  );

  MeetingSeries copyWith({
    String? name,
    String? mtype,
    int? weekday,
    String? time,
    int? everyWeeks,
    int? minutes,
    String? location,
    List<String>? attendees,
    List<String>? projects,
    List<String>? rotation,
    int? perMeeting,
    String? anchor,
  }) => MeetingSeries(
    id: id,
    name: name ?? this.name,
    mtype: mtype ?? this.mtype,
    weekday: weekday ?? this.weekday,
    time: time ?? this.time,
    everyWeeks: everyWeeks ?? this.everyWeeks,
    minutes: minutes ?? this.minutes,
    location: location ?? this.location,
    attendees: attendees ?? this.attendees,
    projects: projects ?? this.projects,
    rotation: rotation ?? this.rotation,
    perMeeting: perMeeting ?? this.perMeeting,
    anchor: anchor ?? this.anchor,
  );
}
