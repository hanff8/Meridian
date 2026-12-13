import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/config/config_document.dart';
import '../../core/config/route_editor.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'meridian_dialog.dart';
import 'rule_set_picker.dart';

/// 路由编辑面板：编辑一份 sing-box 配置中的策略组与路由规则。
///
/// 配置文本由调用方通过 [controller] 提供，通常是
/// `AppController.templateConfig.controller`——即「模板与部署」生成的同一份
/// 配置草稿，因此在这里的修改会直接反映到部署页。
class RouteConfigEditor extends StatefulWidget {
  const RouteConfigEditor({super.key, required this.controller});

  final TextEditingController controller;

  @override
  State<RouteConfigEditor> createState() => _RouteConfigEditorState();
}

class _RouteConfigEditorState extends State<RouteConfigEditor> {
  Map<String, dynamic>? _config;
  String? _parseError;
  Timer? _parseDebounce;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromController);
    // 首次进入必须立即解析，否则页面会先闪一下「暂无可编辑的配置」。
    _parseNow();
  }

  @override
  void didUpdateWidget(covariant RouteConfigEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncFromController);
      widget.controller.addListener(_syncFromController);
      _parseNow();
    }
  }

  @override
  void dispose() {
    _parseDebounce?.cancel();
    widget.controller.removeListener(_syncFromController);
    super.dispose();
  }

  /// 编辑器每次按键都会改 TextEditingController；逐键 jsonDecode 大配置会
  /// 卡输入。100ms 内的连续输入合并成一次解析。
  void _syncFromController() {
    _parseDebounce?.cancel();
    _parseDebounce = Timer(const Duration(milliseconds: 100), _parseNow);
  }

  void _parseNow() {
    final text = widget.controller.text.trim();
    Map<String, dynamic>? parsed;
    String? error;
    if (text.isNotEmpty) {
      try {
        parsed = ConfigDocument.parse(text).root;
      } catch (_) {
        error = 'JSON 解析失败';
      }
    }
    if (mounted) {
      setState(() {
        _config = parsed;
        _parseError = error;
      });
    }
  }

  void _apply(
    Map<String, dynamic> Function(Map<String, dynamic> config) mutate, {
    String message = '路由已更新',
  }) {
    final config = _config;
    if (config == null) return;
    try {
      final next = mutate(config);
      widget.controller.text = encodeConfig(next);
      setState(() {
        _config = next;
        _parseError = null;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1400),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('操作失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final config = _config;
    if (config == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.alt_route_outlined, size: 40, color: mc.inkMuted),
              const SizedBox(height: 12),
              Text(
                _parseError ?? '暂无可编辑的配置',
                style: TextStyle(fontSize: 13, color: mc.inkSecondary),
              ),
              const SizedBox(height: 6),
              Text(
                _parseError == null
                    ? '请先在「模板与部署」页生成配置，再回到这里编辑策略组与路由规则'
                    : '请回到「模板与部署」页修正配置 JSON 后重试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              ),
            ],
          ),
        ),
      );
    }

    final groups = readStrategyGroups(config);
    final rules = readRules(config);

    return ListView(
      padding: MeridianTheme.pagePadding(context),
      children: [
        _EditorCard(
          title: '策略组',
          description: 'selector / urltest 出站组；可编辑 tag、成员与类型。',
          action: _SmallActionButton(
            label: '新增策略组',
            icon: Icons.add_circle_outline,
            onPressed: () => _showGroupDialog(context, null),
          ),
          children: [
            if (groups.isEmpty)
              _muted('暂无策略组，点击下方按钮新增。')
            else
              for (var i = 0; i < groups.length; i++)
                _buildGroupCard(context, groups[i], i),
          ],
        ),
        const SizedBox(height: 12),
        _EditorCard(
          title: '路由规则',
          description: '按顺序匹配；越靠前越优先，可上移/下移调整顺序。',
          action: _SmallActionButton(
            label: '新增规则',
            icon: Icons.add_circle_outline,
            onPressed: () => _showRuleDialog(context, null, -1),
          ),
          children: [
            if (rules.isEmpty)
              _muted('暂无路由规则，点击下方按钮新增。')
            else
              for (var i = 0; i < rules.length; i++)
                _buildRuleCard(context, rules[i], i, rules.length),
          ],
        ),
      ],
    );
  }

  Widget _muted(String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 11.5, color: context.mc.inkMuted),
    );
  }

  Widget _buildGroupCard(BuildContext context, StrategyGroup group, int index) {
    final mc = context.mc;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                group.type == 'urltest'
                    ? Icons.speed_outlined
                    : Icons.call_split_outlined,
                size: 15,
                color: mc.accent,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  group.tag.isEmpty ? '（无 tag）' : group.tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 12.5,
                    weight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _EditorChip(label: group.type, tone: mc.accent),
              const Spacer(),
              _EditorIconButton(
                icon: Icons.edit_outlined,
                tooltip: '编辑策略组',
                onPressed: () => _showGroupDialog(context, group),
              ),
              _EditorIconButton(
                icon: Icons.delete_outline,
                tooltip: '删除策略组',
                onPressed: () => _apply(
                  (c) => removeStrategyGroup(c, index),
                  message: '已删除策略组',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('成员', style: TextStyle(fontSize: 11.5, color: mc.inkSecondary)),
          const SizedBox(height: 4),
          group.members.isEmpty
              ? _muted('（无成员）')
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final m in group.members)
                      _EditorChip(label: m, tone: mc.inkSecondary),
                  ],
                ),
        ],
      ),
    );
  }

  Widget _buildRuleCard(
    BuildContext context,
    Map<String, dynamic> rule,
    int index,
    int total,
  ) {
    final mc = context.mc;
    final conditions = ruleMatchConditions(rule);
    final outbound = ruleOutbound(rule);
    final isAction = rule['action'] != null && outbound == null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 26,
            child: Text(
              (index + 1).toString(),
              style: MeridianTheme.tabular(size: 12, color: mc.inkMuted),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (conditions.isEmpty)
                  _muted('动作步骤')
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final entry in conditions.entries)
                        _EditorChip(
                          label: _formatCondition(entry.key, entry.value),
                          tone: mc.inkSecondary,
                        ),
                    ],
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.arrow_forward, size: 13, color: mc.inkMuted),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        isAction
                            ? '动作：${rule['action']}'
                            : '目标：${outbound ?? '（未设置）'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.mono(
                          size: 11.5,
                          color: isAction ? mc.inkMuted : mc.inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          _EditorIconButton(
            icon: Icons.arrow_upward,
            tooltip: '上移',
            onPressed: index == 0
                ? null
                : () => _apply((c) => moveRuleUp(c, index)),
          ),
          _EditorIconButton(
            icon: Icons.arrow_downward,
            tooltip: '下移',
            onPressed: index >= total - 1
                ? null
                : () => _apply((c) => moveRuleDown(c, index)),
          ),
          _EditorIconButton(
            icon: Icons.edit_outlined,
            tooltip: '编辑规则',
            onPressed: () => _showRuleDialog(context, rule, index),
          ),
          _EditorIconButton(
            icon: Icons.delete_outline,
            tooltip: '删除规则',
            onPressed: () =>
                _apply((c) => removeRule(c, index), message: '已删除规则'),
          ),
        ],
      ),
    );
  }

  String _formatCondition(String key, dynamic value) {
    final text = value is List ? value.join(', ') : value.toString();
    return '$key: $text';
  }

  Future<void> _showGroupDialog(
    BuildContext context,
    StrategyGroup? group,
  ) async {
    final config = _config;
    if (config == null) return;
    final tags = outboundTags(config);
    final result = await showDialog<_GroupDraft>(
      context: context,
      builder: (_) => _GroupDialog(tags: tags, group: group),
    );
    if (result == null) return;
    if (group == null) {
      _apply(
        (c) => addStrategyGroup(
          c,
          tag: result.tag,
          type: result.type,
          members: result.members,
        ),
        message: '已新增策略组',
      );
    } else {
      _apply(
        (c) => updateStrategyGroup(
          c,
          group.index,
          tag: result.tag,
          type: result.type,
          members: result.members,
        ),
        message: '已更新策略组',
      );
    }
  }

  Future<void> _showRuleDialog(
    BuildContext context,
    Map<String, dynamic>? rule,
    int index,
  ) async {
    final config = _config;
    if (config == null) return;
    final tags = outboundTags(config);
    final ruleSetTags = _draftRuleSetTags(config);
    final complex =
        rule != null &&
        (rule['type'] == 'logical' ||
            rule.keys.where(addableMatchKeys.contains).length != 1 ||
            (rule.containsKey('action') &&
                !_RuleDialogState._actions.contains(rule['action'])) ||
            (rule.containsKey('outbound') &&
                !tags.contains(rule['outbound'])) ||
            rule.values.any(
              (value) =>
                  value is Map ||
                  value is String && value.contains(',') ||
                  value is List &&
                      value.any(
                        (item) => item is Map || item.toString().contains(','),
                      ),
            ) ||
            (rule['action'] == 'bypass' && !rule.containsKey('outbound')));
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => complex
          ? _RawRuleDialog(rule: rule)
          : _RuleDialog(tags: tags, ruleSetTags: ruleSetTags, rule: rule),
    );
    if (result == null) return;
    if (index < 0) {
      _apply((c) => addRule(c, result), message: '已新增规则');
    } else {
      _apply((c) => updateRule(c, index, result), message: '已更新规则');
    }
  }

  List<String> _draftRuleSetTags(Map<String, dynamic> config) {
    final route = config['route'];
    if (route is! Map) return const [];
    final sets = route['rule_set'];
    if (sets is! List) return const [];
    final tags = <String>[];
    final seen = <String>{};
    for (final raw in sets.whereType<Map>()) {
      final tag = (raw['tag'] as String?)?.trim() ?? '';
      if (tag.isNotEmpty && seen.add(tag)) tags.add(tag);
    }
    return tags;
  }
}

