import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/model.dart';
import '../../core/notes.dart';
import '../../core/papers.dart';
import '../../core/util.dart';
import '../../services/crossref.dart';
import '../../services/linkhub.dart';
import '../common.dart';
import '../linkage_ui.dart';
import '../widgets/entry_tile.dart';
import '../widgets/files.dart';
import '../widgets/sync_badge.dart';
import 'meeting_page.dart';

Future<void> openPaper(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PaperPage(paperId: id)));

/// 按 DOI 新建（顺便从 Crossref 查标题、作者）；已有同一 DOI 的直接返回那篇。
Future<String?> addPaperByDoi(BuildContext context, String doi) async {
  final app = appOf(context, listen: false);
  final d = normalizeDoiLoose(doi);
  if (d.isEmpty) return null;
  final old = app.repo.paperByDoi(d);
  if (old != null && old.title.isNotEmpty) return old.id;
  final info = await fetchCrossref(d);
  final id = app.notes.addPaper({...?info, 'doi': d});
  if (info == null && context.mounted) toast(context, '暂时查不到这个 DOI 的信息（没网或 Crossref 没收录），先只记下 DOI');
  return id;
}

/// 选一篇文献（可搜索；也能直接输入 DOI 或标题新建）。
Future<String?> pickPaper(BuildContext context) =>
    showPanel<String>(context, title: '关联文献', builder: (c) => const _PaperPicker());

class _PaperPicker extends StatefulWidget {
  const _PaperPicker();

  @override
  State<_PaperPicker> createState() => _PaperPickerState();
}

