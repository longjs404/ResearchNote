import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:researchnote/app_state.dart';
import 'package:researchnote/core/model.dart';
import 'package:researchnote/main.dart';
import 'package:researchnote/core/repo.dart';
import 'package:researchnote/ui/entry_page.dart';
import 'package:researchnote/ui/pages/calendar_page.dart';
import 'package:researchnote/ui/pages/import_page.dart';
import 'package:researchnote/ui/pages/papers_page.dart';
import 'package:researchnote/ui/pages/review_page.dart';
import 'package:researchnote/ui/pages/meeting_page.dart';
import 'package:researchnote/ui/pages/minutes_page.dart';
import 'package:researchnote/ui/pages/person_page.dart';
import 'package:researchnote/ui/pages/projects_page.dart';
import 'package:researchnote/ui/pages/search_page.dart';
import 'package:researchnote/ui/settings/ai_settings.dart';
import 'package:researchnote/ui/settings/data_settings.dart';
import 'package:researchnote/ui/settings/lists_settings.dart';
import 'package:researchnote/ui/settings/sync_settings.dart';
import 'package:researchnote/ui/widgets/selection_bar.dart';

late Directory tmp;

Future<AppState> pumpApp(WidgetTester tester, {Size size = const Size(400, 820), Widget? home, AppState? app}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = app ?? AppState.forTest(tmp.path);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: home == null
          ? const ResearchNoteApp()
          : MaterialApp(
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              home: home,
            ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> back(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton).last);
  await tester.pumpAndSettle();
}

Future<void> tapNav(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
  await tester.pumpAndSettle();
}

/// 准备一些数据：人物、课题、会议、各类记录。
({String lin, String proj, String meeting, String question}) seed(AppState app) {
  final n = app.notes;
  final me = n.meId;
  final lin = n.createPerson(name: '林老师', role: '合作者', org: '某研究所');
  final area = n.createProject(name: '降水', kind: 'area');
  final proj = n.createProject(name: '山地降水订正', parent: area);
  final m = n.createMeeting(mtype: '组会', sections: ['进展汇报', '问题讨论'], attendees: {me, lin}, projects: {proj});
  final secs = app.repo.meeting(m)!.sections;
  n.addEntry(kind: Kind.note, body: '雨量站数据已整理完毕', meeting: m, section: secs[0].id, speaker: me);
  n.addEntry(kind: Kind.idea, body: '可以试试分位数映射', meeting: m, section: secs[1].id);
  final q = n.addEntry(kind: Kind.question, body: '下次问 @林老师：雨量站日累计采用哪个时区？', meeting: m);
  n.addEntry(kind: Kind.decision, body: '暂不调整模型参数', rationale: '先看订正后的误差', meeting: m);
  n.addEntry(kind: Kind.action, body: '周五前确认观测日界', owner: me, due: '2026-12-11', meeting: m);
  n.addEntry(kind: Kind.idea, body: '收件箱里的想法');
  return (lin: lin, proj: proj, meeting: m, question: q);
}

