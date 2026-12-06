import 'model.dart';

/// 文字里的 @人物 和 #项目（或 #标签）。
class Mentions {
  Mentions({
    required this.personIds,
    required this.projectIds,
    required this.tags,
    required this.unknownPersons,
  });

  final Set<String> personIds;
  final Set<String> projectIds;
  final Set<String> tags;

  /// @ 后面的名字没有对应的人物（界面上提示“新建人物”）。
  final List<String> unknownPersons;

  bool get isEmpty => personIds.isEmpty && projectIds.isEmpty && tags.isEmpty;
}

/// 名字里允许的字符：@ 或 # 之后，直到空白或标点。
const _stop = r'''\s@#,，。.;；:：!！?？、()（）\[\]【】"“”'‘’<>《》/''';
final mentionRe = RegExp('([@#])([^$_stop]+)');

String _norm(String s) => s.trim().toLowerCase();

Mentions parseMentions(String text, List<Person> persons, List<Project> projects) {
  final byName = <String, String>{};
  for (final p in persons) {
    for (final n in [p.name, ...p.aliasList]) {
      if (n.trim().isNotEmpty) byName.putIfAbsent(_norm(n), () => p.id);
    }
  }
  final projByName = <String, String>{};
  for (final p in projects) {
    for (final n in [p.name, ...p.aliasList]) {
      if (n.trim().isNotEmpty) projByName.putIfAbsent(_norm(n), () => p.id);
    }
  }
  final personIds = <String>{}, projectIds = <String>{}, tags = <String>{};
  final unknown = <String>[];
  for (final m in mentionRe.allMatches(text)) {
    final name = m.group(2)!;
    if (m.group(1) == '@') {
      final id = byName[_norm(name)] ?? _prefixMatch(byName, name);
      if (id != null) {
        personIds.add(id);
      } else if (!unknown.contains(name)) {
        unknown.add(name);
      }
    } else {
      final id = projByName[_norm(name)] ?? _prefixMatch(projByName, name);
      if (id != null) {
        projectIds.add(id);
      } else {
        tags.add(name);
      }
    }
  }
  return Mentions(personIds: personIds, projectIds: projectIds, tags: tags, unknownPersons: unknown);
}

/// “@林老师下次” 这种名字后面紧跟文字的情况：取最长的已知名字前缀。
String? _prefixMatch(Map<String, String> byName, String token) {
  final t = _norm(token);
  String? best;
  var bestLen = 0;
  for (final e in byName.entries) {
    if (e.key.length >= 2 && t.startsWith(e.key) && e.key.length > bestLen) {
      best = e.value;
      bestLen = e.key.length;
    }
  }
  return best;
}

/// 输入框光标前正在输入的 @xxx 或 #xxx（用于联想）。返回 (符号, 已输入部分, 起始位置)。
(String, String, int)? mentionAtCursor(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final m = RegExp('([@#])([^$_stop]*)\$').firstMatch(before);
  if (m == null) return null;
  return (m.group(1)!, m.group(2)!, m.start);
}
