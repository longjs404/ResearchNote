import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/mentions.dart';
import '../../core/model.dart';
import '../../core/quick_parse.dart';
import '../../core/util.dart';
import '../common.dart';
import 'entry_tile.dart';
import 'pickers.dart';

class ComposerResult {
  const ComposerResult({
    required this.kind,
    required this.text,
    this.speaker = '',
    this.owner = '',
    this.due = '',
    this.section = '',
  });

  final Kind kind;
  final String text;
  final String speaker;
  final String owner;
  final String due;
  final String section;
}

/// 速记输入框：选类型、谁说的、主题框，@人物 #项目 联想；电脑上回车发送（Shift+回车换行），
/// Ctrl+数字切类型，Alt+数字切主题框；输入框下方随时提示快捷键和识别结果。
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.onSubmit,
    this.sections = const [],
    this.initialKind = Kind.note,
    this.initialSection = '',
    this.initialText = '',
    this.autofocus = false,
    this.showSpeaker = true,
    this.kinds = Kind.capture,
    this.onSectionChanged,
    this.onMic,
    this.onCamera,
    this.sectionLabel = '主题框',
    this.sectionChips = false,
    this.leading = const [],
    this.extraHints = const [],
  });

  final void Function(ComposerResult r) onSubmit;
  final List<Section> sections;

  /// 主题框叫什么（按人汇报时是“汇报栏目”）。
  final String sectionLabel;

  /// 主题框直接排成一行按钮（汇报时频繁切换），而不是下拉菜单。
  final bool sectionChips;

  /// 放在类型按钮后面的额外按钮（会议页的“按人汇报”）。
  final List<Widget> leading;

  /// 额外的快捷键说明（会议页：Ctrl+Shift+N 下一位汇报人……）。
  final List<(String, String)> extraHints;
  final Kind initialKind;
  final String initialSection;
  final String initialText;
  final bool autofocus;
  final bool showSpeaker;
  final List<Kind> kinds;
  final ValueChanged<String>? onSectionChanged;

  /// 语音速记（不传就不显示麦克风按钮）。
  final VoidCallback? onMic;

  /// 拍照识别（不传就不显示相机按钮）。
  final VoidCallback? onCamera;

  @override
  State<Composer> createState() => ComposerState();
}

class ComposerState extends State<Composer> {
  final ctl = TextEditingController();
  final focus = FocusNode();
  late Kind kind = widget.initialKind;
  String speaker = '';
  String owner = '';
  String due = '';
  late String section = widget.initialSection;

  @override
  void initState() {
    super.initState();
    if (widget.initialText.isNotEmpty) {
      ctl.value = TextEditingValue(
        text: widget.initialText,
        selection: TextSelection.collapsed(offset: widget.initialText.length),
      );
    }
    ctl.addListener(() => setState(() {}));
    focus.addListener(() {
      if (mounted && _focused != focus.hasFocus) setState(() => _focused = focus.hasFocus);
    });
  }

  @override
  void dispose() {
    ctl.dispose();
    focus.dispose();
    super.dispose();
  }

  void setKind(Kind k) => setState(() => kind = k);

  bool _focused = false;

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  void setSection(String id) {
    setState(() => section = id);
    widget.onSectionChanged?.call(id);
  }

  void insertText(String t) {
    final sel = ctl.selection;
    final pos = sel.isValid ? sel.baseOffset : ctl.text.length;
    ctl.value = TextEditingValue(
      text: ctl.text.replaceRange(pos, pos, t),
      selection: TextSelection.collapsed(offset: pos + t.length),
    );
    focus.requestFocus();
  }

