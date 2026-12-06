import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../ai/llm.dart';
import '../ai/media.dart';
import '../app_state.dart';
import '../core/model.dart';
import '../core/util.dart';
import '../sync/engine.dart';
import 'theme.dart';

AppState appOf(BuildContext context, {bool listen = true}) => Provider.of<AppState>(context, listen: listen);

/// 宽屏（电脑）布局。
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 840;

void toast(BuildContext context, String msg, {SnackBarAction? action}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(
    SnackBar(
      content: Text(msg),
      action: action,
      // 带“撤销”的提示也按时消失，不然会一直挡住底部按钮
      persist: false,
      duration: Duration(seconds: action != null ? 5 : (msg.length > 40 ? 6 : 3)),
    ),
  );
}

/// 执行异步操作；出错时用中文提示，不让界面崩掉。
Future<T?> guarded<T>(BuildContext context, Future<T> Function() fn) async {
  try {
    return await fn();
  } on AiException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on SyncException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on MediaException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on FormatException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on Exception catch (e) {
    if (context.mounted) toast(context, e.toString().replaceFirst('Exception: ', ''));
  }
  return null;
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message, {
  String ok = '确定',
  bool danger = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> promptText(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = '',
  bool multiline = false,
  String ok = '确定',
}) async {
  final ctl = TextEditingController(text: initial);
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: ctl,
          autofocus: true,
          minLines: multiline ? 3 : 1,
          maxLines: multiline ? 8 : 1,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: multiline ? null : (v) => Navigator.pop(c, v),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text), child: Text(ok)),
      ],
    ),
  );
  return r;
}

/// 手机上从底部弹出，电脑上弹窗。
Future<T?> showPanel<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext) builder,
  double maxWidth = 640,
}) {
  if (isWide(context)) {
    return showDialog<T>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: MediaQuery.sizeOf(c).height * 0.88),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
                    IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              Flexible(child: builder(c)),
            ],
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (c) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: Theme.of(c).textTheme.titleMedium),
              ),
            ),
            Flexible(child: builder(c)),
          ],
        ),
      ),
    ),
  );
}

class PersonAvatar extends StatelessWidget {
  const PersonAvatar(this.person, {super.key, this.size = 32});

  final Person person;
  final double size;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: size / 2,
    backgroundColor: Color(person.color).withValues(alpha: person.archived ? 0.35 : 1),
    child: Text(
      person.initial,
      style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w600),
    ),
  );
}

class EmptyHint extends StatelessWidget {
  const EmptyHint(this.text, {super.key, this.icon = Icons.inbox_outlined, this.action});

  final String text;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    ),
  );
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing, this.padding = const EdgeInsets.fromLTRB(16, 16, 8, 4)});

  final String text;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// 小圆角标签。
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color, this.icon, this.onTap});

  final String text;
  final Color? color;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.secondary;
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 3)],
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c),
            ),
          ),
        ],
      ),
    );
    return onTap == null ? child : InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, child: child);
  }
}

class KindBadge extends StatelessWidget {
  const KindBadge(this.kind, {super.key, this.label});

  final Kind kind;
  final String? label;

  @override
  Widget build(BuildContext context) =>
      Pill(label ?? kind.label, color: kindColor(kind, Theme.of(context).brightness), icon: kindIcon(kind));
}

/// 选择类型的一排小按钮。
class KindSelector extends StatelessWidget {
  const KindSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.kinds = Kind.capture,
    this.dense = false,
  });

  final Kind value;
  final ValueChanged<Kind> onChanged;
  final List<Kind> kinds;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return Wrap(
      spacing: dense ? 4 : 6,
      runSpacing: 4,
      children: [
        for (final k in kinds)
          ChoiceChip(
            avatar: dense ? null : Icon(kindIcon(k), size: 16, color: k == value ? Colors.white : kindColor(k, b)),
            label: Text(k.label),
            selected: k == value,
            showCheckmark: false,
            selectedColor: kindColor(k, b),
            side: dense ? BorderSide(color: kindColor(k, b).withValues(alpha: 0.6)) : null,
            labelStyle: TextStyle(color: k == value ? Colors.white : kindColor(k, b), fontSize: dense ? 12.5 : 13),
            labelPadding: dense ? const EdgeInsets.symmetric(horizontal: 2) : null,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: dense ? MaterialTapTargetSize.shrinkWrap : null,
            onSelected: (_) => onChanged(k),
          ),
      ],
    );
  }
}

Future<DateTime?> pickDateTime(BuildContext context, DateTime initial) async {
  final d = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
  if (d == null || !context.mounted) return null;
  final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
  return DateTime(d.year, d.month, d.day, t?.hour ?? initial.hour, t?.minute ?? initial.minute);
}

/// 选截止日期，返回 yyyy-MM-dd；返回空字符串表示清除。
Future<String?> pickDay(BuildContext context, String current) async {
  final now = DateTime.now();
  final d = await showDatePicker(
    context: context,
    initialDate: parseDay(current) ?? now,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
    cancelText: current.isEmpty ? '取消' : '清除',
  );
  if (d == null) return current.isEmpty ? null : '';
  return fmtDate(d);
}

/// 页面主体限宽（电脑上不至于拉得太宽）。
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.width = 920});

  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: child,
    ),
  );
}

/// 同步状态的小图标：已同步 / 已存本机待同步 / 离线 / 出错。
class SyncDot extends StatelessWidget {
  const SyncDot({super.key, required this.unsynced});

  final bool unsynced;

  @override
  Widget build(BuildContext context) => unsynced
      ? Tooltip(
          message: '已存本机，尚未同步',
          child: Icon(Icons.cloud_upload_outlined, size: 14, color: Theme.of(context).colorScheme.outline),
        )
      : const SizedBox.shrink();
}

/// 防止重复点击的异步按钮。
class BusyButton extends StatefulWidget {
  const BusyButton({super.key, required this.label, required this.onPressed, this.icon, this.filled = false});

  final String label;
  final Future<void> Function() onPressed;
  final IconData? icon;
  final bool filled;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = _busy
        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
        : (widget.icon == null ? null : Icon(widget.icon, size: 18));
    final onPressed = _busy ? null : _run;
    if (widget.filled) {
      return icon == null
          ? FilledButton(onPressed: onPressed, child: Text(widget.label))
          : FilledButton.icon(onPressed: onPressed, icon: icon, label: Text(widget.label));
    }
    return icon == null
        ? OutlinedButton(onPressed: onPressed, child: Text(widget.label))
        : OutlinedButton.icon(onPressed: onPressed, icon: icon, label: Text(widget.label));
  }
}