void main() {
  setUp(() async => tmp = await Directory.systemTemp.createTemp('rn_ui'));
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('手机布局：首页随手记进收件箱，新建会议并速记，切换各分区', (tester) async {
    final app = await pumpApp(tester);
    expect(find.text('ResearchNote'), findsOneWidget);
    await tester.tap(find.text('记想法'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '冰川融水的季节贡献单独画图');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send).last);
    await tester.pumpAndSettle();
    expect(app.repo.inbox().single.body, '冰川融水的季节贡献单独画图');
    expect(find.textContaining('收件箱有 1 条'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6)); // 等提示条消失
    await tester.pumpAndSettle();

    // 新会议
    await tapNav(tester, '会议');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('主题框'), findsOneWidget);
    await tester.tap(find.text('开始记录').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('还没有记录'), findsOneWidget);
    await tester.tap(find.text('决定').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, '暂不调整模型参数');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send).last);
    await tester.pumpAndSettle();
    final m = app.repo.meetings().single;
    expect(app.repo.entriesOfMeeting(m.id).single.kind, Kind.decision);
    expect(find.text('暂不调整模型参数'), findsOneWidget);

    // 返回并逛一遍各分区
    await back(tester);
    for (final tab in ['人物', '课题', '更多', '首页']) {
      await tapNav(tester, tab);
    }
    await tapNav(tester, '更多');
    for (final item in ['问题', '我的想法', '行动', '决定', '收件箱']) {
      await tester.tap(find.text(item).first);
      await tester.pumpAndSettle();
      await back(tester);
    }
    // 等待提示条消失，避免残留计时器
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('电脑布局：左侧导航每个分区都能打开（含数据）', (tester) async {
    final app = AppState.forTest(tmp.path);
    seed(app);
    await pumpApp(tester, size: const Size(1280, 860), app: app);
    expect(find.byType(NavigationRail), findsOneWidget);
    for (final d in ['收件箱', '会议', '日历', '人物', '课题', '问题', '想法', '行动', '决定', '成果', '文献', '回顾', '搜索', '设置', '首页']) {
      await tester.ensureVisible(find.descendant(of: find.byType(NavigationRail), matching: find.text(d)));
      await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text(d)));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('进行中'), findsWidgets);
  });

  testWidgets('会议页：主题框、按时间、议程、记答案', (tester) async {
    final app = AppState.forTest(tmp.path);
    final s = seed(app);
    final m2 = app.notes.createMeeting(mtype: '一对一', attendees: {s.lin}, agenda: {s.question});
    await pumpApp(
      tester,
      size: const Size(1100, 900),
      app: app,
      home: MeetingPage(meetingId: m2),
    );
    expect(find.textContaining('议程：带入的问题（1 个待问）'), findsOneWidget);
    await tester.tap(find.text('记答案'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '答案'), '用北京时间 08:00 日界');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(app.repo.entry(s.question)!.status, 'resolved');
    expect(app.repo.answersInMeeting(m2).single.meeting, m2);
    expect(find.text('本次解答的问题'), findsOneWidget);

    await pumpApp(
      tester,
      size: const Size(1100, 900),
      app: app,
      home: MeetingPage(meetingId: s.meeting),
    );
    expect(find.text('进展汇报（1）'), findsOneWidget);
    await tester.tap(find.text('按时间'));
    await tester.pumpAndSettle();
    expect(app.settings.meetingView, 'timeline');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('详情页都能正常显示：记录、人物、课题、纪要、搜索', (tester) async {
    final app = AppState.forTest(tmp.path);
    final s = seed(app);
    await pumpApp(
      tester,
      size: const Size(420, 900),
      app: app,
      home: EntryPage(entryId: s.question),
    );
    expect(find.text('生成英文问法（AI）'), findsOneWidget);
    await tester.tap(find.text('已问待答'));
    await tester.pumpAndSettle();
    expect(app.repo.entry(s.question)!.status, 'asked');

    await pumpApp(
      tester,
      size: const Size(420, 900),
      app: app,
      home: PersonPage(personId: s.lin),
    );
    await tester.tap(find.textContaining('待问'));
    await tester.pumpAndSettle();
    expect(find.textContaining('雨量站日累计'), findsOneWidget);
    await tester.tap(find.textContaining('时间线'));
    await tester.pumpAndSettle();

    await pumpApp(
      tester,
      size: const Size(420, 900),
      app: app,
      home: ProjectPage(projectId: s.proj),
    );
    await tester.tap(find.textContaining('决策日志'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂不调整模型参数'), findsOneWidget);

    await pumpApp(
      tester,
      size: const Size(900, 900),
      app: app,
      home: MinutesPage(meetingId: s.meeting),
    );
    await tester.tap(find.text('只选决定和行动'));
    await tester.pumpAndSettle();
    expect(find.textContaining('决定汇总'), findsOneWidget);
    expect(find.textContaining('分位数映射'), findsOneWidget, reason: '列表里有想法，但默认不勾选');

    await pumpApp(tester, size: const Size(900, 900), app: app, home: const SearchPage());
    await tester.enterText(find.byType(TextField).first, '雨量站');
    await tester.pumpAndSettle();
    expect(find.textContaining('记录（2）'), findsOneWidget);
  });

  testWidgets('设置各页能打开', (tester) async {
    final app = AppState.forTest(tmp.path);
    seed(app);
    for (final page in const [SyncSettingsPage(), AiSettingsPage(), DataSettingsPage(), ListsSettingsPage()]) {
      await pumpApp(tester, size: const Size(420, 900), app: app, home: page);
      expect(tester.takeException(), isNull);
    }
    await pumpApp(tester, size: const Size(420, 900), app: app, home: const AiSettingsPage());
    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    expect(find.text('测试'), findsWidgets);
  });

  testWidgets('速记写法：前缀识别类型、截止日；手机“更多”里的新页面都能打开', (tester) async {
    final app = await pumpApp(tester);
    await tester.tap(find.text('记待办'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '? 日界用哪个时区 明天问');
    await tester.pump();
    expect(find.textContaining('识别为问题'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.send).last);
    await tester.pumpAndSettle();
    final q = app.repo.inbox().single;
    expect(q.kind, Kind.question);
    expect(q.body, '日界用哪个时区 明天问');

    await tapNav(tester, '更多');
    for (final t in ['日历', '文献', '回顾与汇报', '成果与里程碑', '粘贴导入']) {
      await tester.scrollUntilVisible(find.text(t), 100, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text(t));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await back(tester);
    }
  });

  testWidgets('会议页：长按多选、批量设为可分享；计划中的会议；录音列表', (tester) async {
    final app = AppState.forTest(tmp.path);
    final s = seed(app);
    final planned = app.notes.createMeeting(
      title: '下周一对一',
      start: DateTime.now().add(const Duration(days: 3)),
      attendees: {s.lin},
      planned: true,
    );
    final r = app.notes.createRecording(meeting: s.meeting);
    app.notes.finishRecording(r, att: 'none', durationMs: 65000);
    app.notes.setTranscript(r, const [TranscriptLine(0, 2000, '先看雨量站数据', speaker: '说话人1')]);
    await pumpApp(
      tester,
      home: MeetingPage(meetingId: s.meeting),
      app: app,
    );
    expect(find.textContaining('已转写 1 句'), findsOneWidget);
    await tester.longPress(find.text('暂不调整模型参数'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 条'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(SelectionBar), matching: find.byIcon(Icons.more_vert)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设为可分享 / 取消'));
    await tester.pumpAndSettle();
    expect(app.repo.entries(const EntryFilter(kinds: {Kind.decision})).single.share, isTrue);

    await pumpApp(
      tester,
      home: MeetingPage(meetingId: planned),
      app: app,
    );
    expect(find.textContaining('计划于'), findsOneWidget);
    await tester.tap(find.text('现在开始'));
    await tester.pumpAndSettle();
    expect(app.repo.meeting(planned)!.live, isTrue);
  });

  testWidgets('记录页：调整决定、改动记录、文献；人物页：互相答应的事、培养档案', (tester) async {
    final app = AppState.forTest(tmp.path);
    final s = seed(app);
    final dec = app.repo.entries(const EntryFilter(kinds: {Kind.decision})).single;
    final paper = app.notes.addPaper({
      'doi': '10.1029/2023ef003000',
      'title': 'ML post-processing',
      'authors': 'Long, J.',
      'year': 2024,
    });
    app.notes.linkPaper(dec.id, paper);
    await pumpApp(
      tester,
      home: EntryPage(entryId: dec.id),
      app: app,
    );
    expect(find.textContaining('调整这个决定'), findsOneWidget);
    expect(find.text('Long 2024'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部改动记录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('改动记录'), findsWidgets);

    app.notes.addEntry(kind: Kind.action, body: '给林老师发数据', owner: app.notes.meId, persons: {s.lin});
    app.notes.addEntry(kind: Kind.action, body: '林老师回复时区', owner: s.lin);
    app.notes.updatePerson(s.lin, {'role': '学生'});
    app.notes.addEntry(kind: Kind.milestone, body: '@林老师 开题', due: '2027-03-01');
    await pumpApp(
      tester,
      home: PersonPage(personId: s.lin),
      app: app,
    );
    expect(find.textContaining('我答应 林老师 的'), findsOneWidget);
    expect(find.textContaining('林老师 答应我的'), findsOneWidget);
    expect(find.text('培养档案'), findsOneWidget);
  });

  testWidgets('粘贴导入、回顾页、日历页、文献页能用', (tester) async {
    final app = AppState.forTest(tmp.path);
    seed(app);
    await pumpApp(tester, size: const Size(1200, 900), home: const _Pushed(ImportPage()), app: app);
    await tester.enterText(find.byType(TextField).first, '? 日界用北京时间吗\n答：是\n> 周五前交初稿\n普通一行');
    await tester.pumpAndSettle();
    expect(find.text('按行导入 3 条'), findsOneWidget);
    await tester.tap(find.text('按行导入 3 条'));
    await tester.pumpAndSettle();
    expect(app.repo.entries(const EntryFilter(text: '交初稿')).single.kind, Kind.action);
    expect(app.repo.entries(const EntryFilter(text: '日界用北京时间吗')).single.status, 'resolved');

    await pumpApp(tester, size: const Size(1200, 900), home: const ReviewPage(), app: app);
    expect(find.textContaining('会议 1 场'), findsOneWidget);
    await pumpApp(tester, size: const Size(1200, 900), home: const CalendarPage(), app: app);
    expect(find.textContaining('年'), findsWidgets);
    await pumpApp(tester, size: const Size(400, 820), home: const CalendarPage(), app: app);
    expect(tester.takeException(), isNull);
    await pumpApp(tester, size: const Size(1200, 900), home: const PapersPage(), app: app);
    expect(find.textContaining('还没有文献'), findsOneWidget);
  });
}

/// 测试用：先放一个空白页，再把 [page] 推上去（这样页面里的 Navigator.pop 不会把路由清空）。
class _Pushed extends StatefulWidget {
  const _Pushed(this.page);

  final Widget page;

  @override
  State<_Pushed> createState() => _PushedState();
}

class _PushedState extends State<_Pushed> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => widget.page)),
    );
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}
