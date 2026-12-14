import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../capture.dart';
import '../common.dart';
import '../entry_page.dart';
import '../linkage_ui.dart';
import '../widgets/audio_ui.dart';
import '../widgets/entry_tile.dart';
import '../widgets/sync_badge.dart';
import 'daily_page.dart';
import 'inbox_page.dart';
import 'items_page.dart';
import 'kind_pages.dart';
import 'meeting_page.dart';
import 'new_meeting_page.dart';
import 'person_page.dart';
import 'search_page.dart';
import 'series_page.dart';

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
    final dueSoon = actions
        .where((e) => e.due.isNotEmpty && (parseDay(e.due)?.difference(DateTime.now()).inDays ?? 99) <= 2)
        .toList();
    final questions = repo.entries(const EntryFilter(kinds: {Kind.question}, onlyOpen: true));
    final inboxCount = repo.inboxCount();
    final recent = repo.meetings(limit: 6).where((m) => !m.live).take(5).toList();
    final ideas = repo.entries(const EntryFilter(kinds: {Kind.idea}, limit: 3));
    final lk = Lookup.of(app);
    final now = DateTime.now();
    final planned = repo
        .plannedMeetings()
        .where((m) => m.startTime.isBefore(now.add(const Duration(days: 7))))
        .toList();
    final overdue = repo.overdue();
    final cadence = repo.cadenceDue().take(4).toList();
    final waiting = me == null ? const <Entry>[] : repo.waitingOnOthers(me.id);
    final dormant = repo.dormantIdeas();
    // 每天换一个沉睡的想法给你看看
    final dormantPick = dormant.isEmpty ? null : dormant[now.difference(DateTime(2026)).inDays % dormant.length];
    // 会议系列里还没排下一次的
    final unplanned = app.notes
        .meetingSeries()
        .where((s) => !repo.seriesMeetings(s.id).any((m) => m.planned && m.startTime.isAfter(now)))
        .toList();
    final todayNote = repo.dailyNote(now);
    void items(int tab) =>
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ItemsPage(initialTab: tab)));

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
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
          children: [
            for (final m in live)
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.radio_button_checked, color: Colors.red),
                  title: Text('进行中：${m.displayTitle}'),
                  subtitle: Text(
                    '${m.mtype} · ${fmtShort(m.startTime)} 开始 · ${repo.entriesOfMeeting(m.id).length} 条记录',
                  ),
                  trailing: FilledButton(onPressed: () => openMeeting(context, m.id), child: const Text('继续记录')),
                  onTap: () => openMeeting(context, m.id),
                ),
              ),
            for (final m in planned)
              Card(
                color: Theme.of(context).colorScheme.tertiaryContainer.withValues(alpha: 0.6),
                child: ListTile(
                  leading: const Icon(Icons.event),
                  title: Text(m.displayTitle),
                  subtitle: Text(
                    '${fmtShort(m.startTime)} · 计划中'
                    '${m.reporters.isEmpty ? ' · 点开看会前简报' : ' · 汇报：${m.reporters.map(lk.personName).join('、')}'}',
                  ),
                  trailing: TextButton(onPressed: () => app.notes.startPlannedMeeting(m.id), child: const Text('开始')),
                  onTap: () => openMeeting(context, m.id),
                ),
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _QuickButton(
                  icon: Icons.lightbulb_outline,
                  label: '记想法',
                  onTap: () => quickCapture(context, kind: Kind.idea),
                ),
                _QuickButton(
                  icon: Icons.help_outline,
                  label: '记问题',
                  onTap: () => quickCapture(context, kind: Kind.question),
                ),
                _QuickButton(
                  icon: Icons.task_alt,
                  label: '记待办',
                  onTap: () => quickCapture(context, kind: Kind.action),
                ),
                _QuickButton(icon: Icons.mic_none, label: '说一句', onTap: () => voiceMemo(context)),
                _QuickButton(
                  icon: todayNote == null ? Icons.edit_calendar_outlined : Icons.event_note,
                  label: todayNote == null ? '写日志' : '今天日志',
                  onTap: () => openDaily(context),
                ),
                _QuickButton(icon: Icons.document_scanner_outlined, label: '拍照识别', onTap: () => capturePhoto(context)),
                _QuickButton(
                  icon: Icons.groups_outlined,
                  label: '新会议',
                  filled: true,
                  onTap: () => startNewMeeting(context),
                ),
              ],
            ),
            // 电脑上开了联动、ReviewMe 写了本周计划时显示
            const ReviewMePlanCard(),
            for (final s in unplanned.take(2))
              Card(
                child: ListTile(
                  leading: const Icon(Icons.event_repeat),
                  title: Text('“${s.name}”还没排下一次'),
                  subtitle: Text('${s.describe}${s.rotation.isEmpty ? '' : ' · 按轮值表排好汇报人'}'),
                  trailing: TextButton(
                    onPressed: () {
                      final ids = app.notes.planSeries(s.id, count: 4);
                      toast(context, '已排好 ${ids.length} 次');
                    },
                    child: const Text('排好 4 次'),
                  ),
                  onTap: () => openSeriesList(context),
                ),
              ),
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
            if (overdue.isNotEmpty)
              Card(
                color: Theme.of(context).colorScheme.errorContainer.withValues(alpha: 0.5),
                child: ExpansionTile(
                  leading: Icon(Icons.warning_amber, color: Theme.of(context).colorScheme.error),
                  title: Text('${overdue.length} 项已逾期'),
                  children: [for (final e in overdue.take(8)) EntryTile(e, dense: true)],
                ),
              ),
            if (cadence.isNotEmpty)
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(padding: EdgeInsets.fromLTRB(16, 10, 16, 0), child: Text('该约见了')),
                    for (final (p, last, days) in cadence)
                      ListTile(
                        dense: true,
                        leading: PersonAvatar(p, size: 28),
                        title: Text(p.name),
                        subtitle: Text(
                          last == null
                              ? '还没有一起开过会（希望每 ${p.cadence} 天见一次）'
                              : '上次 ${fmtDate(last.startTime)}，已过 $days 天（希望每 ${p.cadence} 天）',
                        ),
                        trailing: TextButton(
                          onPressed: () => startNewMeeting(
                            context,
                            persons: {p.id},
                            mtype: '一对一',
                            start: DateTime.now().add(const Duration(days: 1)),
                          ),
                          child: const Text('约一次'),
                        ),
                        onTap: () => openPerson(context, p.id),
                      ),
                  ],
                ),
              ),
            SectionHeader(
              '我的行动（${actions.length}）',
              trailing: TextButton(onPressed: () => items(2), child: const Text('全部')),
            ),
            if (actions.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('没有未完成的行动。'))
            else
              Card(
                child: Column(
                  children: [
                    for (final e in (dueSoon.isNotEmpty ? dueSoon : actions).take(6))
                      EntryTile(
                        e,
                        dense: true,
                        leading: Checkbox(value: false, onChanged: (_) => app.notes.setStatus(e.id, 'done')),
                      ),
                  ],
                ),
              ),
            if (waiting.isNotEmpty)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.hourglass_bottom),
                  title: Text('等别人做的事 ${waiting.length} 项'),
                  subtitle: Text(
                    waiting.take(2).map((e) => '${lk.personName(e.owner)}：${firstLine(e.body, max: 20)}').join('；'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => const ActionsPage(waiting: true))),
                ),
              ),
            SectionHeader(
              '待问的问题（${questions.length}）',
              trailing: TextButton(onPressed: () => items(0), child: const Text('全部')),
            ),
            if (questions.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('没有待问的问题。想到要问谁的，点“记问题”，写 @名字。'))
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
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
                      onPressed: () => items(0),
                    ),
                ],
              ),
            SectionHeader(
              '最近的会议',
              trailing: TextButton(onPressed: () => startNewMeeting(context), child: const Text('新会议')),
            ),
            if (recent.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('还没有会议记录。'))
            else
              Card(
                child: Column(
                  children: [
                    for (final m in recent)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.groups_outlined),
                        title: Text(m.displayTitle),
                        subtitle: Text('${m.mtype} · ${fmtShort(m.startTime)}'),
                        trailing: SyncDot(unsynced: app.unsynced.contains(m.id)),
                        onTap: () => openMeeting(context, m.id),
                      ),
                  ],
                ),
              ),
            if (dormantPick != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.bedtime_outlined),
                  title: Text(dormantPick.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${fmtDate(dormantPick.createdTime)} 的想法，一个多月没动了：推进、搁置，还是转成行动？'),
                  onTap: () => openEntry(context, dormantPick.id),
                ),
              ),
            if (ideas.isNotEmpty) ...[
              SectionHeader(
                '最近的想法',
                trailing: TextButton(onPressed: () => items(1), child: const Text('全部')),
              ),
              Card(child: Column(children: [for (final e in ideas) EntryTile(e, dense: true)])),
            ],
          ],
        ),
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
