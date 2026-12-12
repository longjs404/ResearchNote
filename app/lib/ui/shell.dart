import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_actions/quick_actions.dart';

import '../core/model.dart';
import '../core/repo.dart';
import '../core/util.dart';
import '../services/linkhub.dart';
import '../services/native.dart';
import 'capture.dart';
import 'common.dart';
import 'entry_page.dart';
import 'pages/calendar_page.dart';
import 'pages/home_page.dart';
import 'pages/import_page.dart';
import 'pages/papers_page.dart';
import 'pages/review_page.dart';
import 'pages/transcript_page.dart';
import 'widgets/ai_tools.dart';
import 'widgets/audio_ui.dart';
import 'pages/inbox_page.dart';
import 'pages/daily_page.dart';
import 'pages/gantt_page.dart';
import 'pages/items_page.dart';
import 'pages/meeting_page.dart';
import 'pages/meetings_page.dart';
import 'pages/more_page.dart';
import 'pages/new_meeting_page.dart';
import 'pages/people_page.dart';
import 'pages/projects_page.dart';
import 'pages/search_page.dart';
import 'settings/settings_page.dart';

enum Dest {
  home('首页', Icons.home_outlined, Icons.home),
  inbox('收件箱', Icons.inbox_outlined, Icons.inbox),
  meetings('会议', Icons.groups_outlined, Icons.groups),
  calendar('日历', Icons.calendar_month_outlined, Icons.calendar_month),
  people('人物', Icons.people_outline, Icons.people),
  projects('课题', Icons.account_tree_outlined, Icons.account_tree),
  items('事项', Icons.checklist_outlined, Icons.checklist),
  gantt('甘特图', Icons.view_timeline_outlined, Icons.view_timeline),
  daily('日志', Icons.event_note_outlined, Icons.event_note),
  papers('文献', Icons.article_outlined, Icons.article),
  review('回顾', Icons.insights_outlined, Icons.insights),
  search('搜索', Icons.search, Icons.search),
  settings('设置', Icons.settings_outlined, Icons.settings),
  more('更多', Icons.more_horiz, Icons.more_horiz);

