import 'package:material_ui/material_ui.dart';
import 'package:longjs_linkhub/local_model.dart' show openDesk;
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../core/model.dart';
import '../core/util.dart';
import '../services/linkhub.dart';
import 'common.dart';

/// 联动的界面部分：记录、会议、日志“发送到…” HydroSpeak 和 ReviewMe；文献页的 LitDesk 状态；首页的 ReviewMe 本周重点。
/// 只在电脑上开了联动、对方软件登记过并且收这种条目时才出现（协议见 docs/LINKAGE.md）。

Future<void> openAppLink(BuildContext context, String link) async {
  final ok = await launchUrl(Uri.parse(link)).catchError((_) => false);
  if (!ok && context.mounted) toast(context, '打不开 ${appOfLink(link).isEmpty ? link : appOfLink(link)}（软件没装或链接没登记）');
}

void _sent(BuildContext context, String what) => toast(context, what);

// ───────────────────────── 记录 ─────────────────────────

/// 记录页右上角菜单里的“发送到…”几项。
List<PopupMenuEntry<String>> entryLinkMenu(AppState app, Entry e) {
  final hub = app.linkhub;
  if (!hub.enabled || e.deleted) return const [];
  final items = <PopupMenuEntry<String>>[
    if (e.kind == Kind.idea)
      const PopupMenuItem(value: 'link_project', child: Text('推进科研想法 · 关联 LitDesk')),
    if (e.kind == Kind.action && e.open && hub.canSend('reviewme', 'task'))
      const PopupMenuItem(value: 'link_task', child: Text('加入 ReviewMe 计划')),
    if (e.kind == Kind.decision && hub.canSend('reviewme', 'decision'))
      const PopupMenuItem(value: 'link_decision', child: Text('记进 ReviewMe 决定日志（到期回看）')),
    if (hub.canSend('reviewme', 'review_note'))
      const PopupMenuItem(value: 'link_review', child: Text('记入今天的复盘（ReviewMe）')),
    if (hub.canSend('hydrospeak', 'sentence'))
      PopupMenuItem(
        value: 'link_sentence',
        child: Text(hub.englishOf(e).isEmpty ? '发到 HydroSpeak 句子本（先译成英文）' : '发到 HydroSpeak 句子本'),
      ),
  ];
  return items.isEmpty ? const [] : [const PopupMenuDivider(), ...items];
}

/// 处理 [entryLinkMenu] 的选项；不是联动的选项返回 false。
Future<bool> handleEntryLinkMenu(BuildContext context, String v, Entry e) async {
  final app = appOf(context, listen: false);
  final hub = app.linkhub;
  switch (v) {
    case 'link_project':
      await openDesk('idea', e.id);
    case 'link_task':
      await sendTaskFlow(context, e);
    case 'link_decision':
      await sendDecisionFlow(context, e);
    case 'link_review':
      hub.sendReviewNote(
        title: '${e.kind.label}：${firstLine(e.body, max: 40)}',
        text: [e.body.trim(), if (e.rationale.trim().isNotEmpty) '理由：${e.rationale.trim()}', '来自 ResearchNote：${hub.sourceOf(e)}'].join('\n\n'),
        date: DateTime.now(),
        link: entryLink(e.id),
      );
      _sent(context, '已发到 ReviewMe，记在今天的复盘里');
    case 'link_sentence':
      if (hub.englishOf(e).isEmpty) {
        toast(context, '这条还没有英文版：先在菜单里点“AI 译成英文”并保存，再发到句子本');
        return true;
      }
      hub.sendEntrySentence(e);
      _sent(context, '已发到 HydroSpeak 句子本');
    default:
      return false;
  }
  return true;
}