class _PaperPickerState extends State<_PaperPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.papers(text: _q, includeArchived: false).take(60).toList();
    final dois = findDois(_q);
    // 联动 LitDesk 时，也在 LitDesk 文献库（EndNote）里找，选中就存进 ResearchNote
    final lib = _q.length >= 3 && app.linkhub.enabled ? app.linkhub.library : null;
    final have = {for (final p in list) titleKey(p.title)};
    final fromLit = lib == null ? const <LitDeskPaper>[] : lib.search(_q, limit: 20).where((x) => !have.contains(titleKey(x.title))).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜标题、作者、DOI；或粘贴 DOI 新建'),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              if (dois.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.add_link),
                  title: Text('按 DOI 新建：${dois.first}'),
                  onTap: () async {
                    final id = await addPaperByDoi(context, dois.first);
                    if (context.mounted) Navigator.pop(context, id);
                  },
                )
              else if (_q.length >= 4)
                ListTile(
                  leading: const Icon(Icons.add),
                  title: Text('新建文献：$_q'),
                  onTap: () => Navigator.pop(context, app.notes.addPaper({'title': _q})),
                ),
              for (final p in list)
                ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: Text(p.title.isEmpty ? p.short : p.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text([p.short, if (p.venue.isNotEmpty) p.venue].join(' · ')),
                  onTap: () => Navigator.pop(context, p.id),
                ),
              if (fromLit.isNotEmpty) ...[
                const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text('LitDesk 文献库')),
                for (final x in fromLit)
                  ListTile(
                    leading: Icon(x.read ? Icons.done_all : Icons.menu_book_outlined),
                    title: Text(x.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([x.short, if (x.journal.isNotEmpty) x.journal, if (x.enlId != null) 'EndNote #${x.enlId}'].join(' · ')),
                    onTap: () => Navigator.pop(context, addLitDeskPaper(app, x)),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 文献库：会上讨论过、想法里提到的论文；能导入 EndNote 导出的 XML、RIS 和 BibTeX，导出给 LitDesk。
class PapersPage extends StatefulWidget {
  const PapersPage({super.key});

  @override
  State<PapersPage> createState() => _PapersPageState();
}

class _PapersPageState extends State<PapersPage> {
  String _q = '';

  Future<void> _import() async {
    final app = appOf(context, listen: false);
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xml', 'ris', 'bib', 'txt', 'enw'],
    );
    if (files.isEmpty || !mounted) return;
    final text = utf8.decode(await files.first.readAsBytes(), allowMalformed: true);
    final list = parsePapers(text);
    if (list.isEmpty) {
      if (mounted) toast(context, '没有读到文献：请从 EndNote 导出 XML（文件 › 导出 › XML），或用 RIS、BibTeX 格式');
      return;
    }
    var n = 0;
    app.store.db.tx(() {
      for (final f in list) {
        app.notes.addPaper(f);
        n++;
      }
    });
    if (mounted) toast(context, '已导入 $n 篇（同一 DOI 的不会重复）');
  }

  Future<void> _addDoi() async {
    final t = await promptText(context, '按 DOI 添加', hint: '10.1029/2023EF00xxxx 或 https://doi.org/…');
    if (t == null || t.trim().isEmpty || !mounted) return;
    final id = await addPaperByDoi(context, t);
    if (id != null && mounted) await openPaper(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final list = app.repo.papers(text: _q);
    return Scaffold(
      appBar: AppBar(
        title: const Text('文献'),
        actions: [
          const SyncBadge(),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'doi':
                  await _addDoi();
                case 'import':
                  await _import();
                case 'from_litdesk':
                  final id = await pickFromLitDesk(context);
                  if (id != null && context.mounted) await openPaper(context, id);
                case 'litdesk':
                  await saveBytes(
                    context,
                    'ResearchNote-文献讨论.json',
                    utf8.encode(litDeskExport(app.notes)),
                    'application/json',
                  );
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'doi', child: Text('按 DOI 添加')),
              if (app.linkhub.library != null) const PopupMenuItem(value: 'from_litdesk', child: Text('从 LitDesk 文献库添加')),
              const PopupMenuItem(value: 'import', child: Text('导入 EndNote / RIS / BibTeX')),
              const PopupMenuItem(value: 'litdesk', child: Text('导出讨论记录给 LitDesk（JSON）')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '按 DOI 添加',
        onPressed: _addDoi,
        child: const Icon(Icons.add_link),
      ),
      body: MaxWidth(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '标题、作者、期刊、DOI、EndNote 记录号'),
                onChanged: (v) => setState(() => _q = v.trim()),
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? const EmptyHint(
                      '还没有文献。\n记录里写上 DOI 会自动建文献；也可以按 DOI 添加，或从 EndNote 导出 XML 后导入。\n'
                      '每篇文献页会列出所有讨论过它的会议和想法。',
                    )
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (c, i) {
                        final p = list[i];
                        final n = app.repo.paperDiscussionCount(p.id);
                        return ListTile(
                          leading: const Icon(Icons.article_outlined),
                          title: Text(
                            p.title.isEmpty ? p.short : p.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              p.short,
                              if (p.venue.isNotEmpty) p.venue,
                              if (p.endnote.isNotEmpty) 'EndNote #${p.endnote}',
                            ].join(' · '),
                          ),
                          trailing: n > 0 ? Badge(label: Text('$n')) : null,
                          onTap: () => openPaper(context, p.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一篇文献：信息、我的笔记、所有讨论过它的记录（从哪次会议来的）。
class PaperPage extends StatefulWidget {
  const PaperPage({super.key, required this.paperId});

  final String paperId;

  @override
  State<PaperPage> createState() => _PaperPageState();
}

class _PaperPageState extends State<PaperPage> {
  Future<void> _edit(Paper p) async {
    final app = appOf(context, listen: false);
    final ctl = {
      'title': TextEditingController(text: p.title),
      'authors': TextEditingController(text: p.authors),
      'year': TextEditingController(text: p.year > 0 ? '${p.year}' : ''),
      'venue': TextEditingController(text: p.venue),
      'doi': TextEditingController(text: p.doi),
      'endnote': TextEditingController(text: p.endnote),
      'citekey': TextEditingController(text: p.citekey),
      'tags': TextEditingController(text: p.tags),
    };
    const labels = {
      'title': '标题',
      'authors': '作者（分号分隔）',
      'year': '年份',
      'venue': '期刊/会议',
      'doi': 'DOI',
      'endnote': 'EndNote 记录号',
      'citekey': '引用键（BibTeX）',
      'tags': '标签（空格分隔）',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('编辑文献'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in ctl.entries)
                  TextField(
                    controller: e.value,
                    decoration: InputDecoration(labelText: labels[e.key]),
                    maxLines: e.key == 'title' ? 3 : 1,
                    minLines: 1,
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    app.notes.updatePaper(p.id, {
      for (final e in ctl.entries)
        e.key: e.key == 'year'
            ? (int.tryParse(e.value.text.trim()) ?? 0)
            : (e.key == 'doi' ? normalizeDoiLoose(e.value.text) : e.value.text.trim()),
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = appOf(context);
    final p = app.repo.paper(widget.paperId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const EmptyHint('文献不存在'));
    final entries = app.repo.entriesOfPaper(p.id);
    final meetings = app.repo.meetingsOfPaper(p.id);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(p.short),
        actions: [
          if (app.linkhub.litDeskLink(p) case final link?)
            IconButton(
              tooltip: '在 LitDesk 打开（要点、PDF、对比）',
              onPressed: () => launchUrl(Uri.parse(link)),
              icon: const Icon(Icons.menu_book_outlined),
            ),
          IconButton(tooltip: '编辑', onPressed: () => _edit(p), icon: const Icon(Icons.edit_outlined)),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'cite':
                  await Clipboard.setData(ClipboardData(text: citation(p)));
                  if (context.mounted) toast(context, '已复制引用');
                case 'refresh':
                  final info = p.doi.isEmpty ? null : await fetchCrossref(p.doi);
                  if (info == null) {
                    if (context.mounted) toast(context, '查不到（没有 DOI、没网或 Crossref 没收录）');
                    return;
                  }
                  app.notes.updatePaper(p.id, {
                    for (final e in info.entries)
                      if (asStr(e.value).isNotEmpty && asStr(e.value) != '0') e.key: e.value,
                  });
                  if (context.mounted) toast(context, '已更新');
                case 'archive':
                  app.notes.updatePaper(p.id, {'archived': !p.archived});
                case 'delete':
                  if (await confirm(context, '删除文献', '删除“${p.short}”？讨论记录本身不会删除。', ok: '删除', danger: true)) {
                    app.notes.deletePaper(p.id);
                    if (context.mounted) Navigator.pop(context);
                  }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'cite', child: Text('复制引用')),
              const PopupMenuItem(value: 'refresh', child: Text('从 Crossref 更新信息')),
              PopupMenuItem(value: 'archive', child: Text(p.archived ? '取消归档' : '归档')),
              const PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        ],
      ),
      body: MaxWidth(
        width: 820,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SelectableText(p.title.isEmpty ? '（没有标题，点右上角编辑）' : p.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            if (p.authors.isNotEmpty) Text(p.authors, style: TextStyle(color: scheme.onSurfaceVariant)),
            Text(
              [
                if (p.venue.isNotEmpty) p.venue,
                if (p.year > 0) '${p.year}',
                if (p.endnote.isNotEmpty) 'EndNote #${p.endnote}',
              ].join(' · '),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            if (p.doi.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      launchUrl(Uri.parse('https://doi.org/${p.doi}'), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text('doi.org/${p.doi}'),
                ),
              ),
            if (p.tags.isNotEmpty)
              Wrap(spacing: 6, children: [for (final t in p.tags.split(' ')) Chip(label: Text('#$t'))]),
            LinkedPaperInfo(paper: p),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('note-${p.id}'),
              initialValue: p.note,
              minLines: 2,
              maxLines: null,
              decoration: const InputDecoration(labelText: '我的笔记（读后感、要点、能借鉴的方法）'),
              onFieldSubmitted: (v) => app.notes.updatePaper(p.id, {'note': v}),
              onTapOutside: (_) {},
              onChanged: (v) => _pendingNote = v,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _pendingNote == null
                    ? null
                    : () {
                        app.notes.updatePaper(p.id, {'note': _pendingNote});
                        setState(() => _pendingNote = null);
                        toast(context, '已保存');
                      },
                child: const Text('保存笔记'),
              ),
            ),
            if (p.abstract.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('摘要'),
                children: [SelectableText(p.abstract)],
              ),
            SectionHeader('讨论过它的记录（${entries.length}）', padding: const EdgeInsets.only(top: 12)),
            if (entries.isEmpty)
              Text('在记录页“关联文献”，或在记录里写上 DOI，就会出现在这里。', style: TextStyle(color: scheme.onSurfaceVariant)),
            for (final e in entries) EntryTile(e, dense: true),
            if (meetings.isNotEmpty) ...[
              SectionHeader('专门讨论它的会议', padding: const EdgeInsets.only(top: 12)),
              for (final m in meetings)
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: Text(m.displayTitle),
                  subtitle: Text(fmtShort(m.startTime)),
                  onTap: () => openMeeting(context, m.id),
                ),
            ],
          ],
        ),
      ),
    );
  }

  String? _pendingNote;
}

/// 给 Notes 用：写一条讨论文献的想法（文献页上的快捷入口）。
String addPaperIdea(Notes notes, String paperId, String text) {
  final id = notes.addEntry(kind: Kind.idea, body: text);
  notes.linkPaper(id, paperId);
  return id;
}
