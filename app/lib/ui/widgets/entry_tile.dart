import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/model.dart';
import '../../core/quick_parse.dart';
import '../../core/repeat.dart';
import '../../core/util.dart';
import '../../services/recorder.dart';
import '../common.dart';
import '../entry_page.dart';
import '../theme.dart';
import '../pages/meeting_page.dart';
import '../pages/papers_page.dart';
import '../pages/person_page.dart';
import '../pages/projects_page.dart';
import 'audio_ui.dart';

/// 一次构建内共用的人物、项目、会议名称表（按数据版本缓存）。
class Lookup {
  Lookup._(this.app)
    : persons = {for (final p in app.repo.persons()) p.id: p},
      projects = {for (final p in app.repo.projects()) p.id: p};

  final AppState app;
  final Map<String, Person> persons;
  final Map<String, Project> projects;
  final Map<String, Meeting?> _meetings = {};

  static Lookup? _cache;
  static int _cacheVersion = -1;

  static Lookup of(AppState app) {
    if (_cache == null || _cacheVersion != app.version || !identical(_cache!.app, app)) {
      _cache = Lookup._(app);
      _cacheVersion = app.version;
    }
    return _cache!;
  }

  String personName(String id) => persons[id]?.name ?? '';

  String projectName(String id) => projects[id]?.name ?? '';

  Meeting? meeting(String id) => id.isEmpty ? null : _meetings.putIfAbsent(id, () => app.repo.meeting(id));
}

class EntryTile extends StatelessWidget {
  const EntryTile(
    this.entry, {
    super.key,
    this.showContext = true,
    this.onTap,
    this.dense = false,
    this.highlight = false,
    this.leading,
    this.selected,
    this.onLongPress,
  });

  final Entry entry;

  /// 显示“来自哪次会议”。
  final bool showContext;
  final VoidCallback? onTap;
  final bool dense;
  final bool highlight;
  final Widget? leading;

  /// 多选模式下是否选中（null = 不在多选模式）。
  final bool? selected;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lk = Lookup.of(app);
    final e = entry;
    final scheme = Theme.of(context).colorScheme;
    final kc = kindColor(e.kind, Theme.of(context).brightness);
    final personIds = app.repo.entryPersons(e.id).where((id) => lk.personName(id).isNotEmpty).toList();
    final projectIds = app.repo.entryProjects(e.id).where((id) => lk.projectName(id).isNotEmpty).toList();
    final projects = projectIds.map(lk.projectName).toList();
    final reporter = e.reporter.isNotEmpty ? lk.personName(e.reporter) : '';
    final m = showContext ? lk.meeting(e.meeting) : null;
    final speaker = e.speaker.isNotEmpty ? lk.personName(e.speaker) : '';
    final owner = e.owner.isNotEmpty ? lk.personName(e.owner) : '';
    final answers = e.kind == Kind.question ? app.repo.answersOf(e.id) : const <Entry>[];
    final closed = statusDefs.containsKey(e.kind) && !e.open && e.kind != Kind.decision && e.kind != Kind.idea;
    final papers = app.repo.entryPapers(e.id).map(app.repo.paper).whereType<Paper>().toList();
    final voicePending = e.origin == 'voice' && e.body == voicePlaceholder;

