import '../core/model.dart';
import '../core/notes.dart';
import '../core/util.dart';
import 'llm.dart';

const _system = '你是一位科研助理，帮助一位做水文气象研究的青年学者整理会议记录和科研笔记。'
    '只依据提供的材料回答，不编造材料里没有的事实；材料里没有的就说没有。用简洁的中文，条理清楚。';

/// 把记录整理成给大模型看的文字（带编号、类型、说话人、状态）。
String formatEntries(Notes notes, List<Entry> entries, {bool includeIdeas = true, bool withIds = false}) {
  final persons = {for (final p in notes.repo.persons()) p.id: p.name};
  final projects = {for (final p in notes.repo.projects()) p.id: p.name};
  final b = StringBuffer();
  var i = 0;
  for (final e in entries) {
    if (!includeIdeas && e.kind == Kind.idea) continue;
    i++;
    final who = e.speaker.isNotEmpty ? '${persons[e.speaker] ?? '?'}：' : '';
    final meta = <String>[
      e.kind.label,
      if (statusDefs.containsKey(e.kind) && e.kind != Kind.idea) e.statusText,
      if (e.owner.isNotEmpty) '负责人 ${persons[e.owner] ?? '?'}',
      if (e.due.isNotEmpty) '截止 ${e.due}',
      fmtDate(e.createdTime),
    ];
    final rel = [
      for (final p in notes.repo.entryPersons(e.id)) '@${persons[p] ?? '?'}',
      for (final p in notes.repo.entryProjects(e.id)) '#${projects[p] ?? '?'}',
    ];
    b.write(withIds ? '[${e.id}] ' : '$i. ');
    b.write('（${meta.join('，')}）$who${e.body.replaceAll('\n', ' ')}');
    if (e.rationale.isNotEmpty) b.write('；理由：${e.rationale.replaceAll('\n', ' ')}');
    if (rel.isNotEmpty) b.write('  ${rel.join(' ')}');
    if (e.kind == Kind.question) {
      for (final a in notes.repo.answersOf(e.id)) {
        b.write('\n   答：${a.body.replaceAll('\n', ' ')}');
      }
    }
    b.writeln();
  }
  return b.toString();
}

String _meetingHeader(Notes notes, Meeting m) {
  final persons = {for (final p in notes.repo.persons()) p.id: p.name};
  final att = notes.repo.attendees(m.id).map((id) => persons[id] ?? '?').join('、');
  final proj = notes.repo.meetingProjects(m.id).map((id) => notes.repo.projectPath(id)).join('；');
  return '会议：${m.displayTitle}\n类型：${m.mtype}\n时间：${fmtDateTime(m.startTime)}'
      '${m.location.isEmpty ? '' : '\n地点：${m.location}'}${att.isEmpty ? '' : '\n参会：$att'}${proj.isEmpty ? '' : '\n项目：$proj'}';
}

List<ChatMsg> meetingSummaryPrompt(Notes notes, Meeting m, List<Entry> entries, {bool includeIdeas = false}) => [
      const ChatMsg.system(_system),
      ChatMsg.user('${_meetingHeader(notes, m)}\n\n会议记录（按时间顺序）：\n'
          '${formatEntries(notes, entries, includeIdeas: includeIdeas)}\n'
          '请写一份会议摘要，分四部分：\n'
          '一、主要内容（3～6 条，每条一句）\n二、决定（附理由）\n三、行动项（谁、做什么、何时）\n四、尚未解决的问题\n'
          '某部分没有内容就写“无”。不要加材料里没有的内容。'),
    ];

/// 让大模型找出“记录”里其实是决定、行动或问题的条目。返回 JSON。
List<ChatMsg> classifyPrompt(Notes notes, List<Entry> entries) => [
      const ChatMsg.system(_system),
      ChatMsg.user('下面是会议里快速记下的条目，方括号里是编号：\n'
          '${formatEntries(notes, entries, withIds: true)}\n'
          '请找出其中类型标错或没标的条目：决定（decision）、行动（action，要有人去做的事）、问题（question，还没答案的疑问）、'
          '想法（idea，记录者自己的想法）、普通记录（note）。只列出需要改类型的条目。\n'
          '用 JSON 回复：{"items":[{"id":"编号","kind":"decision|action|question|idea|note","reason":"一句话理由"}]}'),
    ];

List<ChatMsg> personBriefPrompt(Notes notes, Person p, {required List<Entry> recent, required List<Entry> open, required List<Meeting> meetings}) {
  final ms = meetings.map((m) => '${fmtDate(m.startTime)} ${m.displayTitle}').join('；');
  return [
    const ChatMsg.system(_system),
    ChatMsg.user('人物：${p.name}${p.subtitle.isEmpty ? '' : '（${p.subtitle}）'}\n'
        '${p.research.isEmpty ? '' : '研究方向：${p.research}\n'}${p.notes.isEmpty ? '' : '档案备注：${p.notes}\n'}'
        '最近一起开过的会：${ms.isEmpty ? '无' : ms}\n\n'
        '与此人有关的最近记录：\n${formatEntries(notes, recent)}\n'
        '还没解决的问题和行动：\n${formatEntries(notes, open)}\n'
        '我马上要和此人见面。请写一份会前简报：1）上次谈了什么；2）已经决定了什么；3）还有什么没解决（问题、欠对方或对方欠我的事）；'
        '4）建议这次聊的 3 件事。每部分简短。'),
  ];
}

