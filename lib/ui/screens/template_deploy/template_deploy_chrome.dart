import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/meridian_theme.dart';
import '../../widgets/meridian_components.dart';

/// 「模板与部署」工作台的一体化步骤分段。
///
/// 旧实现把不可点击的四步胶囊栏和三个页签上下叠放，两者并不对应，
/// 既占纵向空间又互相打架。这里合并成唯一一条可点击的三段切换条：
/// 序号徽章负责线性工作流引导，选中态负责实际导航。
class TemplateDeploySegment {
  const TemplateDeploySegment({
    required this.title,
    required this.caption,
    required this.icon,
  });

  final String title;
  final String caption;
  final IconData icon;
}

const List<TemplateDeploySegment> templateDeploySegments = [
  TemplateDeploySegment(
    title: '模板生成',
    caption: '选模板 · 绑变量 · 预览与保存',
    icon: Icons.auto_awesome_outlined,
  ),
  TemplateDeploySegment(
    title: '路由草稿编辑',
    caption: '策略组与分流规则微调',
    icon: Icons.alt_route_rounded,
  ),
  TemplateDeploySegment(
    title: 'OpenWrt 部署',
    caption: 'SSH 连接 · 推送与服务控制',
    icon: Icons.router_outlined,
  ),
];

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
    final mc = context.mc;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final segments = <Widget>[
          for (var i = 0; i < templateDeploySegments.length; i++)
            wide
                ? Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: i == templateDeploySegments.length - 1 ? 0 : 4,
                      ),
                      child: _SegmentButton(
                        index: i,
                        segment: templateDeploySegments[i],
                        selected: selectedIndex == i,
                        showCaption: true,
                        onTap: () => onSelect(i),
                      ),
                    ),
                  )
                : Padding(
                    padding: EdgeInsets.only(
                      right: i == templateDeploySegments.length - 1 ? 0 : 4,
                    ),
                    child: _SegmentButton(
                      index: i,
                      segment: templateDeploySegments[i],
                      selected: selectedIndex == i,
                      showCaption: false,
                      onTap: () => onSelect(i),
                    ),
                  ),
        ];
        final bar = Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: mc.surfaceRecessed,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: mc.border, width: 1),
          ),
          child: wide
              ? Row(children: segments)
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: segments,
                  ),
                ),
        );
        return Semantics(container: true, child: bar);
      },
    );
  }
}

class _SegmentButton extends StatefulWidget {
  const _SegmentButton({
    required this.index,
    required this.segment,
    required this.selected,
    required this.showCaption,
    required this.onTap,
  });

  final int index;
  final TemplateDeploySegment segment;
  final bool selected;
  final bool showCaption;
  final VoidCallback onTap;

  @override
  State<_SegmentButton> createState() => _SegmentButtonState();
}

class _SegmentButtonState extends State<_SegmentButton> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;
  bool _hovered = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selected = widget.selected;
    final borderColor = _focused
        ? mc.accent
        : selected
        ? mc.accent.withValues(alpha: 0.45)
        : Colors.transparent;
    final badgeColor = selected ? mc.accent : mc.surface;
    final badgeInk = selected ? Colors.white : mc.inkMuted;

    return Focus(
      focusNode: _focusNode,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        button: true,
        selected: selected,
        label: '第 ${widget.index + 1} 步，${widget.segment.title}',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: EdgeInsets.symmetric(
                horizontal: 11,
                vertical: widget.showCaption ? 8 : 7,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? mc.surface
                    : (_hovered ? mc.surfaceHover : Colors.transparent),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: borderColor,
                  width: _focused ? 1.4 : 1,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: mc.cardShadow,
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: widget.showCaption
                    ? MainAxisSize.max
                    : MainAxisSize.min,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: badgeColor,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? mc.accent : mc.borderStrong,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      '${widget.index + 1}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: badgeInk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  if (widget.showCaption)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.segment.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: selected
                                  ? mc.inkPrimary
                                  : (_hovered
                                        ? mc.inkPrimary
                                        : mc.inkSecondary),
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            widget.segment.caption,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: selected ? mc.inkSecondary : mc.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Text(
                      widget.segment.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: selected ? mc.inkPrimary : mc.inkSecondary,
                      ),
                    ),
                ],
              ),
            ),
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
          style: TextStyle(fontSize: 12, color: mc.inkPrimary),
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