  const Dest(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 外壳：手机底部导航（首页、会议、事项、人物、课题、更多），电脑左侧导航；每个分区有自己的页面栈。
/// 问题、想法、行动、决定、成果都在“事项”里，各占一个标签，另有看板。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _mobile = [Dest.home, Dest.meetings, Dest.items, Dest.people, Dest.projects, Dest.more];
  static const _desktop = [
    Dest.home,
    Dest.inbox,
    Dest.meetings,
    Dest.items,
    Dest.calendar,
    Dest.gantt,
    Dest.daily,
    Dest.people,
    Dest.projects,
    Dest.papers,
    Dest.review,
    Dest.search,
    Dest.settings,
  ];

  Dest _dest = Dest.home;
  final Map<Dest, GlobalKey<NavigatorState>> _keys = {};

  GlobalKey<NavigatorState> _key(Dest d) => _keys.putIfAbsent(d, () => GlobalKey<NavigatorState>(debugLabel: d.name));

  NavigatorState? get _nav => _key(_dest).currentState;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      const qa = QuickActions();
      qa.initialize((type) => WidgetsBinding.instance.addPostFrameCallback((_) => _shortcut(type)));
      qa.setShortcutItems(const [
        ShortcutItem(type: 'idea', localizedTitle: '记想法'),
        ShortcutItem(type: 'question', localizedTitle: '记问题'),
        ShortcutItem(type: 'meeting', localizedTitle: '继续当前会议'),
        ShortcutItem(type: 'voice', localizedTitle: '语音速记'),
      ]);
      // 桌面小组件的按钮
      HomeWidget.initiallyLaunchedFromHomeWidget().then(_onWidget, onError: (_) {});
      _widgetSub = HomeWidget.widgetClicked.listen(_onWidget, onError: (_) {});
    }
    final app = appOf(context, listen: false);
    // 从别的应用分享过来
    app.native.initialShare().then((p) {
      if (p != null) _onShare(p);
    });
    _shareSub = app.native.shares.listen(_onShare);
    // LitDesk 等软件里点 researchnote:// 链接
    _linkSub = app.linkhub.opens.listen(_onLink);
    final early = app.linkhub.takePending();
    if (early != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onLink(early);
      });
    }
    // 点通知打开
    app.reminders.onOpen = _onNotification;
    app.reminders.launchPayload().then((p) {
      if (p != null && p.isNotEmpty) _onNotification(p);
    }, onError: (_) {});
  }

  StreamSubscription<Uri?>? _widgetSub;
  StreamSubscription<SharedPayload>? _shareSub;
  StreamSubscription<LinkTarget>? _linkSub;

  @override
  void dispose() {
    _widgetSub?.cancel();
    _shareSub?.cancel();
    _linkSub?.cancel();
    super.dispose();
  }

  void _onWidget(Uri? uri) {
    if (uri == null || uri.host != 'widget') return;
    final what = uri.pathSegments.firstOrNull ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      switch (what) {
        case 'idea' || 'question' || 'voice':
          _shortcut(what);
        default:
          if (mounted) setState(() => _dest = Dest.home);
      }
    });
  }

  Future<NavigatorState?> _waitNav() async {
    var tries = 0;
    while (_nav == null && tries++ < 30) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return mounted ? _nav : null;
  }

  Future<void> _onNotification(String payload) async {
    final nav = await _waitNav();
    if (nav == null || !nav.context.mounted) return;
    final ctx = nav.context;
    if (payload.startsWith('entry:')) {
      await openEntry(ctx, payload.substring(6));
    } else if (payload.startsWith('meeting:')) {
      await openMeeting(ctx, payload.substring(8));
    } else if (mounted) {
      setState(() => _dest = Dest.home);
    }
  }

  Future<void> _onLink(LinkTarget t) async {
    if (t.kind == 'paper' && isWide(context) && _dest != Dest.papers) setState(() => _dest = Dest.papers);
    final nav = await _waitNav();
    if (nav == null) return;
    final ctx = nav.context;
    if (!ctx.mounted) return;
    switch (t.kind) {
      case 'paper':
        await openPaper(ctx, t.id);
      case 'meeting':
        await openMeeting(ctx, t.id);
      case 'entry':
        await openEntry(ctx, t.id);
      case 'search':
        await nav.push(MaterialPageRoute<void>(builder: (_) => SearchPage(initial: EntryFilter(text: t.id))));
    }
  }

  /// 分享进来的内容：短文字打开随手记（可以改了再存），长文字（聊天记录、邮件）进导入页让 AI 整理，
  /// 图片存进收件箱（可以识别文字），录音导入当前会议并转写，其他文件作为附件进收件箱。
  Future<void> _onShare(SharedPayload p) async {
    final app = appOf(context, listen: false);
    final nav = await _waitNav();
    if (nav == null || !nav.context.mounted) return;
    final ctx = nav.context;
    final text = [p.subject, p.text].where((s) => s.trim().isNotEmpty).join('\n').trim();
    final audio = p.files.where((f) => f.$2.startsWith('audio/')).toList();
    final images = p.files.where((f) => f.$2.startsWith('image/')).toList();
    final others = p.files.where((f) => !f.$2.startsWith('audio/') && !f.$2.startsWith('image/')).toList();
    if (audio.isNotEmpty) {
      var meeting = app.repo.liveMeetings().firstOrNull?.id;
      meeting ??= app.notes.createMeeting(title: '导入的录音 ${fmtDate(DateTime.now())}', mtype: '其他');
      String? rid;
      for (final (name, _, bytes) in audio) {
        rid = await app.recorder.importAudio(meeting, bytes, name);
      }
      if (ctx.mounted && rid != null) await openTranscript(ctx, rid);
      return;
    }
    if (images.isNotEmpty) {
      final ids = <String>[];
      for (final (name, _, bytes) in images) {
        final id = app.notes.addEntry(kind: Kind.note, body: text.isEmpty ? '分享的图片：$name' : text, origin: 'share');
        await app.attachBytes(id, bytes, name);
        ids.add(id);
      }
      if (!ctx.mounted) return;
      final read = await confirm(ctx, '已存进收件箱', '收到 ${images.length} 张图片，已各存为一条记录。要用看图模型识别里面的文字吗？', ok: '识别文字');
      if (read && ctx.mounted) {
        final (_, mime, bytes) = images.first;
        await extractFromImage(ctx, bytes, mime, attachTo: ids.first);
      }
      return;
    }
    if (others.isNotEmpty) {
      for (final (name, _, bytes) in others) {
        final id = app.notes.addEntry(kind: Kind.note, body: text.isEmpty ? '📎 $name' : text, origin: 'share');
        await app.attachBytes(id, bytes, name);
        app.notes.linkDoisIn(id, text);
      }
      if (ctx.mounted) toast(ctx, '已存进收件箱（${others.length} 个文件）');
      return;
    }
    if (text.isEmpty) return;
    if (text.length > 240 || '\n'.allMatches(text).length >= 3) {
      await openImport(ctx, initialText: text);
    } else {
      await quickCapture(ctx, kind: Kind.note, initialText: text);
    }
  }

  Widget _root(Dest d) => switch (d) {
    Dest.home => const HomePage(),
    Dest.inbox => const InboxPage(),
    Dest.meetings => const MeetingsPage(),
    Dest.people => const PeoplePage(),
    Dest.projects => const ProjectsPage(),
    Dest.items => const ItemsPage(),
    Dest.calendar => const CalendarPage(),
    Dest.gantt => const GanttPage(),
    Dest.daily => const DailyPage(),
    Dest.papers => const PapersPage(),
    Dest.review => const ReviewPage(),
    Dest.search => const SearchPage(),
    Dest.settings => const SettingsPage(),
    Dest.more => const MorePage(),
  };

  Future<void> _shortcut(String type) async {
    var tries = 0;
    while (_nav == null && tries++ < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final nav = _nav;
    if (nav == null || !mounted) return;
    final ctx = nav.context;
    if (!ctx.mounted) return;
    switch (type) {
      case 'idea':
        await quickCapture(ctx, kind: Kind.idea);
      case 'question':
        await quickCapture(ctx, kind: Kind.question);
      case 'note':
        await quickCapture(ctx, kind: Kind.note);
      case 'voice':
        await voiceMemo(ctx);
      case 'meeting':
        final live = appOf(context, listen: false).repo.liveMeetings();
        if (live.isNotEmpty) {
          await nav.push(MaterialPageRoute<void>(builder: (_) => MeetingPage(meetingId: live.first.id)));
        } else {
          await nav.push(MaterialPageRoute<void>(builder: (_) => const NewMeetingPage()));
        }
      case 'new_meeting':
        await nav.push(MaterialPageRoute<void>(builder: (_) => const NewMeetingPage()));
      case 'search':
        await nav.push(MaterialPageRoute<void>(builder: (_) => const SearchPage()));
      case 'daily':
        await openDaily(ctx);
    }
  }

  void _select(Dest d) {
    if (d == _dest) {
      _nav?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _dest = d);
    }
  }

  Widget _stack(List<Dest> dests) {
    final idx = dests.indexOf(_dest);
    return IndexedStack(
      index: idx < 0 ? 0 : idx,
      children: [
        for (final d in dests)
          Navigator(
            key: _key(d),
            onGenerateRoute: (s) => MaterialPageRoute<void>(settings: s, builder: (_) => _root(d)),
          ),
      ],
    );
  }

  Widget _badgeIcon(Dest d, IconData icon, Map<Dest, int> counts) {
    final n = counts[d] ?? 0;
    return n > 0 ? Badge(label: Text(n > 99 ? '99+' : '$n'), child: Icon(icon)) : Icon(icon);
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final wide = isWide(context);
    final dests = wide ? _desktop : _mobile;
    if (!dests.contains(_dest)) {
      // 窗口变窄时，电脑独有的分区归到“更多”
      _dest = wide ? Dest.home : Dest.more;
    }
    final counts = {
      Dest.inbox: app.repo.inboxCount(),
      Dest.items: app.repo.entries(const EntryFilter(kinds: {Kind.question}, statuses: {'open'})).length,
      Dest.more: wide ? 0 : app.repo.inboxCount(),
    };

    final body = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _nav;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_dest != Dest.home) {
          setState(() => _dest = Dest.home);
        } else {
          SystemNavigator.pop();
        }
      },
      child: _stack(dests),
    );

    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => _shortcut('search'),
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => _shortcut('new_meeting'),
      const SingleActivator(LogicalKeyboardKey.keyI, control: true): () => _shortcut('idea'),
      const SingleActivator(LogicalKeyboardKey.keyQ, control: true): () => _shortcut('question'),
      const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () => _shortcut('note'),
      const SingleActivator(LogicalKeyboardKey.keyD, control: true): () => _shortcut('daily'),
    };

    final rec = app.recorder;
    final recBar = rec.active
        ? Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: InkWell(
              onTap: () async {
                final nav = _nav;
                if (nav != null && rec.meetingId != null) await openMeeting(nav.context, rec.meetingId!);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.fiber_manual_record, size: 14, color: Theme.of(context).colorScheme.error),
                    const SizedBox(width: 6),
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: rec.tick,
                        builder: (_, _, _) => Text(
                          '正在录音 ${fmtClock(rec.elapsed)} · ${app.repo.meeting(rec.meetingId ?? '')?.displayTitle ?? ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const Text('回到会议'),
                  ],
                ),
              ),
            ),
          )
        : null;

    if (!wide) {
      return Scaffold(
        body: recBar == null
            ? body
            : Column(
                children: [
                  Expanded(child: body),
                  recBar,
                ],
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: dests.indexOf(_dest),
          onDestinationSelected: (i) => _select(dests[i]),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            for (final d in dests)
              NavigationDestination(
                icon: _badgeIcon(d, d.icon, counts),
                selectedIcon: _badgeIcon(d, d.selectedIcon, counts),
                label: d.label,
              ),
          ],
        ),
      );
    }
    final extended = MediaQuery.sizeOf(context).width >= 1180;
    return CallbackShortcuts(
      bindings: shortcuts,
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              NavigationRail(
                extended: extended,
                scrollable: true,
                minExtendedWidth: 180,
                selectedIndex: dests.indexOf(_dest),
                onDestinationSelected: (i) => _select(dests[i]),
                labelType: extended ? NavigationRailLabelType.none : NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: extended
                      ? FilledButton.icon(
                          onPressed: () => _shortcut('idea'),
                          icon: const Icon(Icons.edit_note),
                          label: const Text('随手记'),
                        )
                      : IconButton.filled(
                          tooltip: '随手记（Ctrl+I）',
                          onPressed: () => _shortcut('idea'),
                          icon: const Icon(Icons.edit_note),
                        ),
                ),
                destinations: [
                  for (final d in dests)
                    NavigationRailDestination(
                      icon: _badgeIcon(d, d.icon, counts),
                      selectedIcon: _badgeIcon(d, d.selectedIcon, counts),
                      label: Text(d.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: recBar == null
                    ? body
                    : Column(
                        children: [
                          recBar,
                          Expanded(child: body),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
