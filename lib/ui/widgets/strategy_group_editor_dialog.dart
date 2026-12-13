import 'package:flutter/material.dart';

import '../../core/models/strategy_group_config.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_dialog.dart';
import 'strategy_group_icons.dart';

/// 新增 / 编辑自定义策略组的对话框。
///
/// 设计要点：
///   * selector 与 urltest 共用一套成员选择，但候选集合完全由
///     [AppController.availableMembersForStrategyGroup] 决定——urltest 只能
///     选真实节点，selector 还能选已有策略组与 `direct`，前端不自己猜。
///   * 关键词只做「实时预览命中数 + 一键加入成员」，真正落盘的是成员列表，
///     避免运行时再解释关键词。
///   * 保存前调用 [AppController.validateCustomStrategyGroup] 并把中文错误
///     直接展示在对话框里；保存 / 删除结果也按 `(ok, error)` 反馈。
class StrategyGroupEditorDialog extends StatefulWidget {
  const StrategyGroupEditorDialog({
    super.key,
    required this.controller,
    this.initial,
  });

  final AppController controller;

  /// 传入时为编辑模式；为空表示新增。
  final CustomStrategyGroup? initial;

  @override
  State<StrategyGroupEditorDialog> createState() =>
      _StrategyGroupEditorDialogState();
}

class _StrategyGroupEditorDialogState extends State<StrategyGroupEditorDialog> {
  late final TextEditingController _tagCtrl;
  late final TextEditingController _keywordsCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _toleranceCtrl;

  late StrategyGroupType _type;
  late Set<String> _selectedMembers;
  late String _defaultMember;
  late bool _interrupt;
  late String _iconKey;

  bool _saving = false;
  List<String> _errors = const [];
  String? _actionError;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _tagCtrl = TextEditingController(text: initial?.tag ?? '');
    _keywordsCtrl = TextEditingController(
      text: initial?.filterKeywords.join(', ') ?? '',
    );
    _urlCtrl = TextEditingController(text: initial?.url ?? '');
    _intervalCtrl = TextEditingController(text: initial?.interval ?? '3m');
    _toleranceCtrl = TextEditingController(text: '${initial?.tolerance ?? 50}');
    _type = initial?.type ?? StrategyGroupType.selector;
    _selectedMembers = <String>{...?initial?.members};
    _defaultMember = initial?.defaultMember ?? '';
    _interrupt = initial?.interruptExistConnections ?? false;
    _iconKey =
        initial?.icon ??
        (initial != null
            ? (widget.controller.strategyGroupIconKey(initial.tag) ?? '')
            : '');
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _keywordsCtrl.dispose();
    _urlCtrl.dispose();
    _intervalCtrl.dispose();
    _toleranceCtrl.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 数据
  // ---------------------------------------------------------------------------

  String get _tag => _tagCtrl.text.trim();

