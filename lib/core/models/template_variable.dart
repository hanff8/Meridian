/// 模板占位符变量。
///
/// 订阅模板里的 `{变量名}` / `{变量名|前缀}` 是 Meridian 的扩展占位符。
/// 用户可以把变量绑定到某个订阅的节点组，或替换成一段固定文本：
///   * [TemplateVariableKind.nodeGroup]：把目标订阅的节点注入合成器的
///     `groups[变量名]`，由 `{变量名}` / `{变量名|前缀}` 展开；
///   * [TemplateVariableKind.text]：把模板 JSON 字符串值里的 `{变量名}`
///     直接替换为 [textValue]（例如自定义 DNS 地址）。
///
/// 这是纯 Dart 模型，不依赖 Flutter，便于持久化与单元测试。
enum TemplateVariableKind {
  nodeGroup('nodeGroup', '订阅节点'),
  text('text', '文本值');

  const TemplateVariableKind(this.id, this.label);

  final String id;
  final String label;

  static TemplateVariableKind fromId(String? id) {
    return TemplateVariableKind.values.firstWhere(
      (item) => item.id == id,
      orElse: () => TemplateVariableKind.nodeGroup,
    );
  }
}

class TemplateVariable {
  const TemplateVariable({
    required this.key,
    this.kind = TemplateVariableKind.nodeGroup,
    this.profileId = activeProfileToken,
    this.textValue = '',
  });

  /// 绑定「当前活动订阅」的哨兵值。
  static const String activeProfileToken = '__active__';

  /// 绑定「合并全部订阅节点」的哨兵值。
  static const String allProfilesToken = '__all__';

  /// 节点组别名：`{all}` / `{default}` / `{默认}` 由合成器统一展开成节点集合。
  ///
  /// 它们可以在「占位符变量」面板里显示并绑定订阅节点（`{all}` 默认绑定
  /// 当前活动订阅），但不能当**文本**变量使用——文本替换会把模板里的节点
  /// 引用变成普通字符串，导致出站为空。
  static const Set<String> nodeGroupAliasKeys = {'all', 'default', '默认'};

  /// 变量名是否是节点组别名（大小写不敏感，允许带花括号）。
  static bool isNodeGroupAlias(String key) {
    final normalized = normalizeKey(key);
    return nodeGroupAliasKeys.contains(normalized) ||
        nodeGroupAliasKeys.contains(normalized.toLowerCase());
  }

  /// 变量名，不含花括号，例如 `机场1`、`custom_dns`。
  final String key;

  final TemplateVariableKind kind;

  /// [kind] 为 [TemplateVariableKind.nodeGroup] 时生效：
  /// 订阅 `id`、[activeProfileToken] 或 [allProfilesToken]。
  final String profileId;

  /// [kind] 为 [TemplateVariableKind.text] 时替换的字符串值。
  final String textValue;

  TemplateVariable copyWith({
    String? key,
    TemplateVariableKind? kind,
    String? profileId,
    String? textValue,
  }) {
    return TemplateVariable(
      key: key ?? this.key,
      kind: kind ?? this.kind,
      profileId: profileId ?? this.profileId,
      textValue: textValue ?? this.textValue,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'kind': kind.id,
        'profileId': profileId,
        'textValue': textValue,
      };

  factory TemplateVariable.fromJson(Map<String, dynamic> json) {
    final rawKey = (json['key'] as String?)?.trim() ?? '';
    return TemplateVariable(
      key: normalizeKey(rawKey),
      kind: TemplateVariableKind.fromId(json['kind'] as String?),
      profileId: (json['profileId'] as String?)?.trim().isNotEmpty == true
          ? (json['profileId'] as String).trim()
          : activeProfileToken,
      textValue: (json['textValue'] as String?) ?? '',
    );
  }

  /// 去掉用户误输入的花括号，保证 key 与 `{key}` 占位符一一对应。
  static String normalizeKey(String value) {
    var key = value.trim();
    if (key.startsWith('{')) key = key.substring(1);
    if (key.endsWith('}')) key = key.substring(0, key.length - 1);
    return key.trim();
  }

  /// 校验变量名是否可用于模板占位符。
  ///
  /// `all` / `default` / `默认` 现在允许作为节点组变量绑定（见
  /// [nodeGroupAliasKeys]），只是不能参与文本替换。
  static String? validateKey(String rawKey, {Iterable<String> existing = const []}) {
    final key = normalizeKey(rawKey);
    if (key.isEmpty) return '变量名不能为空';
    if (key.contains('|')) return '变量名不能包含竖线 |';
    if (key.contains('{') || key.contains('}')) return '变量名不能包含花括号';
    if (existing.contains(key)) return '变量「$key」已存在';
    return null;
  }
}
