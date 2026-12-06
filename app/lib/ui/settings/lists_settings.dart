import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/templates.dart';
import '../common.dart';
import '../pages/review_page.dart';

/// 会议类型、人物角色、会议模板（主题框）。这些设置会同步到所有设备。
class ListsSettingsPage extends StatelessWidget {
  const ListsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final notes = app.notes;
    return Scaffold(
      appBar: AppBar(title: const Text('类型、角色与模板')),
      body: MaxWidth(
        width: 720,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(Icons.timeline),
                title: const Text('职业阶段'),
                subtitle: Text(
                  notes.careerStages().isEmpty
                      ? '博士、博后、研究员……设好起止日期，回顾页可以按阶段汇总'
                      : notes.careerStages().map((s) => s.name).join(' → '),
                ),
                onTap: () => editCareerStages(context),
              ),
            ),
            _EditableList(
              title: '会议类型',
              items: notes.meetingTypes(),
              onChanged: notes.setMeetingTypes,
              onReset: () => notes.setMeetingTypes(builtinMeetingTypes),
            ),
            _EditableList(
              title: '人物角色（博后时“导师”，当研究员后加“学生”“博士后”等）',
              items: notes.personRoles(),
              onChanged: notes.setPersonRoles,
              onReset: () => notes.setPersonRoles(builtinPersonRoles),
            ),
            SectionHeader(
              '会议模板（建议的主题框）',
              trailing: TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('新建'),
                onPressed: () => editTemplate(context, null),
              ),
            ),
            for (final t in notes.templates())
              ListTile(
                title: Text(t.name + (t.builtin ? '（内置）' : '')),
                subtitle: Text('${t.mtype} · ${t.sections.isEmpty ? '不分主题框' : t.sections.join(' / ')}'),
                trailing: t.builtin
                    ? TextButton(onPressed: () => editTemplate(context, t), child: const Text('复制并修改'))
                    : IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => notes.deleteTemplate(t.id)),
                onTap: () => editTemplate(context, t),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> editTemplate(BuildContext context, Template? t) async {
  final app = appOf(context, listen: false);
  final name = TextEditingController(text: t == null ? '' : (t.builtin ? '${t.name}（我的）' : t.name));
  final sections = TextEditingController(text: t?.sections.join('\n') ?? '');
  var mtype = t?.mtype ?? app.notes.meetingTypes().first;
  final types = {...app.notes.meetingTypes(), mtype}.toList();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(t == null || t.builtin ? '新建模板' : '编辑模板'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '模板名称'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: mtype,
                decoration: const InputDecoration(labelText: '默认用于哪类会议'),
                items: [for (final x in types) DropdownMenuItem(value: x, child: Text(x))],
                onChanged: (v) => setS(() => mtype = v ?? mtype),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: sections,
                minLines: 4,
                maxLines: 10,
                decoration: const InputDecoration(labelText: '主题框（每行一个）'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isEmpty) return;
              app.notes.saveTemplate(
                id: t == null || t.builtin ? null : t.id,
                name: name.text,
                mtype: mtype,
                sections: sections.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
              );
              Navigator.pop(c);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
}

class _EditableList extends StatelessWidget {
  const _EditableList({required this.title, required this.items, required this.onChanged, required this.onReset});

  final String title;
  final List<String> items;
  final void Function(List<String>) onChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(
        title,
        trailing: TextButton(onPressed: onReset, child: const Text('恢复默认')),
      ),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final i in items)
            InputChip(label: Text(i), onDeleted: items.length <= 1 ? null : () => onChanged([...items]..remove(i))),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('添加'),
            onPressed: () async {
              final v = await promptText(context, '添加', hint: '名称');
              if (v != null && v.trim().isNotEmpty && !items.contains(v.trim())) onChanged([...items, v.trim()]);
            },
          ),
        ],
      ),
      const SizedBox(height: 8),
    ],
  );
}
