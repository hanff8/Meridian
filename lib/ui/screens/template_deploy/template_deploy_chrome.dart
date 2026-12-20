import 'package:flutter/material.dart';

import '../../theme/meridian_glass.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/meridian_components.dart';

class TemplateDeploySegmentBar extends StatefulWidget {
  const TemplateDeploySegmentBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  State<TemplateDeploySegmentBar> createState() =>
      _TemplateDeploySegmentBarState();
}

class _TemplateDeploySegmentBarState extends State<TemplateDeploySegmentBar>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      initialIndex: widget.selectedIndex.clamp(0, 2),
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant TemplateDeploySegmentBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIndex = widget.selectedIndex.clamp(0, 2);
    if (oldWidget.selectedIndex != widget.selectedIndex &&
        _tabController.index != nextIndex) {
      _tabController.animateTo(nextIndex);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final tabRadius = BorderRadius.circular(MeridianTheme.radiusControl);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isGlass
            ? (isDark
                  ? const Color(0x660D1628)
                  : Colors.white.withValues(alpha: 0.56))
            : colorScheme.surfaceContainerLow,
        borderRadius: tabRadius,
        border: Border.all(
          color: isGlass
              ? (isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.72))
              : colorScheme.outlineVariant,
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: tabRadius,
        child: Material(
          type: MaterialType.transparency,
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: Colors.transparent,
            labelPadding: const EdgeInsets.symmetric(horizontal: 16),
            onTap: widget.onSelect,
            tabs: const [
              Tab(text: '配置生成器'),
              Tab(text: '路由草稿编辑'),
              Tab(text: 'OpenWrt 部署'),
            ],
          ),
        ),
      ),
    );
  }
}

/// 工作台通用按钮：描边为默认，`filled` 为主操作，`tone` 用于危险 / 警告语义。
class TemplateDeployActionButton extends StatelessWidget {
  const TemplateDeployActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.tonal = false,
    this.tone,
    this.compact = false,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final bool tonal;
  final Color? tone;
  final bool compact;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final enabled = onPressed != null;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);

    final foreground = !enabled
        ? colorScheme.onSurface.withValues(alpha: 0.38)
        : filled
        ? colorScheme.onPrimary
        : tonal
        ? (tone ?? colorScheme.onSecondaryContainer)
        : (tone ?? colorScheme.onSurface);
    final borderColor = !enabled
        ? colorScheme.outlineVariant.withValues(alpha: 0.6)
        : filled || tonal
        ? Colors.transparent
        : (tone ?? colorScheme.outlineVariant).withValues(
            alpha: tone == null ? 1 : 0.55,
          );
    final baseBg = !enabled
        ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.6)
        : filled
        ? colorScheme.primary
        : tonal
        ? (tone?.withValues(alpha: 0.14) ?? colorScheme.secondaryContainer)
        : colorScheme.surfaceContainerLow;

    final style = ButtonStyle(
      animationDuration: duration,
      mouseCursor: WidgetStateProperty.resolveWith<MouseCursor>((states) {
        if (states.contains(WidgetState.disabled)) {
          return SystemMouseCursors.basic;
        }
        return SystemMouseCursors.click;
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: colorScheme.primary, width: 1.4);
        }
        return BorderSide(color: borderColor, width: 1);
      }),
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return baseBg;
        if (filled) return colorScheme.primary;
        if (states.contains(WidgetState.hovered)) {
          return Color.alphaBlend(
            (tone ?? colorScheme.primary).withValues(alpha: 0.08),
            baseBg,
          );
        }
        return baseBg;
      }),
      foregroundColor: WidgetStateProperty.all<Color?>(foreground),
      overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return filled
              ? colorScheme.onPrimary.withValues(alpha: 0.14)
              : mc.accentSoft;
        }
        return null;
      }),
      textStyle: WidgetStateProperty.all<TextStyle?>(
        (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
          fontSize: compact ? 12 : 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
      ),
      minimumSize: WidgetStateProperty.all<Size>(Size(0, compact ? 32 : 36)),
      shape: WidgetStateProperty.all<OutlinedBorder>(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      elevation: WidgetStateProperty.all<double>(0),
    );

    final iconWidget = busy
        ? SizedBox(
            width: compact ? 12 : 14,
            height: compact ? 12 : 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(foreground),
            ),
          )
        : Icon(icon, size: compact ? 15 : 16, color: foreground);
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );

    return filled
        ? FilledButton(
            onPressed: enabled ? onPressed : null,
            style: style,
            child: child,
          )
        : OutlinedButton(
            onPressed: enabled ? onPressed : null,
            style: style,
            child: child,
          );
  }
}