class _EditorCard extends StatelessWidget {
  const _EditorCard({
    required this.title,
    required this.description,
    required this.children,
    this.action,
  });

  final String title;
  final String description;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                    ),
                  ],
                ),
              ),
              if (action != null) ...[const SizedBox(width: 12), action!],
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _SmallActionButton extends StatelessWidget {
  const _SmallActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
  }
}

class _EditorChip extends StatelessWidget {
  const _EditorChip({required this.label, required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: mc.border),
      ),
      child: Text(label, style: MeridianTheme.mono(size: 11, color: tone)),
    );
  }
}

class _EditorIconButton extends StatefulWidget {
  const _EditorIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  State<_EditorIconButton> createState() => _EditorIconButtonState();
}

class _EditorIconButtonState extends State<_EditorIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    final color = enabled
        ? (_hovered ? mc.inkPrimary : mc.inkSecondary)
        : mc.inkMuted.withValues(alpha: 0.4);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: enabled && _hovered
                  ? mc.inkSecondary.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 18, color: color),
          ),
        ),
      ),
    );
  }
}

class _GroupDraft {
  const _GroupDraft({
    required this.tag,
    required this.type,
    required this.members,
  });

  final String tag;
  final String type;
  final List<String> members;
}

/// 策略组新增/编辑对话框。
class _GroupDialog extends StatefulWidget {
  const _GroupDialog({required this.tags, this.group});

