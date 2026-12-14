import '../core/model.dart';
import '../core/notes.dart';
import '../core/util.dart';
import 'llm.dart';

const _system =
    '你是一位科研助理，帮助一位做水文气象研究的青年学者整理会议记录和科研笔记。'
    '只依据提供的材料回答，不编造材料里没有的事实；材料里没有的就说没有。用简洁的中文，条理清楚。';

/// 把记录整理成给大模型看的文字（带编号、类型、说话人、状态）。
String _boxName(Notes notes, Entry e) {
  if (e.meeting.isEmpty || e.section.isEmpty) return '';
  final m = notes.repo.meeting(e.meeting);
  final box = m?.reportBoxes.where((b) => b.id == e.section).firstOrNull;
  return box == null ? '' : '·${box.name}';
}

String formatEntries(Notes notes, List<Entry> entries, {bool includeIdeas = true, bool withIds = false}) {
  entries = notes.aiFilter(entries); // 设了“不发给 AI”的记录、人物、项目、会议一律不发
  final persons = {for (final p in notes.repo.persons()) p.id: p.name};
  final projects = {for (final p in notes.repo.projects()) p.id: p.name};
  final b = StringBuffer();
  var i = 0;
  for (final e in entries) {
    if (!includeIdeas && e.kind == Kind.idea) continue;
    i++;
    final who = e.speaker.isNotEmpty ? '${persons[e.speaker] ?? '?'}：' : '';
    final meta = <String>[
      if (e.reporter.isNotEmpty) '${persons[e.reporter] ?? '?'}汇报${_boxName(notes, e)}',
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
  ChatMsg.user(
    '${_meetingHeader(notes, m)}\n\n会议记录（按时间顺序）：\n'
    '${formatEntries(notes, entries, includeIdeas: includeIdeas)}\n'
    '请写一份会议摘要，分四部分：\n'
    '一、主要内容（3～6 条，每条一句）\n二、决定（附理由）\n三、行动项（谁、做什么、何时）\n四、尚未解决的问题\n'
    '某部分没有内容就写“无”。不要加材料里没有的内容。',
  ),
];

/// 让大模型找出“记录”里其实是决定、行动或问题的条目。返回 JSON。
List<ChatMsg> classifyPrompt(Notes notes, List<Entry> entries) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '下面是会议里快速记下的条目，方括号里是编号：\n'
    '${formatEntries(notes, entries, withIds: true)}\n'
    '请找出其中类型标错或没标的条目：决定（decision）、行动（action，要有人去做的事）、问题（question，还没答案的疑问）、'
    '想法（idea，记录者自己的想法）、普通记录（note）。只列出需要改类型的条目。\n'
    '用 JSON 回复：{"items":[{"id":"编号","kind":"decision|action|question|idea|note","reason":"一句话理由"}]}',
  ),
];

List<ChatMsg> personBriefPrompt(
  Notes notes,
  Person p, {
  required List<Entry> recent,
  required List<Entry> open,
  required List<Meeting> meetings,
}) {
  final ms = meetings.map((m) => '${fmtDate(m.startTime)} ${m.displayTitle}').join('；');
  return [
    const ChatMsg.system(_system),
    ChatMsg.user(
      '人物：${p.name}${p.subtitle.isEmpty ? '' : '（${p.subtitle}）'}\n'
      '${p.research.isEmpty ? '' : '研究方向：${p.research}\n'}${p.notes.isEmpty ? '' : '档案备注：${p.notes}\n'}'
      '最近一起开过的会：${ms.isEmpty ? '无' : ms}\n\n'
      '与此人有关的最近记录：\n${formatEntries(notes, recent)}\n'
      '还没解决的问题和行动：\n${formatEntries(notes, open)}\n'
      '我马上要和此人见面。请写一份会前简报：1）上次谈了什么；2）已经决定了什么；3）还有什么没解决（问题、欠对方或对方欠我的事）；'
      '4）建议这次聊的 3 件事。每部分简短。',
    ),
  ];
}

List<ChatMsg> projectDigestPrompt(Notes notes, Project p, List<Entry> entries) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '项目：${notes.repo.projectPath(p.id)}\n${p.description.isEmpty ? '' : '简介：${p.description}\n'}\n'
    '相关记录（新的在前）：\n${formatEntries(notes, entries)}\n'
    '请写一份项目进展摘要：1）目前进展；2）关键决定及理由；3）未解决的问题；4）待办行动及负责人；5）下一步建议。',
  ),
];

