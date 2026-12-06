import 'package:material_ui/material_ui.dart';

import '../../ai/prompts.dart';
import '../../core/model.dart';
import '../../core/repo.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../settings/settings_page.dart';
import '../widgets/sync_badge.dart';
import 'inbox_page.dart';
import 'kind_pages.dart';
import 'search_page.dart';

/// 手机上的“更多”：收件箱、各分区、搜索、周回顾、设置。
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final repo = app.repo;
    final openQ = repo.entries(const EntryFilter(kinds: {Kind.question}, onlyOpen: true)).length;
    final openA = repo.openActions(ownerId: repo.me()?.id).length;
    void go(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('更多'), actions: const [SyncBadge()]),
      body: ListView(children: [
        ListTile(leading: const Icon(Icons.search), title: const Text('搜索与筛选'), onTap: () => go(const SearchPage())),
        ListTile(
          leading: const Icon(Icons.inbox_outlined),
          title: const Text('收件箱'),
          trailing: Text('${repo.inboxCount()}'),
          onTap: () => go(const InboxPage()),
        ),
        ListTile(leading: const Icon(Icons.help_outline), title: const Text('问题'), trailing: Text('$openQ 待问'), onTap: () => go(const QuestionsPage())),
        ListTile(leading: const Icon(Icons.lightbulb_outline), title: const Text('我的想法'), onTap: () => go(const IdeasPage())),
        ListTile(leading: const Icon(Icons.task_alt), title: const Text('行动'), trailing: Text('$openA 未完成'), onTap: () => go(const ActionsPage())),
        ListTile(leading: const Icon(Icons.gavel), title: const Text('决定'), onTap: () => go(const DecisionsPage())),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.auto_awesome),
          title: const Text('本周回顾（AI）'),
          subtitle: const Text('这一周的会议、决定、想法和还挂着的事'),
          onTap: () => weeklyReview(context),
        ),
        const Divider(),
        ListTile(leading: const Icon(Icons.settings_outlined), title: const Text('设置'), onTap: () => go(const SettingsPage())),
      ]),
    );
  }
}

void weeklyReview(BuildContext context) {
  final app = appOf(context, listen: false);
  final from = DateTime.now().subtract(const Duration(days: 7));
  final entries = app.repo.entries(EntryFilter(from: from, limit: 400));
  final meetings = app.repo.meetings(from: from);
  if (entries.isEmpty && meetings.isEmpty) {
    toast(context, '这一周还没有记录');
    return;
  }
  runAi(context, title: '本周回顾', build: () => weeklyPrompt(app.notes, entries, meetings));
}
