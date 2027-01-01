import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../../core/config/dynamic_rule_parser.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'categorized_outbound_picker.dart';
import 'meridian_dialog.dart';
import 'route_rule_editor_dialog.dart';
import 'rule_set_picker.dart';

/// 统一「新增路由规则」弹窗的初始模式。
enum RouteRuleDialogMode { quick, batch, advanced }

/// 打开统一的「新增路由规则」对话框（整合快速规则、Loon/Surge 语法批量导入与
/// sing-box 高级结构化编辑，消除「新增路由规则」与「动态规则」的功能重合）。
Future<DynamicRuleAddResult?> showAddRouteRuleDialog(
  BuildContext context, {
  required AppController controller,
  RouteRuleDialogMode initialMode = RouteRuleDialogMode.quick,
  bool hybridMode = false,
  String destination = '',
  String processName = '',
  String? connectionId,
}) {
  return showDialog<DynamicRuleAddResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DynamicRuleDialog(
      controller: controller,
      initialMode: initialMode,
      hybridMode: hybridMode,
      destination: destination,
      processName: processName,
      connectionId: connectionId,
    ),
  );
}

/// 兼容入口：从「实时连接」「DNS 查询」快速添加分流规则。
Future<DynamicRuleAddResult?> showDynamicRuleDialog(
  BuildContext context, {
  required AppController controller,
  String destination = '',
  String processName = '',
  String? connectionId,
}) {
  final settings = controller.settings;
  final hasRaw = controller.activeProfile?.hasRawJson ?? false;
  return showAddRouteRuleDialog(
    context,
    controller: controller,
    initialMode: RouteRuleDialogMode.quick,
    hybridMode: !settings.overrideProfileRoute && hasRaw,
    destination: destination,
    processName: processName,
    connectionId: connectionId,
  );
}

/// 统一的路由规则添加对话框。
///
/// 三种模式合一：
///   1. 快速规则：单条 Loon / Surge 风格规则（支持连接智能建议与已有 `rule_set` 下拉）；
///   2. Loon / Surge 语法：多行批量粘贴并实时校验；
///   3. 高级规则：完整 sing-box v1.14 7 种 action 与多字段匹配条件编辑。
class DynamicRuleDialog extends StatefulWidget {
  const DynamicRuleDialog({
    super.key,
    required this.controller,
    this.initialMode = RouteRuleDialogMode.quick,
    this.hybridMode = false,
    this.destination = '',
    this.processName = '',
    this.connectionId,
  });

  final AppController controller;
  final RouteRuleDialogMode initialMode;
  final bool hybridMode;
  final String destination;
  final String processName;
  final String? connectionId;

  @override
  State<DynamicRuleDialog> createState() => _DynamicRuleDialogState();
}

class _DynamicRuleDialogState extends State<DynamicRuleDialog> {
  final TextEditingController _valueController = TextEditingController();
  final TextEditingController _batchController = TextEditingController();
  final GlobalKey<RouteRuleFormBodyState> _advancedFormKey =
      GlobalKey<RouteRuleFormBodyState>();

  late final List<DynamicRuleSuggestion> _suggestions =
      suggestDynamicRuleCandidates(
    destination: widget.destination,
    processName: widget.processName,
  );

  late RouteRuleDialogMode _mode = widget.initialMode;
  String _typeLabel = DynamicRuleType.domainSuffix.label;
  String _policy = 'PROXY';
  bool _prepend = true;
  bool _closeConnection = true;
  bool _submitting = false;
  String? _error;

  String get _proxyTag =>
      widget.controller.settings.effectiveRouteProxyOutboundTag;

  List<String> get _availableRuleSets => widget.controller.availableRuleSetTags;

  List<String> get _availableDnsServers {
    final s = widget.controller.settings;
    final tags = <String>{
      s.effectiveDnsRemoteServerTag,
      s.effectiveDnsDirectServerTag,
      s.effectiveDnsLocalServerTag,
      for (final server in s.customDnsServers)
        if (server.enabled && server.tag.trim().isNotEmpty) server.tag.trim(),
      s.dnsFinal,
    }..removeWhere((tag) => tag.trim().isEmpty);
    return tags.toList(growable: false);
  }

  OutboundChoicePartitions get _outboundPartitions =>
      partitionOutboundsFromController(widget.controller);

