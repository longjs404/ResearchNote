import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';

import '../../core/health.dart';
import '../../core/repo.dart';
import '../../core/util.dart';
import '../../services/calendar_sync.dart';
import '../../services/reminders.dart';
import '../common.dart';
import '../pages/search_page.dart';

// ───────────────────────── 提醒 ─────────────────────────

/// 提醒：行动和成果到期（当天、前一天）、会议开始前（附会前简报）、每日安排。
class RemindersSettingsPage extends StatefulWidget {
  const RemindersSettingsPage({super.key});

  @override
  State<RemindersSettingsPage> createState() => _RemindersSettingsPageState();
}

class _RemindersSettingsPageState extends State<RemindersSettingsPage> {
  Future<void> _time(String key, String current) async {
    final (h, m) = parseHm(current, (9, 0));
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: h, minute: m),
    );
    if (t == null || !mounted) return;
    _save({key: '${two(t.hour)}:${two(t.minute)}'});
  }

  void _save(Map<String, dynamic> changes) {
    final app = appOf(context, listen: false);
    setState(() => app.reminders.save(changes));
    app.reminders.reschedule(app.notes).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final r = app.reminders;
    final c = r.config;
    if (!ReminderService.supported) {
      return Scaffold(
        appBar: AppBar(title: const Text('提醒')),
        body: const EmptyHint('这个平台不支持系统通知'),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('提醒与日历')),
      body: MaxWidth(
        width: 640,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            SwitchListTile(
              title: const Text('打开提醒'),
              subtitle: Text(c.enabled ? r.status : '到期、会前、每日安排都用系统通知提醒（手机上不依赖推送服务）'),
              value: c.enabled,
              onChanged: (v) async {
                if (v) await r.requestPermissions();
                _save({'enabled': v});
              },
            ),
            if (c.enabled) ...[
              const SectionHeader('行动和成果到期'),
              ListTile(
                title: const Text('当天提醒时间'),
                trailing: Text(c.dueTime),
                onTap: () => _time('due_time', c.dueTime),
              ),
              SwitchListTile(
                title: const Text('前一天晚上也提醒'),
                value: c.dayBefore,
                onChanged: (v) => _save({'day_before': v}),
              ),
              if (c.dayBefore)
                ListTile(
                  title: const Text('前一天提醒时间'),
                  trailing: Text(c.dayBeforeTime),
                  onTap: () => _time('day_before_time', c.dayBeforeTime),
                ),
              const SectionHeader('会议开始前'),
              ListTile(
                title: const Text('提前'),
                subtitle: const Text('通知里带会前简报：待问几条、相关未完成行动、议程'),
                trailing: DropdownButton<int>(
                  value: [0, 5, 10, 15, 30, 60].contains(c.meetingMinutes) ? c.meetingMinutes : 15,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('不提醒')),
                    DropdownMenuItem(value: 5, child: Text('5 分钟')),
                    DropdownMenuItem(value: 10, child: Text('10 分钟')),
                    DropdownMenuItem(value: 15, child: Text('15 分钟')),
                    DropdownMenuItem(value: 30, child: Text('30 分钟')),
                    DropdownMenuItem(value: 60, child: Text('1 小时')),
                  ],
                  onChanged: (v) => _save({'meeting_minutes': v ?? 15}),
                ),
              ),
              const SectionHeader('每日安排'),
              SwitchListTile(
                title: const Text('每天早上告诉我今天有几场会、几项到期、几项逾期'),
                value: c.digest,
                onChanged: (v) => _save({'digest': v}),
              ),
              if (c.digest)
                ListTile(
                  title: const Text('时间'),
                  trailing: Text(c.digestTime),
                  onTap: () => _time('digest_time', c.digestTime),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: r.showTest,
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('发一条测试通知'),
              ),
              const SizedBox(height: 8),
              Text(
                Platform.isWindows
                    ? '电脑上：应用开着（可以最小化）时到点弹出。手机上用系统定时通知，应用关着也会提醒。'
                    : '如果收不到：在系统设置里允许 ResearchNote 发通知，并关闭对它的省电限制。',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
            if (CalendarSync.supported) const _CalendarSyncTile(),
          ],
        ),
      ),
    );
  }
}

