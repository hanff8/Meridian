import 'package:flutter/material.dart';

import '../../theme/meridian_theme.dart';
import '../../widgets/meridian_components.dart';

class TemplateDeploySegmentBar extends StatelessWidget {
  const TemplateDeploySegmentBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 3,
      initialIndex: selectedIndex,
      child: Material(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          onTap: onSelect,
          tabs: const [
            Tab(text: '配置生成器'),
            Tab(text: '路由草稿编辑'),
            Tab(text: 'OpenWrt 部署'),
          ],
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
    this.tone,
    this.compact = false,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? tone;
  final bool compact;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = onPressed != null;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final foreground = !enabled
        ? mc.inkMuted
        : filled
        ? onPrimary
        : (tone ?? mc.inkPrimary);
    final borderColor = !enabled
        ? mc.border
        : filled
        ? Colors.transparent
        : (tone ?? mc.border).withValues(alpha: tone == null ? 1 : 0.5);
    final hoverColor = filled
        ? null
        : (tone ?? mc.inkSecondary).withValues(alpha: 0.08);

    final style = ButtonStyle(
      animationDuration: const Duration(milliseconds: 150),
      mouseCursor: WidgetStateProperty.resolveWith<MouseCursor>((states) {
        if (states.contains(WidgetState.disabled)) {
          return SystemMouseCursors.basic;
        }
        return SystemMouseCursors.click;
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: mc.accent, width: 1.4);
        }
        return BorderSide(color: borderColor, width: 1);
      }),
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) {
          return filled ? mc.surfaceRecessed : mc.surfaceRecessed;
        }
        if (filled) return mc.accent;
        if (states.contains(WidgetState.hovered)) {
          return hoverColor ?? mc.surfaceHover;
        }
        return mc.surface;
      }),
      foregroundColor: WidgetStateProperty.all<Color?>(foreground),
      overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return filled ? Colors.white.withValues(alpha: 0.14) : mc.accentSoft;
        }
        return null;
      }),
      textStyle: WidgetStateProperty.all<TextStyle?>(
        (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
          fontSize: compact ? 11.5 : 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: compact ? 9 : 13),
      ),
      minimumSize: WidgetStateProperty.all<Size>(Size(0, compact ? 30 : 34)),
      shape: WidgetStateProperty.all<OutlinedBorder>(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
        : Icon(icon, size: compact ? 14 : 15, color: foreground);
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [iconWidget, const SizedBox(width: 6), Text(label)],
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
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: Tooltip(
          message: widget.tooltip,
          child: GestureDetector(
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.active
                    ? mc.signalUpSoft
                    : (_hovered ? mc.surfaceHover : Colors.transparent),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                widget.icon,
                size: 16,
                color: widget.onPressed == null
                    ? mc.inkMuted.withValues(alpha: 0.5)
                    : widget.active
                    ? mc.signalUp
                    : (_hovered ? mc.inkPrimary : mc.inkSecondary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 紧凑下拉框，复用主题 token；窄屏下由外层 Wrap 换行。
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
    final mc = context.mc;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: mc.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 16,
            color: mc.inkSecondary,
          ),
          dropdownColor: mc.surface,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontSize: 13, color: mc.inkPrimary),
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
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: widget.controller,
          enabled: widget.enabled,
          obscureText: widget.obscureText && _obscured,
          keyboardType: widget.keyboardType,
          style: TextStyle(fontSize: 13, color: mc.inkPrimary),
          decoration: InputDecoration(
            hintText: widget.hintText ?? widget.helperText,
            helperText: widget.helperText,
            helperMaxLines: widget.helperText == null ? null : 2,
            filled: true,
            fillColor: mc.surfaceRecessed,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            suffixIcon: widget.obscureText
                ? IconButton(
                    tooltip: _obscured ? '显示密码' : '隐藏密码',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _obscured
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 17,
                      color: mc.inkSecondary,
                    ),
                    onPressed: widget.enabled
                        ? () => setState(() => _obscured = !_obscured)
                        : null,
                  )
                : null,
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
    final mc = context.mc;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: mc.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: mc.accent),
        ),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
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
            MeridianSectionHeader(title: title, icon: icon, badge: badge),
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
    final mc = context.mc;
    final tint = tone ?? mc.accent;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: tint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.5,
                color: mc.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
