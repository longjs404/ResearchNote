import 'package:material_ui/material_ui.dart';

import '../../core/util.dart';
import '../common.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';
import 'series_page.dart';

/// 会议列表：按月分组，可按类型筛选、搜索（标题、摘要、记录内容）；右上角管理会议系列（每周组会、汇报轮值）。
class MeetingsPage extends StatefulWidget {
  const MeetingsPage({super.key});

  @override
  State<MeetingsPage> createState() => _MeetingsPageState();
}

class _MeetingsPageState extends State<MeetingsPage> {
  final _q = TextEditingController();
  String? _type;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final meetings = app.repo.meetings(text: _q.text, mtype: _type);
    final types = app.notes.meetingTypes();
    final scheme = Theme.of(context).colorScheme;
    String? lastMonth;
    final children = <Widget>[];
    for (final m in meetings) {
      final month = '${m.startTime.year} 年 ${m.startTime.month} 月';
      if (month != lastMonth) {
        children.add(SectionHeader(month));
        lastMonth = month;
      }
      final count = app.repo.entriesOfMeeting(m.id).length;
      final att = app.repo.attendees(m.id).length;
      final reporters = m.reporters.map((id) => app.repo.person(id)?.name ?? '').where((n) => n.isNotEmpty).toList();
      children.add(
        Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: m.live ? Colors.red.withValues(alpha: 0.15) : scheme.secondaryContainer,
              child: Text(
                '${m.startTime.day}',
                style: TextStyle(color: m.live ? Colors.red : scheme.onSecondaryContainer),
              ),
            ),
            title: Text(m.displayTitle),
            subtitle: Text(
              [
                m.mtype,
                fmtShort(m.startTime),
                if (m.planned) '计划中' else '$count 条',
                if (att > 0) '$att 人',
                if (reporters.isNotEmpty) '汇报：${reporters.join('、')}',
                if (m.live) '进行中',
              ].join(' · '),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.conflict) Icon(Icons.call_split, size: 16, color: scheme.error),
                SyncDot(unsynced: app.unsynced.contains(m.id)),
              ],
            ),
            onTap: () => openMeeting(context, m.id),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('会议'),
        actions: [
          TextButton.icon(
            onPressed: () => openSeriesList(context),
            icon: const Icon(Icons.event_repeat),
            label: const Text('会议系列'),
          ),
          const SyncBadge(),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => startNewMeeting(context),
        icon: const Icon(Icons.add),
        label: const Text('新会议'),
      ),
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _q,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '搜索会议标题、摘要和记录内容',
                  suffixIcon: _q.text.isEmpty
                      ? null
                      : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(_q.clear)),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: const Text('全部'),
                      selected: _type == null,
                      onSelected: (_) => setState(() => _type = null),
                    ),
                  ),
                  for (final t in types)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(t),
                        selected: _type == t,
                        onSelected: (_) => setState(() => _type = t),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: meetings.isEmpty
                  ? EmptyHint(_q.text.isEmpty ? '还没有会议记录' : '没有找到', icon: Icons.groups_outlined)
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 88), children: children),
            ),
          ],
        ),
      ),
    );
  }
}
