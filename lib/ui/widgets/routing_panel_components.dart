import 'package:flutter/material.dart';

import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';

/// 路由与 DNS 面板共用的可折叠分组卡片。
///
/// 与设置页保持一致的最大宽度（1060）与折叠动效，方便在合并后的
/// 「DNS」「路由」页签中收起基础设置、聚焦下方的规则列表。
class RoutingSectionCard extends StatefulWidget {
  const RoutingSectionCard({
    super.key,
    required this.title,
    required this.children,
    this.icon,
    this.collapsible = true,
    this.initiallyExpanded = true,
  });

  final String title;
  final List<Widget> children;
  final IconData? icon;
  final bool collapsible;
  final bool initiallyExpanded;

  @override
  State<RoutingSectionCard> createState() => _RoutingSectionCardState();
}

class _RoutingSectionCardState extends State<RoutingSectionCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final motionDuration = MeridianMotion.duration(
      context,
      MeridianMotion.medium1,
    );

    final header = Row(
      children: [
        if (widget.icon != null) ...[
          Icon(widget.icon, size: 15, color: colorScheme.primary),
          const SizedBox(width: 7),
        ],
        Expanded(
          child: Text(
            widget.title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: mc.inkSecondary,
            ),
          ),
        ),
        if (widget.collapsible)
          AnimatedRotation(
            turns: _expanded ? 0.5 : 0.0,
            duration: motionDuration,
            curve: MeridianMotion.emphasizedDecelerate,
            child: Icon(
              Icons.expand_more_rounded,
              size: 19,
              color: mc.inkMuted,
            ),
          ),
      ],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Divider(height: 1, color: mc.borderSubtle),
        const SizedBox(height: 12),
        ...widget.children,
      ],
    );

    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1060),
        child: MeridianCard(
          surface: MeridianCardSurface.solid,
          radius: 12,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.collapsible)
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: header,
                    ),
                  ),
                )
              else
                header,
              if (widget.collapsible)
                MeridianExpandable(expanded: _expanded, child: body)
              else
                body,
            ],
          ),
        ),
      ),
    );
  }
}

/// 路由与 DNS 面板共用的开关行。
class RoutingToggleRow extends StatelessWidget {
  const RoutingToggleRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;

  /// 传 null 表示只读（原生直通配置）。
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = onChanged != null;
    return Row(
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
                  color: enabled ? mc.inkPrimary : mc.inkSecondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: enabled ? mc.inkSecondary : mc.inkMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }
}

/// 可编辑的单行文本字段：失焦、回车或点对勾时持久化。
class RoutingEditableField extends StatefulWidget {
  const RoutingEditableField({
    super.key,
    required this.label,
    required this.value,
    required this.onPersist,
    this.hint,
    this.enabled = true,
    this.keyboardType,
  });

  final String label;
  final String value;
  final ValueChanged<String> onPersist;
  final String? hint;
  final bool enabled;
  final TextInputType? keyboardType;

  @override
  State<RoutingEditableField> createState() => _RoutingEditableFieldState();
}

class _RoutingEditableFieldState extends State<RoutingEditableField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;

  /// 已经提交过的值：回车与失焦可能连续触发，避免重复落盘。
  String? _lastCommitted;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focus = FocusNode()..addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(RoutingEditableField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    if (!widget.enabled) return;
    final value = _controller.text.trim();
    if (value == widget.value || value == _lastCommitted) return;
    _lastCommitted = value;
    widget.onPersist(value);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      enabled: widget.enabled,
      keyboardType: widget.keyboardType,
      onSubmitted: (_) => _commit(),
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        suffixIcon: widget.enabled
            ? IconButton(
                tooltip: '保存',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.check_rounded, size: 18),
                onPressed: _commit,
              )
            : null,
      ),
    );
  }
}

/// 只读展示字段（用于原生直通模式下展示配置文件内的真实值）。
class RoutingReadOnlyField extends StatelessWidget {
  const RoutingReadOnlyField({
    super.key,
    required this.label,
    required this.value,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: mc.inkMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value.isEmpty ? '（未在配置文件中显式声明）' : value,
            style: MeridianTheme.mono(
              size: 12,
              color: muted || value.isEmpty ? mc.inkMuted : mc.inkPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
