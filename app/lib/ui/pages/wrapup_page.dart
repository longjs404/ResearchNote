import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/pickers.dart';
import 'minutes_page.dart';
import 'new_meeting_page.dart';

Future<void> openWrapUp(BuildContext context, String meetingId) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => WrapUpPage(meetingId: meetingId)));

/// 会后整理：把行动的负责人和截止日补齐、问过的问题改状态、写摘要发纪要、安排下一次。开完会顺着做完，不漏事。
class WrapUpPage extends StatefulWidget {
  const WrapUpPage({super.key, required this.meetingId});

  final String meetingId;

  @override
  State<WrapUpPage> createState() => _WrapUpPageState();
}

class _WrapUpPageState extends State<WrapUpPage> {
  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final m = repo.meeting(widget.meetingId);
    if (m == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('会议不存在'));
    final entries = repo.entriesOfMeeting(m.id);
    final actions = entries.where((e) => e.kind == Kind.action && e.open).toList();
    final missing = actions.where((e) => e.owner.isEmpty || e.due.isEmpty).toList();
    final agendaQs = [for (final id in repo.agenda(m.id)) ?repo.entry(id)]
        .where((e) => e.kind == Kind.question && e.status == 'open');
    final questions = {...entries.where((e) => e.kind == Kind.question && e.open), ...agendaQs}.toList();
    final noProject = repo.meetingProjects(m.id).isEmpty && entries.any((e) => repo.entryProjects(e.id).isEmpty);
    final series = m.series.isEmpty ? null : app.notes.seriesById(m.series);
    final scheme = Theme.of(context).colorScheme;

