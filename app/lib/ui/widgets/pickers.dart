import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../common.dart';

class _Item {
  const _Item(this.id, this.title, this.subtitle, {this.depth = 0, this.archived = false, this.color = 0});

  final String id;
  final String title;
  final String subtitle;
  final int depth;
  final bool archived;
  final int color;
}

/// 选人物（可多选），搜索不到时可以直接新建。返回 null 表示取消。
Future<Set<String>?> pickPersons(
  BuildContext context, {
  Set<String> selected = const {},
  bool single = false,
  String title = '选择人物',
  bool allowNone = true,
}) {
  final app = appOf(context, listen: false);
  List<_Item> items() => [
    for (final p in app.repo.persons())
      _Item(p.id, p.isMe ? '${p.name}（我）' : p.name, p.subtitle, archived: p.archived, color: p.color),
  ];
  return showPanel<Set<String>>(
    context,
    title: title,
    maxWidth: 480,
    builder: (c) => _PickerBody(
      items: items,
      selected: selected,
      single: single,
      allowNone: allowNone,
      createLabel: '新建人物',
      onCreate: (name) => app.notes.createPerson(name: name),
    ),
  );
}

Future<String?> pickPerson(BuildContext context, {String current = '', String title = '选择人物'}) async {
  final r = await pickPersons(context, selected: {if (current.isNotEmpty) current}, single: true, title: title);
  if (r == null) return null;
  return r.isEmpty ? '' : r.first;
}

/// 选项目（按层级缩进显示）。
Future<Set<String>?> pickProjects(
  BuildContext context, {
  Set<String> selected = const {},
  bool single = false,
  String title = '选择项目',
  Set<String> exclude = const {},
}) {
  final app = appOf(context, listen: false);
  List<_Item> items() {
    final all = app.repo.projects();
    final byParent = <String, List<Project>>{};
    final ids = {for (final p in all) p.id};
    for (final p in all) {
      byParent.putIfAbsent(ids.contains(p.parent) ? p.parent : '', () => []).add(p);
    }
    final out = <_Item>[];
    void walk(String parent, int depth) {
      for (final p in byParent[parent] ?? const <Project>[]) {
        if (exclude.contains(p.id)) continue;
        out.add(_Item(p.id, p.name, p.kindLabel, depth: depth, archived: p.archived, color: p.color));
        walk(p.id, depth + 1);
      }
    }

    walk('', 0);
    return out;
  }

  return showPanel<Set<String>>(
    context,
    title: title,
    maxWidth: 480,
    builder: (c) => _PickerBody(
      items: items,
      selected: selected,
      single: single,
      allowNone: true,
      createLabel: '新建项目',
      onCreate: (name) => app.notes.createProject(name: name),
    ),
  );
}

class _PickerBody extends StatefulWidget {
  const _PickerBody({
    required this.items,
    required this.selected,
    required this.single,
    required this.allowNone,
    required this.createLabel,
    required this.onCreate,
  });

  final List<_Item> Function() items;
  final Set<String> selected;
  final bool single;
  final bool allowNone;
  final String createLabel;
  final String Function(String name) onCreate;

  @override
  State<_PickerBody> createState() => _PickerBodyState();
}

class _PickerBodyState extends State<_PickerBody> {
  late final Set<String> _sel = {...widget.selected};
  final _q = TextEditingController();
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final all = widget.items();
    final list = all
        .where(
          (i) =>
              (_showArchived || !i.archived || _sel.contains(i.id)) &&
              (q.isEmpty || i.title.toLowerCase().contains(q) || i.subtitle.toLowerCase().contains(q)),
        )
        .toList();
    final exact = all.any((i) => i.title.toLowerCase() == q);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _q,
            autofocus: isWide(context),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜索或输入新名字'),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (q.isNotEmpty && !exact)
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('${widget.createLabel}：${_q.text.trim()}'),
                  onTap: () {
                    final id = widget.onCreate(_q.text.trim());
                    setState(() {
                      if (widget.single) _sel.clear();
                      _sel.add(id);
                      _q.clear();
                    });
                    if (widget.single) Navigator.pop(context, _sel);
                  },
                ),
              for (final i in list)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.only(left: 16.0 + i.depth * 20, right: 12),
                  leading: CircleAvatar(
                    radius: 6,
                    backgroundColor: Color(i.color).withValues(alpha: i.archived ? 0.3 : 1),
                  ),
                  title: Text(i.title + (i.archived ? '（已归档）' : '')),
                  subtitle: i.subtitle.isEmpty ? null : Text(i.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: widget.single
                      ? (_sel.contains(i.id) ? const Icon(Icons.check) : null)
                      : Checkbox(
                          value: _sel.contains(i.id),
                          onChanged: (v) => setState(() => v == true ? _sel.add(i.id) : _sel.remove(i.id)),
                        ),
                  onTap: () {
                    if (widget.single) {
                      Navigator.pop(context, {i.id});
                    } else {
                      setState(() => _sel.contains(i.id) ? _sel.remove(i.id) : _sel.add(i.id));
                    }
                  },
                ),
              if (list.isEmpty && q.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('还没有内容，输入名字新建。')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 16, 12),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _showArchived = !_showArchived),
                icon: Icon(_showArchived ? Icons.visibility_off_outlined : Icons.archive_outlined, size: 18),
                label: Text(_showArchived ? '隐藏已归档' : '显示已归档'),
              ),
              const Spacer(),
              if (widget.single && widget.allowNone)
                TextButton(onPressed: () => Navigator.pop(context, <String>{}), child: const Text('不指定')),
              if (!widget.single) FilledButton(onPressed: () => Navigator.pop(context, _sel), child: const Text('确定')),
            ],
          ),
        ),
      ],
    );
  }
}
