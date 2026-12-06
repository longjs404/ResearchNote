import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../ai/extract.dart';
import '../../ai/llm.dart';
import '../../ai/media.dart';
import '../../ai/prompts.dart';
import '../../ai/providers.dart';
import '../../core/model.dart';
import '../../core/util.dart';
import '../../services/images.dart';
import '../common.dart';
import '../theme.dart';

/// 显示“处理中”对话框，执行 [fn]，出错用中文提示。
Future<T?> withProgress<T>(BuildContext context, String label, Future<T> Function() fn) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      content: Row(
        children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          Flexible(child: Text(label)),
        ],
      ),
    ),
  );
  T? out;
  String? error;
  try {
    out = await fn();
  } on AiException catch (e) {
    error = e.message;
  } on MediaException catch (e) {
    error = e.message;
  } catch (e) {
    error = '$e';
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  if (error != null && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('没有成功'),
        content: SingleChildScrollView(child: SelectableText(error!)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭'))],
      ),
    );
  }
  return out;
}

/// 发送前确认（设置里可以关掉）。
Future<bool> confirmSend(BuildContext context, String what, String to) async {
  final app = appOf(context, listen: false);
  if (!app.llm.confirmBeforeSend) return true;
  return confirm(context, '发送给 $to', '将把$what发送给 $to 处理。', ok: '发送');
}

/// 从一段文字提取条目：调大模型 → 逐条确认 → 写入（会议或收件箱）。返回写入的条数。
Future<int> extractFromText(
  BuildContext context,
  String text, {
  String source = '文字',
  String meeting = '',
  String origin = 'ai',
  Set<String> persons = const {},
  Set<String> projects = const {},
}) async {
  final app = appOf(context, listen: false);
  final clients = await app.llm.activeClients();
  if (!context.mounted) return 0;
  if (clients.isEmpty) {
    toast(context, '还没有可用的大模型：请在 设置 › 大模型 里启用一家并填写 API Key');
    return 0;
  }
  if (!await confirmSend(context, '这段$source（约 ${text.length} 字）', clients.first.label) || !context.mounted) return 0;
  final json = await withProgress(
    context,
    '大模型正在整理…',
    () => app.llm.chatJson(extractPrompt(app.notes, text, source: source), maxTokens: 4000),
  );
  if (json == null || !context.mounted) return 0;
  final items = parseExtracted(json);
  if (items.isEmpty) {
    toast(context, '没有整理出条目');
    return 0;
  }
  return reviewExtracted(context, items, meeting: meeting, origin: origin, persons: persons, projects: projects);
}

/// 看一张图片：转写文字 + 整理条目。[bytes] 是原图。返回写入的条数；也可以整段存为一条记录。
Future<int> extractFromImage(
  BuildContext context,
  Uint8List bytes,
  String mime, {
  String meeting = '',
  String attachTo = '',
}) async {
  final app = appOf(context, listen: false);
  if (!await app.media.visionReady) {
    if (context.mounted) toast(context, '还没有选看图模型：请在 设置 › 大模型 › 看图与语音 里选择（比如通义千问 qwen3-vl-plus、智谱 GLM 视觉模型）');
    return 0;
  }
  if (!context.mounted) return 0;
  final label = providerById(app.media.vision.provider)?.label ?? '看图模型';
  if (!await confirmSend(context, '这张图片', label) || !context.mounted) return 0;
  final out = await withProgress(context, '正在识别图片…', () async {
    final img = await shrinkImage(bytes, mime);
    return app.media.describe([img], visionPrompt());
  });
  if (out == null || !context.mounted) return 0;
  final j = extractJson(out);
  final m = j is Map ? asMap(j) : <String, dynamic>{};
  final text = asStr(m['text'], j == null ? out : '');
  final items = parseExtracted(j);
  final choice = await showPanel<String>(
    context,
    title: asStr(m['title'], '识别结果'),
    builder: (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: SelectableText(text.isEmpty ? '（没有识别出文字）' : text),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
              if (text.isNotEmpty)
                OutlinedButton(onPressed: () => Navigator.pop(c, 'one'), child: const Text('整段存为一条记录')),
              if (items.isNotEmpty)
                FilledButton(onPressed: () => Navigator.pop(c, 'items'), child: Text('整理出的 ${items.length} 条')),
            ],
          ),
        ),
      ],
    ),
  );
  if (!context.mounted) return 0;
  if (choice == 'one') {
    final id = app.notes.addEntry(kind: Kind.note, body: text, meeting: meeting, origin: 'photo');
    if (attachTo.isEmpty) await app.attachBytes(id, bytes, '照片 ${fmtDate(DateTime.now())}.${mime.split('/').last}');
    if (context.mounted) toast(context, '已存为一条记录');
    return 1;
  }
  if (choice == 'items') return reviewExtracted(context, items, meeting: meeting, origin: 'photo');
  return 0;
}

