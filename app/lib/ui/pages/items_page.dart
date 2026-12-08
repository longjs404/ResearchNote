import 'package:material_ui/material_ui.dart';

import '../../core/model.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../capture.dart';
import '../common.dart';
import '../entry_page.dart';
import '../theme.dart';
import '../widgets/pickers.dart';
import '../widgets/sync_badge.dart';
import 'kind_pages.dart';

/// 事项：问题、想法、行动、决定、成果放在一个菜单下，另有按状态分列的看板。
class ItemsPage extends StatefulWidget {
  const ItemsPage({super.key, this.initialTab = 0});

  /// 0 问题 · 1 想法 · 2 行动 · 3 决定 · 4 成果 · 5 看板
  final int initialTab;

  @override
  State<ItemsPage> createState() => _ItemsPageState();
}

class _ItemsPageState extends State<ItemsPage> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 6, vsync: this, initialIndex: widget.initialTab.clamp(0, 5));

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    int open(Kind k) => repo.entries(EntryFilter(kinds: {k}, onlyOpen: true, limit: 5000)).length;
    final me = repo.me()?.id;
    final myActions = repo.openActions(ownerId: me).length;
    String label(String name, int n) => n > 0 ? '$name $n' : name;
    return Scaffold(
      appBar: AppBar(
        title: const Text('事项'),
        actions: const [SyncBadge()],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: !isWide(context),
          tabAlignment: isWide(context) ? null : TabAlignment.start,
          tabs: [
            Tab(text: label('问题', open(Kind.question))),
            const Tab(text: '想法'),
            Tab(text: label('行动', myActions)),
            const Tab(text: '决定'),
            Tab(text: label('成果', open(Kind.milestone))),
            const Tab(text: '看板'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: const [
          QuestionsPage(embedded: true),
          IdeasPage(embedded: true),
          ActionsPage(embedded: true),
          DecisionsPage(embedded: true),
          MilestonesPage(embedded: true),
          KanbanPage(embedded: true),
        ],
      ),
    );
  }
}

/// 看板：一种事项按状态分列，拖动卡片就改状态（待办 → 进行中 → 已完成；待问 → 已问待答 → 已解决……）。
class KanbanPage extends StatefulWidget {
  const KanbanPage({super.key, this.embedded = false, this.kind = Kind.action, this.projectId, this.personId});

  final bool embedded;
  final Kind kind;
  final String? projectId;
  final String? personId;

  @override
  State<KanbanPage> createState() => _KanbanPageState();
}

class _KanbanPageState extends State<KanbanPage> {
  late Kind _kind = widget.kind;
  late String? _project = widget.projectId;
  late String? _person = widget.personId;

  static const _kinds = [Kind.action, Kind.question, Kind.idea, Kind.milestone];

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final defs = statusDefs[_kind] ?? const <StatusDef>[];
    final all = repo.entries(EntryFilter(kinds: {_kind}, projectIds: {?_project}, personIds: {?_person}, limit: 3000));
    final scheme = Theme.of(context).colorScheme;
    final wide = isWide(context);
    final b = Theme.of(context).brightness;

    Widget card(Entry e) {
      final owner = e.owner.isEmpty ? '' : (repo.person(e.owner)?.name ?? '');
      final projects = repo
          .entryProjects(e.id)
          .map((id) => repo.project(id)?.name ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      final c = Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          onTap: () => openEntry(context, e.id),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e.body, maxLines: 4, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 3,
                  children: [
                    if (owner.isNotEmpty) Pill(owner, icon: Icons.person_outline, color: scheme.secondary),
                    if (e.due.isNotEmpty)
                      Pill(
                        dueLabel(e.due),
                        icon: Icons.event,
                        color: e.open && isOverdue(e.due) ? scheme.error : scheme.secondary,
                      ),
                    for (final p in projects.take(2)) Pill('#$p', color: scheme.primary),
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
        child: SizedBox(
          width: 260,
          child: Padding(padding: const EdgeInsets.all(10), child: Text(e.body, maxLines: 3)),
        ),
      );
      return wide
          ? Draggable<String>(
              data: e.id,
              feedback: feedback,
              childWhenDragging: Opacity(opacity: 0.4, child: c),
              child: c,
            )
          : LongPressDraggable<String>(
              data: e.id,
              feedback: feedback,
              childWhenDragging: Opacity(opacity: 0.4, child: c),
              child: c,
            );
    }

    Widget column(StatusDef d) {
      var list = all.where((e) => (e.status.isEmpty ? defs.first.key : e.status) == d.key).toList();
      final closedCol = !d.open;
      if (closedCol) {
        list.sort((a, b) => (b.doneAt + b.resolvedAt).compareTo(a.doneAt + a.resolvedAt));
        list = list.take(30).toList();
      } else {
        list.sort((a, b) => (a.due.isEmpty ? '9' : a.due).compareTo(b.due.isEmpty ? '9' : b.due));
      }
      return DragTarget<String>(
        onWillAcceptWithDetails: (det) => repo.entry(det.data)?.status != d.key,
        onAcceptWithDetails: (det) {
          app.notes.setStatus(det.data, d.key);
          toast(context, '已改为“${d.label}”');
        },
        builder: (context, cand, _) => Container(
          width: wide ? 290 : 250,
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
                    Icon(Icons.circle, size: 10, color: d.open ? kindColor(_kind, b) : scheme.outline),
                    const SizedBox(width: 6),
                    Text(d.label, style: Theme.of(context).textTheme.titleSmall),
                    const Spacer(),
                    Text(
                      '${list.length}${closedCol && list.length >= 30 ? '+' : ''}',
                      style: TextStyle(color: scheme.outline),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text('拖到这里', style: TextStyle(color: scheme.outline)),
                      )
                    : ListView(children: [for (final e in list) card(e)]),
              ),
            ],
          ),
        ),
      );
    }

    final filters = Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final k in _kinds)
            ChoiceChip(label: Text(k.label), selected: _kind == k, onSelected: (_) => setState(() => _kind = k)),
          ActionChip(
            avatar: const Icon(Icons.account_tree_outlined, size: 16),
            label: Text(_project == null ? '全部课题' : (repo.project(_project!)?.name ?? '课题')),
            onPressed: () async {
              final r = await pickProjects(context, selected: {?_project});
              if (r != null) setState(() => _project = r.isEmpty ? null : r.first);
            },
          ),
          ActionChip(
            avatar: const Icon(Icons.person_outline, size: 16),
            label: Text(_person == null ? '所有人' : (repo.person(_person!)?.name ?? '人物')),
            onPressed: () async {
              final r = await pickPerson(context, current: _person ?? '', title: '只看与谁有关的');
              if (r == null) return;
              setState(() => _person = r.isEmpty ? null : r);
            },
          ),
          Text(wide ? '拖动卡片改状态' : '长按卡片拖动改状态', style: TextStyle(fontSize: 12, color: scheme.outline)),
        ],
      ),
    );

    final body = Column(
      children: [
        filters,
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(4),
            children: [for (final d in defs) column(d)],
          ),
        ),
      ],
    );
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: Text('${_kind.label}看板'), actions: const [SyncBadge()]),
      floatingActionButton: FloatingActionButton(
        tooltip: '记一条${_kind.label}',
        onPressed: () => quickCapture(context, kind: _kind),
        child: const Icon(Icons.add),
      ),
      body: body,
    );
  }
}