/// 同步到手机日历（安卓）：会议、截止日、成果节点写进系统日历，提醒交给日历（荣耀、华为等手机上更可靠）。
class _CalendarSyncTile extends StatefulWidget {
  const _CalendarSyncTile();

  @override
  State<_CalendarSyncTile> createState() => _CalendarSyncTileState();
}

class _CalendarSyncTileState extends State<_CalendarSyncTile> {
  Future<void> _enable() async {
    final app = appOf(context, listen: false);
    if (!await app.native.calendarPermission(request: true)) {
      if (mounted) toast(context, '没有日历权限：请在系统设置里允许 ResearchNote 读写日历');
      return;
    }
    final cals = await app.native.listCalendars();
    if (!mounted) return;
    if (cals.isEmpty) {
      toast(context, '手机上没有可写入的日历');
      return;
    }
    final pick = await showDialog<(int, String, String)>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('同步到哪个日历'),
        children: [
          for (final cal in cals)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, cal),
              child: ListTile(title: Text(cal.$2), subtitle: Text(cal.$3)),
            ),
        ],
      ),
    );
    if (pick == null || !mounted) return;
    app.calendar.choose(pick.$1, pick.$2);
    final msg = await app.calendar.sync(app.notes, meetingReminder: app.reminders.config.meetingMinutes);
    if (mounted) {
      toast(context, msg);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final c = app.calendar;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('同步到手机日历'),
        SwitchListTile(
          title: const Text('把会议、截止日、成果节点写进手机日历'),
          subtitle: Text(
            c.enabled
                ? (c.status.isEmpty ? '同步到“${c.calendarName}”' : c.status)
                : '用系统日历提醒（荣耀、华为等手机上比应用通知更可靠）；在 ResearchNote 里改，日历跟着变',
          ),
          value: c.enabled,
          onChanged: (v) async {
            if (v) {
              await _enable();
            } else {
              await c.disable();
              if (mounted) setState(() {});
            }
          },
        ),
        if (c.enabled)
          ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('现在同步一次'),
            onTap: () async {
              final msg = await c.sync(app.notes, meetingReminder: app.reminders.config.meetingMinutes);
              if (context.mounted) {
                toast(context, msg);
                setState(() {});
              }
            },
          ),
      ],
    );
  }
}

// ───────────────────────── 应用锁 ─────────────────────────

class LockSettingsPage extends StatefulWidget {
  const LockSettingsPage({super.key});

  @override
  State<LockSettingsPage> createState() => _LockSettingsPageState();
}

