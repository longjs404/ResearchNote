import 'mentions.dart';
import 'model.dart';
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
    String status = 'active',
  }) {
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
  }) {
    final secs = [for (final s in sections) if (s.trim().isNotEmpty) Section(store.newId(), s.trim()).toJson()];
    late String id;
    store.db.tx(() {
      id = store.create(ET.meeting, {
        'title': title.trim(),
        'mtype': mtype,
        'start': (start ?? store.clock.now()).millisecondsSinceEpoch,
        'location': location,
        'sections': secs,
        'status': 'live',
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

  void setSections(String meetingId, List<Section> sections) =>
      store.update(ET.meeting, meetingId, {'sections': [for (final s in sections) s.toJson()]});

  String addSection(String meetingId, String name) {
    final m = repo.meeting(meetingId);
    if (m == null) return '';
    final s = Section(store.newId(), name.trim());
    setSections(meetingId, [...m.sections, s]);
    return s.id;
  }

  void endMeeting(String id, {bool ended = true}) => store.update(ET.meeting, id, {
        'status': ended ? 'done' : 'live',
        if (ended) 'ends': _now,
      });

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

  /// 改状态，并记下解决或完成的时间。
  void setStatus(String id, String status) {
    final e = repo.entry(id);
    if (e == null) return;
    final fields = <String, Object?>{'status': status};
    if (e.kind == Kind.question) fields['resolved_at'] = status == 'resolved' ? _now : 0;
    if (e.kind == Kind.action) fields['done_at'] = status == 'done' ? _now : 0;
    store.update(ET.entry, id, fields);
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

  String addAttachment({required String owner, required String name, required String mime, required int size, required String sha}) =>
      store.create(ET.attachment, {'owner': owner, 'name': name, 'mime': mime, 'size': size, 'sha': sha, 'created': _now});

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
}
