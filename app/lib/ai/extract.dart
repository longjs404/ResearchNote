import '../core/model.dart';
import '../core/notes.dart';
import '../core/util.dart';

/// 大模型从文字、录音转写或照片里整理出的一条记录（确认后才写入）。
class ExtractedItem {
  ExtractedItem({
    required this.kind,
    required this.body,
    this.speaker = '',
    this.owner = '',
    this.due = '',
    this.rationale = '',
  });

  Kind kind;
  String body;
  String speaker;
  String owner;
  String due;
  String rationale;
  bool selected = true;

  static ExtractedItem? fromJson(Map<String, dynamic> m) {
    final body = asStr(m['body']).trim();
    if (body.isEmpty) return null;
    final k = Kind.parse(asStr(m['kind']));
    final due = asStr(m['due']).trim();
    return ExtractedItem(
      kind: k == Kind.answer ? Kind.note : k,
      body: body,
      speaker: asStr(m['speaker']).trim(),
      owner: asStr(m['owner']).trim(),
      due: parseDay(due) == null ? '' : due,
      rationale: asStr(m['rationale']).trim(),
    );
  }
}

List<ExtractedItem> parseExtracted(Object? json) {
  final items = json is Map ? asList(json['items']) : (json is List ? json : const []);
  return [
    for (final i in items)
      if (i is Map) ?ExtractedItem.fromJson(asMap(i)),
  ];
}

/// 按名字或别名找人物；“我”“本人”对应自己。
String? personIdByName(Notes notes, String name) {
  final n = name.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
  if (n.isEmpty) return null;
  if (n == '我' || n == '本人' || n == 'me') return notes.meId;
  for (final p in notes.repo.persons()) {
    if (p.name.toLowerCase() == n || p.aliasList.any((a) => a.toLowerCase() == n)) return p.id;
  }
  return null;
}

/// 写入勾选的条目，返回新记录的 ID。[createPersons] 为 true 时，找不到的人名新建人物。
List<String> insertExtracted(
  Notes notes,
  List<ExtractedItem> items, {
  String meeting = '',
  String origin = '',
  bool createPersons = false,
  Set<String> persons = const {},
  Set<String> projects = const {},
}) {
  final out = <String>[];
  String who(String name) {
    if (name.isEmpty || RegExp(r'^说话人\d+$').hasMatch(name)) return '';
    final id = personIdByName(notes, name);
    if (id != null) return id;
    return createPersons ? notes.createPerson(name: name) : '';
  }

  notes.store.db.tx(() {
    for (final it in items) {
      if (!it.selected || it.body.trim().isEmpty) continue;
      final speaker = it.kind == Kind.idea ? '' : who(it.speaker);
      final owner = it.kind == Kind.action ? who(it.owner) : '';
      out.add(
        notes.addEntry(
          kind: it.kind,
          body: it.kind == Kind.note && speaker.isEmpty && it.speaker.isNotEmpty ? '${it.speaker}：${it.body}' : it.body,
          meeting: meeting,
          speaker: speaker,
          owner: owner,
          due: it.kind == Kind.action || it.kind == Kind.milestone ? it.due : '',
          rationale: it.kind == Kind.decision ? it.rationale : '',
          persons: persons,
          projects: projects,
          origin: origin,
        ),
      );
    }
  });
  return out;
}