  final List<String> tags;
  final StrategyGroup? group;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late final TextEditingController _tagController = TextEditingController(
    text: widget.group?.tag ?? '',
  );
  late String _type = widget.group?.type ?? 'selector';
  late final Set<String> _selectedMembers =
      (widget.group?.members ?? const <String>[]).toSet();

  @override
  void dispose() {
    _tagController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.group == null ? '新增策略组' : '编辑策略组',
      icon: Icons.call_split_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _EditorField(
            controller: _tagController,
            label: '策略组 tag',
            helperText: '例如 proxy / auto',
          ),
          const SizedBox(height: 12),
          Text(
            '类型',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'selector', label: Text('selector')),
              ButtonSegment(value: 'urltest', label: Text('urltest')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 14),
          Text(
            '成员（从现有 outbound tag 选择）',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in widget.tags)
                FilterChip(
                  label: Text(tag),
                  selected: _selectedMembers.contains(tag),
                  onSelected: (sel) {
                    setState(() {
                      if (sel) {
                        _selectedMembers.add(tag);
                      } else {
                        _selectedMembers.remove(tag);
                      }
                    });
                  },
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final tag = _tagController.text.trim();
            if (tag.isEmpty) return;
            Navigator.of(context).pop(
              _GroupDraft(
                tag: tag,
                type: _type,
                members: _selectedMembers.toList(),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 路由规则新增/编辑对话框。
/// 对无法用单个匹配条件表示的规则，保留整个对象和动作参数。
class _RawRuleDialog extends StatefulWidget {
  const _RawRuleDialog({required this.rule});
  final Map<String, dynamic> rule;
  @override
  State<_RawRuleDialog> createState() => _RawRuleDialogState();
}

class _RawRuleDialogState extends State<_RawRuleDialog> {
  late String _value = ConfigDocument.encoder.convert(widget.rule);
  String? _error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('编辑完整路由规则'),
    scrollable: true,
    content: SizedBox(
      width: 520,
      child: TextFormField(
        initialValue: _value,
        onChanged: (value) => _value = value,
        minLines: 5,
        maxLines: 18,
        decoration: InputDecoration(errorText: _error),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          try {
            final rule = ConfigDocument.parse(_value).root;
            if (rule.isEmpty) throw const FormatException('规则不能为空');
            Navigator.pop(context, rule);
          } on FormatException catch (e) {
            setState(() => _error = e.message);
          }
        },
        child: const Text('保存'),
      ),
    ],
  );
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.tags,
    this.ruleSetTags = const [],
    this.rule,
  });

  final List<String> tags;
  final List<String> ruleSetTags;
  final Map<String, dynamic>? rule;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late String _matchKey;
  late final TextEditingController _valueController;
  List<String> _selectedRuleSets = [];
  String? _outbound;

  /// 官方英文动作；`route` 用 outbound 表达，其余写入 `action`。
  static const List<String> _actions = [
    'route',
    'route-options',
    'bypass',
    'reject',
    'hijack-dns',
    'sniff',
    'resolve',
  ];
  late String _action;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final conditions = rule == null
        ? <String, dynamic>{}
        : ruleMatchConditions(rule);
    final existingKey = conditions.keys
        .where(addableMatchKeys.contains)
        .firstOrNull;
    _matchKey = existingKey ?? addableMatchKeys.first;
    final existingValue = conditions[existingKey];
    if (_matchKey == 'rule_set') {
      _selectedRuleSets = existingValue is List
          ? existingValue
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : existingValue is String && existingValue.trim().isNotEmpty
          ? [existingValue.trim()]
          : [];
    }
    _valueController = TextEditingController(
      text: existingValue == null
          ? ''
          : (existingValue is List
                ? existingValue.join(', ')
                : existingValue.toString()),
    );
    final ob = rule == null ? null : ruleOutbound(rule);
    _outbound = ob ?? (widget.tags.isNotEmpty ? widget.tags.first : null);
    final rawAction = rule?['action'];
    _action = rawAction is String && _actions.contains(rawAction)
        ? rawAction
        : 'route';
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  List<String> _splitValues() {
    if (_matchKey == 'rule_set') return List<String>.from(_selectedRuleSets);
    return _valueController.text
        .split(RegExp(r'[,\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.rule == null ? '新增路由规则' : '编辑路由规则',
      icon: Icons.alt_route_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '动作 action',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _action,
            items: [
              for (final action in _actions)
                DropdownMenuItem(value: action, child: Text(action)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _action = v);
            },
          ),
          const SizedBox(height: 12),
          Text(
            '匹配类型',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _matchKey,
            items: [
              for (final key in addableMatchKeys)
                DropdownMenuItem(value: key, child: Text(key)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _matchKey = v);
            },
          ),
          const SizedBox(height: 12),
          if (_matchKey == 'rule_set') ...[
            Text(
              '规则集 (rule_set)',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            MultiRuleSetDropdown(
              availableTags: widget.ruleSetTags,
              selectedTags: _selectedRuleSets,
              emptyHint: '当前配置草稿暂无 route.rule_set 定义',
              onChanged: (next) => setState(() => _selectedRuleSets = next),
            ),
          ] else
            _EditorField(
              controller: _valueController,
              label: '匹配值（多个用逗号分隔）',
              helperText: '可留空表示仅指定目标',
            ),
          const SizedBox(height: 12),
          Text(
            '目标 outbound',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _outbound,
            items: [
              for (final tag in widget.tags)
                DropdownMenuItem(value: tag, child: Text(tag)),
            ],
            onChanged: (v) => setState(() => _outbound = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final rule = <String, dynamic>{...?widget.rule};
            final oldKey = rule.keys
                .where(addableMatchKeys.contains)
                .firstOrNull;
            final values = _splitValues();
            final previous = rule[oldKey];
            final original = previous is List
                ? previous.join(', ')
                : previous?.toString() ?? '';
            if (oldKey != _matchKey || original != values.join(', ')) {
              if (oldKey != null) rule.remove(oldKey);
              if (values.isNotEmpty) {
                final parsed = _matchKey == 'port'
                    ? values.map(int.tryParse).toList()
                    : values;
                if (parsed.contains(null)) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('请输入有效端口')));
                  return;
                }
                rule[_matchKey] = parsed.length == 1 && previous is! List
                    ? parsed.first
                    : parsed;
              }
            }
            rule.remove('action');
            rule.remove('outbound');
            // `route` 用 outbound 表达（sing-box 默认省略 action 字段）；
            // 其余动作写出官方英文 action，bypass 可附带 outbound。
            if (_action == 'route') {
              if (_outbound != null) rule['outbound'] = _outbound;
            } else {
              rule['action'] = _action;
              if (_action == 'bypass' && _outbound != null) {
                rule['outbound'] = _outbound;
              }
            }
            Navigator.of(context).pop(rule);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _EditorField extends StatelessWidget {
  const _EditorField({
    required this.controller,
    required this.label,
    this.helperText,
  });

  final TextEditingController controller;
  final String label;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          style: TextStyle(fontSize: 13, color: mc.inkPrimary),
          decoration: InputDecoration(
            hintText: helperText,
            helperText: helperText,
            helperMaxLines: helperText == null ? null : 2,
            filled: true,
            fillColor: mc.surface,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.accent, width: 1.3),
            ),
          ),
        ),
      ],
    );
  }
}
