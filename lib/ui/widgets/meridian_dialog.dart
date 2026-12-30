import 'package:flutter/material.dart';

import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';

/// 全局统一弹窗容器。
///
/// 统一所有弹窗的表层色、1px 边框、圆角、标题栏（含可选图标与关闭按钮）、
/// 内容区自适应宽度与移动端安全边距，以及底部分隔操作栏（窄屏自动换行不溢出）。
class MeridianDialog extends StatelessWidget {
  const MeridianDialog({
    super.key,
    required this.title,
    required this.content,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.titleTrailing,
    this.actions = const [],
    this.maxWidth = 480,
    this.maxHeightFactor = 0.80,
    this.scrollable = true,
    this.showCloseButton = true,
    this.onClose,
    this.contentPadding,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconColor;
  final Widget? titleTrailing;
  final Widget content;
  final List<Widget> actions;
  final double maxWidth;
  final double maxHeightFactor;
  final bool scrollable;
  final bool showCloseButton;
  final VoidCallback? onClose;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mc = context.mc;
    final size = MediaQuery.sizeOf(context);
    final compact = MeridianTheme.isCompact(context);
    final insetH = compact ? MeridianSpace.md : MeridianSpace.lg;
    final insetV = compact ? MeridianSpace.md : MeridianSpace.lg;
    final edge = compact ? MeridianSpace.md : MeridianSpace.lg;
    final maxH = (size.height - insetV * 2) * maxHeightFactor;
    final effectivePadding =
        contentPadding ??
        EdgeInsets.symmetric(horizontal: edge, vertical: MeridianSpace.md);

    final dialogBody = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        maxHeight: maxH > 220 ? maxH : size.height - insetV * 2,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, theme, mc, compact),
          Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          if (scrollable)
            Flexible(
              child: SingleChildScrollView(
                padding: effectivePadding,
                child: content,
              ),
            )
          else
            Flexible(
              child: Padding(padding: effectivePadding, child: content),
            ),
          if (actions.isNotEmpty) ...[
            Divider(height: 1, thickness: 1, color: mc.borderSubtle),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: edge,
                vertical: MeridianSpace.md,
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: MeridianSpace.xs,
                  runSpacing: MeridianSpace.xs,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (context.isLiquidGlass) {
      return Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: insetH,
          vertical: insetV,
        ),
        child: MeridianGlassChromePanel(
          radius: MeridianRadius.lg,
          padding: EdgeInsets.zero,
          showShadow: true,
          child: dialogBody,
        ),
      );
    }

    return Dialog(
      backgroundColor: colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(horizontal: insetH, vertical: insetV),
      shape: RoundedRectangleBorder(
        borderRadius: MeridianRadius.rLg,
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: dialogBody,
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    MeridianColors mc,
    bool compact,
  ) {
    final colorScheme = theme.colorScheme;
    final hasCustomIconColor = iconColor != null;
    final badgeBg = hasCustomIconColor
        ? iconColor!.withValues(alpha: 0.14)
        : colorScheme.secondaryContainer;
    final resolvedIconColor = iconColor ?? colorScheme.onSecondaryContainer;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? MeridianSpace.md : MeridianSpace.lg,
        MeridianSpace.md,
        compact ? MeridianSpace.xs : MeridianSpace.md,
        MeridianSpace.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: MeridianRadius.rSm,
              ),
              child: Icon(
                icon,
                size: MeridianIconSize.md,
                color: resolvedIconColor,
              ),
            ),
            const SizedBox(width: MeridianSpace.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: MeridianType.title,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: MeridianSpace.xxs),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: MeridianType.caption,
                      color: mc.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (titleTrailing != null) ...[
            const SizedBox(width: MeridianSpace.xs),
            titleTrailing!,
          ],
          if (showCloseButton) ...[
            const SizedBox(width: MeridianSpace.xs),
            IconButton(
              tooltip: '关闭',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(
                Icons.close_rounded,
                size: MeridianIconSize.md,
                color: mc.inkMuted,
              ),
              onPressed: onClose ?? () => Navigator.of(context).pop(),
            ),
          ],
        ],
      ),
    );
  }
}

/// 标准确认弹窗：统一删除、回滚、重启等二次确认交互。
Future<bool?> showMeridianConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确认',
  String cancelLabel = '取消',
  bool destructive = false,
  IconData? icon,
}) {
  return showMeridianDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final mc = dialogContext.mc;
      return MeridianDialog(
        title: title,
        icon:
            icon ??
            (destructive
                ? Icons.warning_amber_rounded
                : Icons.help_outline_rounded),
        iconColor: destructive ? mc.danger : null,
        maxWidth: 420,
        content: Text(
          message,
          style: TextStyle(
            fontSize: MeridianType.body,
            height: 1.5,
            color: mc.inkSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: mc.danger,
                    foregroundColor: Colors.white,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
}
