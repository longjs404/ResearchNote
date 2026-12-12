import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/rebuttal.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../common.dart';
import '../widgets/sync_badge.dart';
import 'projects_page.dart';

Future<void> openManuscripts(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ManuscriptBoardPage()));

/// 稿件看板：每篇论文（类型为“论文”的课题）按进度分列——构思、写作中、内部修改、已投稿、审稿中、返修、已录用、已发表。
/// 拖动卡片改进度；卡片上有目标日期、还没做完的行动和最近一次记录。
class ManuscriptBoardPage extends StatelessWidget {
  const ManuscriptBoardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final papers = repo.projects(includeArchived: true).where((p) => p.isManuscript).toList();
    final scheme = Theme.of(context).colorScheme;
    final wide = isWide(context);

    Widget card(Project p) {
      final open = repo.entries(
        EntryFilter(projectIds: {p.id}, onlyOpen: true, kinds: const {Kind.action}, limit: 200),
      );
      final latest = repo.entries(EntryFilter(projectIds: {p.id}, limit: 1)).firstOrNull;
      final reviews = openReviewCount(repo, p.id);
      final parent = p.parent.isEmpty ? '' : (repo.project(p.parent)?.name ?? '');
      final c = Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          onTap: () => openProject(context, p.id),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (parent.isNotEmpty) Text(parent, style: TextStyle(fontSize: 12, color: scheme.outline)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 3,
                  children: [
                    if (p.endDate.isNotEmpty)
                      Pill(
                        '目标 ${dueLabel(p.endDate).replaceAll('到期', '')}',
                        icon: Icons.flag_outlined,
                        color: isOverdue(p.endDate) && p.status != 'published' ? scheme.error : scheme.secondary,
                      ),
                    if (open.isNotEmpty) Pill('${open.length} 项待办', icon: Icons.task_alt, color: scheme.primary),
                    if (reviews > 0) Pill('$reviews 条审稿意见未定稿', icon: Icons.rate_review_outlined, color: scheme.tertiary),
                    if (latest != null)
                      Pill(
                        '最近 ${fmtShort(latest.createdTime, withTime: false)}',
                        icon: Icons.history,
                        color: scheme.outline,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      final feedback = Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(width: 240, child: c),
      );
      return wide
          ? Draggable<String>(
              data: p.id,
              feedback: feedback,
              childWhenDragging: Opacity(opacity: 0.4, child: c),
              child: c,
            )
          : LongPressDraggable<String>(
              data: p.id,
              feedback: feedback,
              childWhenDragging: Opacity(opacity: 0.4, child: c),
              child: c,
            );
    }

    Widget column(String key, String label) {
      final list = papers.where((p) => p.status == key || (key == 'idea' && !manuscriptStatuses.containsKey(p.status)));
      return DragTarget<String>(
        onWillAcceptWithDetails: (d) => repo.project(d.data)?.status != key,
        onAcceptWithDetails: (d) {
          app.notes.updateProject(d.data, {'status': key});
          toast(context, '已改为“$label”');
        },
        builder: (context, cand, _) => Container(
          width: wide ? 260 : 230,
          margin: const EdgeInsets.all(6),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: cand.isNotEmpty ? scheme.primaryContainer.withValues(alpha: 0.5) : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                child: Row(
                  children: [
                    Text(label, style: Theme.of(context).textTheme.titleSmall),
                    const Spacer(),
                    Text('${list.length}', style: TextStyle(color: scheme.outline)),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text('拖到这里', style: TextStyle(color: scheme.outline)),
                      )
                    : ListView(children: [for (final p in list) card(p)]),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('稿件看板'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => createProjectFlow(context, kind: 'paper'),
        icon: const Icon(Icons.add),
        label: const Text('新论文'),
      ),
      body: papers.isEmpty
          ? const EmptyHint(
              '还没有论文。\n在“课题”里新建时选“论文”，或把已有课题的类型改成论文：'
              '就能按 构思 → 写作 → 投稿 → 审稿 → 返修 → 录用 跟踪每篇稿件，审稿意见、返修行动都记在它名下。',
              icon: Icons.description_outlined,
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Text(
                    wide ? '拖动卡片改进度；点卡片打开论文，审稿意见和返修行动都记在里面' : '长按卡片拖动改进度',
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                ),
                Expanded(
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(4),
                    children: [for (final e in manuscriptStatuses.entries) column(e.key, e.value)],
                  ),
                ),
              ],
            ),
    );
  }
}