/// 行动加入 ReviewMe 计划：选今天、本周还是本月。
Future<void> sendTaskFlow(BuildContext context, Entry e) async {
  final hub = appOf(context, listen: false).linkhub;
  final today = todayKey();
  final period = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('加入 ReviewMe 的哪个计划'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(c, 'day'), child: Text(e.due == today ? '今天（今天截止）' : '今天')),
        SimpleDialogOption(onPressed: () => Navigator.pop(c, 'week'), child: const Text('本周')),
        SimpleDialogOption(onPressed: () => Navigator.pop(c, 'month'), child: const Text('本月')),
      ],
    ),
  );
  if (period == null || !context.mounted) return;
  hub.sendTask(e, period: period);
  _sent(context, '已发到 ReviewMe 收件箱，在 ReviewMe 里确认后加入计划');
}

/// 一组行动加入 ReviewMe 本周计划（会议页、会后整理用）。返回发了几条。
Future<int> sendTasksFlow(BuildContext context, List<Entry> actions) async {
  if (actions.isEmpty) return 0;
  final app = appOf(context, listen: false);
  final picked = await showDialog<Set<String>>(
    context: context,
    builder: (c) => _PickEntries(title: '加入 ReviewMe 本周计划', entries: actions, app: app, ok: '发送'),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return 0;
  for (final e in actions.where((x) => picked.contains(x.id))) {
    app.linkhub.sendTask(e, period: 'week');
  }
  _sent(context, '已发 ${picked.length} 项到 ReviewMe 收件箱，确认后加入本周计划');
  return picked.length;
}

/// 决定进 ReviewMe 决定日志：把握多大、什么时候回看。
Future<void> sendDecisionFlow(BuildContext context, Entry e) async {
  final hub = appOf(context, listen: false).linkhub;
  var confidence = 0.7;
  var months = 3;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('记进 ReviewMe 决定日志'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(firstLine(e.body, max: 80), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (e.rationale.trim().isNotEmpty) Text('理由：${firstLine(e.rationale, max: 80)}'),
              const SizedBox(height: 12),
              Text('把握 ${(confidence * 100).round()}%'),
              Slider(value: confidence, min: 0.5, max: 0.95, divisions: 9, onChanged: (v) => set(() => confidence = v)),
              const Text('多久后回看这个决定'),
              Wrap(
                spacing: 6,
                children: [
                  for (final m in const [1, 3, 6, 12])
                    ChoiceChip(label: Text(m == 12 ? '一年' : '$m 个月'), selected: months == m, onSelected: (_) => set(() => months = m)),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('发送')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final now = DateTime.now();
  final review = DateTime(now.year, now.month + months, now.day);
  hub.sendDecision(e, confidence: (confidence * 100).round() / 100, reviewDate: fmtDate(review));
  _sent(context, '已发到 ReviewMe，${fmtDate(review)} 提醒你回看');
}

/// 记录来自别的软件时，点回去的按钮（LitDesk 的对比、ReviewMe 的计划……）。
List<Widget> sourceLinkChips(BuildContext context, Entry e) {
  final links = {if (e.ext.isNotEmpty) e.ext, ...appLinksIn(e.body)};
  return [
    for (final l in links)
      ActionChip(
        avatar: const Icon(Icons.open_in_new, size: 16),
        label: Text('在 ${appOfLink(l).isEmpty ? '来源软件' : appOfLink(l)} 打开'),
        tooltip: l,
        onPressed: () => openAppLink(context, l),
      ),
  ];
}

// ───────────────────────── 会议 ─────────────────────────

List<PopupMenuEntry<String>> meetingLinkMenu(AppState app, Meeting m) {
  final hub = app.linkhub;
  if (!hub.enabled) return const [];
  final entries = app.repo.entriesOfMeeting(m.id);
  final upcoming = m.planned || m.live;
  final items = <PopupMenuEntry<String>>[
    if (upcoming && hub.hasApp('interviewmate'))
      const PopupMenuItem(value: 'link_im_start', child: Text('用 InterviewMate 同传（记录自动回到这场会）')),
    if (upcoming && !m.noai && hub.canSend('interviewmate', 'note'))
      const PopupMenuItem(value: 'link_im_brief', child: Text('议程和背景发到 InterviewMate（同传时参考）')),
    if (!m.planned) ...[
      if (hub.canSend('reviewme', 'review_note'))
        const PopupMenuItem(value: 'link_review', child: Text('记入当天复盘（ReviewMe）')),
      if (hub.canSend('reviewme', 'task') && entries.any((e) => e.kind == Kind.action && e.open))
        const PopupMenuItem(value: 'link_tasks', child: Text('行动加入 ReviewMe 本周计划')),
      if (hub.canSend('hydrospeak', 'sentence') && entries.any((e) => hub.englishOf(e).isNotEmpty))
        const PopupMenuItem(value: 'link_sentences', child: Text('英文表达发到 HydroSpeak 句子本')),
    ],
  ];
  return items.isEmpty ? const [] : [const PopupMenuDivider(), ...items];
}

Future<bool> handleMeetingLinkMenu(BuildContext context, String v, Meeting m) async {
  final app = appOf(context, listen: false);
  final hub = app.linkhub;
  final entries = app.repo.entriesOfMeeting(m.id);
  switch (v) {
    case 'link_im_start':
      await openAppLink(context, interviewMateStartLink(m));
    case 'link_im_brief':
      hub.sendMeetingBrief(m);
      _sent(context, '已把议程和背景发到 InterviewMate 知识库，同传时 AI 回答和表达助手会参考');
    case 'link_review':
      hub.sendMeetingReview(m);
      _sent(context, '已把会议纪要发到 ReviewMe，记在 ${fmtDate(m.startTime)} 的复盘里');
    case 'link_tasks':
      final me = app.notes.meId;
      final actions = entries.where((e) => e.kind == Kind.action && e.open).toList()
        ..sort((a, b) => (a.owner == me ? 0 : 1).compareTo(b.owner == me ? 0 : 1));
      await sendTasksFlow(context, actions);
    case 'link_sentences':
      final list = entries.where((e) => hub.englishOf(e).isNotEmpty).toList();
      final picked = await showDialog<Set<String>>(
        context: context,
        builder: (c) => _PickEntries(title: '发到 HydroSpeak 句子本', entries: list, app: app, ok: '发送', english: true),
      );
      if (picked == null || picked.isEmpty || !context.mounted) return true;
      for (final e in list.where((x) => picked.contains(x.id))) {
        hub.sendEntrySentence(e);
      }
      _sent(context, '已发 ${picked.length} 句到 HydroSpeak 句子本');
    default:
      return false;
  }
  return true;
}

/// AI 会前英语准备的结果里挑出英文句子（去掉编号、括号里的中文作译文）。
List<(String, String)> englishLines(String text) {
  final out = <(String, String)>[];
  for (var line in text.split('\n')) {
    line = line.trim().replaceFirst(RegExp(r'^(?:[-*•·]|\d{1,2}[.)、])\s*'), '').replaceAll('**', '').trim();
    if (line.isEmpty) continue;
    var zh = '';
    final m = RegExp(r'[（(]([^（）()]*[一-鿿][^（）()]*)[)）]\s*$').firstMatch(line);
    if (m != null) {
      zh = m.group(1)!.trim();
      line = line.substring(0, m.start).trim();
    } else {
      final sep = RegExp(r'\s*(?:——|--|—|｜|\|)\s*(?=[^A-Za-z]*[一-鿿])').firstMatch(line);
      if (sep != null) {
        zh = line.substring(sep.end).trim();
        line = line.substring(0, sep.start).trim();
      }
    }
    line = line.replaceFirst(RegExp(r'^[^A-Za-z"“]*[：:]\s*'), '');
    if (!isMostlyEnglish(line) || line.length > 300) continue;
    out.add((line, zh));
  }
  return out;
}

/// 把英语准备里的句子发到 HydroSpeak（保存按钮用）。返回发了几句。
int sendEnglishPrep(AppState app, Meeting m, String text) {
  var n = 0;
  for (final (en, zh) in englishLines(text).take(40)) {
    app.linkhub.sendSentence(english: en, chinese: zh, section: '会前英语准备 · ${m.displayTitle}', link: meetingLink(m.id));
    n++;
  }
  return n;
}

class _PickEntries extends StatefulWidget {
  const _PickEntries({required this.title, required this.entries, required this.app, required this.ok, this.english = false});

  final String title;
  final List<Entry> entries;
  final AppState app;
  final String ok;
  final bool english;

  @override
  State<_PickEntries> createState() => _PickEntriesState();
}

class _PickEntriesState extends State<_PickEntries> {
  late final Set<String> _sel = {
    for (final e in widget.entries)
      if (widget.english || e.owner == widget.app.notes.meId) e.id,
  };

  @override
  Widget build(BuildContext context) {
    final hub = widget.app.linkhub;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 520,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final e in widget.entries)
              CheckboxListTile(
                dense: true,
                value: _sel.contains(e.id),
                onChanged: (v) => setState(() => v == true ? _sel.add(e.id) : _sel.remove(e.id)),
                title: Text(widget.english ? hub.englishOf(e) : firstLine(e.body, max: 80), maxLines: 3, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  widget.english
                      ? firstLine(e.body, max: 60)
                      : [
                          if (e.owner.isNotEmpty) widget.app.repo.person(e.owner)?.name ?? '',
                          if (e.due.isNotEmpty) '${e.due} 截止',
                        ].where((s) => s.isNotEmpty).join(' · '),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _sel.isEmpty ? null : () => Navigator.pop(context, _sel), child: Text('${widget.ok}（${_sel.length}）')),
      ],
    );
  }
}

// ───────────────────────── 文献 ─────────────────────────

/// 文献页上 LitDesk 的状态（已读、要点、PDF、标签）、包含这篇的对比、HydroSpeak 精读。
class LinkedPaperInfo extends StatelessWidget {
  const LinkedPaperInfo({super.key, required this.paper});

  final Paper paper;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final hub = app.linkhub;
    if (!hub.enabled) return const SizedBox.shrink();
    final lit = hub.library?.match(paper);
    final comps = hub.comparisonsOf(paper);
    final hydro = hub.hydroSpeakLink(paper);
    if (lit == null && comps.isEmpty && hydro == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (lit != null) ...[
              Text('LitDesk', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  Pill(lit.read ? '已读${lit.readnum.isEmpty ? '' : ' ${lit.readnum}'}' : '未读', icon: lit.read ? Icons.done_all : Icons.schedule, color: lit.read ? Colors.green : scheme.outline),
                  if (lit.hasMd) const Pill('有要点', icon: Icons.notes),
                  if (lit.hasPdf) const Pill('有 PDF', icon: Icons.picture_as_pdf_outlined),
                  if (lit.label.isNotEmpty) Pill(lit.label, icon: Icons.label_outline),
                  if (lit.enlId != null) Pill('EndNote #${lit.enlId}', color: scheme.outline),
                ],
              ),
            ],
            if (comps.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('在 LitDesk 的对比里（${comps.length}）', style: Theme.of(context).textTheme.titleSmall),
              for (final c in comps)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.compare_arrows),
                  title: Text(c.name.isEmpty ? '对比 #${c.id}' : c.name),
                  subtitle: c.summary.isEmpty ? Text('${c.refs.length} 篇') : Text(firstLine(c.summary, max: 120), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => openAppLink(context, c.link),
                ),
            ],
            if (hydro != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => openAppLink(context, hydro),
                  icon: const Icon(Icons.record_voice_over_outlined, size: 18),
                  label: const Text('在 HydroSpeak 精读这篇'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 从 LitDesk 文献库挑一篇存进 ResearchNote（已有同一篇的直接返回那篇）。
Future<String?> pickFromLitDesk(BuildContext context, {String initial = ''}) =>
    showPanel<String>(context, title: '从 LitDesk 文献库添加', builder: (c) => _LitDeskPicker(initial: initial));

/// 一篇 LitDesk 的文献存进 ResearchNote，返回 ID。
String addLitDeskPaper(AppState app, LitDeskPaper x) =>
    findPaper(app.notes, doi: x.doi, enlId: x.enlId, title: x.title)?.id ?? app.notes.addPaper(x.toPaperFields());

class _LitDeskPicker extends StatefulWidget {
  const _LitDeskPicker({this.initial = ''});

  final String initial;

  @override
  State<_LitDeskPicker> createState() => _LitDeskPickerState();
}

class _LitDeskPickerState extends State<_LitDeskPicker> {
  late String _q = widget.initial;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lib = app.linkhub.library;
    final hits = lib == null ? const <LitDeskPaper>[] : lib.search(_q);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextFormField(
            initialValue: _q,
            autofocus: true,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: lib == null ? '还没读到 LitDesk 文献库（在 LitDesk 里开启联动）' : '在 ${lib.papers.length} 篇里搜标题、作者、期刊、年份、记录号',
            ),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final x in hits)
                ListTile(
                  leading: Icon(x.read ? Icons.done_all : Icons.article_outlined),
                  title: Text(x.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text([x.short, if (x.journal.isNotEmpty) x.journal, if (x.enlId != null) '#${x.enlId}'].join(' · ')),
                  onTap: () => Navigator.pop(context, addLitDeskPaper(app, x)),
                ),
              if (_q.isNotEmpty && hits.isEmpty && lib != null)
                const Padding(padding: EdgeInsets.all(16), child: Text('LitDesk 文献库里没有找到')),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── 首页 ─────────────────────────

/// 首页的 ReviewMe 本周重点：本周进度、今天要做的、还没做完的计划。
class ReviewMePlanCard extends StatelessWidget {
  const ReviewMePlanCard({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final plan = app.linkhub.plan;
    if (plan == null || plan.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final today = plan.todayOpen;
    String key(Map<String, dynamic> x) => asStr(x['id']).isNotEmpty ? asStr(x['id']) : asStr(x['title']);
    final todayKeys = today.map(key).toSet();
    final rest = plan.weekOpen.where((x) => !todayKeys.contains(key(x))).take(4).toList();
    final weekLink = 'reviewme://plan?period=week&date=${plan.today.isEmpty ? todayKey() : plan.today}';
    final goals = plan.goals.take(3).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.flag_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('本周重点（ReviewMe）', style: Theme.of(context).textTheme.titleSmall)),
                if (plan.weekTotal > 0) Text('${plan.weekDone}/${plan.weekTotal}', style: TextStyle(color: scheme.outline)),
                TextButton(onPressed: () => openAppLink(context, weekLink), child: const Text('打开')),
              ],
            ),
            if (plan.weekTotal > 0)
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 6),
                child: LinearProgressIndicator(value: plan.weekDone / plan.weekTotal),
              ),
            for (final x in today) _item(context, x, today: true),
            for (final x in rest) _item(context, x),
            if (today.isEmpty && rest.isEmpty) Text('本周的计划都完成了', style: TextStyle(color: scheme.outline)),
            if (goals.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final g in goals)
                      Pill(
                        '${asStr(g['title'])} ${(asDouble(g['progress']) * 100).round()}%',
                        icon: Icons.track_changes,
                        onTap: asStr(g['link']).isEmpty ? null : () => openAppLink(context, asStr(g['link'])),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, Map<String, dynamic> x, {bool today = false}) {
    final due = asStr(x['due']);
    final goal = asStr(x['goal']);
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(today ? Icons.today : Icons.radio_button_unchecked, size: 20),
      title: Text(asStr(x['title']), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: goal.isEmpty && due.isEmpty ? null : Text([if (goal.isNotEmpty) goal, if (due.isNotEmpty) dueLabel(due)].join(' · ')),
      onTap: asStr(x['link']).isEmpty ? null : () => openAppLink(context, asStr(x['link'])),
    );
  }
}