/// 收件箱整理建议。返回 JSON。
List<ChatMsg> triagePrompt(Notes notes, List<Entry> entries) {
  final persons = notes.repo.persons(includeArchived: false).map((p) => p.name).join('、');
  final projects = notes.repo.projects(includeArchived: false).map((p) => p.name).join('、');
  return [
    const ChatMsg.system(_system),
    ChatMsg.user(
      '已有人物：${persons.isEmpty ? '无' : persons}\n已有项目：${projects.isEmpty ? '无' : projects}\n\n'
      '收件箱里待整理的随手记：\n${formatEntries(notes, entries, withIds: true)}\n'
      '请为每条建议：类型（note/idea/question/decision/action）、相关人物和项目（只能从上面已有的名字里选，没有就留空）。\n'
      '用 JSON 回复：{"items":[{"id":"编号","kind":"…","persons":["人名"],"projects":["项目名"]}]}',
    ),
  ];
}

/// 把待问的问题改写成得体的英文问法（和外国导师、合作者交流时用）。
List<ChatMsg> englishPrompt(String question, {String toWhom = '', String context = ''}) => [
  const ChatMsg.system(
    'You help a Chinese hydrometeorology researcher ask questions in English at meetings with '
    'international supervisors and collaborators. Keep the scientific meaning exact.',
  ),
  ChatMsg.user(
    '问题（中文或中英混合）：$question\n${toWhom.isEmpty ? '' : '对象：$toWhom\n'}${context.isEmpty ? '' : '背景：$context\n'}'
    '请给出：\n1. 正式一点的英文问法（会议上直接说）\n2. 口语一点的问法（一对一聊天）\n'
    '3. 可能听到的回答里的关键词（英文 + 中文）\n4. 一句追问\n每句都简短、好开口。',
  ),
];

/// 对外纪要（只用选中的条目）。
List<ChatMsg> minutesPrompt(Notes notes, Meeting m, List<Entry> entries, {bool english = false}) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '${_meetingHeader(notes, m)}\n\n可对外分享的条目：\n${formatEntries(notes, entries, includeIdeas: false)}\n'
    '请据此写一份正式的会议纪要${english ? '（英文）' : ''}：会议信息、讨论要点、决定、行动项（负责人、截止日期）。'
    '只用上面的条目，不加入其他内容，不出现“我的想法”。',
  ),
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
    ChatMsg.user(
      '我的笔记里相关的记录：\n$b\n问题：$question\n'
      '请根据这些记录回答，并在每个结论后用【】注明出自哪次会议或随手记。记录里没有答案就直说。',
    ),
  ];
}

List<ChatMsg> weeklyPrompt(Notes notes, List<Entry> entries, List<Meeting> meetings) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '这一周的会议：${meetings.map((m) => '${fmtDate(m.startTime)} ${m.displayTitle}').join('；')}\n\n'
    '这一周的记录：\n${formatEntries(notes, entries)}\n'
    '请写一份周回顾：1）本周完成和推进的事；2）作出的决定；3）新冒出来的想法；4）还挂着的问题和行动；5）下周最该做的 3 件事。',
  ),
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

String _today(DateTime now) => '${fmtDate(now)}（周${weekdays[now.weekday - 1]}）';

const _itemSchema =
    '{"items":[{"kind":"note|idea|question|decision|action|milestone","body":"内容（保持原意，简洁）",'
    '"speaker":"谁说的（人名，没有就空）","owner":"负责人（行动才填）","due":"截止日 yyyy-MM-dd（没有就空）","rationale":"理由（决定才填）"}]}';

/// 从一段文字（聊天记录、邮件、会议软件的纪要、录音转写）里提取记录。返回 JSON。
List<ChatMsg> extractPrompt(Notes notes, String text, {String source = '文字', DateTime? now}) {
  final persons = notes.repo.persons(includeArchived: false).map((p) => p.name).join('、');
  final t = now ?? DateTime.now();
  return [
    const ChatMsg.system(_system),
    ChatMsg.user(
      '今天是 ${_today(t)}。已有人物：${persons.isEmpty ? '无' : persons}\n\n'
      '下面是一段$source：\n"""\n${text.length > 24000 ? text.substring(0, 24000) : text}\n"""\n\n'
      '请从中整理出值得记下的条目，按出现顺序：决定（decision，附理由）、行动（action，谁做、何时，把“周五前”之类换算成日期）、'
      '问题（question，还没答案的）、成果（milestone，投稿、录用、获批、答辩等）、我自己的想法（idea）、其他要点（note）。'
      '人名尽量用已有人物的写法。不要编造原文没有的内容，寒暄和重复的话不要。\n用 JSON 回复：$_itemSchema',
    ),
  ];
}