  OutboundChoicePartitions get _proxyOnlyPartitions {
    final p = _outboundPartitions;
    final filteredGroups = p.strategyGroups
        .where((g) {
          final lower = g.trim().toLowerCase();
          return lower != 'direct' && lower != 'block' && lower != 'dns-out';
        })
        .toList(growable: false);
    return OutboundChoicePartitions(
      strategyGroups: filteredGroups,
      proxyNodes: p.proxyNodes,
    );
  }

  String get _quickCategory {
    final upper = _policy.trim().toUpperCase();
    if (upper == 'DIRECT') return 'DIRECT';
    if (upper == 'REJECT') return 'REJECT';
    if (upper == 'REJECT-DROP') return 'REJECT-DROP';
    return 'PROXY';
  }

  String? get _selectedCategorizedOutbound {
    final cat = _quickCategory;
    if (cat != 'PROXY') return null;
    final upper = _policy.trim().toUpperCase();
    if (upper == 'PROXY') return _proxyTag;
    final trimmed = _policy.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  List<(String, String)> get _quickPolicyOptions => const <(String, String)>[
    ('PROXY', 'PROXY'),
    ('DIRECT', 'DIRECT'),
    ('REJECT', 'REJECT'),
    ('REJECT-DROP', 'REJECT-DROP'),
  ];

  @override
  void initState() {
    super.initState();
    if (_suggestions.isNotEmpty) {
      _typeLabel = _suggestions.first.type.label;
      _valueController.text = _suggestions.first.value;
    }
  }

  @override
  void dispose() {
    _valueController.dispose();
    _batchController.dispose();
    super.dispose();
  }

  DynamicRuleBatchResult get _batchResult =>
      parseDynamicRulesText(_batchController.text, proxyTag: _proxyTag);

  RouteRule? _previewRule() {
    try {
      return buildDynamicRouteRule(
        type: _typeLabel,
        value: _valueController.text,
        policy: _policy,
        proxyTag: _proxyTag,
      );
    } on DynamicRuleParseException {
      return null;
    }
  }

  void _onTypeChanged(String value) {
    setState(() {
      _typeLabel = value;
      _error = null;
      if (value == DynamicRuleType.ruleSet.label) {
        final tags = _availableRuleSets;
        if (!tags.contains(_valueController.text.trim())) {
          _valueController.text = tags.isNotEmpty ? tags.first : '';
        }
      }
    });
  }

  Future<void> _submit() async {
    final bool forceTop = widget.hybridMode || _prepend;
    if (_mode == RouteRuleDialogMode.advanced) {
      final built = _advancedFormKey.currentState?.buildRuleOrError();
      if (built == null) return;
      if (built.error != null || built.rule == null) {
        setState(() => _error = built.error ?? '请检查规则配置');
        return;
      }
      final rule = built.rule!;
      setState(() {
        _submitting = true;
        _error = null;
      });
      try {
        if (forceTop) {
          final result = await widget.controller.addDynamicRouteRules(
            [rule],
            prepend: true,
            closeConnectionId: _closeConnection ? widget.connectionId : null,
          );
          if (!mounted) return;
          Navigator.of(context).pop(result);
        } else {
          final updatedRules = List<RouteRule>.from(
            widget.controller.settings.routeRules,
          )..add(rule);
          final res = await widget.controller.saveRuleWithRuleSets(
            updated: widget.controller.settings.copyWith(
              routeRules: updatedRules,
            ),
            referencedRuleSetTags: rule.ruleSets,
          );
          if (!mounted) return;
          if (!res.ok) {
            setState(() {
              _submitting = false;
              _error = res.error ?? '保存规则失败';
            });
            return;
          }
          Navigator.of(context).pop(
            DynamicRuleAddResult(
              added: 1,
              updated: 0,
              skipped: 0,
              total: updatedRules.length,
            ),
          );
        }
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _submitting = false;
          _error = '添加失败：${'$error'.replaceFirst('Exception: ', '')}';
        });
      }
      return;
    }

