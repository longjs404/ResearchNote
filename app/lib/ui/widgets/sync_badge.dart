import 'package:material_ui/material_ui.dart';

import '../../services/sync_controller.dart';
import '../../core/util.dart';
import '../common.dart';
import '../settings/sync_settings.dart';

/// 顶栏的同步图标：已同步 / 已存本机待同步 / 同步中 / 离线 / 出错。点开看详情、立即同步。
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final s = app.sync;
    final scheme = Theme.of(context).colorScheme;
    final pending = s.pending;
    final (icon, color) = switch (s.state) {
      SyncState.notConfigured => (Icons.cloud_off_outlined, scheme.outline),
      SyncState.syncing => (Icons.sync, scheme.primary),
      SyncState.ok =>
        pending > 0 ? (Icons.cloud_upload_outlined, scheme.tertiary) : (Icons.cloud_done_outlined, scheme.primary),
      SyncState.idle => (Icons.cloud_queue, scheme.outline),
      SyncState.offline => (Icons.cloud_off, scheme.tertiary),
      SyncState.error => (Icons.sync_problem, scheme.error),
    };
    return IconButton(
      tooltip: s.stateText,
      onPressed: () => showSyncSheet(context),
      icon: Badge(
        isLabelVisible: pending > 0 && s.state != SyncState.notConfigured,
        label: Text(pending > 99 ? '99+' : '$pending'),
        child: s.running
            ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: color))
            : Icon(icon, color: color),
      ),
    );
  }
}

Future<void> showSyncSheet(BuildContext context) =>
    showPanel<void>(context, title: '同步', builder: (c) => const _SyncSheet());

class _SyncSheet extends StatelessWidget {
  const _SyncSheet();

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final s = app.sync;
    final remotes = s.remoteLabels();
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.info_outline),
          title: Text(s.stateText),
          subtitle: Text(s.pending > 0 ? '有 ${s.pending} 条改动只存在这台设备上，联网后自动上传' : '这台设备上的改动都已上传'),
        ),
        if (remotes.isEmpty) const Text('还没有设置同步。数据只保存在这台设备上；在 设置 › 同步 里填写 OSS 或 Hub，或者粘贴连接码。'),
        for (final (id, label) in remotes)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(id == 'oss' ? Icons.cloud_outlined : Icons.lan_outlined),
            title: Text(label),
            subtitle: Text(() {
              final res = s.lastResults[id];
              if (res == null) return '还没同步过';
              return '${fmtShort(res.at)}：${res.summary}';
            }()),
          ),
        if (app.engine.store.hlc.skewWarning)
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.schedule),
            title: Text('有设备的时间比这台快很多'),
            subtitle: Text('请在所有设备上打开“自动设置时间”'),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.icon(
              onPressed: remotes.isEmpty || s.running ? null : () => s.syncNow(),
              icon: const Icon(Icons.sync),
              label: const Text('立即同步'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SyncSettingsPage()));
              },
              icon: const Icon(Icons.settings_outlined),
              label: const Text('同步设置'),
            ),
          ],
        ),
        if (s.log.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('最近记录', style: Theme.of(context).textTheme.labelLarge),
          for (final l in s.log.take(8)) Text(l, style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}