List<ChatMsg> projectDigestPrompt(Notes notes, Project p, List<Entry> entries) => [
      const ChatMsg.system(_system),
      ChatMsg.user('项目：${notes.repo.projectPath(p.id)}\n${p.description.isEmpty ? '' : '简介：${p.description}\n'}\n'
          '相关记录（新的在前）：\n${formatEntries(notes, entries)}\n'
          '请写一份项目进展摘要：1）目前进展；2）关键决定及理由；3）未解决的问题；4）待办行动及负责人；5）下一步建议。'),
    ];

/// 收件箱整理建议。返回 JSON。
List<ChatMsg> triagePrompt(Notes notes, List<Entry> entries) {
  final persons = notes.repo.persons(includeArchived: false).map((p) => p.name).join('、');
  final projects = notes.repo.projects(includeArchived: false).map((p) => p.name).join('、');
  return [
    const ChatMsg.system(_system),
    ChatMsg.user('已有人物：${persons.isEmpty ? '无' : persons}\n已有项目：${projects.isEmpty ? '无' : projects}\n\n'
        '收件箱里待整理的随手记：\n${formatEntries(notes, entries, withIds: true)}\n'
        '请为每条建议：类型（note/idea/question/decision/action）、相关人物和项目（只能从上面已有的名字里选，没有就留空）。\n'
        '用 JSON 回复：{"items":[{"id":"编号","kind":"…","persons":["人名"],"projects":["项目名"]}]}'),
  ];
}

/// 把待问的问题改写成得体的英文问法（和外国导师、合作者交流时用）。
List<ChatMsg> englishPrompt(String question, {String toWhom = '', String context = ''}) => [
      const ChatMsg.system('You help a Chinese hydrometeorology researcher ask questions in English at meetings with '
          'international supervisors and collaborators. Keep the scientific meaning exact.'),
      ChatMsg.user('问题（中文或中英混合）：$question\n${toWhom.isEmpty ? '' : '对象：$toWhom\n'}${context.isEmpty ? '' : '背景：$context\n'}'
          '请给出：\n1. 正式一点的英文问法（会议上直接说）\n2. 口语一点的问法（一对一聊天）\n'
          '3. 可能听到的回答里的关键词（英文 + 中文）\n4. 一句追问\n每句都简短、好开口。'),
    ];

/// 对外纪要（只用选中的条目）。
List<ChatMsg> minutesPrompt(Notes notes, Meeting m, List<Entry> entries, {bool english = false}) => [
      const ChatMsg.system(_system),
      ChatMsg.user('${_meetingHeader(notes, m)}\n\n可对外分享的条目：\n${formatEntries(notes, entries, includeIdeas: false)}\n'
          '请据此写一份正式的会议纪要${english ? '（英文）' : ''}：会议信息、讨论要点、决定、行动项（负责人、截止日期）。'
          '只用上面的条目，不加入其他内容，不出现“我的想法”。'),
    ];

/// 问笔记：先按关键词找出相关记录，再让大模型回答并注明出处。
List<ChatMsg> askPrompt(Notes notes, String question, List<Entry> entries) {
  final meetings = <String, String>{};
  final b = StringBuffer();
  for (final e in entries) {
    var src = '随手记';
    if (e.meeting.isNotEmpty) {
      src = meetings.putIfAbsent(e.meeting, () {
        final m = notes.repo.meeting(e.meeting);
        return m == null ? '会议' : '${fmtDate(m.startTime)} ${m.displayTitle}';
      });
    }
    b.writeln('【$src】${formatEntries(notes, [e]).replaceFirst(RegExp(r'^1\. '), '').trim()}');
  }
  return [
    const ChatMsg.system(_system),
    ChatMsg.user('我的笔记里相关的记录：\n$b\n问题：$question\n'
        '请根据这些记录回答，并在每个结论后用【】注明出自哪次会议或随手记。记录里没有答案就直说。'),
  ];
}

List<ChatMsg> weeklyPrompt(Notes notes, List<Entry> entries, List<Meeting> meetings) => [
      const ChatMsg.system(_system),
      ChatMsg.user('这一周的会议：${meetings.map((m) => '${fmtDate(m.startTime)} ${m.displayTitle}').join('；')}\n\n'
          '这一周的记录：\n${formatEntries(notes, entries)}\n'
          '请写一份周回顾：1）本周完成和推进的事；2）作出的决定；3）新冒出来的想法；4）还挂着的问题和行动；5）下周最该做的 3 件事。'),
    ];

/// 从提问里抽关键词（问笔记的检索用；不调大模型，按中文词和英文词切）。
List<String> keywordsOf(String q) {
  final words = <String>{};
  for (final m in RegExp(r'[A-Za-z][A-Za-z0-9\-]{1,}|[一-鿿]{2,}').allMatches(q)) {
    final w = m.group(0)!;
    if (RegExp(r'^[一-鿿]+$').hasMatch(w) && w.length > 4) {
      // 长的中文串切成两字词，提高召回
      for (var i = 0; i + 2 <= w.length; i += 2) {
        words.add(w.substring(i, i + 2));
      }
    } else {
      words.add(w);
    }
  }
  const stop = {'什么', '怎么', '哪个', '是否', '这个', '那个', '我们', '他们', '上次', '之前', '一下', '还有', '没有'};
  return words.where((w) => !stop.contains(w)).toList();
}