/// 看图：白板、幻灯片、手写笔记、截图 → 文字和条目。返回 JSON。
String visionPrompt({DateTime? now}) =>
    '今天是 ${_today(now ?? DateTime.now())}。这是一位水文气象研究者在会议或日常中拍的照片'
    '（白板、幻灯片、手写笔记、论文图表或聊天截图）。请：\n'
    '1. 把图里的文字完整、准确地转写出来（公式用 LaTeX，表格用 Markdown 表格）；\n'
    '2. 用一句话概括这张图讲什么；\n'
    '3. 如果里面有决定、待办、问题等，整理成条目。\n'
    '用 JSON 回复：{"title":"一句话概括","text":"完整转写",${_itemSchema.substring(1, _itemSchema.length - 1)}}';

/// 翻译一条记录（中英互译）。
List<ChatMsg> translatePrompt(String text, {required bool toEnglish}) => [
  const ChatMsg.system(
    'You are a careful translator for a hydrometeorology researcher. Keep technical terms precise; '
    'keep names, numbers and units unchanged.',
  ),
  ChatMsg.user(toEnglish ? '把下面这段翻译成自然、专业的英文，只输出译文：\n$text' : '把下面这段翻译成简洁的中文，专业术语后面括号保留英文原词，只输出译文：\n$text'),
];

/// 催办、跟进：替我写一条礼貌的消息，问问别人答应的事进展如何。
List<ChatMsg> followUpPrompt(Notes notes, String toWhom, List<Entry> items, {bool english = false}) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '对方：$toWhom\n对方答应过、还没完成的事：\n${formatEntries(notes, items, includeIdeas: false)}\n'
    '请帮我写一条${english ? '英文邮件' : '微信消息'}跟进这些事：语气礼貌、不施压，先简短问候，'
    '逐条说明事项${english ? '' : '（可以合并成一两句）'}，问问进展或预计时间，必要时表示可以帮忙。${english ? '附上邮件主题。' : '不超过 120 字。'}',
  ),
];

/// 会后邮件：发给参会人的纪要邮件。
List<ChatMsg> minutesEmailPrompt(Notes notes, Meeting m, List<Entry> entries, {bool english = false}) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '${_meetingHeader(notes, m)}\n\n可对外分享的条目：\n${formatEntries(notes, entries, includeIdeas: false)}\n'
    '请写一封发给参会人的会后邮件${english ? '（英文，学术场合的正式语气）' : ''}：主题、简短开头、讨论要点、决定、'
    '行动项（负责人和截止日期）、结尾。只用上面的条目，不加入其他内容。',
  ),
];

/// 会前英语准备：议程问题的英文问法、关键词、可能听到的回答。
List<ChatMsg> englishPrepPrompt(Notes notes, Meeting m, List<Entry> agenda, {List<Entry> recent = const []}) => [
  const ChatMsg.system(
    'You coach a Chinese hydrometeorology PhD/postdoc whose spoken English is not yet fluent '
    'to prepare for meetings with international supervisors and collaborators. Keep sentences short and easy to say.',
  ),
  ChatMsg.user(
    '${_meetingHeader(notes, m)}\n\n要问或要谈的事：\n${formatEntries(notes, agenda, includeIdeas: false)}\n'
    '${recent.isEmpty ? '' : '最近的相关记录（背景）：\n${formatEntries(notes, recent)}\n'}'
    '请帮我准备这次会议的英语：\n1. 开场一两句（寒暄、说明今天想谈什么）\n'
    '2. 每个议题：一句简短的英文说法 + 一个追问；需要汇报进展的，给 2～3 句汇报句型\n'
    '3. 可能听到的回答里的关键词（英文 + 中文）\n4. 听不懂时礼貌请对方重复或解释的说法\n5. 结尾确认下一步的说法',
  ),
];

/// 汇报提纲：见导师（或合作者）前，把上次以来完成的、正在做的、要请教的整理出来。
List<ChatMsg> progressOutlinePrompt(
  Notes notes,
  String toWhom, {
  required List<Entry> done,
  required List<Entry> open,
  required List<Entry> recent,
  bool english = false,
}) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '汇报对象：$toWhom\n\n上次见面以来完成的事：\n${formatEntries(notes, done)}\n'
    '还没完成的行动和待问的问题：\n${formatEntries(notes, open)}\n最近的记录（含想法）：\n${formatEntries(notes, recent)}\n'
    '请写一份见面时用的汇报提纲${english ? '（英文）' : ''}：1）进展（每条一句，先说结论）；2）遇到的问题和我的初步想法；'
    '3）需要对方决定或帮助的事；4）下一步计划。简短，能直接照着讲。',
  ),
];

