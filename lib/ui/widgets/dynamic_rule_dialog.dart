import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../../core/config/dynamic_rule_parser.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';

/// 打开「动态添加分流规则」对话框。
///
/// [destination] / [processName] / [connectionId] 来自「实时连接」页：目标与
/// 进程用于生成智能候选，connectionId 用于勾选「添加后断开该连接」。
Future<DynamicRuleAddResult?> showDynamicRuleDialog(
  BuildContext context, {
  required AppController controller,
  String destination = '',
  String processName = '',
  String? connectionId,
}) {
  return showDialog<DynamicRuleAddResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DynamicRuleDialog(
      controller: controller,
      destination: destination,
      processName: processName,
      connectionId: connectionId,
    ),
  );
}

/// Loon / Surge 风格的动态规则对话框。
///
/// 两个模式：
///   1. 快速规则：类型 + 匹配值 + 策略，带连接智能候选与实时语法预览；
///   2. 语法粘贴：多行 `类型,匹配值,策略`，实时显示识别数量与逐行错误。
///
/// 提交直接调用 [AppController.addDynamicRouteRules]：持久化并热重载内核，
/// 因此新增规则立刻生效，不需要用户再去重启隧道。
class DynamicRuleDialog extends StatefulWidget {
  const DynamicRuleDialog({
    super.key,
    required this.controller,
    this.destination = '',
    this.processName = '',
    this.connectionId,
  });

  final AppController controller;
  final String destination;
  final String processName;
  final String? connectionId;

  @override
  State<DynamicRuleDialog> createState() => _DynamicRuleDialogState();
}

class _DynamicRuleDialogState extends State<DynamicRuleDialog> {
  final TextEditingController _valueController = TextEditingController();
  final TextEditingController _batchController = TextEditingController();

  late final List<DynamicRuleSuggestion> _suggestions =
      suggestDynamicRuleCandidates(
    destination: widget.destination,
    processName: widget.processName,
  );

  bool _batchMode = false;
  String _typeLabel = DynamicRuleType.domainSuffix.label;
  String _policy = 'PROXY';
  bool _prepend = true;
  bool _closeConnection = true;
  bool _submitting = false;
  String? _error;

  String get _proxyTag => widget.controller.settings.effectiveRouteProxyOutboundTag;