  void _send() {
    final text = ctl.text.trim();
    if (text.isEmpty) return;
    widget.onSubmit(
      ComposerResult(
        kind: kind,
        text: text,
        speaker: kind == Kind.idea ? '' : speaker,
        owner: kind == Kind.action ? owner : '',
        due: kind == Kind.action ? due : '',
        section: section,
      ),
    );
    ctl.clear();
    setState(() => due = '');
    focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    final digit = _digits.indexOf(event.logicalKey);
    if (digit >= 0 && !kb.isShiftPressed) {
      final ctrl = kb.isControlPressed || kb.isMetaPressed;
      if (ctrl && !kb.isAltPressed && digit < widget.kinds.length) {
        setKind(widget.kinds[digit]);
        return KeyEventResult.handled;
      }
      if (kb.isAltPressed && !ctrl && digit < widget.sections.length) {
        setSection(widget.sections[digit].id);
        return KeyEventResult.handled;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.digit0 && kb.isAltPressed && widget.sections.isNotEmpty) {
      setSection('');
      return KeyEventResult.handled;
    }
    final enter = event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter) return KeyEventResult.ignored;
    if (ctl.value.composing.isValid && !ctl.value.composing.isCollapsed) return KeyEventResult.ignored; // 输入法正在选词
    if (HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
    if (!isWide(context) && !HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  }

  List<Widget> _suggestions(BuildContext context) {
    final sel = ctl.selection;
    if (!sel.isValid || !sel.isCollapsed) return const [];
    final m = mentionAtCursor(ctl.text, sel.baseOffset);
    if (m == null) return const [];
    final (sym, q, start) = m;
    final lk = Lookup.of(appOf(context, listen: false));
    final ql = q.toLowerCase();
    final items = <(String, String)>[];
    if (sym == '@') {
      for (final p in lk.persons.values) {
        if (p.archived && q.isEmpty) continue;
        if (q.isEmpty || p.name.toLowerCase().contains(ql) || p.aliasList.any((a) => a.toLowerCase().contains(ql))) {
          items.add((p.name, p.subtitle));
        }
      }
    } else {
      for (final p in lk.projects.values) {
        if (p.archived && q.isEmpty) continue;
        if (q.isEmpty || p.name.toLowerCase().contains(ql) || p.aliasList.any((a) => a.toLowerCase().contains(ql))) {
          items.add((p.name, p.kindLabel));
        }
      }
    }
    return [
      for (final (name, sub) in items.take(10))
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ActionChip(
            label: Text('$sym$name'),
            tooltip: sub.isEmpty ? null : sub,
            onPressed: () {
              final token = '$sym$name ';
              ctl.value = TextEditingValue(
                text: ctl.text.replaceRange(start, sel.baseOffset, token),
                selection: TextSelection.collapsed(offset: start + token.length),
              );
              focus.requestFocus();
            },
          ),
        ),
      if (sym == '@' && q.isNotEmpty && !items.any((i) => i.$1.toLowerCase() == ql))
        ActionChip(
          avatar: const Icon(Icons.person_add_alt, size: 16),
          label: Text('新建人物“$q”'),
          onPressed: () {
            appOf(context, listen: false).notes.createPerson(name: q);
            final token = '@$q ';
            ctl.value = TextEditingValue(
              text: ctl.text.replaceRange(start, sel.baseOffset, token),
              selection: TextSelection.collapsed(offset: start + token.length),
            );
            focus.requestFocus();
          },
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final lk = Lookup.of(appOf(context));
    final scheme = Theme.of(context).colorScheme;
    final sugg = _suggestions(context);
    final sectionName = widget.sections.where((s) => s.id == section).map((s) => s.name).firstOrNull;
    final parsed = ctl.text.trim().isEmpty ? null : parseQuick(ctl.text, detectDue: true);
    final effKind = parsed?.kind ?? kind;
    final hint = parsed == null
        ? ''
        : [
            if (parsed.kind != null && parsed.kind != kind) '识别为${parsed.kind!.label}',
            if (parsed.due.isNotEmpty && (effKind == Kind.action || effKind == Kind.milestone) && due.isEmpty)
              '截止 ${describeDay(parsed.due)}',
            if (parsed.rationale.isNotEmpty && effKind == Kind.decision) '理由会单独记下',
          ].join(' · ');
    final wide = isWide(context);
    // 空着并且在输入时，提示快捷键和速记写法
    final keysHint = hint.isNotEmpty || ctl.text.isNotEmpty || !_focused
        ? ''
        : wide
        ? [
            '回车保存',
            'Shift+回车换行',
            'Ctrl+1~${widget.kinds.length} 切类型',
            if (widget.sections.isNotEmpty) 'Alt+1~${widget.sections.length.clamp(1, 9)} 切${widget.sectionLabel}',
            for (final (k, v) in widget.extraHints.take(2)) '$k $v',
            '@人物 #课题',
            '开头写“问：”“决定：”“TODO”自动定类型',
          ].join(' · ')
        : '开头写“问：”“决定：”“TODO”自动定类型 · @人物 #课题 · “周五前”自动记截止';
    return Material(
      elevation: 3,
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    KindSelector(value: kind, onChanged: setKind, kinds: widget.kinds, dense: true),
                    const SizedBox(width: 8),
                    ...widget.leading,
                    if (widget.sections.isNotEmpty && !widget.sectionChips)
                      PopupMenuButton<String>(
                        tooltip: '${widget.sectionLabel}（Alt+数字）',
                        onSelected: setSection,
                        itemBuilder: (c) => [
                          PopupMenuItem(value: '', child: Text('不分${widget.sectionLabel}')),
                          for (final (i, s) in widget.sections.indexed)
                            PopupMenuItem(value: s.id, child: Text(i < 9 ? '${s.name}    Alt+${i + 1}' : s.name)),
                        ],
                        child: _MiniChip(
                          icon: Icons.view_agenda_outlined,
                          label: sectionName ?? widget.sectionLabel,
                          active: sectionName != null,
                        ),
                      ),
                    if (widget.showSpeaker && kind != Kind.idea && kind != Kind.action)
                      _MiniChip(
                        icon: Icons.record_voice_over_outlined,
                        label: speaker.isEmpty ? '谁说的' : lk.personName(speaker),
                        active: speaker.isNotEmpty,
                        onTap: () async {
                          final id = await pickPerson(context, current: speaker, title: '谁说的');
                          if (id != null) setState(() => speaker = id);
                        },
                        onClear: speaker.isEmpty ? null : () => setState(() => speaker = ''),
                      ),
                    if (kind == Kind.action) ...[
                      _MiniChip(
                        icon: Icons.person_outline,
                        label: owner.isEmpty ? '负责人' : lk.personName(owner),
                        active: owner.isNotEmpty,
                        onTap: () async {
                          final id = await pickPerson(context, current: owner, title: '负责人');
                          if (id != null) setState(() => owner = id);
                        },
                        onClear: owner.isEmpty ? null : () => setState(() => owner = ''),
                      ),
                      _MiniChip(
                        icon: Icons.event,
                        label: due.isEmpty ? '截止' : due,
                        active: due.isNotEmpty,
                        onTap: () async {
                          final d = await pickDay(context, due);
                          if (d != null) setState(() => due = d);
                        },
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.sectionChips && widget.sections.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (i, s) in widget.sections.indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(s.name),
                              tooltip: i < 9 && wide ? 'Alt+${i + 1}' : null,
                              selected: section == s.id,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              onSelected: (_) => setSection(section == s.id ? '' : s.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (sugg.isNotEmpty)
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: sugg),
                ),
              if (hint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4, top: 2),
                  child: Row(
                    children: [
                      Icon(Icons.auto_awesome, size: 14, color: scheme.primary),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(hint, style: TextStyle(fontSize: 12, color: scheme.primary)),
                      ),
                    ],
                  ),
                )
              else if (keysHint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4, top: 2),
                  child: Row(
                    children: [
                      Icon(Icons.keyboard_outlined, size: 14, color: scheme.outline),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          keysHint,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: scheme.outline),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Focus(
                      onKeyEvent: _onKey,
                      child: TextField(
                        controller: ctl,
                        focusNode: focus,
                        autofocus: widget.autofocus,
                        minLines: 1,
                        maxLines: 6,
                        textInputAction: TextInputAction.newline,
                        decoration: InputDecoration(
                          hintText:
                              '${kind.hint}${sectionName != null ? ' · 记在“$sectionName”下' : ''}${wide ? '（回车保存）' : ''}',
                          border: const OutlineInputBorder(),
                          filled: true,
                          fillColor: scheme.surface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (widget.onCamera != null && ctl.text.trim().isEmpty)
                    IconButton(
                      tooltip: '拍照识别（白板、幻灯片）',
                      onPressed: widget.onCamera,
                      icon: const Icon(Icons.document_scanner_outlined),
                    ),
                  if (widget.onMic != null && ctl.text.trim().isEmpty)
                    IconButton(tooltip: '语音速记', onPressed: widget.onMic, icon: const Icon(Icons.mic_none)),
                  if (wide)
                    IconButton(
                      tooltip: '快捷键一览',
                      onPressed: () => showShortcutHelp(context, extra: widget.extraHints),
                      icon: const Icon(Icons.keyboard_outlined),
                    ),
                  IconButton.filled(
                    tooltip: wide ? '保存（回车）' : '保存',
                    onPressed: ctl.text.trim().isEmpty ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  const _MiniChip({required this.icon, required this.label, this.onTap, this.active = false, this.onClear});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: InputChip(
      avatar: Icon(icon, size: 16),
      label: Text(firstLine(label, max: 12), style: const TextStyle(fontSize: 12)),
      selected: active,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
      onDeleted: onClear,
    ),
  );
}

/// 快捷键一览（全局 + 速记框 + 当前页面额外的）。
Future<void> showShortcutHelp(BuildContext context, {List<(String, String)> extra = const []}) {
  const global = [
    ('Ctrl+K', '搜索'),
    ('Ctrl+N', '新会议'),
    ('Ctrl+I', '随手记想法'),
    ('Ctrl+Q', '随手记问题'),
    ('Ctrl+J', '随手记一条记录'),
    ('Ctrl+D', '打开今天的科研日志'),
  ];
  const composer = [
    ('回车', '保存这一条'),
    ('Shift+回车', '换行'),
    ('Ctrl+1 ~ 5', '切类型：记录 / 想法 / 问题 / 决定 / 行动'),
    ('Alt+1 ~ 9', '切主题框（按人汇报时切汇报栏目），Alt+0 不分'),
    ('@名字', '关联人物（联想栏里可以直接新建）'),
    ('#名字', '关联课题'),
    ('问： 决定： TODO', '开头这样写自动定类型；? ! > * 也可以'),
    ('周五前 / 12月10日', '行动和成果自动记截止日'),
    ('决定：……理由：……', '理由单独记下'),
  ];
  Widget group(String title, List<(String, String)> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      for (final (k, v) in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 150,
                child: Text(k, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
              ),
              Expanded(child: Text(v)),
            ],
          ),
        ),
    ],
  );
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('快捷键'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [group('速记框', composer), if (extra.isNotEmpty) group('这一页', extra), group('任何页面（电脑）', global)],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('知道了'))],
    ),
  );
}