class _LockSettingsPageState extends State<LockSettingsPage> {
  Future<String?> _askPin(String title) async {
    final a = await promptText(context, title, hint: '4～8 位数字');
    if (a == null || !mounted) return null;
    if (!RegExp(r'^\d{4,8}$').hasMatch(a.trim())) {
      toast(context, 'PIN 要 4～8 位数字');
      return null;
    }
    final b = await promptText(context, '再输一次', hint: '确认 PIN');
    if (b == null || !mounted) return null;
    if (a.trim() != b.trim()) {
      toast(context, '两次输入不一样');
      return null;
    }
    return a.trim();
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final lock = app.lock;
    return Scaffold(
      appBar: AppBar(title: const Text('应用锁')),
      body: MaxWidth(
        width: 640,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            SwitchListTile(
              title: const Text('打开应用锁'),
              subtitle: const Text('打开应用、或在后台待了一会儿再回来时要输 PIN。PIN 只在本机，忘了可以在系统设置里清除应用数据后重新同步'),
              value: lock.enabled,
              onChanged: (v) async {
                if (v) {
                  final pin = await _askPin('设置 PIN');
                  if (pin != null) lock.setPin(pin);
                } else {
                  final pin = await promptText(context, '输入当前 PIN 关闭应用锁');
                  if (pin != null && lock.check(pin)) {
                    lock.disable();
                    await app.native.setSecure(false);
                  } else if (pin != null && context.mounted) {
                    toast(context, 'PIN 不对');
                  }
                }
                if (mounted) setState(() {});
              },
            ),
            if (lock.enabled) ...[
              ListTile(
                title: const Text('后台多久后重新锁定'),
                trailing: DropdownButton<int>(
                  value: [0, 1, 5, 15, 60].contains(lock.timeoutMinutes) ? lock.timeoutMinutes : 5,
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('立即')),
                    DropdownMenuItem(value: 1, child: Text('1 分钟')),
                    DropdownMenuItem(value: 5, child: Text('5 分钟')),
                    DropdownMenuItem(value: 15, child: Text('15 分钟')),
                    DropdownMenuItem(value: 60, child: Text('1 小时')),
                  ],
                  onChanged: (v) => setState(() => lock.setOptions(timeout: v ?? 5)),
                ),
              ),
              if (Platform.isAndroid)
                SwitchListTile(
                  title: const Text('隐私遮挡'),
                  subtitle: const Text('最近任务里不显示内容，也不能截屏'),
                  value: lock.secure,
                  onChanged: (v) async {
                    lock.setOptions(secure: v);
                    await app.native.setSecure(v);
                    if (mounted) setState(() {});
                  },
                ),
              ListTile(
                leading: const Icon(Icons.password),
                title: const Text('修改 PIN'),
                onTap: () async {
                  final old = await promptText(context, '输入当前 PIN');
                  if (old == null || !context.mounted) return;
                  if (!lock.check(old)) {
                    toast(context, 'PIN 不对');
                    return;
                  }
                  final pin = await _askPin('新的 PIN');
                  if (pin != null) lock.setPin(pin);
                  if (context.mounted) toast(context, '已修改');
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 锁屏：输 PIN 解锁。
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _ctl = TextEditingController();
  String _msg = '';

  void _try() {
    final lock = appOf(context, listen: false).lock;
    if (lock.check(_ctl.text.trim())) return;
    _ctl.clear();
    final wait = lock.waitLeft;
    setState(() => _msg = wait > Duration.zero ? '输错太多次，请 ${wait.inSeconds} 秒后再试' : 'PIN 不对');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, size: 48, color: scheme.primary),
              const SizedBox(height: 12),
              Text('ResearchNote 已锁定', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _ctl,
                autofocus: true,
                obscureText: true,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 22, letterSpacing: 8),
                decoration: InputDecoration(hintText: 'PIN', errorText: _msg.isEmpty ? null : _msg),
                onSubmitted: (_) => _try(),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _try, child: const Text('解锁')),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── 自动备份 ─────────────────────────

class BackupSection extends StatefulWidget {
  const BackupSection({super.key});

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<BackupSection> {
  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final b = app.backup;
    final files = b.existing();
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            secondary: const Icon(Icons.history_toggle_off),
            title: const Text('每天自动备份'),
            subtitle: Text(
              b.last == 0
                  ? '完整备份（可恢复全部记录、分类、关联、历史和附件），保留最近 ${b.keep} 份'
                  : '上次 ${fmtShort(fromMs(b.last))} · 已有 ${files.length} 份${b.lastError.isEmpty ? '' : ' · 上次失败：${b.lastError}'}',
            ),
            value: b.enabled,
            onChanged: (v) => setState(() => b.save({'enabled': v})),
          ),
          if (b.enabled) ...[
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: const Text('备份位置'),
              subtitle: Text(b.dir),
              trailing: Platform.isWindows
                  ? Wrap(
                      children: [
                        IconButton(
                          tooltip: '打开文件夹',
                          onPressed: () => OpenFilex.open(b.dir),
                          icon: const Icon(Icons.open_in_new),
                        ),
                        IconButton(
                          tooltip: '换个位置（可以选网盘同步文件夹）',
                          onPressed: () async {
                            final d = await FilePicker.pickDirectory();
                            if (d != null) {
                              setState(() => b.save({'dir': d.isScheme('file') ? d.toFilePath() : d.toString()}));
                            }
                          },
                          icon: const Icon(Icons.drive_folder_upload_outlined),
                        ),
                      ],
                    )
                  : null,
            ),
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('保留份数'),
              trailing: DropdownButton<int>(
                value: [7, 14, 30, 90].contains(b.keep) ? b.keep : 14,
                items: const [
                  DropdownMenuItem(value: 7, child: Text('7 份')),
                  DropdownMenuItem(value: 14, child: Text('14 份')),
                  DropdownMenuItem(value: 30, child: Text('30 份')),
                  DropdownMenuItem(value: 90, child: Text('90 份')),
                ],
                onChanged: (v) => setState(() => b.save({'keep': v ?? 14})),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.graphic_eq),
              title: const Text('包含录音'),
              subtitle: const Text('录音很大（一小时约 20 MB），默认不放进每日备份；录音本身已同步在 OSS 和电脑上'),
              value: b.withAudio,
              onChanged: (v) => setState(() => b.save({'audio': v})),
            ),
            ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: const Text('现在备份一次'),
              onTap: () => guarded(context, () async {
                final path = await b.runNow();
                if (context.mounted) {
                  toast(context, '已备份到 $path');
                  setState(() {});
                }
              }),
            ),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────── 数据体检 ─────────────────────────

class HealthPage extends StatefulWidget {
  const HealthPage({super.key});

  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final r = checkHealth(app.notes, hasBlob: app.blobs.has);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('数据体检')),
      body: MaxWidth(
        width: 700,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [for (final e in r.stats.entries) Text('${e.key} ${e.value}')],
                ),
              ),
            ),
            if (r.issues.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('一切正常 👍', textAlign: TextAlign.center),
              ),
            for (final i in r.issues)
              Card(
                child: ListTile(
                  leading: Icon(
                    i.level == 2 ? Icons.error_outline : (i.level == 1 ? Icons.warning_amber : Icons.info_outline),
                    color: i.level == 2 ? scheme.error : (i.level == 1 ? Colors.orange : scheme.primary),
                  ),
                  title: Text('${i.title}（${i.count}）'),
                  subtitle: Text(i.detail),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (r.issues.any((i) => i.fixable))
                  FilledButton.icon(
                    onPressed: () {
                      final n = fixHealth(app.notes);
                      toast(context, '已修复 $n 处');
                      setState(() {});
                    },
                    icon: const Icon(Icons.healing),
                    label: const Text('一键修复'),
                  ),
                OutlinedButton.icon(
                  onPressed: () {
                    app.store.rebuildProjections();
                    toast(context, '已按改动记录重建全部数据');
                    setState(() {});
                  },
                  icon: const Icon(Icons.replay),
                  label: const Text('从改动记录重建'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('所有数据都以“改动记录”的形式保存，修复和重建只会追加新的改动，不会丢失历史。', style: TextStyle(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── 标签管理 ─────────────────────────

class TagsPage extends StatefulWidget {
  const TagsPage({super.key});

  @override
  State<TagsPage> createState() => _TagsPageState();
}

class _TagsPageState extends State<TagsPage> {
  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final tags = app.notes.tagCounts().entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return Scaffold(
      appBar: AppBar(title: const Text('标签')),
      body: MaxWidth(
        width: 640,
        child: tags.isEmpty
            ? const EmptyHint('还没有标签。记录里写 #词（不是项目名的）就成了标签。')
            : ListView(
                children: [
                  for (final t in tags)
                    ListTile(
                      leading: const Icon(Icons.tag),
                      title: Text(t.key),
                      subtitle: Text('${t.value} 条'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SearchPage(initial: EntryFilter(text: t.key)),
                        ),
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) async {
                          if (v == 'rename') {
                            final to = await promptText(context, '改名 / 合并到', initial: t.key, hint: '输入已有标签名就是合并');
                            if (to == null || to.trim().isEmpty || to.trim() == t.key) return;
                            final n = app.notes.renameTag(t.key, to);
                            if (context.mounted) toast(context, '已改 $n 条');
                          } else {
                            if (!await confirm(
                              context,
                              '删除标签',
                              '从 ${t.value} 条记录里去掉 #${t.key}？记录本身不删。',
                              ok: '删除',
                              danger: true,
                            )) {
                              return;
                            }
                            app.notes.renameTag(t.key, '');
                          }
                          if (mounted) setState(() {});
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'rename', child: Text('改名 / 合并')),
                          PopupMenuItem(value: 'delete', child: Text('删除')),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
