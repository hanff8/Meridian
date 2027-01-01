import 'package:flutter/material.dart';

import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';

/// 全局统一弹窗容器。
///
/// 统一所有弹窗的表层色、1px 边框、圆角、标题栏（含可选图标与关闭按钮）、
/// 内容区自适应宽度与移动端安全边距，以及底部分隔操作栏（窄屏自动换行不溢出）。
class MeridianDialog extends StatefulWidget {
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
  State<MeridianDialog> createState() => _MeridianDialogState();
}

class _MeridianDialogState extends State<MeridianDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Tooltip.dismissAllToolTips();
      }
    });
  }

  EdgeInsets _resolveScrollPadding(BuildContext context, EdgeInsetsGeometry raw) {
    final resolved = raw.resolve(Directionality.of(context));
    if (resolved.bottom >= MeridianSpace.lg) return resolved;
    return resolved.copyWith(bottom: MeridianSpace.lg);
  }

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
    final maxH = (size.height - insetV * 2) * widget.maxHeightFactor;
    final effectivePadding =
        widget.contentPadding ??
        EdgeInsets.symmetric(horizontal: edge, vertical: MeridianSpace.md);

    final dialogBody = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: widget.maxWidth,
        maxHeight: maxH > 220 ? maxH : size.height - insetV * 2,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, theme, mc, compact),
          Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          if (widget.scrollable)
            Flexible(
              child: _MeridianDialogScrollView(
                padding: _resolveScrollPadding(context, effectivePadding),
                child: widget.content,
              ),
            )
          else
            Flexible(
              child: Padding(padding: effectivePadding, child: widget.content),
            ),
          if (widget.actions.isNotEmpty) ...[
            Divider(height: 1, thickness: 1, color: mc.borderSubtle),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: edge,
                vertical: MeridianSpace.md,
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: MeridianSpace.sm,
                  runSpacing: MeridianSpace.xs,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: widget.actions,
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
          modal: true,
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
    final dark = theme.brightness == Brightness.dark;
    final hasCustomIconColor = widget.iconColor != null;
    final badgeBg = hasCustomIconColor
        ? widget.iconColor!.withValues(alpha: dark ? 0.16 : 0.12)
        : colorScheme.secondaryContainer;
    final badgeBorder = hasCustomIconColor
        ? Border.all(
            color: widget.iconColor!.withValues(alpha: dark ? 0.28 : 0.20),
          )
        : null;
    final resolvedIconColor =
        widget.iconColor ?? colorScheme.onSecondaryContainer;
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
          if (widget.icon != null) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: MeridianRadius.rSm,
                border: badgeBorder,
              ),
              child: Icon(
                widget.icon,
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
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: MeridianType.title,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (widget.subtitle != null &&
                    widget.subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: MeridianSpace.xxs),
                  Text(
                    widget.subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: MeridianType.caption,
                      height: 1.35,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (widget.titleTrailing != null) ...[
            const SizedBox(width: MeridianSpace.xs),
            widget.titleTrailing!,
          ],
          if (widget.showCloseButton) ...[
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
              onPressed: widget.onClose ?? () => Navigator.of(context).pop(),
            ),
          ],
        ],
      ),
    );
  }
}

class _MeridianDialogScrollView extends StatefulWidget {
  const _MeridianDialogScrollView({required this.padding, required this.child});

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  State<_MeridianDialogScrollView> createState() =>
      _MeridianDialogScrollViewState();
}

class _MeridianDialogScrollViewState extends State<_MeridianDialogScrollView> {
  final ScrollController _controller = ScrollController();
  final GlobalKey _scrollKey = GlobalKey();
  bool _isScrollable = false;
  bool _canScrollDown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncMetrics());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncMetrics([ScrollMetrics? metrics]) {
    if (!mounted) return;
    final ScrollMetrics? m =
        metrics ?? (_controller.hasClients ? _controller.position : null);
    if (m == null) return;
    final scrollable = m.maxScrollExtent > 1.0;
    final canScrollDown = scrollable && m.pixels < m.maxScrollExtent - 1.0;
    if (scrollable != _isScrollable || canScrollDown != _canScrollDown) {
      setState(() {
        _isScrollable = scrollable;
        _canScrollDown = canScrollDown;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scrollContent = SingleChildScrollView(
      key: _scrollKey,
      controller: _controller,
      padding: widget.padding,
      child: widget.child,
    );

    final masked = _canScrollDown
        ? ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              const fadeHeight = 24.0;
              final start = bounds.height <= fadeHeight
                  ? 0.0
                  : (bounds.height - fadeHeight) / bounds.height;
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.0, start, 1.0],
                colors: const [Colors.white, Colors.white, Colors.transparent],
              ).createShader(bounds);
            },
            child: scrollContent,
          )
        : scrollContent;

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) {
          _syncMetrics(notification.metrics);
        }
        return false;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) {
            _syncMetrics(notification.metrics);
          }
          return false;
        },
        child: Scrollbar(
          controller: _controller,
          thumbVisibility: _isScrollable,
          child: masked,
        ),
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