  @override
  void initState() {
    super.initState();
    // 连接入口直接预填最贴近的候选：有父域名就用 DOMAIN-SUFFIX，否则用
    // 精确域名 / IP-CIDR；这样用户点开就能直接提交。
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

  List<(String, String)> get _policyOptions {
    final options = <(String, String)>[
      ('PROXY', 'PROXY'),
      ('DIRECT', 'DIRECT'),
      ('REJECT', 'REJECT'),
      ('REJECT-DROP', 'REJECT-DROP'),
    ];
    final seen = <String>{_proxyTag, 'direct', 'reject'};
    for (final tag in widget.controller.availableRoutePolicyTags) {
      if (seen.add(tag)) options.add((tag, tag));
    }
    return options;
  }

  Future<void> _submit() async {
    final List<RouteRule> rules;
    if (_batchMode) {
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
        setState(() => _error = '请填写合法的规则类型与匹配值');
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
        prepend: _prepend,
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
    return AlertDialog(
      backgroundColor: mc.surfaceElevated,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      title: Row(
        children: [
          Icon(Icons.rule_folder_outlined, size: 18, color: mc.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '动态添加分流规则',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: mc.inkPrimary,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.destination.isNotEmpty) ...[
                _ContextLine(destination: widget.destination),
                const SizedBox(height: 10),
              ],
              _ModeToggle(
                batchMode: _batchMode,
                onChanged: (value) => setState(() {
                  _batchMode = value;
                  _error = null;
                }),
              ),
              const SizedBox(height: 14),
              if (_batchMode) _buildBatchEditor(mc) else _buildQuickForm(mc),
              const SizedBox(height: 12),
              _buildOptions(mc),
              if (_error != null) ...[
                const SizedBox(height: 10),
                _ErrorBanner(message: _error!),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(
            '取消',
            style: TextStyle(color: mc.accent, fontWeight: FontWeight.w600),
          ),
        ),
        FilledButton.icon(
          onPressed: _submitting ? null : _submit,
          icon: _submitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.bolt_rounded, size: 16),
          label: Text(
            _batchMode
                ? '添加 ${_batchResult.rules.length} 条规则'
                : '添加规则',
            style: const TextStyle(fontSize: 13),
          ),
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 34),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickForm(MeridianColors mc) {
    final preview = _previewRule();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_suggestions.isNotEmpty) ...[
          _SectionLabel('智能建议'),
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
        _SectionLabel('规则类型'),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          // initialValue 只在首帧生效；点智能建议会改类型，必须换 key 重建，
          // 否则下拉框仍显示旧类型。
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
                child: Text(label, style: const TextStyle(fontSize: 13)),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() {
              _typeLabel = value;
              _error = null;
            });
          },
        ),
        const SizedBox(height: 10),
        _SectionLabel('匹配值'),
        const SizedBox(height: 6),
        TextField(
          controller: _valueController,
          onChanged: (_) => setState(() => _error = null),
          style: MeridianTheme.mono(size: 13, color: mc.inkPrimary),
          decoration: InputDecoration(
            isDense: true,
            hintText: _hintForType(_typeLabel),
            hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          ),
        ),
        const SizedBox(height: 12),
        _SectionLabel('策略 / 出站'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in _policyOptions)
              _PickChip(
                label: option.$2,
                selected: _policy == option.$1,
                onTap: () => setState(() {
                  _policy = option.$1;
                  _error = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _PreviewPill(
          text: preview == null
              ? '填写匹配值后显示 Loon / Surge 预览'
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
        _SectionLabel('Loon / Surge 语法（每行一条）'),
        const SizedBox(height: 6),
        TextField(
          controller: _batchController,
          onChanged: (_) => setState(() => _error = null),
          maxLines: 8,
          minLines: 6,
          style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'DOMAIN-SUFFIX,openai.com,PROXY\n'
                'DOMAIN,example.com,DIRECT\n'
                'IP-CIDR,192.168.0.0/16,DIRECT,no-resolve\n'
                'PROCESS-NAME,steam.exe,DIRECT',
            hintStyle: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              parsed.hasErrors
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 14,
              color: parsed.hasErrors ? mc.warning : mc.accent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                !hasText
                    ? '支持 # / // / ; 注释与空行'
                    : '已识别 ${parsed.rules.length} 条规则'
                        '${parsed.hasErrors ? '，${parsed.errors.length} 行有误' : ''}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: parsed.hasErrors ? mc.warning : mc.inkSecondary,
                ),
              ),
            ),
          ],
        ),
        if (parsed.hasErrors) ...[
          const SizedBox(height: 6),
          for (final error in parsed.errors.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '第 ${error.lineNumber} 行：${error.message}',
                style: TextStyle(fontSize: 11, color: mc.danger),
              ),
            ),
          if (parsed.errors.length > 4)
            Text(
              '还有 ${parsed.errors.length - 4} 行错误未显示',
              style: TextStyle(fontSize: 11, color: mc.inkMuted),
            ),
        ],
      ],
    );
  }

  Widget _buildOptions(MeridianColors mc) {
    return Column(
      children: [
        SwitchListTile.adaptive(
          value: _prepend,
          onChanged: (value) => setState(() => _prepend = value),
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: VisualDensity.compact,
          activeTrackColor: mc.accent,
          title: Text(
            '插入顶部（最高优先）',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
          subtitle: Text(
            '动态规则优先于配置文件里已有的规则',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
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
              style: TextStyle(fontSize: 12.5, color: mc.inkPrimary),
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
    DynamicRuleType.ruleSet => '已定义的 rule_set tag',
    null => '',
  };
}

class _ContextLine extends StatelessWidget {
  const _ContextLine({required this.destination});

  final String destination;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        children: [
          Icon(Icons.link_rounded, size: 14, color: mc.inkMuted),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              destination,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(size: 12, color: mc.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.batchMode, required this.onChanged});

  final bool batchMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _PickChip(
          label: '快速规则',
          selected: !batchMode,
          onTap: () => onChanged(false),
        ),
        _PickChip(
          label: 'Loon / Surge 语法',
          selected: batchMode,
          onTap: () => onChanged(true),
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
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: selected ? mc.accent : mc.inkSecondary,
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
        fontSize: 11.5,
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: mc.accentSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.accent.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: MeridianTheme.mono(size: 12, color: mc.accent),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: mc.dangerSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 14, color: mc.danger),
          const SizedBox(width: 7),
          Expanded(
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
