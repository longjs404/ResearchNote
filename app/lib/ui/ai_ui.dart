import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/llm.dart';
import 'common.dart';

/// 调大模型的通用流程：确认要发送的内容 → 等待 → 显示结果（可复制、保存）。
Future<String?> runAi(
  BuildContext context, {
  required String title,
  required List<ChatMsg> Function() build,
  Future<void> Function(String text)? onSave,
  String saveLabel = '保存',
  int maxTokens = 2500,
}) async {
  final app = appOf(context, listen: false);
  final clients = await app.llm.activeClients();
  if (!context.mounted) return null;
  if (clients.isEmpty) {
    toast(context, '还没有可用的大模型：请在 设置 › 大模型 里启用一家并填写 API Key');
    return null;
  }
  final messages = build();
  final chars = messages.fold<int>(0, (n, m) => n + m.content.length);
  if (app.llm.confirmBeforeSend) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '将把约 $chars 字的笔记内容发送给 ${clients.first.label}'
                '${clients.length > 1 ? '（失败时依次换 ${clients.skip(1).map((c) => c.label).join('、')}）' : ''}。',
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('查看要发送的内容'),
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        messages.map((m) => m.content).join('\n\n'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('发送')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return null;
  }
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Text('大模型正在处理…'),
        ],
      ),
    ),
  );
  String? result;
  String? error;
  try {
    result = await app.llm.chat(messages, maxTokens: maxTokens);
  } on AiException catch (e) {
    error = e.message;
  } catch (e) {
    error = '$e';
  }
  if (!context.mounted) return null;
  Navigator.of(context, rootNavigator: true).pop();
  if (error != null) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('没有成功'),
        content: SingleChildScrollView(child: SelectableText(error!)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭'))],
      ),
    );
    return null;
  }
  await showAiResult(
    context,
    title: '$title（${app.llm.lastProvider}）',
    text: result!,
    onSave: onSave,
    saveLabel: saveLabel,
  );
  return result;
}

Future<void> showAiResult(
  BuildContext context, {
  required String title,
  required String text,
  Future<void> Function(String text)? onSave,
  String saveLabel = '保存',
}) {
  final ctl = TextEditingController(text: text);
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 640,
        child: TextField(
          controller: ctl,
          maxLines: null,
          minLines: 8,
          decoration: const InputDecoration(helperText: 'AI 生成，可以先改再保存'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: ctl.text));
            toast(context, '已复制');
          },
          child: const Text('复制'),
        ),
        if (onSave != null)
          FilledButton(
            onPressed: () async {
              await onSave(ctl.text);
              if (c.mounted) Navigator.pop(c);
            },
            child: Text(saveLabel),
          ),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
      ],
    ),
  );
}
