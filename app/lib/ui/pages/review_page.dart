import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/notes.dart';
import '../../core/report.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/files.dart';
import '../widgets/pickers.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';

/// 回顾与汇报：本周回顾、月度、年度、各职业阶段的汇总；AI 起草年度总结、基金进展报告、给导师的汇报。
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, this.projects = const {}, this.persons = const {}});

  /// 只看这些项目（项目页的“项目汇报”）。
  final Set<String> projects;

  /// 只看与这些人有关的（人物页：学生的阶段评价、合作者的进展）。
  final Set<String> persons;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  int _period = 0;
  DateTimeRange? _custom;
  late Set<String> _projects = {...widget.projects};
  late Set<String> _persons = {...widget.persons};

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final periods = reportPeriods(app.notes);
    if (_period >= periods.length) _period = 0;
    final (label, from, to) = _custom != null
        ? ('自定义', _custom!.start, _custom!.end.add(const Duration(days: 1)))
        : periods[_period];
    final who = _persons.map((id) => app.repo.person(id)?.name ?? '').where((n) => n.isNotEmpty).join('、');
    final r = buildReport(
      app.notes,
      from,
      to,
      projectIds: _projects,
      personIds: _persons,
      title: '${who.isEmpty ? '' : '$who · '}$label回顾',
    );
    final weekly = _custom == null && _period <= 2;
    final extras = weekly ? weeklyExtras(app.notes) : null;
    final scheme = Theme.of(context).colorScheme;
    final md = r.toMarkdown(app.notes);

    Widget section(String title, List<Entry> list, {int max = 30}) => list.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader('$title（${list.length}）', padding: const EdgeInsets.only(top: 12, bottom: 2)),
              for (final e in list.take(max)) EntryTile(e, dense: true),
              if (list.length > max) Text('……还有 ${list.length - max} 条', style: TextStyle(color: scheme.outline)),
            ],
          );

    return Scaffold(
      appBar: AppBar(
        title: const Text('回顾与汇报'),
        actions: [
          const SyncBadge(),
          IconButton(tooltip: '职业阶段', onPressed: () => editCareerStages(context), icon: const Icon(Icons.timeline)),
        ],
      ),
      body: MaxWidth(
        width: 900,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < periods.length; i++)
                  ChoiceChip(
                    label: Text(periods[i].$1),
                    selected: _custom == null && i == _period,
                    onSelected: (_) => setState(() {
                      _period = i;
                      _custom = null;
                    }),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.date_range, size: 16),
                  label: Text(_custom == null ? '自定义' : '${fmtDate(_custom!.start)} ～ ${fmtDate(_custom!.end)}'),
                  onPressed: () async {
                    final d = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2015),
                      lastDate: DateTime.now().add(const Duration(days: 366)),
                      initialDateRange: _custom,
                    );
                    if (d != null) setState(() => _custom = d);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.account_tree_outlined, size: 16),
                  label: Text(
                    _projects.isEmpty ? '全部项目' : _projects.map((id) => app.repo.project(id)?.name ?? '').join('、'),
                  ),
                  onPressed: () async {
                    final p = await pickProjects(context, selected: _projects);
                    if (p != null) setState(() => _projects = p);
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.person_outline, size: 16),
                  label: Text(who.isEmpty ? '所有人' : '只看 $who'),
                  onPressed: () async {
                    final p = await pickPersons(context, selected: _persons, title: '只看与谁有关的（学生、合作者）');
                    if (p != null) setState(() => _persons = p);
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${r.range}${r.stage == null ? '' : ' · ${r.stage!.label}'}',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 4),
                    Text(r.overview, style: Theme.of(context).textTheme.titleSmall),
                    if (r.meetingTypes.isNotEmpty)
                      Text(
                        r.meetingTypes.entries.map((e) => '${e.key} ${e.value}').join(' · '),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _draft(md),
                          icon: const Icon(Icons.auto_awesome),
                          label: const Text('AI 起草总结'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: md));
                            if (context.mounted) toast(context, '已复制素材（Markdown）');
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('复制素材'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => saveBytes(
                            context,
                            '${safeFileName(r.title)} ${fmtDate(from)}.md',
                            utf8Bytes(md),
                            'text/markdown',
                          ),
                          icon: const Icon(Icons.save_alt),
                          label: const Text('导出 Markdown'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (extras != null) ...[
              section('已逾期', extras.overdue),
              section('已问待答超过两周', extras.staleAsked),
              section('接下来 7 天到期', extras.upcoming),
              if (extras.planned.isNotEmpty) ...[
                SectionHeader('计划中的会议（${extras.planned.length}）', padding: const EdgeInsets.only(top: 12, bottom: 2)),
                for (final m in extras.planned)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.event),
                    title: Text(m.displayTitle),
                    subtitle: Text(fmtShort(m.startTime)),
                    onTap: () => openMeeting(context, m.id),
                  ),
              ],
              section('一个月没动过的想法（要不要推进？）', extras.dormantIdeas),
            ],
            section('成果与里程碑', r.milestonesAchieved),
            section('决定', r.decisions),
            section('完成的行动', r.actionsDone),
            section('解决的问题', r.questionsResolved),
            section('新想法', r.ideas),
            if (r.people.isNotEmpty) ...[
              SectionHeader('交流最多的人', padding: const EdgeInsets.only(top: 12, bottom: 2)),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final (p, n) in r.people.take(20)) Chip(label: Text('${p.name} · $n'))],
              ),
            ],
            if (r.projects.isNotEmpty) ...[
              SectionHeader('各项目的记录', padding: const EdgeInsets.only(top: 12, bottom: 2)),
              for (final (name, n) in r.projects.take(20))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text(name)),
                      SizedBox(
                        width: 160,
                        child: LinearProgressIndicator(
                          value: n / r.projects.first.$2,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      SizedBox(width: 40, child: Text(' $n', textAlign: TextAlign.right)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _draft(String material) async {
    final app = appOf(context, listen: false);
    final style = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('起草什么'),
        children: [
          for (final e in reportStyles.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, e.key),
              child: ListTile(
                title: Text(e.key),
                subtitle: Text(e.value, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
        ],
      ),
    );
    if (style == null || !mounted) return;
    await runAi(
      context,
      title: style,
      maxTokens: 4000,
      build: () => reportPrompt(material, style),
      saveLabel: '存为一条记录',
      onSave: (t) async {
        app.notes.addEntry(kind: Kind.note, body: '$style\n\n$t', tags: '总结', filed: true);
        if (mounted) toast(context, '已存为随手记（标签 #总结）');
      },
    );
  }
}

/// 编辑职业阶段：博士、博后、研究员……写清楚起止日期和单位，以后按阶段汇总。
Future<void> editCareerStages(BuildContext context) async {
  final app = appOf(context, listen: false);
  var stages = app.notes.careerStages();
  await showPanel<void>(
    context,
    title: '职业阶段',
    builder: (c) => StatefulBuilder(
      builder: (c, setState) {
        Future<void> edit(CareerStage? s) async {
          final name = TextEditingController(text: s?.name ?? '');
          final org = TextEditingController(text: s?.org ?? '');
          var from = s?.from ?? '';
          var to = s?.to ?? '';
          final ok = await showDialog<bool>(
            context: c,
            builder: (d) => StatefulBuilder(
              builder: (d, set2) => AlertDialog(
                title: Text(s == null ? '添加阶段' : '编辑阶段'),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(labelText: '阶段', hintText: '博士 / 博后 / 助理研究员 / 研究员'),
                      ),
                      TextField(
                        controller: org,
                        decoration: const InputDecoration(labelText: '单位', hintText: '例如 中国科学院青藏高原研究所'),
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('开始：${from.isEmpty ? '未设置' : from}'),
                        trailing: const Icon(Icons.event),
                        onTap: () async {
                          final v = await pickDay(d, from);
                          if (v != null) set2(() => from = v);
                        },
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('结束：${to.isEmpty ? '至今' : to}'),
                        trailing: Wrap(
                          children: [
                            if (to.isNotEmpty)
                              IconButton(onPressed: () => set2(() => to = ''), icon: const Icon(Icons.close)),
                            const Icon(Icons.event),
                          ],
                        ),
                        onTap: () async {
                          final v = await pickDay(d, to);
                          if (v != null) set2(() => to = v);
                        },
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
                  FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('保存')),
                ],
              ),
            ),
          );
          if (ok != true || name.text.trim().isEmpty) return;
          final next = CareerStage(
            id: s?.id ?? app.store.newId(),
            name: name.text.trim(),
            org: org.text.trim(),
            from: from,
            to: to,
          );
          stages = [
            for (final x in stages)
              if (x.id != next.id) x,
            next,
          ]..sort((a, b) => a.from.compareTo(b.from));
          app.notes.setCareerStages(stages);
          setState(() {});
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('每条记录按日期自动归到某个阶段；“回顾与汇报”里可以按阶段汇总，写阶段总结、述职、申请材料时用。'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final s in stages)
                    ListTile(
                      leading: const Icon(Icons.school_outlined),
                      title: Text(s.label),
                      subtitle: Text(s.range),
                      onTap: () => edit(s),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          stages = stages.where((x) => x.id != s.id).toList();
                          app.notes.setCareerStages(stages);
                          setState(() {});
                        },
                      ),
                    ),
                  ListTile(leading: const Icon(Icons.add), title: const Text('添加阶段'), onTap: () => edit(null)),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// 给别处用：Notes 当前所处阶段的文字。
String stageLabel(Notes notes, DateTime d) => notes.stageAt(d)?.label ?? '';
