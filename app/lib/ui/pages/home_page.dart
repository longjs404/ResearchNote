import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../capture.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/sync_badge.dart';
import 'inbox_page.dart';
import 'kind_pages.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';
import 'person_page.dart';
import 'search_page.dart';

/// 首页：手机上优先“继续当前会议、记想法、记问题”；下面是今天的行动、待问问题、收件箱和最近的会。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final me = repo.me();
    final live = repo.liveMeetings();
    final actions = repo.openActions(ownerId: me?.id);
    final dueSoon = actions.where((e) => e.due.isNotEmpty && (parseDay(e.due)?.difference(DateTime.now()).inDays ?? 99) <= 2).toList();
    final questions = repo.entries(const EntryFilter(kinds: {Kind.question}, onlyOpen: true));
    final inboxCount = repo.inboxCount();
    final recent = repo.meetings(limit: 6).where((m) => !m.live).take(5).toList();
    final ideas = repo.entries(const EntryFilter(kinds: {Kind.idea}, limit: 3));
    final lk = Lookup.of(app);

    // 待问问题按人分组
    final byPerson = <String, int>{};
    var noPerson = 0;
    for (final q in questions) {
      final ps = repo.entryPersons(q.id);
      if (ps.isEmpty) noPerson++;
      for (final p in ps) {
        byPerson[p] = (byPerson[p] ?? 0) + 1;
      }
    }
    final topPersons = byPerson.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      appBar: AppBar(
        title: const Text('ResearchNote'),
        actions: [
          IconButton(
            tooltip: '搜索（Ctrl+K）',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SearchPage())),
          ),
          const SyncBadge(),
        ],
      ),
      floatingActionButton: isWide(context)
          ? null
          : FloatingActionButton(
              tooltip: '记想法',
              onPressed: () => quickCapture(context),
              child: const Icon(Icons.edit_note),
            ),
      body: MaxWidth(
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 88), children: [
          for (final m in live)
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: ListTile(
                leading: const Icon(Icons.radio_button_checked, color: Colors.red),
                title: Text('进行中：${m.displayTitle}'),
                subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)} 开始 · ${repo.entriesOfMeeting(m.id).length} 条记录'),
                trailing: FilledButton(onPressed: () => openMeeting(context, m.id), child: const Text('继续记录')),
                onTap: () => openMeeting(context, m.id),
              ),
            ),
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _QuickButton(icon: Icons.lightbulb_outline, label: '记想法', onTap: () => quickCapture(context, kind: Kind.idea)),
            _QuickButton(icon: Icons.help_outline, label: '记问题', onTap: () => quickCapture(context, kind: Kind.question)),
            _QuickButton(icon: Icons.task_alt, label: '记待办', onTap: () => quickCapture(context, kind: Kind.action)),
            _QuickButton(icon: Icons.notes, label: '记一笔', onTap: () => quickCapture(context, kind: Kind.note)),
            _QuickButton(
              icon: Icons.groups_outlined,
              label: '新会议',
              filled: true,
              onTap: () => startNewMeeting(context),
            ),
          ]),
          if (inboxCount > 0)
            Card(
              child: ListTile(
                leading: const Icon(Icons.inbox_outlined),
                title: Text('收件箱有 $inboxCount 条待整理'),
                subtitle: const Text('补上类型、人物或项目；原始记录时间不变'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const InboxPage())),
              ),
            ),
          SectionHeader('我的行动（${actions.length}）',
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ActionsPage())),
                child: const Text('全部'),
              )),
          if (actions.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('没有未完成的行动。'))
          else
            Card(
              child: Column(children: [
                for (final e in (dueSoon.isNotEmpty ? dueSoon : actions).take(6))
                  EntryTile(
                    e,
                    dense: true,
                    leading: Checkbox(value: false, onChanged: (_) => app.notes.setStatus(e.id, 'done')),
                  ),
              ]),
            ),
          SectionHeader('待问的问题（${questions.length}）',
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const QuestionsPage())),
                child: const Text('全部'),
              )),
          if (questions.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('没有待问的问题。想到要问谁的，点“记问题”，写 @名字。'))
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in topPersons.take(8))
                if (lk.persons[e.key] != null)
                  ActionChip(
                    avatar: PersonAvatar(lk.persons[e.key]!, size: 22),
                    label: Text('${lk.personName(e.key)}  ${e.value}'),
                    onPressed: () => openPerson(context, e.key, tab: 2),
                  ),
              if (noPerson > 0)
                ActionChip(
                  avatar: const Icon(Icons.help_outline, size: 18),
                  label: Text('没指定人  $noPerson'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const QuestionsPage())),
                ),
            ]),
          SectionHeader('最近的会议',
              trailing: TextButton(onPressed: () => startNewMeeting(context), child: const Text('新会议'))),
          if (recent.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('还没有会议记录。'))
          else
            Card(
              child: Column(children: [
                for (final m in recent)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.groups_outlined),
                    title: Text(m.displayTitle),
                    subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
                    trailing: SyncDot(unsynced: app.unsynced.contains(m.id)),
                    onTap: () => openMeeting(context, m.id),
                  ),
              ]),
            ),
          if (ideas.isNotEmpty) ...[
            SectionHeader('最近的想法',
                trailing: TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const IdeasPage())),
                  child: const Text('全部'),
                )),
            Card(child: Column(children: [for (final e in ideas) EntryTile(e, dense: true)])),
          ],
        ]),
      ),
    );
  }
}

class _QuickButton extends StatelessWidget {
  const _QuickButton({required this.icon, required this.label, required this.onTap, this.filled = false});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
      minimumSize: WidgetStatePropertyAll(Size(isWide(context) ? 120 : 100, 48)),
    );
    return filled
        ? FilledButton.icon(style: style, onPressed: onTap, icon: Icon(icon), label: Text(label))
        : OutlinedButton.icon(style: style, onPressed: onTap, icon: Icon(icon), label: Text(label));
  }
}
