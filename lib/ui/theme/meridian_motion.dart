import 'package:flutter/material.dart';

/// Material 3 标准时长、缓动曲线与无障碍动效开关工具。
///
/// 所有动效均为有限时长，严禁常驻无限循环动画；若系统开启「减少动态效果」
/// （[MediaQuery.disableAnimationsOf]），[duration] 自动返回 [Duration.zero]。
class MeridianMotion {
  const MeridianMotion._();

  // M3 缓动曲线
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve standardDecelerate = Curves.easeOutCubic;
  // 液态滑动曲线（起手干脆、末端丝滑落位，无过冲）
  static const Curve liquidGlide = Cubic(0.16, 1.0, 0.30, 1.0);

  // M3 时长阶梯
  static const Duration short1 = Duration(milliseconds: 100);
  static const Duration short2 = Duration(milliseconds: 150);
  static const Duration medium1 = Duration(milliseconds: 220);
  static const Duration medium2 = Duration(milliseconds: 280);
  static const Duration long1 = Duration(milliseconds: 350);

  /// 若系统开启减少动画则返回 [Duration.zero]，否则返回 [base]。
  static Duration duration(BuildContext context, Duration base) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;
}

/// M3 Fade-Through 轻量入场过渡：淡入 + 微缩放（0.985→1.0）+ 6px 纵向微位移。
///
/// 基于一次性 [TweenAnimationBuilder]，不产生常驻 ticker，确保 `pumpAndSettle()` 正常结束。
class MeridianFadeThrough extends StatelessWidget {
  const MeridianFadeThrough({
    super.key,
    required this.child,
    this.duration = MeridianMotion.medium1,
    this.curve = MeridianMotion.emphasizedDecelerate,
    this.beginScale = 0.985,
    this.offsetY = 6.0,
  });

  final Widget child;
  final Duration duration;
  final Curve curve;
  final double beginScale;
  final double offsetY;

  /// 供 [AnimatedSwitcher.transitionBuilder] 复用的 Fade-Through 过渡构造器。
  static Widget switcherTransition(Widget child, Animation<double> animation) {
    final curved = animation.drive(
      CurveTween(curve: MeridianMotion.emphasizedDecelerate),
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = MeridianMotion.duration(context, duration);
    if (effectiveDuration == Duration.zero) {
      return child;
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey<Key?>(child.key),
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: effectiveDuration,
      curve: curve,
      child: child,
      builder: (context, value, child) {
        final t = value.clamp(0.0, 1.0);
        final scale = beginScale + (1.0 - beginScale) * t;
        final dy = offsetY * (1.0 - t);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// 基于 [ClipRect] + [AnimatedSize] 的平滑展开/收起容器。
///
/// 当 [unmountWhenCollapsed] 为 true 时，折叠态不挂载子组件树以节省开销；
/// 否则使用 [Offstage] + [TickerMode] 保持子组件状态并避免隐藏时运行动画。
class MeridianExpandable extends StatelessWidget {
  const MeridianExpandable({
    super.key,
    required this.expanded,
    required this.child,
    this.duration = MeridianMotion.medium1,
    this.curve = MeridianMotion.emphasizedDecelerate,
    this.alignment = Alignment.topCenter,
    this.unmountWhenCollapsed = false,
  });

  final bool expanded;
  final Widget child;
  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;
  final bool unmountWhenCollapsed;

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = MeridianMotion.duration(context, duration);
    final Widget content;
    if (expanded) {
      content = child;
    } else if (unmountWhenCollapsed) {
      content = const SizedBox.shrink();
    } else {
      content = Offstage(
        offstage: true,
        child: TickerMode(enabled: false, child: child),
      );
    }

    return ClipRect(
      child: AnimatedSize(
        duration: effectiveDuration,
        reverseDuration: effectiveDuration,
        curve: curve,
        alignment: alignment,
        child: content,
      ),
    );
  }
}

/// 用于提示条与浮动按钮的平滑显隐容器（尺寸展开 + 淡入 + 轻微位移）。
class MeridianAnimatedVisibility extends StatelessWidget {
  const MeridianAnimatedVisibility({
    super.key,
    required this.visible,
    required this.child,
    this.duration = MeridianMotion.medium1,
    this.curve = MeridianMotion.emphasizedDecelerate,
    this.slideOffset = const Offset(0, -0.06),
  });

  final bool visible;
  final Widget child;
  final Duration duration;
  final Curve curve;
  final Offset slideOffset;

  @override
  Widget build(BuildContext context) {
    final effectiveDuration = MeridianMotion.duration(context, duration);
    return ClipRect(
      child: AnimatedSize(
        duration: effectiveDuration,
        reverseDuration: effectiveDuration,
        curve: curve,
        alignment: Alignment.topCenter,
        child: AnimatedOpacity(
          opacity: visible ? 1.0 : 0.0,
          duration: effectiveDuration,
          curve: curve,
          child: AnimatedSlide(
            offset: visible ? Offset.zero : slideOffset,
            duration: effectiveDuration,
            curve: curve,
            child: visible ? child : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// 基于 [showGeneralDialog] 的 M3 强调缩放（0.94→1.0）+ 淡入弹窗。
Future<T?> showMeridianDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
  Color? barrierColor,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Duration transitionDuration = const Duration(milliseconds: 200),
  Offset? anchorPoint,
}) {
  final effectiveDuration = MeridianMotion.duration(
    context,
    transitionDuration,
  );
  final resolvedBarrierColor =
      barrierColor ??
      Theme.of(context).colorScheme.scrim.withValues(alpha: 0.32);
  final resolvedBarrierLabel =
      barrierLabel ?? MaterialLocalizations.of(context).modalBarrierDismissLabel;
  final capturedThemes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: useRootNavigator).context,
  );

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: resolvedBarrierLabel,
    barrierColor: resolvedBarrierColor,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    transitionDuration: effectiveDuration,
    pageBuilder: (dialogContext, animation, secondaryAnimation) =>
        capturedThemes.wrap(builder(dialogContext)),
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      if (effectiveDuration == Duration.zero) {
        return child;
      }
      return AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final raw = animation.value;
          final t = animation.status == AnimationStatus.reverse
              ? 1.0 - MeridianMotion.emphasizedAccelerate.transform(1.0 - raw)
              : MeridianMotion.emphasizedDecelerate.transform(raw);
          final scale = 0.94 + 0.06 * t;
          return Opacity(
            opacity: t.clamp(0.0, 1.0),
            child: Transform.scale(scale: scale, child: child),
          );
        },
      );
    },
  );
}