    final List<RouteRule> rules;
    if (_mode == RouteRuleDialogMode.batch) {
      final parsed = _batchResult;
      if (parsed.rules.isEmpty) {
        setState(() => _error = parsed.errors.isEmpty
            ? '请至少输入一条有效规则'
            : '没有可添加的有效规则，请检查上方错误');
        return;
      }
      rules = parsed.rules;
    } else {
      final rule = _previewRule();
      if (rule == null) {
        setState(() => _error = _typeLabel == DynamicRuleType.ruleSet.label
            ? '请选择当前已有的规则集'
            : '请填写合法的规则类型与匹配值');
        return;
      }
      rules = [rule];
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.controller.addDynamicRouteRules(
        rules,
        prepend: forceTop,
        closeConnectionId: _closeConnection ? widget.connectionId : null,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '添加失败：${'$error'.replaceFirst('Exception: ', '')}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: '新增路由规则',
      subtitle: widget.destination.isNotEmpty ? widget.destination : null,
      icon: Icons.alt_route_rounded,
      iconColor: mc.accent,
      maxWidth: 580,
      showCloseButton: !_submitting,
      onClose: _submitting ? null : () => Navigator.of(context).pop(),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ModeToggle(
            mode: _mode,
            onChanged: (value) => setState(() {
              _mode = value;
              _error = null;
            }),
          ),
          const SizedBox(height: 14),
          switch (_mode) {
            RouteRuleDialogMode.quick => _buildQuickForm(mc),
            RouteRuleDialogMode.batch => _buildBatchEditor(mc),
            RouteRuleDialogMode.advanced => _buildAdvancedEditor(),
          },
          const SizedBox(height: 12),
          _buildOptions(mc),
          if (_error != null) ...[
            const SizedBox(height: 10),
            _ErrorBanner(message: _error!),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_rounded, size: 16),
          label: Text(
            _mode == RouteRuleDialogMode.batch
                ? '添加 ${_batchResult.rules.length} 条规则'
                : '添加规则',
            style: const TextStyle(fontSize: MeridianType.body),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickForm(MeridianColors mc) {
    final preview = _previewRule();
    final isRuleSet = _typeLabel == DynamicRuleType.ruleSet.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_suggestions.isNotEmpty) ...[
          const _SectionLabel('智能建议'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final suggestion in _suggestions)
                _PickChip(
                  label: suggestion.label,
                  selected: _typeLabel == suggestion.type.label &&
                      _valueController.text.trim() == suggestion.value,
                  onTap: () => setState(() {
                    _typeLabel = suggestion.type.label;
                    _valueController.text = suggestion.value;
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        const _SectionLabel('规则类型'),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          key: ValueKey('dyn-rule-type-$_typeLabel'),
          initialValue: _typeLabel,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          ),
          items: [
            for (final label in dynamicRuleTypeLabels)
              DropdownMenuItem(
                value: label,
                child: Text(
                  label,
                  style: const TextStyle(fontSize: MeridianType.body),
                ),
              ),
          ],
          onChanged: (value) {
            if (value != null) _onTypeChanged(value);
          },
        ),
        const SizedBox(height: 10),
        _SectionLabel(isRuleSet ? '选择规则集' : '匹配值'),
        const SizedBox(height: 6),
        if (isRuleSet)
          SingleRuleSetDropdown(
            availableTags: _availableRuleSets,
            value: _valueController.text,
            onChanged: (picked) => setState(() {
              _valueController.text = picked ?? '';
              _error = null;
            }),
          )
        else
          TextField(
            controller: _valueController,
            onChanged: (_) => setState(() => _error = null),
            style: MeridianTheme.mono(size: 13, color: mc.inkPrimary),
            decoration: InputDecoration(
              isDense: true,
              hintText: _hintForType(_typeLabel),
              hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 11,
              ),
            ),
          ),
        const SizedBox(height: 12),
        const _SectionLabel('策略 / 出站'),
        const SizedBox(height: MeridianSpace.xs),
        Wrap(
          spacing: MeridianSpace.xs,
          runSpacing: MeridianSpace.xs,
          children: [
            for (final option in _quickPolicyOptions)
              _PickChip(
                label: option.$2,
                selected: _quickCategory == option.$1,
                onTap: () => setState(() {
                  _policy = option.$1;
                  _error = null;
                }),
              ),
          ],
        ),
        if (_quickCategory == 'PROXY') ...[
          const SizedBox(height: MeridianSpace.xs),
          Builder(
            builder: (_) {
              final partitions = _proxyOnlyPartitions;
              return CategorizedOutboundPicker(
                label: '代理目标',
                value: _selectedCategorizedOutbound,
                strategyGroups: partitions.strategyGroups,
                proxyNodes: partitions.proxyNodes,
                onChanged: (picked) {
                  if (picked == null || picked.trim().isEmpty) return;
                  setState(() {
                    final trimmed = picked.trim();
                    _policy = trimmed == _proxyTag ? 'PROXY' : trimmed;
                    _error = null;
                  });
                },
              );
            },
          ),
        ] else ...[
          const SizedBox(height: MeridianSpace.xs),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.sm,
              vertical: MeridianSpace.xs,
            ),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: MeridianRadius.rSm,
              border: Border.all(color: mc.borderSubtle),
            ),
            child: Text(
              _quickCategory == 'DIRECT'
                  ? '匹配流量将直接连接，不经过代理节点。'
                  : _quickCategory == 'REJECT-DROP'
                      ? '匹配流量将被静默丢弃。'
                      : '匹配流量将被立即拦截。',
              style: TextStyle(
                fontSize: MeridianType.label,
                color: mc.inkSecondary,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        _PreviewPill(
          text: preview == null
              ? (isRuleSet
                  ? '选择规则集后显示 Loon / Surge 预览'
                  : '填写匹配值后显示 Loon / Surge 预览')
              : formatRouteRuleAsLoonSurge(preview, proxyTag: _proxyTag),
        ),
      ],
    );
  }

  Widget _buildBatchEditor(MeridianColors mc) {
    final parsed = _batchResult;
    final hasText = _batchController.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionLabel('Loon / Surge 语法'),
        const SizedBox(height: MeridianSpace.xs),
        TextField(
          controller: _batchController,
          onChanged: (_) => setState(() => _error = null),
          maxLines: 8,
          minLines: 6,
          style: MeridianTheme.mono(
            size: MeridianType.label,
            color: mc.inkPrimary,
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'DOMAIN-SUFFIX,openai.com,PROXY\n'
                'DOMAIN,example.com,DIRECT\n'
                'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve\n'
                'PROCESS-NAME,steam.exe,DIRECT',
            hintStyle: MeridianTheme.mono(
              size: MeridianType.label,
              color: mc.inkMuted,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: MeridianSpace.sm,
              vertical: MeridianSpace.sm,
            ),
          ),
        ),
        const SizedBox(height: MeridianSpace.xs),
        Row(
          children: [
            Icon(
              parsed.hasErrors
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: MeridianIconSize.xs,
              color: parsed.hasErrors ? mc.warning : mc.accent,
            ),
            const SizedBox(width: MeridianSpace.xs),
            Expanded(
              child: Text(
                !hasText
                    ? '支持 # / // / ; 注释与空行'
                    : '已识别 ${parsed.rules.length} 条规则'
                        '${parsed.hasErrors ? '，${parsed.errors.length} 行有误' : ''}',
                style: TextStyle(
                  fontSize: MeridianType.label,
                  color: parsed.hasErrors ? mc.warning : mc.inkSecondary,
                ),
              ),
            ),
          ],
        ),
        if (parsed.hasErrors) ...[
          const SizedBox(height: MeridianSpace.xxs),
          for (final error in parsed.errors.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: MeridianSpace.xxs),
              child: Text(
                '第 ${error.lineNumber} 行：${error.message}',
                style: TextStyle(
                  fontSize: MeridianType.label,
                  color: mc.danger,
                ),
              ),
            ),
          if (parsed.errors.length > 4)
            Text(
              '还有 ${parsed.errors.length - 4} 行错误未显示',
              style: TextStyle(
                fontSize: MeridianType.label,
                color: mc.inkMuted,
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildAdvancedEditor() {
    final partitions = _outboundPartitions;
    return RouteRuleFormBody(
      key: _advancedFormKey,
      initial: RouteRule(
        id: 'route-${DateTime.now().millisecondsSinceEpoch}',
        action: RouteRuleAction.route,
        outbound: _proxyTag,
        enabled: true,
      ),
      availableOutbounds: <String>[
        ...partitions.strategyGroups,
        ...partitions.proxyNodes,
      ],
      strategyGroupOutbounds: partitions.strategyGroups,
      nodeOutbounds: partitions.proxyNodes,
      availableDnsServers: _availableDnsServers,
      availableInbounds: const ['mixed-in', 'tun-in'],
      availableRuleSets: _availableRuleSets,
    );
  }

  Widget _buildOptions(MeridianColors mc) {
    final lockedTop = widget.hybridMode;
    return Column(
      children: [
        SwitchListTile.adaptive(
          value: lockedTop ? true : _prepend,
          onChanged: lockedTop ? null : (v) => setState(() => _prepend = v),
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          activeTrackColor: mc.accent,
          title: Text(
            '插入顶部（最高优先）',
            style: TextStyle(
              fontSize: MeridianType.body,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
          subtitle: Text(
            lockedTop
                ? '当前配置模式下新增规则自动置顶'
                : '优先于已有规则并热重载生效',
            style: TextStyle(
              fontSize: MeridianType.label,
              color: mc.inkMuted,
            ),
          ),
        ),
        if (widget.connectionId != null)
          CheckboxListTile.adaptive(
            value: _closeConnection,
            onChanged: (value) =>
                setState(() => _closeConnection = value ?? false),
            contentPadding: EdgeInsets.zero,
            dense: true,
            visualDensity: VisualDensity.compact,
            activeColor: mc.accent,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              '添加后断开当前连接以立即生效',
              style: TextStyle(
                fontSize: MeridianType.body,
                color: mc.inkPrimary,
              ),
            ),
          ),
      ],
    );
  }
}

String _hintForType(String label) {
  return switch (DynamicRuleType.fromLabel(label)) {
    DynamicRuleType.domain => 'example.com',
    DynamicRuleType.domainSuffix => 'example.com（含子域名）',
    DynamicRuleType.domainKeyword => 'openai',
    DynamicRuleType.domainRegex => r'^ads\.example\.com$',
    DynamicRuleType.ipCidr => '1.2.3.4/32 或 1.2.3.4',
    DynamicRuleType.ipCidr6 => '2001:db8::1/128',
    DynamicRuleType.srcIpCidr => '192.168.0.0/16',
    DynamicRuleType.dstPort => '443 或 8000-8100',
    DynamicRuleType.srcPort => '1234 或 1000-2000',
    DynamicRuleType.processName => 'chrome.exe',
    DynamicRuleType.processPath => r'C:\Program Files\App\app.exe',
    DynamicRuleType.packageName => 'com.example.app',
    DynamicRuleType.protocol => 'tls / http / quic',
    DynamicRuleType.network => 'tcp / udp',
    DynamicRuleType.ruleSet => '选择当前已有规则集',
    null => '',
  };
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.mode, required this.onChanged});

  final RouteRuleDialogMode mode;
  final ValueChanged<RouteRuleDialogMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _PickChip(
          label: '快速规则',
          selected: mode == RouteRuleDialogMode.quick,
          onTap: () => onChanged(RouteRuleDialogMode.quick),
        ),
        _PickChip(
          label: 'Loon / Surge 语法',
          selected: mode == RouteRuleDialogMode.batch,
          onTap: () => onChanged(RouteRuleDialogMode.batch),
        ),
        _PickChip(
          label: '高级规则 (sing-box)',
          selected: mode == RouteRuleDialogMode.advanced,
          onTap: () => onChanged(RouteRuleDialogMode.advanced),
        ),
      ],
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: MeridianType.label,
          fontWeight: FontWeight.w600,
          color: selected ? mc.accent : mc.inkSecondary,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: MeridianSpace.xxs),
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.xs,
        vertical: MeridianSpace.xxs,
      ),
      shape: RoundedRectangleBorder(borderRadius: MeridianRadius.rSm),
      color: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return mc.accentSoft;
        if (states.contains(WidgetState.hovered)) return mc.surfaceHover;
        return mc.surfaceRecessed;
      }),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Text(
      text,
      style: TextStyle(
        fontSize: MeridianType.label,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
        color: mc.inkMuted,
      ),
    );
  }
}

class _PreviewPill extends StatelessWidget {
  const _PreviewPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.sm,
        vertical: MeridianSpace.xs,
      ),
      decoration: BoxDecoration(
        color: mc.accentSoft,
        borderRadius: MeridianRadius.rSm,
        border: Border.all(color: mc.accent.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: MeridianTheme.mono(size: MeridianType.label, color: mc.accent),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MeridianSpace.sm,
        vertical: MeridianSpace.xs,
      ),
      decoration: BoxDecoration(
        color: mc.dangerSoft,
        borderRadius: MeridianRadius.rSm,
        border: Border.all(color: mc.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: MeridianIconSize.xs,
            color: mc.danger,
          ),
          const SizedBox(width: MeridianSpace.xs),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: MeridianType.label,
                height: 1.4,
                color: mc.danger,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