    Widget step(int n, String title, String sub, {required bool done, List<Widget> children = const []}) => Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: CircleAvatar(
                radius: 14,
                backgroundColor: done ? Colors.green : scheme.primaryContainer,
                child: done ? const Icon(Icons.check, size: 16, color: Colors.white) : Text('$n'),
              ),
              title: Text(title),
              subtitle: Text(sub),
            ),
            ...children,
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text('会后整理 · ${m.displayTitle}')),
      body: MaxWidth(
        width: 820,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            step(
              1,
              '行动：补齐负责人和截止日',
              missing.isEmpty ? '本次 ${actions.length} 项行动都有负责人和截止日' : '${missing.length} 项还缺负责人或截止日',
              done: missing.isEmpty,
              children: [
                for (final e in missing)
                  Row(
                    children: [
                      Expanded(child: EntryTile(e, dense: true, showContext: false)),
                      IconButton(
                        tooltip: '负责人',
                        onPressed: () async {
                          final p = await pickPerson(context, current: e.owner, title: '谁负责');
                          if (p != null) app.notes.updateEntry(e.id, {'owner': p});
                        },
                        icon: Icon(Icons.person_add_alt, color: e.owner.isEmpty ? scheme.error : null),
                      ),
                      IconButton(
                        tooltip: '截止日',
                        onPressed: () async {
                          final d = await pickDay(context, e.due);
                          if (d != null) app.notes.updateEntry(e.id, {'due': d});
                        },
                        icon: Icon(Icons.event, color: e.due.isEmpty ? scheme.error : null),
                      ),
                    ],
                  ),
              ],
            ),
            step(
              2,
              '问题：问过的改状态',
              questions.isEmpty ? '没有待处理的问题' : '${questions.length} 个问题还开着：问了还没答的标“已问待答”，有答案的记下答案',
              done: questions.isEmpty,
              children: [
                for (final q in questions)
                  Row(
                    children: [
                      Expanded(child: EntryTile(q, dense: true, showContext: false)),
                      if (q.status == 'open')
                        TextButton(onPressed: () => app.notes.setStatus(q.id, 'asked'), child: const Text('已问待答')),
                      TextButton(
                        onPressed: () async {
                          final a = await promptText(context, '记下答案', hint: '答案（会接在问题下面，问题标为已解决）', multiline: true);
                          if (a != null && a.trim().isNotEmpty) app.notes.addAnswer(q.id, a.trim(), meeting: m.id);
                        },
                        child: const Text('记答案'),
                      ),
                    ],
                  ),
              ],
            ),
            if (noProject)
              step(
                3,
                '归到课题',
                '这场会还没关联课题；关联后会议里的记录都会出现在课题页和甘特图上',
                done: false,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final r = await pickProjects(context, selected: repo.meetingProjects(m.id).toSet());
                          if (r != null) app.notes.setMeetingProjects(m.id, r);
                        },
                        icon: const Icon(Icons.account_tree_outlined),
                        label: const Text('选择课题'),
                      ),
                    ),
                  ),
                ],
              ),
            step(
              noProject ? 4 : 3,
              '摘要与纪要',
              m.summary.trim().isEmpty ? '还没有摘要' : '已有摘要',
              done: m.summary.trim().isNotEmpty,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => runAi(
                          context,
                          title: '会议摘要',
                          build: () => meetingSummaryPrompt(app.notes, m, entries),
                          saveLabel: '存为会议摘要',
                          onSave: (t) async => app.notes.updateMeeting(m.id, {'summary': t}),
                        ),
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('AI 写摘要'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            Navigator.of(context)
                                .push(MaterialPageRoute<void>(builder: (_) => MinutesPage(meetingId: m.id))),
                        icon: const Icon(Icons.ios_share),
                        label: const Text('导出纪要 / 会后邮件'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            step(
              noProject ? 5 : 4,
              '下一次',
              series != null ? '这场会属于“${series.name}”（${series.describe}）' : '约下一次，参会人和课题沿用这次的',
              done: false,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      if (series != null)
                        FilledButton.tonalIcon(
                          onPressed: () {
                            final ids = app.notes.planSeries(series.id, count: 2);
                            toast(context, ids.isEmpty ? '后面两次已经排好了' : '已排好 ${ids.length} 次，按轮值表排了汇报人');
                          },
                          icon: const Icon(Icons.event_repeat),
                          label: const Text('按系列排好后两次'),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: () => startNewMeeting(
                            context,
                            persons: repo.attendees(m.id).toSet(),
                            projects: repo.meetingProjects(m.id).toSet(),
                            mtype: m.mtype,
                            start: m.startTime.add(const Duration(days: 7)),
                          ),
                          icon: const Icon(Icons.event),
                          label: const Text('约下一次（默认一周后）'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('这一页随时可以从会议页右上角 ⋮ › 会后整理 回来。', style: TextStyle(color: scheme.outline, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}

/// 某人的汇报记录：每次会议上汇报的进展、问题、疑惑、建议和下一步，按时间倒序（看学生或自己的进展脉络）。
class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key, required this.personId});

  final String personId;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final p = repo.person(personId);
    final list = repo.reportsOf(personId);
    final byMeeting = <String, List<Entry>>{};
    for (final e in list) {
      byMeeting.putIfAbsent(e.meeting, () => []).add(e);
    }
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('${p?.name ?? ''} 的汇报记录'),
        actions: [
          if (list.isNotEmpty && p != null && !p.noai)
            IconButton(
              tooltip: 'AI 总结进展脉络',
              onPressed: () => runAi(
                context,
                title: '${p.name} 的进展脉络',
                maxTokens: 3000,
                build: () => reportPrompt(
                  '以下是 ${p.name} 在各次会议上的汇报记录（新的在前）：\n${formatEntries(app.notes, list.take(150).toList())}',
                  '按时间梳理 ${p.name} 的研究进展脉络：主线、每个阶段的进展和卡点、导师给过的关键建议、目前的问题和下一步。'
                      '适合写学生评价、推荐信或阶段考核时参考。',
                ),
              ),
              icon: const Icon(Icons.auto_awesome),
            ),
        ],
      ),
      body: MaxWidth(
        width: 820,
        child: list.isEmpty
            ? const EmptyHint('还没有汇报记录。开会时在速记框上方点“按人汇报”，选汇报人后记下的内容都会归到这里。')
            : ListView(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 32),
                children: [
                  for (final mid in byMeeting.keys) ...[
                    Builder(
                      builder: (context) {
                        final m = repo.meeting(mid);
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
                          child: Text(
                            m == null ? '（会议已删除）' : '${fmtDate(m.startTime)} · ${m.displayTitle}',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: scheme.primary),
                          ),
                        );
                      },
                    ),
                    for (final box in [...?repo.meeting(mid)?.reportBoxes, const Section('', '其他')])
                      if (byMeeting[mid]!.any(
                        (e) => box.id.isEmpty ? !_isBox(repo.meeting(mid), e.section) : e.section == box.id,
                      )) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 8, 0),
                          child: Text(box.name, style: TextStyle(fontSize: 12.5, color: scheme.outline)),
                        ),
                        for (final e in byMeeting[mid]!.reversed)
                          if (box.id.isEmpty ? !_isBox(repo.meeting(mid), e.section) : e.section == box.id)
                            EntryTile(e, dense: true, showContext: false),
                      ],
                  ],
                ],
              ),
      ),
    );
  }

  static bool _isBox(Meeting? m, String section) => m != null && m.reportBoxes.any((b) => b.id == section);
}
