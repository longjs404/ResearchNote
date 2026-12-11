import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/rebuttal.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../entry_page.dart';
import '../widgets/files.dart';

const _docxMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

Future<void> openRebuttal(BuildContext context, String projectId) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RebuttalPage(projectId: projectId)));

/// 审稿意见逐条回复：粘贴审稿意见，按审稿人和编号拆成一条条，每条写回复和稿件修改（可让 AI 起草），
/// 加修改任务，最后导出回复信（Word 或 Markdown）。
class RebuttalPage extends StatefulWidget {
  const RebuttalPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<RebuttalPage> createState() => _RebuttalPageState();
}

class _RebuttalPageState extends State<RebuttalPage> {
  int? _round;
  String _filter = 'all';
  bool? _chinese;

  Future<void> _import() async {
    final r = await Navigator.of(
      context,
    ).push<int>(MaterialPageRoute(builder: (_) => ReviewImportPage(projectId: widget.projectId)));
    if (r != null && mounted) setState(() => _round = r);
  }

  Future<void> _export(Rebuttal rb, Project p, int round, bool chinese, String how) async {
    final name = '${safeFileName(p.name, max: 50)} ${chinese ? '审稿意见回复' : 'Response to Reviewers'}${round > 1 ? ' R$round' : ''}';
    switch (how) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: rb.letterMarkdown(round: round, chinese: chinese)));
        if (mounted) toast(context, '已复制回复信（Markdown）');
      case 'md':
        await saveBytes(context, '$name.md', utf8Bytes(rb.letterMarkdown(round: round, chinese: chinese)), 'text/markdown');
      case 'docx':
        await saveBytes(context, '$name.docx', rb.letterDocx(round: round, chinese: chinese), _docxMime);
      case 'open':
        await openBytes(context, '$name.docx', rb.letterDocx(round: round, chinese: chinese));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.project(widget.projectId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('课题不存在'));
    final rb = Rebuttal(app.notes, p.id);
    final rounds = rb.rounds();
    final round = _round != null && rounds.contains(_round) ? _round! : (rounds.lastOrNull ?? 1);
    final all = rb.items(round: round);
    final chinese =
        _chinese ?? (all.isNotEmpty && all.where((x) => reviewIsChinese(x.comment.body)).length * 2 > all.length);
    final pr = rb.progress(round: round);
    final skipped = all.where((x) => x.skipped).length;
    final shown = [
      for (final x in all)
        if (switch (_filter) {
          'open' => x.status == 'open',
          'asked' => x.status == 'asked',
          'resolved' => x.status == 'resolved',
          'dropped' => x.skipped,
          _ => true,
        })
          x,
    ];
    final scheme = Theme.of(context).colorScheme;

    final children = <Widget>[];
    if (all.isNotEmpty) {
      children.add(
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${rounds.length > 1 ? '第 $round 轮 · ' : ''}共 ${pr.total} 条：已定稿 ${pr.done}，已起草 ${pr.drafted}，待回复 ${pr.open}'
                  '${skipped > 0 ? '；另有 $skipped 条不单独回复' : ''}',
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: pr.total == 0 ? 0 : pr.done / pr.total, minHeight: 6),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final (k, label) in [
                      ('all', '全部 ${all.length}'),
                      ('open', '待回复 ${pr.open}'),
                      ('asked', '已起草 ${pr.drafted}'),
                      ('resolved', '已定稿 ${pr.done}'),
                      if (skipped > 0) ('dropped', '不单独回复 $skipped'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _filter == k,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _filter = k),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      String? lastReviewer;
      String? lastGroup;
      for (final x in shown) {
        if (x.key.reviewer != lastReviewer) {
          final mine = all.where((y) => y.key.reviewer == x.key.reviewer && !y.skipped);
          children.add(
            SectionHeader(
              '${x.key.reviewer.isEmpty ? 'Reviewer ${x.reviewerNo}' : x.key.reviewer}'
              '（${mine.where((y) => y.finished).length}/${mine.length} 已定稿）',
            ),
          );
          lastReviewer = x.key.reviewer;
          lastGroup = null;
        }
        if (x.key.group.isNotEmpty && x.key.group != lastGroup) {
          children.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: Text(x.key.group, style: TextStyle(color: scheme.secondary, fontWeight: FontWeight.w600)),
            ),
          );
        }
        lastGroup = x.key.group;
        children.add(_ReviewCard(key: ValueKey(x.comment.id), item: x, rebuttal: rb, paper: p));
      }
      if (shown.isEmpty) children.add(const EmptyHint('这一类没有意见', icon: Icons.filter_alt_outlined));
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('审稿意见回复'),
            Text(p.name, style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
          ],
        ),
        actions: [
          if (rounds.length > 1)
            PopupMenuButton<int>(
              tooltip: '选择轮次',
              initialValue: round,
              onSelected: (r) => setState(() => _round = r),
              itemBuilder: (c) => [for (final r in rounds) PopupMenuItem(value: r, child: Text('第 $r 轮'))],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [Text('第 $round 轮'), const Icon(Icons.arrow_drop_down)]),
              ),
            ),
          IconButton(tooltip: '粘贴审稿意见', icon: const Icon(Icons.post_add), onPressed: _import),
          PopupMenuButton<String>(
            tooltip: '导出回复信',
            icon: const Icon(Icons.ios_share),
            enabled: all.isNotEmpty,
            onSelected: (v) {
              if (v == 'lang') {
                setState(() => _chinese = !chinese);
              } else {
                _export(rb, p, round, chinese, v);
              }
            },
            itemBuilder: (c) => [
              const PopupMenuItem(value: 'docx', child: Text('保存回复信（Word）')),
              const PopupMenuItem(value: 'open', child: Text('用 Word 打开回复信')),
              const PopupMenuItem(value: 'md', child: Text('保存回复信（Markdown）')),
              const PopupMenuItem(value: 'copy', child: Text('复制回复信（Markdown）')),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'lang', child: Text(chinese ? '回复信改用英文标题' : '回复信改用中文标题')),
            ],
          ),
        ],
      ),
      body: all.isEmpty
          ? EmptyHint(
              '收到审稿意见后整段粘贴进来，会按审稿人和编号拆成一条条。\n每条写回复和稿件里的修改（可以先写中文要点让 AI 起草），\n'
              '需要做的修改加成任务，最后导出回复信。',
              icon: Icons.rate_review_outlined,
              action: FilledButton.icon(
                icon: const Icon(Icons.post_add),
                label: const Text('粘贴审稿意见'),
                onPressed: _import,
              ),
            )
          : MaxWidth(
              width: 900,
              child: ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 80), children: children),
            ),
    );
  }
}