  List<String> get _keywords => _keywordsCtrl.text
      .split(RegExp(r'[,，\n]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);

  /// 候选成员。编辑时排除自身 tag，避免把组加进自己形成环。
  List<String> get _availableMembers => widget.controller
      .availableMembersForStrategyGroup(_type, excludeTag: widget.initial?.tag);

  List<String> get _keywordMatches => _keywords.isEmpty
      ? const []
      : widget.controller.matchNodesByKeywords(_keywords);

  CustomStrategyGroup _draft() {
    return CustomStrategyGroup(
      id: widget.initial?.id ?? '',
      tag: _tag,
      type: _type,
      members: _selectedMembers.toList(growable: false),
      filterKeywords: _keywords,
      defaultMember:
          _type == StrategyGroupType.selector &&
              _selectedMembers.contains(_defaultMember)
          ? _defaultMember
          : '',
      interruptExistConnections:
          _type == StrategyGroupType.selector && _interrupt,
      url: _urlCtrl.text.trim(),
      interval: _intervalCtrl.text.trim().isEmpty
          ? '3m'
          : _intervalCtrl.text.trim(),
      tolerance: int.tryParse(_toleranceCtrl.text.trim()) ?? 50,
      enabled: widget.initial?.enabled ?? true,
      icon: _iconKey,
    );
  }

  List<String> _validate(CustomStrategyGroup draft) => widget.controller
      .validateCustomStrategyGroup(draft, editingId: widget.initial?.id);

  void _changeType(StrategyGroupType type) {
    if (_type == type) return;
    setState(() {
      _type = type;
      // 切换类型后剔除新候选集合里不存在的成员（urltest 不允许组 / direct）。
      final allowed = widget.controller
          .availableMembersForStrategyGroup(
            type,
            excludeTag: widget.initial?.tag,
          )
          .toSet();
      _selectedMembers.removeWhere((tag) => !allowed.contains(tag));
      if (!_selectedMembers.contains(_defaultMember)) _defaultMember = '';
      _errors = const [];
      _actionError = null;
    });
  }

  void _toggleMember(String tag) {
    setState(() {
      if (!_selectedMembers.remove(tag)) _selectedMembers.add(tag);
      if (!_selectedMembers.contains(_defaultMember)) _defaultMember = '';
      _errors = const [];
      _actionError = null;
    });
  }

  void _addKeywordMatches() {
    final allowed = _availableMembers.toSet();
    final matches = _keywordMatches.where(allowed.contains);
    if (matches.isEmpty) return;
    setState(() {
      _selectedMembers.addAll(matches);
      _errors = const [];
      _actionError = null;
    });
  }

  // ---------------------------------------------------------------------------
  // 保存 / 删除
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    final draft = _draft();
    final errors = _validate(draft);
    if (errors.isNotEmpty) {
      setState(() {
        _errors = errors;
        _actionError = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _errors = const [];
      _actionError = null;
    });
    final result = await widget.controller.saveCustomStrategyGroup(draft);
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _saving = false;
        _actionError = result.error ?? '保存策略组失败';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final initial = widget.initial;
    if (initial == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final mc = context.mc;
        return MeridianDialog(
          title: '删除策略组',
          icon: Icons.warning_amber_rounded,
          iconColor: mc.danger,
          maxWidth: 420,
          content: Text(
            '确定删除策略组「${initial.tag}」？删除后不可恢复。',
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: mc.inkSecondary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('strategy-group-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: mc.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _actionError = null;
    });
    final result = await widget.controller.deleteCustomStrategyGroup(
      initial.id,
    );
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _saving = false;
        _actionError = result.error ?? '删除策略组失败';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: _isEditing ? '编辑策略组' : '新增策略组',
      icon: Icons.call_split_rounded,
      maxWidth: 560,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
              TextField(
                key: const ValueKey('strategy-group-tag'),
                controller: _tagCtrl,
                onChanged: (_) => setState(() {
                  _errors = const [];
                  _actionError = null;
                }),
                decoration: const InputDecoration(
                  labelText: '策略组 tag',
                  hintText: '例如 hk-auto / 流媒体',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: mc.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: mc.accent.withValues(alpha: 0.25),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      resolveStrategyGroupIcon(
                        groupName: _tag.isEmpty ? 'custom' : _tag,
                        isSelectable: _type == StrategyGroupType.selector,
                        customIconKey: _iconKey,
                      ),
                      size: 18,
                      color: mc.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _iconKey.isEmpty ? '策略组图标：默认自动识别' : '策略组图标：已自定义',
                      style: TextStyle(fontSize: 12.5, color: mc.inkSecondary),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('strategy-group-icon-picker'),
                    onPressed: () async {
                      final picked = await showStrategyGroupIconPickerDialog(
                        context,
                        groupName: _tag.isEmpty ? '新策略组' : _tag,
                        currentKey: _iconKey,
                      );
                      if (picked != null && mounted) {
                        setState(() => _iconKey = picked);
                      }
                    },
                    icon: const Icon(Icons.palette_outlined, size: 15),
                    label: const Text('选择图标'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _sectionTitle(mc, '类型'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final type in StrategyGroupType.values)
                    ChoiceChip(
                      key: ValueKey('strategy-group-type-${type.id}'),
                      label: Text(
                        type.label,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      selected: _type == type,
                      onSelected: (_) => _changeType(type),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _type == StrategyGroupType.urltest
                    ? 'urltest 只能包含真实节点，由内核自动测速选择最快成员。'
                    : 'selector 可以包含真实节点、已有策略组与 direct，由用户手动切换。',
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.5,
                  color: mc.inkMuted,
                ),
              ),
              const SizedBox(height: 14),
              _buildMembers(mc),
              const SizedBox(height: 14),
              _buildKeywords(mc),
              const SizedBox(height: 14),
              if (_type == StrategyGroupType.selector)
                _buildSelectorOptions(mc)
              else
                _buildUrlTestOptions(mc),
              if (_errors.isNotEmpty) ...[
                const SizedBox(height: 14),
                _errorBox(
                  mc,
                  key: const ValueKey('strategy-group-errors'),
                  messages: _errors,
                ),
              ],
              if (_actionError != null) ...[
                const SizedBox(height: 10),
                _errorBox(
                  mc,
                  key: const ValueKey('strategy-group-action-error'),
                  messages: [_actionError!],
                ),
              ],
        ],
      ),
      actions: [
        if (_isEditing)
          TextButton(
            key: const ValueKey('strategy-group-delete'),
            onPressed: _saving ? null : _delete,
            child: Text('删除', style: TextStyle(fontSize: 13, color: mc.danger)),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('strategy-group-save'),
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : const Text('保存'),
        ),
      ],
    );
  }

  Widget _sectionTitle(MeridianColors mc, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: mc.inkPrimary,
      ),
    );
  }

  Widget _buildMembers(MeridianColors mc) {
    final available = _availableMembers;
    final selectedCount = _selectedMembers.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _sectionTitle(mc, '成员')),
            Text(
              '已选 $selectedCount',
              style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (available.isEmpty)
          Text(
            '当前没有可选成员：先导入订阅或添加真实节点。',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
          )
        else
          Container(
            constraints: const BoxConstraints(maxHeight: 190),
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in available)
                    FilterChip(
                      key: ValueKey('strategy-group-member-$tag'),
                      label: Text(tag, style: const TextStyle(fontSize: 12.5)),
                      selected: _selectedMembers.contains(tag),
                      onSelected: (_) => _toggleMember(tag),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildKeywords(MeridianColors mc) {
    final matches = _keywordMatches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(mc, '关键词过滤（可选）'),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('strategy-group-keywords'),
          controller: _keywordsCtrl,
          onChanged: (_) => setState(() {
            _errors = const [];
            _actionError = null;
          }),
          decoration: const InputDecoration(
            hintText: '香港, HK, 日本',
            helperText: '逗号分隔；只用于预览与一键加入成员，不写入运行时配置',
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                matches.isEmpty
                    ? '输入关键词后实时预览命中节点'
                    : '命中 ${matches.length} 个节点：${_previewTags(matches)}',
                key: const ValueKey('strategy-group-keyword-preview'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
              ),
            ),
            if (matches.isNotEmpty)
              TextButton(
                onPressed: _addKeywordMatches,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 28),
                ),
                child: const Text('加入成员', style: TextStyle(fontSize: 11.5)),
              ),
          ],
        ),
      ],
    );
  }

  String _previewTags(List<String> matches) {
    const limit = 6;
    if (matches.length <= limit) return matches.join('、');
    return '${matches.take(limit).join('、')} 等';
  }

  Widget _buildSelectorOptions(MeridianColors mc) {
    final members = _selectedMembers.toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(mc, '选择器选项'),
        const SizedBox(height: 8),
        // 用无状态的 DropdownButton 而不是 DropdownButtonFormField：
        // 成员列表在对话框内实时增删，FormField 的 initialValue 不会跟随
        // items 变化，容易残留已删除的值并触发断言。
        InputDecorator(
          decoration: const InputDecoration(labelText: '默认成员'),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: const ValueKey('strategy-group-default'),
              value: members.contains(_defaultMember) ? _defaultMember : null,
              isExpanded: true,
              hint: const Text('自动（首个成员）'),
              items: [
                for (final tag in members)
                  DropdownMenuItem(
                    value: tag,
                    child: Text(tag, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _defaultMember = value ?? ''),
            ),
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile.adaptive(
          key: const ValueKey('strategy-group-interrupt'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            '切换成员时中断已有连接',
            style: TextStyle(fontSize: 12.5, color: mc.inkPrimary),
          ),
          subtitle: Text(
            'interrupt_exist_connections，仅对 selector 生效',
            style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
          ),
          value: _interrupt,
          activeTrackColor: mc.accent,
          onChanged: _saving
              ? null
              : (value) => setState(() => _interrupt = value),
        ),
      ],
    );
  }

  Widget _buildUrlTestOptions(MeridianColors mc) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(mc, '自动测速选项'),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('strategy-group-url'),
          controller: _urlCtrl,
          decoration: const InputDecoration(
            labelText: '测速 URL',
            hintText: 'https://www.gstatic.com/generate_204',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('strategy-group-interval'),
                controller: _intervalCtrl,
                decoration: const InputDecoration(
                  labelText: '测速间隔 interval',
                  hintText: '3m',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const ValueKey('strategy-group-tolerance'),
                controller: _toleranceCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '容差 tolerance',
                  hintText: '50',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '间隔支持 30s / 3m / 1h 等 Go duration 写法；容差单位为毫秒。',
          style: TextStyle(fontSize: 10.5, height: 1.5, color: mc.inkMuted),
        ),
      ],
    );
  }

  Widget _errorBox(
    MeridianColors mc, {
    required Key key,
    required List<String> messages,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: mc.dangerSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.danger.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final message in messages)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Text(
                message,
                style: TextStyle(fontSize: 11.5, height: 1.4, color: mc.danger),
              ),
            ),
        ],
      ),
    );
  }
}
