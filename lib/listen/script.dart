/// 旁白（兜底角色）的固定 id。旁白始终存在、不可删除，但名字可由用户改。
const String narratorId = 'narrator';

enum RoleGender { unknown, male, female }

/// 用户自己创建的角色（旁白也是其中一个，只是 id 固定且不可删）。
class ListenRole {
  const ListenRole({
    required this.id,
    required this.name,
    this.gender = RoleGender.unknown,
    this.order = 0,
  });

  factory ListenRole.narrator({String name = '旁白'}) =>
      ListenRole(id: narratorId, name: name, order: 0);

  final String id;
  final String name;
  final RoleGender gender;

  /// 在角色列表里的顺序（0 起），用于稳定配色；旁白为 0。
  final int order;

  ListenRole copyWith({String? name, RoleGender? gender, int? order}) =>
      ListenRole(
        id: id,
        name: name ?? this.name,
        gender: gender ?? this.gender,
        order: order ?? this.order,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'gender': gender.name,
        'order': order,
      };

  static ListenRole? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    final g = raw['gender'];
    return ListenRole(
      id: id,
      name: name,
      gender: switch (g) {
        'male' => RoleGender.male,
        'female' => RoleGender.female,
        _ => RoleGender.unknown,
      },
      order: raw['order'] is num ? (raw['order'] as num).toInt() : 0,
    );
  }
}

/// 用户定义的一条特征匹配规则：
/// - 成对符号（[right] 非空）：左右符号包住的话归 [roleId]，如 `（`…`）`；
/// - 开头字样（[right] 为空）：以 [left] 开头的话归 [roleId]，如 `系统：`。
///
/// 列表顺序即优先级（同分排前面的先生效）；内层嵌套括号优先于外层括号。
class FeatureRule {
  const FeatureRule({
    required this.id,
    required this.left,
    this.right = '',
    required this.roleId,
    this.enabled = true,
  });

  final String id;
  final String left;
  final String right;
  final String roleId;
  final bool enabled;

  bool get isPrefix => right.isEmpty;

  FeatureRule copyWith({
    String? left,
    String? right,
    String? roleId,
    bool? enabled,
  }) =>
      FeatureRule(
        id: id,
        left: left ?? this.left,
        right: right ?? this.right,
        roleId: roleId ?? this.roleId,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'left': left,
        'right': right,
        'role': roleId,
        'enabled': enabled,
      };

  static FeatureRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final left = raw['left'];
    final role = raw['role'];
    if (id is! String || left is! String || left.isEmpty || role is! String) {
      return null;
    }
    return FeatureRule(
      id: id,
      left: left,
      right: raw['right'] is String ? raw['right'] as String : '',
      roleId: role,
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : true,
    );
  }
}

/// 配音稿里的一句。说话人由特征规则算出，也可被逐句 override 覆盖。
class ScriptSegment {
  const ScriptSegment({
    required this.chapter,
    required this.start,
    required this.end,
    required this.text,
    required this.rawText,
    required this.speakerId,
    this.enclosingLeft = '',
    this.enclosingRight = '',
    this.matchedRuleId,
  });

  final int chapter;

  /// 本句在章节正文里的起止偏移（UTF-16，与阅读进度同一套坐标；不受规则修改影响）。
  final int start;
  final int end;

  /// 剥掉外层符号、可直接送 TTS 的朗读文本（保留 `。！？` 句末标点）。
  final String text;

  /// 原文切片（trim 后，保留本句上的括号/引号），供界面展示和提取特征。
  final String rawText;

  /// 特征规则算出的基础角色 id（没命中规则为 [narratorId]）。
  final String speakerId;

  /// 本句外层包着的括号对（含多句共用一对括号时后续句的外层括号），用于展示。
  final String enclosingLeft;
  final String enclosingRight;

  /// 命中的特征规则 id；null 表示兜底旁白。
  final String? matchedRuleId;

  bool get dialogue => speakerId != narratorId;

  /// 进度 / 逐句改人用的稳定 key（分句只跟原文走，不随规则变化）。
  String get key => '$chapter:$start';

  String get spokenText => text.trim();

  /// 界面显示文本：有外层括号时补全成对括号展示，方便用户一眼看出特征。
  String get displayText {
    if (enclosingLeft.isNotEmpty &&
        enclosingRight.isNotEmpty &&
        !text.startsWith(enclosingLeft)) {
      return '$enclosingLeft$text$enclosingRight';
    }
    return text;
  }

  @override
  String toString() => 'ScriptSegment($chapter@$start, $speakerId "$text")';
}

class ScriptChapter {
  const ScriptChapter({required this.index, required this.segments});
  final int index;
  final List<ScriptSegment> segments;
}

/// 配音稿。`roles` 只放用户自建的非旁白角色；旁白用 [narratorId] 固定表示。
class ScriptBook {
  const ScriptBook({
    required this.chapters,
    required this.roles,
    required this.dialogueCount,
    required this.segmentCount,
  });

  final List<ScriptChapter> chapters;
  final List<ListenRole> roles;
  final int dialogueCount;
  final int segmentCount;

  bool get supportsCast => roles.isNotEmpty;

  ListenRole? roleById(String id) {
    for (final r in roles) {
      if (r.id == id) return r;
    }
    return null;
  }

  ScriptChapter? chapterAt(int index) =>
      index >= 0 && index < chapters.length ? chapters[index] : null;
}
