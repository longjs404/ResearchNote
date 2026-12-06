import 'model.dart';

/// 内置的会议类型（可在设置里增删，存为同步设置 `meeting_types`）。
const builtinMeetingTypes = ['组会', '项目会', '一对一', '学生指导', '学术会议', '专家交流', '讲座研讨', '合作洽谈', '其他'];

/// 内置的人物角色（可在设置里增删，存为同步设置 `person_roles`）。
const builtinPersonRoles = ['导师', '合作者', '同事', '课题组成员', '学生', '专家', '行政', '其他'];

/// 内置模板：每种会议建议的主题框。
final builtinTemplates = <Template>[
  _t('builtin:group', '组会', '组会', ['进展汇报', '问题讨论', '导师意见', '下周计划']),
  _t('builtin:project', '项目会', '项目会', ['项目进度', '技术问题', '分工与资源', '时间节点']),
  _t('builtin:one', '一对一', '一对一', ['近况与进展', '我的问题', '对方建议', '下次跟进']),
  _t('builtin:student', '学生指导', '学生指导', ['上次任务完成情况', '本次进展', '遇到的困难', '指导意见', '下次任务']),
  _t('builtin:conf', '学术会议报告', '学术会议', ['报告信息', '核心观点', '方法与数据', '对我的启发', '想联系的人']),
  _t('builtin:expert', '专家交流', '专家交流', ['背景', '关键建议', '推荐资源', '合作可能', '后续联系']),
  _t('builtin:seminar', '讲座研讨', '讲座研讨', ['主题', '要点', '疑问', '可借鉴']),
  _t('builtin:collab', '合作洽谈', '合作洽谈', ['合作目标', '分工', '数据共享', '论文署名', '时间表']),
  _t('builtin:blank', '空白（不分主题框）', '其他', []),
];

Template _t(String id, String name, String mtype, List<String> sections) =>
    Template({'id': id, 'name': name, 'mtype': mtype, 'sections': sections, 'sort': 0});

/// 某种会议类型默认用哪个模板。
Template defaultTemplateFor(String mtype, List<Template> all) =>
    all.firstWhere((t) => t.mtype == mtype, orElse: () => builtinTemplates.last);