/// 年度总结、阶段总结、基金进展报告等：用汇总好的素材起草。
const reportStyles = <String, String>{
  '年度总结': '中文年度工作总结：开头概述，然后按“主要进展与成果、重要决定、合作交流、存在的问题、下一年计划”组织',
  '阶段总结': '中文阶段总结（例如博士阶段或博后阶段结束时）：回顾这一阶段的主线、关键转折和决定、成果、经验教训、带到下一阶段的事',
  '基金进展报告': '基金项目进展报告：研究工作进展、取得的阶段性成果、存在的问题与调整、下一步工作计划；语言正式、具体',
  '导师汇报': '给导师的简短汇报：这段时间做了什么、结果如何、遇到什么问题、需要导师决定什么、下一步',
  '年度考核述职':
      '中文年度考核述职材料（研究所、高校的年度考核表）：本年度主要工作、科研产出（论文、项目、成果节点）、指导学生、'
      '合作与学术服务、存在的不足、下一年工作打算；条目清楚，便于直接填表',
  '课题组周报': '课题组周报：每人一两句进展（按人列出）、本周关键决定、待解决的问题和需要谁帮忙、下周安排；简洁，适合发到群里',
  '学生评价素材':
      '对某位学生的客观评价素材（用于中期考核意见、推荐信、评奖）：研究主线和进展、能力表现（独立性、执行力、表达、合作）、'
      '具体事例（引用素材里的事）、可以改进的地方；只写素材支持的内容',
  'English progress report':
      'An English annual progress report for a postdoc/PhD review: summary, achievements, key decisions, '
      'collaborations, challenges, plans for next year. Formal but plain English.',
  'Research statement draft':
      'Material for an English research statement (postdoc or faculty applications): the research questions pursued, '
      'key results and methods, how the work fits together, and a forward-looking research plan grounded in the notes. '
      'Plain, confident academic English.',
};

List<ChatMsg> reportPrompt(String material, String style) => [
  const ChatMsg.system(_system),
  ChatMsg.user(
    '下面是从我的会议笔记里自动汇总的素材：\n\n$material\n\n'
    '请据此起草：${reportStyles[style] ?? style}。只用素材里有的事实，数字照抄素材；素材不足的部分用【待补充】标出。',
  ),
];

/// 审稿意见太乱、规则拆不好时，让大模型拆成一条条。返回 JSON。
List<ChatMsg> reviewSplitPrompt(String text) => [
  const ChatMsg.system(
    'You split peer-review reports into individual comments for a point-by-point response letter. '
    'Copy the reviewers\' wording exactly; never summarise, merge or invent comments.',
  ),
  ChatMsg.user(
    '下面是一篇稿件收到的审稿意见（可能包含编辑的信、多位审稿人、Major/Minor 分组）：\n"""\n'
    '${text.length > 30000 ? text.substring(0, 30000) : text}\n"""\n\n'
    '请按原文顺序拆成需要逐条回复的意见：每条一个要点，原文照抄（去掉开头的编号），称呼、落款和客套话不要。'
    'reviewer 写 Editor、Reviewer 1、Reviewer 2 这样的名字（中文审稿意见写 编辑、审稿人1），group 写审稿人自己的分组名（没有就空）。\n'
    '用 JSON 回复：{"items":[{"reviewer":"Reviewer 1","group":"Major comments","text":"意见原文"}]}',
  ),
];

/// 起草一条审稿意见的回复：依据我写的要点、已做的修改、这篇论文的决定（附理由）和相关讨论。
List<ChatMsg> rebuttalPrompt(
  Notes notes, {
  required String paper,
  required String comment,
  String reviewer = '',
  String draft = '',
  String changes = '',
  List<Entry> decisions = const [],
  List<Entry> related = const [],
  bool english = true,
}) => [
  const ChatMsg.system(
    'You help a hydrometeorology researcher answer peer-review comments point by point. '
    'Be polite, specific and concise: acknowledge the point in one sentence, answer the scientific question directly, '
    'then state what was changed in the manuscript. Use only facts from the material provided; never invent analyses, '
    'results, references or line numbers. Mark anything the author still has to fill in with 【待补充】.',
  ),
  ChatMsg.user(
    '论文：$paper\n${reviewer.isEmpty ? '' : '审稿人：$reviewer\n'}\n审稿意见：\n"""\n$comment\n"""\n\n'
    '${draft.trim().isEmpty ? '' : '我想回复的要点（可能是中文、不完整）：\n${draft.trim()}\n\n'}'
    '${changes.trim().isEmpty ? '' : '稿件里已经做的修改：\n${changes.trim()}\n\n'}'
    '${decisions.isEmpty ? '' : '这篇论文作过的决定和理由（可以作为回复依据）：\n${formatEntries(notes, decisions)}\n'}'
    '${related.isEmpty ? '' : '相关的讨论记录：\n${formatEntries(notes, related)}\n'}'
    '请起草对这条意见的回复（${english ? '英文，学术回复信的语气' : '中文，正式、客气'}）：先一句致谢或回应，再正面回答，'
    '最后说明稿件里的具体修改，修改位置不清楚的用【待补充】标出。只输出回复正文，不要标题和称呼。',
  ),
];