/// 紧凑图标操作按钮（复制 / 格式化 / 清空等）。
class TemplateDeployIconButton extends StatefulWidget {
  const TemplateDeployIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  State<TemplateDeployIconButton> createState() =>
      _TemplateDeployIconButtonState();
}

class _TemplateDeployIconButtonState extends State<TemplateDeployIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: Tooltip(
          message: widget.tooltip,
          child: GestureDetector(
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: MeridianMotion.duration(
                context,
                MeridianMotion.short2,
              ),
              curve: MeridianMotion.standard,
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.active
                    ? mc.signalUpSoft
                    : (_hovered && enabled
                          ? colorScheme.surfaceContainerHighest
                          : Colors.transparent),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                widget.icon,
                size: 17,
                color: !enabled
                    ? colorScheme.onSurface.withValues(alpha: 0.32)
                    : widget.active
                    ? mc.signalUp
                    : (_hovered
                          ? colorScheme.onSurface
                          : colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 紧凑下拉框，对齐 M3 tonal surface 样式；窄屏下由外层 Wrap 换行。
class TemplateMiniSelect<T> extends StatelessWidget {
  const TemplateMiniSelect({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          borderRadius: BorderRadius.circular(12),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          dropdownColor: colorScheme.surfaceContainerHigh,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: 13,
            color: colorScheme.onSurface,
          ),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// 带标签的输入框；`obscure` 时提供密码显隐切换。
class TemplateDeployField extends StatefulWidget {
  const TemplateDeployField({
    super.key,
    required this.controller,
    required this.label,
    required this.enabled,
    this.obscureText = false,
    this.keyboardType,
    this.helperText,
    this.hintText,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final String? helperText;
  final String? hintText;

  @override
  State<TemplateDeployField> createState() => _TemplateDeployFieldState();
}

class _TemplateDeployFieldState extends State<TemplateDeployField> {
  late bool _obscured = widget.obscureText;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: widget.controller,
          enabled: widget.enabled,
          obscureText: widget.obscureText && _obscured,
          keyboardType: widget.keyboardType,
          style: TextStyle(fontSize: 13, color: colorScheme.onSurface),
          decoration: InputDecoration(
            hintText: widget.hintText ?? widget.helperText,
            helperText: widget.helperText,
            helperMaxLines: widget.helperText == null ? null : 2,
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
            suffixIcon: widget.obscureText
                ? IconButton(
                    tooltip: _obscured ? '显示密码' : '隐藏密码',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _obscured
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 17,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    onPressed: widget.enabled
                        ? () => setState(() => _obscured = !_obscured)
                        : null,
                  )
                : null,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
            ),
          ),
        ),
      ],
    );
  }
}

/// 卡片区块标题 + 响应式右侧操作区。
///
/// 窄屏下把操作按钮换行到标题下方，避免 `MeridianSectionHeader` 的
/// trailing 在手机宽度上被挤压溢出。
class TemplateSectionHeaderWithTrailing extends StatelessWidget {
  const TemplateSectionHeaderWithTrailing({
    super.key,
    required this.title,
    required this.icon,
    this.badge,
    this.trailing = const [],
    this.threshold = 460,
  });

  final String title;
  final IconData icon;
  final Widget? badge;
  final List<Widget> trailing;
  final double threshold;

  Widget _buildTitleGroup(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 16, color: colorScheme.onPrimaryContainer),
        ),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 8),
          Flexible(flex: 0, child: badge!),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (trailing.isEmpty) {
      return MeridianSectionHeader(title: title, icon: icon, badge: badge);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= threshold) {
          return Row(
            children: [
              Expanded(child: _buildTitleGroup(context)),
              const SizedBox(width: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: trailing,
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTitleGroup(context),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: trailing),
          ],
        );
      },
    );
  }
}

/// 柔和信息条：用于说明编辑对象、生成提示等非阻塞信息。
class TemplateInfoBanner extends StatelessWidget {
  const TemplateInfoBanner({
    super.key,
    required this.icon,
    required this.text,
    this.tone,
  });

  final IconData icon;
  final String text;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tint = tone ?? colorScheme.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