    final meta = <Widget>[
      if (statusDefs.containsKey(e.kind) && e.kind != Kind.decision)
        Pill(e.statusText, color: e.open ? kc : scheme.outline),
      if (e.kind == Kind.decision && e.status == 'revised') Pill('已调整', color: scheme.outline),
      if (owner.isNotEmpty)
        Pill(
          '负责：$owner',
          icon: Icons.person_outline,
          color: scheme.secondary,
          onTap: () => openPerson(context, e.owner),
        ),
      if (reporter.isNotEmpty && showContext)
        Pill(
          '$reporter汇报',
          icon: Icons.record_voice_over_outlined,
          color: scheme.tertiary,
          onTap: () => openPerson(context, e.reporter),
        ),
      if (e.due.isNotEmpty)
        Pill(
          e.kind == Kind.milestone && e.open ? '目标 ${describeDay(e.due)}' : dueLabel(e.due),
          icon: Icons.event,
          color: e.open && isOverdue(e.due) ? scheme.error : scheme.secondary,
        ),
      if (e.repeat.isNotEmpty && e.kind == Kind.action) Pill(repeatLabel(e.repeat), icon: Icons.repeat, color: scheme.secondary),
      for (final id in personIds)
        Pill('@${lk.personName(id)}', color: scheme.tertiary, onTap: () => openPerson(context, id)),
      for (final id in projectIds)
        Pill('#${lk.projectName(id)}', color: scheme.primary, onTap: () => openProject(context, id)),
      for (final t in e.tagList.where((t) => !projects.contains(t))) Pill('#$t', color: scheme.outline),
      for (final p in papers)
        Pill(p.short, icon: Icons.article_outlined, color: scheme.primary, onTap: () => openPaper(context, p.id)),
      if (e.share) Pill('可分享', icon: Icons.ios_share, color: scheme.secondary),
      if (e.noai) Pill('不发给 AI', icon: Icons.lock_outline, color: scheme.outline),
      if (voicePending)
        Pill(app.recorder.memoBusy(e.id) ? '正在转写…' : '待转写', icon: Icons.graphic_eq, color: scheme.tertiary),
    ];

    return Material(
      color: highlight ? scheme.primaryContainer.withValues(alpha: 0.5) : Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () => openEntry(context, e.id),
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 6 : 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (selected != null)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: SizedBox(
                    width: 28,
                    height: 24,
                    child: Checkbox(value: selected, onChanged: (_) => onTap?.call()),
                  ),
                )
              else
                leading ??
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 10),
                      child: Icon(kindIcon(e.kind), size: 18, color: kc),
                    ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          if (e.kind == Kind.idea)
                            TextSpan(
                              text: '我的想法  ',
                              style: TextStyle(color: kc, fontWeight: FontWeight.w600, fontSize: 12),
                            ),
                          if (speaker.isNotEmpty)
                            TextSpan(
                              text: '$speaker：',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          TextSpan(
                            text: e.body.isEmpty ? '（空）' : e.body,
                            style: closed
                                ? TextStyle(
                                    color: scheme.outline,
                                    decoration: e.kind == Kind.action ? TextDecoration.lineThrough : null,
                                  )
                                : null,
                          ),
                        ],
                      ),
                      maxLines: dense ? 3 : 6,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (e.rationale.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '理由：${e.rationale}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                        ),
                      ),
                    for (final a in answers.take(2))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '↳ ${a.speaker.isNotEmpty ? '${lk.personName(a.speaker)}：' : ''}${a.body}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: kindColor(Kind.answer, Theme.of(context).brightness)),
                        ),
                      ),
                    if (meta.isNotEmpty || m != null || showContext)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ...meta,
                            if (showContext)
                              InkWell(
                                onTap: m == null ? null : () => openMeeting(context, m.id, highlight: e.id),
                                child: Text(
                                  m != null
                                      ? '${m.displayTitle} · ${fmtShort(e.createdTime, withTime: false)}'
                                      : fmtShort(e.createdTime),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: m != null ? scheme.primary : scheme.outline,
                                    decoration: m != null ? TextDecoration.underline : null,
                                    decorationColor: scheme.primary.withValues(alpha: 0.4),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Column(
                children: [
                  if (e.audio.isNotEmpty)
                    InkWell(
                      onTap: () => playAnchor(context, e),
                      child: Tooltip(
                        message: '从录音 ${fmtClock(Duration(milliseconds: e.audioMs))} 处回听',
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(Icons.play_circle_outline, size: 18, color: scheme.primary),
                        ),
                      ),
                    ),
                  SyncDot(unsynced: app.unsynced.contains(e.id)),
                  if (e.conflict)
                    Tooltip(
                      message: '两台设备同时修改过，有冲突版本',
                      child: Icon(Icons.call_split, size: 16, color: scheme.error),
                    ),
                  if (e.pinned) Icon(Icons.push_pin, size: 14, color: scheme.outline),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
