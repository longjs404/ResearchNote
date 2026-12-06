import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quick_actions/quick_actions.dart';

import '../core/model.dart';
import '../core/repo.dart';
import 'capture.dart';
import 'common.dart';
import 'pages/home_page.dart';
import 'pages/inbox_page.dart';
import 'pages/kind_pages.dart';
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
  people('人物', Icons.people_outline, Icons.people),
  projects('课题', Icons.account_tree_outlined, Icons.account_tree),
  questions('问题', Icons.help_outline, Icons.help),
  ideas('想法', Icons.lightbulb_outline, Icons.lightbulb),
  actions('行动', Icons.task_alt_outlined, Icons.task_alt),
  decisions('决定', Icons.gavel_outlined, Icons.gavel),
  search('搜索', Icons.search, Icons.search),
  settings('设置', Icons.settings_outlined, Icons.settings),
  more('更多', Icons.more_horiz, Icons.more_horiz);

  const Dest(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 外壳：手机底部导航（首页、会议、人物、课题、更多），电脑左侧导航；每个分区有自己的页面栈。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const _mobile = [Dest.home, Dest.meetings, Dest.people, Dest.projects, Dest.more];
  static const _desktop = [
    Dest.home, Dest.inbox, Dest.meetings, Dest.people, Dest.projects,
    Dest.questions, Dest.ideas, Dest.actions, Dest.decisions, Dest.search, Dest.settings,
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
      ]);
    }
  }

  Widget _root(Dest d) => switch (d) {
        Dest.home => const HomePage(),
        Dest.inbox => const InboxPage(),
        Dest.meetings => const MeetingsPage(),
        Dest.people => const PeoplePage(),
        Dest.projects => const ProjectsPage(),
        Dest.questions => const QuestionsPage(),
        Dest.ideas => const IdeasPage(),
        Dest.actions => const ActionsPage(),
        Dest.decisions => const DecisionsPage(),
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
      Dest.questions: app.repo.entries(const EntryFilter(kinds: {Kind.question}, statuses: {'open'})).length,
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
    };

    if (!wide) {
      return Scaffold(
        body: body,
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
          body: Row(children: [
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
            Expanded(child: body),
          ]),
        ),
      ),
    );
  }
}
