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

/// 速记输入框：选类型、谁说的、主题框，@人物 #项目 联想；电脑上回车发送（Shift+回车换行）。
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
  });

  final void Function(ComposerResult r) onSubmit;
  final List<Section> sections;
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
  }

  @override
  void dispose() {
    ctl.dispose();
    focus.dispose();
    super.dispose();
  }

  void setKind(Kind k) => setState(() => kind = k);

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
                    if (widget.sections.isNotEmpty)
                      PopupMenuButton<String>(
                        tooltip: '主题框',
                        onSelected: setSection,
                        itemBuilder: (c) => [
                          const PopupMenuItem(value: '', child: Text('不分主题框')),
                          for (final s in widget.sections) PopupMenuItem(value: s.id, child: Text(s.name)),
                        ],
                        child: _MiniChip(
                          icon: Icons.view_agenda_outlined,
                          label: sectionName ?? '主题框',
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
              if (sugg.isNotEmpty)
                SizedBox(
                  height: 40,
                  child: ListView(scrollDirection: Axis.horizontal, children: sugg),
                ),
              if (hint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 4),
                  child: Row(
                    children: [
                      Icon(Icons.auto_awesome, size: 14, color: scheme.primary),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(hint, style: TextStyle(fontSize: 12, color: scheme.primary)),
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
                          hintText: '${kind.hint}${isWide(context) ? '（回车保存，Shift+回车换行）' : ''}',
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
                  IconButton.filled(onPressed: ctl.text.trim().isEmpty ? null : _send, icon: const Icon(Icons.send)),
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
