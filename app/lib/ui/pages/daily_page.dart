import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ai/llm.dart';
import '../../app_state.dart';
import '../../core/notes.dart';
import '../../core/util.dart';
import '../../services/linkhub.dart';
import '../ai_ui.dart';
import '../common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';

Future<void> openDaily(BuildContext context, {DateTime? day}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DailyPage(day: day)));

/// 科研日志：每天一页。上面是自己写的当天小结（做了什么实验、结果、想法），下面自动列出当天的会议、记下的和完成的。
class DailyPage extends StatefulWidget {
  const DailyPage({super.key, this.day});

  final DateTime? day;

  @override
  State<DailyPage> createState() => _DailyPageState();
}

class _DailyPageState extends State<DailyPage> {
  late DateTime _day = _d(widget.day ?? DateTime.now());
  final _ctl = TextEditingController();
  Timer? _save;
  String _savedText = '';
  late final AppState _app = appOf(context, listen: false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _savedText = _app.repo.dailyNote(_day)?.body ?? '';
    _ctl.text = _savedText;
  }

  static DateTime _d(DateTime t) => DateTime(t.year, t.month, t.day);

  @override
  void dispose() {
    _flush();
    _ctl.dispose();
    super.dispose();
  }

  void _flush() {
    _save?.cancel();
    final t = _ctl.text;
    if (t.trim() == _savedText.trim()) return;
    if (t.trim().isEmpty && _app.repo.dailyNote(_day) == null) return;
    _app.notes.setDailyNote(_day, t);
    _savedText = t;
  }

  void _go(DateTime d) {
    _flush();
    setState(() => _day = _d(d));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final key = fmtDate(_day);
    final (meetings, created, done) = app.repo.dayActivity(_day);
    final scheme = Theme.of(context).colorScheme;
    final isToday = key == fmtDate(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: Text('${isToday ? '今天 · ' : ''}${_day.month}月${_day.day}日 周${weekdays[_day.weekday - 1]}'),
        actions: [
          IconButton(
            tooltip: '前一天',
            onPressed: () => _go(_day.subtract(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: '选日期',
            onPressed: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _day,
                firstDate: DateTime(2015),
                lastDate: DateTime(2100),
              );
              if (d != null) _go(d);
            },
            icon: const Icon(Icons.calendar_month_outlined),
          ),
          IconButton(
            tooltip: '后一天',
            onPressed: () => _go(_day.add(const Duration(days: 1))),
            icon: const Icon(Icons.chevron_right),
          ),
          const SyncBadge(),
        ],
      ),
      body: MaxWidth(
        width: 820,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
          children: [
            TextField(
              controller: _ctl,
              minLines: 6,
              maxLines: null,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '当天小结',
                hintText: '今天做了什么、实验参数和结果、卡在哪里、明天先做什么……\n（两台设备都能写同一天的日志；自动保存）',
                alignLabelWithHint: true,
              ),
              onChanged: (_) {
                _save?.cancel();
                _save = Timer(const Duration(seconds: 2), _flush);
              },
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: created.isEmpty && meetings.isEmpty && done.isEmpty
                    ? null
                    : () => runAi(
                        context,
                        title: '起草当天小结',
                        build: () => [
                          const ChatMsg.system('你是科研助理，帮一位水文气象研究者写当天的工作日志。简洁、具体，只用给出的事实。'),
                          ChatMsg.user(
                            '日期：$key\n会议：${meetings.map((m) => m.displayTitle).join('、')}\n'
                            '当天记下的：\n${created.map((e) => '- ${e.kind.label}：${e.body.replaceAll('\n', ' ')}').join('\n')}\n'
                            '当天完成的：\n${done.map((e) => '- ${e.body.replaceAll('\n', ' ')}').join('\n')}\n'
                            '请写一段 150 字以内的日志：做了什么、得到什么、还有什么没解决、明天先做什么。',
                          ),
                        ],
                        saveLabel: '放进当天小结',
                        onSave: (t) async {
                          final text = _ctl.text.trim().isEmpty ? t : '${_ctl.text.trim()}\n\n$t';
                          _ctl.text = text;
                          _flush();
                        },
                      ),
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('AI 根据当天记录起草'),
              ),
            ),
            if (app.linkhub.canSend('reviewme', 'review_note'))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _ctl.text.trim().isEmpty && meetings.isEmpty && done.isEmpty
                      ? null
                      : () {
                          _flush();
                          app.linkhub.sendReviewNote(
                            title: '科研日志 $key',
                            text: [
                              if (_ctl.text.trim().isNotEmpty) _ctl.text.trim(),
                              if (meetings.isNotEmpty) '会议：${meetings.map((m) => m.displayTitle).join('、')}',
                              if (done.isNotEmpty) '完成：${done.map((e) => firstLine(e.body, max: 40)).join('；')}',
                            ].join('\n\n'),
                            date: _day,
                            link: entryLink(Notes.dailyId(_day)),
                          );
                          toast(context, '已发到 ReviewMe，记在 $key 的复盘里');
                        },
                  icon: const Icon(Icons.rate_review_outlined, size: 18),
                  label: const Text('记入当天复盘（ReviewMe）'),
                ),
              ),
            if (meetings.isNotEmpty) ...[
              SectionHeader('当天的会议（${meetings.length}）', padding: const EdgeInsets.only(top: 8)),
              for (final m in meetings)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.groups_outlined),
                  title: Text(m.displayTitle),
                  subtitle: Text('${fmtTime(m.startTime)} · ${m.mtype}'),
                  onTap: () => openMeeting(context, m.id),
                ),
            ],
            if (created.isNotEmpty) ...[
              SectionHeader('当天记下的（${created.length}）', padding: const EdgeInsets.only(top: 8)),
              for (final e in created) EntryTile(e, dense: true),
            ],
            if (done.isNotEmpty) ...[
              SectionHeader('当天完成的（${done.length}）', padding: const EdgeInsets.only(top: 8)),
              for (final e in done) EntryTile(e, dense: true),
            ],
            if (meetings.isEmpty && created.isEmpty && done.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('这天没有会议和记录。', style: TextStyle(color: scheme.outline)),
              ),
            const SizedBox(height: 12),
            _RecentDays(current: _day, onOpen: _go),
          ],
        ),
      ),
    );
  }
}

class _RecentDays extends StatelessWidget {
  const _RecentDays({required this.current, required this.onOpen});

  final DateTime current;
  final void Function(DateTime) onOpen;

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.dailyNotes(limit: 30).where((e) => e.id != Notes.dailyId(current)).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('最近的日志', padding: EdgeInsets.only(top: 8)),
        for (final e in list.take(14))
          ListTile(
            dense: true,
            leading: const Icon(Icons.event_note_outlined),
            title: Text(e.id.replaceFirst('day-', '')),
            subtitle: Text(firstLine(e.body, max: 60)),
            onTap: () => onOpen(parseDay(e.id.replaceFirst('day-', '')) ?? DateTime.now()),
          ),
      ],
    );
  }
}
