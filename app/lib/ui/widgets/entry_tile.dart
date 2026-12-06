import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../common.dart';
import '../entry_page.dart';
import '../theme.dart';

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
  const EntryTile(this.entry, {super.key, this.showContext = true, this.onTap, this.dense = false, this.highlight = false, this.leading});

  final Entry entry;

  /// 显示“来自哪次会议”。
  final bool showContext;
  final VoidCallback? onTap;
  final bool dense;
  final bool highlight;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lk = Lookup.of(app);
    final e = entry;
    final scheme = Theme.of(context).colorScheme;
    final kc = kindColor(e.kind, Theme.of(context).brightness);
    final persons = app.repo.entryPersons(e.id).map(lk.personName).where((n) => n.isNotEmpty).toList();
    final projects = app.repo.entryProjects(e.id).map(lk.projectName).where((n) => n.isNotEmpty).toList();
    final m = showContext ? lk.meeting(e.meeting) : null;
    final speaker = e.speaker.isNotEmpty ? lk.personName(e.speaker) : '';
    final owner = e.owner.isNotEmpty ? lk.personName(e.owner) : '';
    final answers = e.kind == Kind.question ? app.repo.answersOf(e.id) : const <Entry>[];
    final closed = statusDefs.containsKey(e.kind) && !e.open && e.kind != Kind.decision && e.kind != Kind.idea;

    final meta = <Widget>[
      if (statusDefs.containsKey(e.kind) && e.kind != Kind.decision)
        Pill(e.statusText, color: e.open ? kc : scheme.outline),
      if (e.kind == Kind.decision && e.status == 'revised') Pill('已调整', color: scheme.outline),
      if (owner.isNotEmpty) Pill('负责：$owner', icon: Icons.person_outline, color: scheme.secondary),
      if (e.due.isNotEmpty)
        Pill(dueLabel(e.due),
            icon: Icons.event, color: e.open && isOverdue(e.due) ? scheme.error : scheme.secondary),
      for (final p in persons) Pill('@$p', color: scheme.tertiary),
      for (final p in projects) Pill('#$p', color: scheme.primary),
      for (final t in e.tagList.where((t) => !projects.contains(t))) Pill('#$t', color: scheme.outline),
      if (e.share) Pill('可分享', icon: Icons.ios_share, color: scheme.secondary),
    ];

    return Material(
      color: highlight ? scheme.primaryContainer.withValues(alpha: 0.5) : Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () => openEntry(context, e.id),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 6 : 9),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            leading ??
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 10),
                  child: Icon(kindIcon(e.kind), size: 18, color: kc),
                ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(
                  TextSpan(children: [
                    if (e.kind == Kind.idea)
                      TextSpan(text: '我的想法  ', style: TextStyle(color: kc, fontWeight: FontWeight.w600, fontSize: 12)),
                    if (speaker.isNotEmpty) TextSpan(text: '$speaker：', style: const TextStyle(fontWeight: FontWeight.w600)),
                    TextSpan(
                      text: e.body.isEmpty ? '（空）' : e.body,
                      style: closed ? TextStyle(color: scheme.outline, decoration: e.kind == Kind.action ? TextDecoration.lineThrough : null) : null,
                    ),
                  ]),
                  maxLines: dense ? 3 : 6,
                  overflow: TextOverflow.ellipsis,
                ),
                if (e.rationale.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('理由：${e.rationale}',
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                  ),
                for (final a in answers.take(2))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('↳ ${a.speaker.isNotEmpty ? '${lk.personName(a.speaker)}：' : ''}${a.body}',
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: kindColor(Kind.answer, Theme.of(context).brightness))),
                  ),
                if (meta.isNotEmpty || m != null || showContext)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 3, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      ...meta,
                      if (showContext)
                        Text(
                          m != null ? '${m.displayTitle} · ${fmtShort(e.createdTime, withTime: false)}' : fmtShort(e.createdTime),
                          style: TextStyle(fontSize: 11.5, color: scheme.outline),
                        ),
                    ]),
                  ),
              ]),
            ),
            Column(children: [
              SyncDot(unsynced: app.unsynced.contains(e.id)),
              if (e.conflict)
                Tooltip(message: '两台设备同时修改过，有冲突版本', child: Icon(Icons.call_split, size: 16, color: scheme.error)),
              if (e.pinned) Icon(Icons.push_pin, size: 14, color: scheme.outline),
            ]),
          ]),
        ),
      ),
    );
  }
}
