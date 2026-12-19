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
    final insetH = compact ? 12.0 : 24.0;
    final insetV = compact ? 16.0 : 24.0;
    final maxH = (size.height - insetV * 2) * maxHeightFactor;
    final effectivePadding =
        contentPadding ??
        EdgeInsets.fromLTRB(
          compact ? 16 : 20,
          14,
          compact ? 16 : 20,
          14,
        );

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
              padding: EdgeInsets.fromLTRB(
                compact ? 16 : 20,
                12,
                compact ? 16 : 20,
                14,
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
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
          radius: 24,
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
        borderRadius: BorderRadius.circular(24),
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
        compact ? 16 : 20,
        16,
        compact ? 10 : 14,
        14,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: resolvedIconColor),
            ),
            const SizedBox(width: 12),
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
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      color: mc.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (titleTrailing != null) ...[
            const SizedBox(width: 8),
            titleTrailing!,
          ],
          if (showCloseButton) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: '关闭',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(Icons.close_rounded, size: 18, color: mc.inkMuted),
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
          style: TextStyle(fontSize: 13, height: 1.5, color: mc.inkSecondary),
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