/// 逐条确认：可以去掉不要的、改类型、改文字。返回写入的条数。
Future<int> reviewExtracted(
  BuildContext context,
  List<ExtractedItem> items, {
  String meeting = '',
  String origin = 'ai',
  Set<String> persons = const {},
  Set<String> projects = const {},
}) async {
  final app = appOf(context, listen: false);
  final n = await showPanel<int>(
    context,
    title: '确认要记下的条目',
    maxWidth: 760,
    builder: (c) => _ReviewBody(items: items),
  );
  if (n == null || n == 0 || !context.mounted) return 0;
  final ids = insertExtracted(app.notes, items, meeting: meeting, origin: origin, persons: persons, projects: projects);
  if (context.mounted) toast(context, meeting.isEmpty ? '已记下 ${ids.length} 条（在收件箱里整理）' : '已记下 ${ids.length} 条');
  return ids.length;
}

class _ReviewBody extends StatefulWidget {
  const _ReviewBody({required this.items});

  final List<ExtractedItem> items;

  @override
  State<_ReviewBody> createState() => _ReviewBodyState();
}

class _ReviewBodyState extends State<_ReviewBody> {
  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final n = widget.items.where((i) => i.selected).length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (c, i) {
              final it = widget.items[i];
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(value: it.selected, onChanged: (v) => setState(() => it.selected = v ?? false)),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              PopupMenuButton<Kind>(
                                initialValue: it.kind,
                                onSelected: (k) => setState(() => it.kind = k),
                                itemBuilder: (_) => [
                                  for (final k in Kind.selectable) PopupMenuItem(value: k, child: Text(k.label)),
                                ],
                                child: Pill(it.kind.label, color: kindColor(it.kind, b), icon: kindIcon(it.kind)),
                              ),
                              if (it.speaker.isNotEmpty)
                                Text('${it.speaker}：', style: const TextStyle(fontWeight: FontWeight.w600)),
                              if (it.owner.isNotEmpty) Pill('负责：${it.owner}', color: Theme.of(c).colorScheme.secondary),
                              if (it.due.isNotEmpty)
                                Pill(it.due, icon: Icons.event, color: Theme.of(c).colorScheme.secondary),
                            ],
                          ),
                          TextFormField(
                            initialValue: it.body,
                            maxLines: null,
                            decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                            onChanged: (v) => it.body = v,
                          ),
                          if (it.rationale.isNotEmpty)
                            Text(
                              '理由：${it.rationale}',
                              style: TextStyle(fontSize: 12.5, color: Theme.of(c).colorScheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              TextButton(
                onPressed: () => setState(() {
                  final all = widget.items.every((i) => i.selected);
                  for (final i in widget.items) {
                    i.selected = !all;
                  }
                }),
                child: const Text('全选/全不选'),
              ),
              const Spacer(),
              TextButton(onPressed: () => Navigator.pop(context, 0), child: const Text('取消')),
              const SizedBox(width: 8),
              FilledButton(onPressed: n == 0 ? null : () => Navigator.pop(context, n), child: Text('记下 $n 条')),
            ],
          ),
        ),
      ],
    );
  }
}

/// 把 AI 结果当作 JSON 字符串显示（调试用）。
String prettyJson(Object? j) => const JsonEncoder.withIndent('  ').convert(j);