/// 一条审稿意见：原文、回复、稿件修改、修改任务、定稿。
class _ReviewCard extends StatefulWidget {
  const _ReviewCard({super.key, required this.item, required this.rebuttal, required this.paper});

  final ReviewItem item;
  final Rebuttal rebuttal;
  final Project paper;

  @override
  State<_ReviewCard> createState() => _ReviewCardState();
}

class _ReviewCardState extends State<_ReviewCard> {
  late final _resp = TextEditingController(text: widget.item.responseText);
  late final _changes = TextEditingController(text: widget.item.changes);
  final _respFocus = FocusNode();
  final _changesFocus = FocusNode();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _respFocus.addListener(_onFocus);
    _changesFocus.addListener(_onFocus);
  }

  void _onFocus() {
    if (!_respFocus.hasFocus && !_changesFocus.hasFocus) _save();
  }

  @override
  void didUpdateWidget(covariant _ReviewCard old) {
    super.didUpdateWidget(old);
    if (_timer != null) return; // 正在输入，等保存后再同步
    if (!_respFocus.hasFocus && _resp.text != widget.item.responseText) _resp.text = widget.item.responseText;
    if (!_changesFocus.hasFocus && _changes.text != widget.item.changes) _changes.text = widget.item.changes;
  }

  void _typed(String _) {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), _save);
  }

  void _save() {
    _timer?.cancel();
    _timer = null;
    final it = widget.item;
    if (_resp.text.trim() == it.responseText.trim() && _changes.text.trim() == it.changes.trim()) return;
    widget.rebuttal.setResponse(it.comment.id, response: _resp.text, changes: _changes.text);
  }

  @override
  void dispose() {
    _save();
    _resp.dispose();
    _changes.dispose();
    _respFocus.dispose();
    _changesFocus.dispose();
    super.dispose();
  }

  Future<void> _aiDraft() async {
    _save();
    final app = appOf(context, listen: false);
    final it = widget.item;
    if (widget.paper.noai) {
      toast(context, '这个课题设了不发给 AI');
      return;
    }
    final repo = app.repo;
    final decisions = repo.entries(
      EntryFilter(kinds: const {Kind.decision}, projectIds: {widget.paper.id}, limit: 60),
    );
    final words = keywordsOf(it.comment.body).map((w) => w.toLowerCase()).toSet();
    final scored = <(Entry, int)>[
      if (words.isNotEmpty)
        for (final e in repo.entries(EntryFilter(projectIds: {widget.paper.id}, limit: 3000)))
          if (e.origin != reviewOrigin && e.kind != Kind.decision)
            (e, words.where((w) => e.body.toLowerCase().contains(w)).length),
    ]..removeWhere((x) => x.$2 == 0);
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final english = !reviewIsChinese(it.comment.body);
    await runAi(
      context,
      title: 'AI 起草回复 ${it.label}',
      build: () => rebuttalPrompt(
        app.notes,
        paper: widget.paper.name,
        comment: it.comment.body,
        reviewer: it.key.reviewer,
        draft: _resp.text,
        changes: _changes.text,
        decisions: decisions,
        related: [for (final x in scored.take(12)) x.$1],
        english: english,
      ),
      saveLabel: '用作回复',
      onSave: (text) async {
        widget.rebuttal.setResponse(it.comment.id, response: text);
        if (mounted) setState(() => _resp.text = text);
      },
    );
  }

  Future<void> _addTask() async {
    final it = widget.item;
    final t = await promptText(
      context,
      '加修改任务',
      initial: '按意见 ${it.label} 修改：${firstLine(it.comment.body, max: 40)}',
      ok: '添加',
    );
    if (t == null || t.trim().isEmpty || !mounted) return;
    widget.rebuttal.addTask(it.comment.id, t.trim());
    toast(context, '已加到这篇论文的行动里（行动看板、甘特图里能看到）');
  }

  Future<void> _editKey() async {
    final it = widget.item;
    final reviewer = TextEditingController(text: it.key.reviewer);
    final group = TextEditingController(text: it.key.group);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('意见 ${it.label} 的审稿人和分组'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: reviewer, decoration: const InputDecoration(labelText: '审稿人')),
              TextField(
                controller: group,
                decoration: const InputDecoration(labelText: '分组（可空）', hintText: 'Major comments'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    widget.rebuttal.notes.updateEntry(it.comment.id, {
      'section': ReviewKey(it.key.round, reviewer.text.trim(), group.text.trim()).encode(),
    });
  }

  Future<void> _menu(String v) async {
    final it = widget.item;
    final notes = widget.rebuttal.notes;
    switch (v) {
      case 'open':
        _save();
        await openEntry(context, it.comment.id);
      case 'key':
        await _editKey();
      case 'skip':
        _save();
        widget.rebuttal.setStatus(it.comment.id, 'dropped');
      case 'unskip':
        widget.rebuttal.setStatus(it.comment.id, it.responseText.trim().isEmpty ? 'open' : 'asked');
      case 'delete':
        if (await confirm(context, '删除这条意见', '删除意见 ${it.label} 和它的回复？', ok: '删除', danger: true)) {
          _timer?.cancel();
          _timer = null;
          notes.store.db.tx(() {
            for (final a in notes.repo.answersOf(it.comment.id)) {
              notes.deleteEntry(a.id);
            }
            notes.deleteEntry(it.comment.id);
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final scheme = Theme.of(context).colorScheme;
    final statusColor = switch (it.status) {
      'resolved' => Colors.green.shade700,
      'asked' => scheme.primary,
      'dropped' => scheme.outline,
      _ => scheme.error,
    };
    final tasks = widget.rebuttal.tasksOf(it.comment.id);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(it.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Pill(it.statusLabel, color: statusColor),
                const Spacer(),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  onSelected: _menu,
                  itemBuilder: (c) => [
                    const PopupMenuItem(value: 'open', child: Text('打开这条记录')),
                    const PopupMenuItem(value: 'key', child: Text('改审稿人、分组')),
                    it.skipped
                        ? const PopupMenuItem(value: 'unskip', child: Text('恢复（要单独回复）'))
                        : const PopupMenuItem(value: 'skip', child: Text('不单独回复（不进回复信）')),
                    const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(right: 8, bottom: 6),
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: scheme.primary.withValues(alpha: 0.6), width: 3)),
                color: scheme.primary.withValues(alpha: 0.05),
              ),
              child: SelectableText(it.comment.body, style: const TextStyle(fontSize: 13.5, height: 1.45)),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextField(
                controller: _resp,
                focusNode: _respFocus,
                onChanged: _typed,
                minLines: 2,
                maxLines: null,
                readOnly: it.skipped,
                decoration: const InputDecoration(
                  labelText: '回复',
                  hintText: '可以先写中文要点，再让 AI 起草正式回复',
                  isDense: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 4),
              child: TextField(
                controller: _changes,
                focusNode: _changesFocus,
                onChanged: _typed,
                minLines: 1,
                maxLines: null,
                readOnly: it.skipped,
                decoration: const InputDecoration(labelText: '稿件修改（改了什么、在哪里）', isDense: true),
              ),
            ),
            if (tasks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final t in tasks)
                      Pill(
                        '${t.open ? '' : '✓ '}${firstLine(t.body, max: 36)}${t.due.isEmpty ? '' : ' · ${t.due}'}',
                        icon: Icons.task_alt,
                        color: t.open ? scheme.tertiary : scheme.outline,
                        onTap: () => openEntry(context, t.id),
                      ),
                  ],
                ),
              ),
            if (!it.skipped)
              Wrap(
                spacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: const Text('AI 起草'),
                    onPressed: _aiDraft,
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.add_task, size: 18),
                    label: const Text('加修改任务'),
                    onPressed: _addTask,
                  ),
                  if (it.finished)
                    TextButton(
                      onPressed: () => widget.rebuttal.setStatus(it.comment.id, 'asked'),
                      child: const Text('改回起草'),
                    )
                  else
                    FilledButton.tonal(
                      onPressed: () {
                        _save();
                        if (_resp.text.trim().isEmpty) {
                          toast(context, '先写回复再定稿');
                          return;
                        }
                        widget.rebuttal.setStatus(it.comment.id, 'resolved');
                      },
                      child: const Text('定稿'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 粘贴审稿意见 → 拆分预览（可去掉、合并、改审稿人）→ 存入某一轮。返回存入的轮次。
class ReviewImportPage extends StatefulWidget {
  const ReviewImportPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<ReviewImportPage> createState() => _ReviewImportPageState();
}

class _ReviewImportPageState extends State<ReviewImportPage> {
  final _text = TextEditingController();
  List<(ReviewComment, bool)>? _items;
  int? _round;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _split() {
    final l = splitReviewComments(_text.text);
    if (l.isEmpty) {
      toast(context, '没有拆出内容：先把审稿意见粘贴到上面');
      return;
    }
    setState(() => _items = [for (final c in l) (c, true)]);
  }

  Future<void> _aiSplit() async {
    final app = appOf(context, listen: false);
    if (_text.text.trim().isEmpty) {
      toast(context, '先把审稿意见粘贴到上面');
      return;
    }
    if ((await app.llm.activeClients()).isEmpty) {
      if (mounted) toast(context, '还没有可用的大模型：请在 设置 › 大模型 里启用一家');
      return;
    }
    if (!mounted) return;
    Object? r;
    await guarded(context, () async => r = await app.llm.chatJson(reviewSplitPrompt(_text.text), maxTokens: 8000));
    if (r == null || !mounted) return;
    final l = parseReviewJson(r);
    if (l.isEmpty) {
      toast(context, '大模型没有拆出内容，可以用“按编号拆分”');
      return;
    }
    setState(() => _items = [for (final c in l) (c, true)]);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text ?? '';
    if (t.trim().isEmpty) {
      if (mounted) toast(context, '剪贴板里没有文字');
      return;
    }
    _text.text = t;
    _split();
  }

  void _mergeUp(int i) {
    final l = [..._items!];
    final (prev, on) = l[i - 1];
    l[i - 1] = (prev.copyWith(text: '${prev.text}\n\n${l[i].$1.text}'), on);
    l.removeAt(i);
    setState(() => _items = l);
  }

  Future<void> _renameReviewer(String old) async {
    final t = await promptText(context, '改审稿人名', initial: old, hint: 'Reviewer 1、Editor、审稿人1');
    if (t == null || t.trim().isEmpty) return;
    setState(() {
      _items = [
        for (final (c, on) in _items!) (c.reviewer == old ? c.copyWith(reviewer: t.trim()) : c, on),
      ];
    });
  }

  void _save(int round) {
    final app = appOf(context, listen: false);
    final list = [
      for (final (c, on) in _items!)
        if (on) c,
    ];
    if (list.isEmpty) {
      toast(context, '没有勾选的意见');
      return;
    }
    Rebuttal(app.notes, widget.projectId).importComments(list, round: round);
    final p = app.repo.project(widget.projectId);
    var moved = false;
    if (p != null && p.isManuscript && (p.status == 'submitted' || p.status == 'review')) {
      app.notes.updateProject(p.id, {'status': 'revision'});
      moved = true;
    }
    toast(context, '已存入 ${list.length} 条审稿意见${moved ? '，稿件进度改为“返修”' : ''}');
    Navigator.pop(context, round);
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context, listen: false);
    final rounds = Rebuttal(app.notes, widget.projectId).rounds();
    final newRound = (rounds.lastOrNull ?? 0) + 1;
    final round = _round ?? newRound;
    final items = _items;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('粘贴审稿意见'),
        actions: [
          if (items != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: () => _save(round),
                child: Text('存入 ${items.where((x) => x.$2).length} 条'),
              ),
            ),
        ],
      ),
      body: MaxWidth(
        width: 900,
        child: items == null
            ? ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  const Text(
                    '把编辑来信或审稿系统里的审稿意见整段粘贴进来。按 Reviewer #1、Referee 2、审稿人一 这类标题分审稿人，'
                    '按 Major/Minor comments 分组，再按编号、行号（Line 45）、项目符号或空行分条。拆得不对的，下一步可以合并、去掉。',
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _text,
                    minLines: 12,
                    maxLines: 24,
                    decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Reviewer #1: ...'),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.content_paste),
                        label: const Text('从剪贴板粘贴并拆分'),
                        onPressed: _paste,
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.format_list_numbered),
                        label: const Text('按编号拆分'),
                        onPressed: _split,
                      ),
                      BusyButton(label: '用 AI 拆分（格式很乱时）', icon: Icons.auto_awesome, onPressed: _aiSplit),
                    ],
                  ),
                ],
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 40),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('拆出 ${items.length} 条，存入'),
                        DropdownButton<int>(
                          value: round,
                          items: [
                            for (final r in rounds) DropdownMenuItem(value: r, child: Text('第 $r 轮（已有）')),
                            DropdownMenuItem(value: newRound, child: Text(rounds.isEmpty ? '第 1 轮' : '第 $newRound 轮（新一轮）')),
                          ],
                          onChanged: (v) => setState(() => _round = v),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.edit_note),
                          label: const Text('回去改原文'),
                          onPressed: () => setState(() => _items = null),
                        ),
                      ],
                    ),
                  ),
                  for (final (i, (c, on)) in items.indexed)
                    Card(
                      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(
                              value: on,
                              onChanged: (v) => setState(() => _items![i] = (c, v ?? false)),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      Pill(c.reviewer, icon: Icons.person_outline, onTap: () => _renameReviewer(c.reviewer)),
                                      if (c.group.isNotEmpty) Pill(c.group, color: scheme.tertiary),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    c.text,
                                    maxLines: 8,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: on ? null : scheme.outline),
                                  ),
                                ],
                              ),
                            ),
                            if (i > 0)
                              IconButton(
                                tooltip: '并到上一条',
                                icon: const Icon(Icons.merge_type),
                                onPressed: () => _mergeUp(i),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
