import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../state/app_controller.dart';
import '../screens/theme_gallery_screen.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

/// 极简桌面标题栏：承载品牌标识、外观与主题入口、亮暗主题切换与原生窗口控制按钮。
///
/// 无底部分隔线，与侧边栏共同组成统一的圆角外框；Liquid Glass 模式下完全透明，
/// 让环境光背景自然流经标题栏与窗口控制按钮背后。
class AppTitleBar extends StatelessWidget {
  const AppTitleBar({super.key, required this.title, this.controller});

  final String title;
  final AppController? controller;

  void _openThemeGallery(BuildContext context, AppController ctrl) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ThemeGalleryScreen(controller: ctrl),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isGlass = context.isLiquidGlass;
    final ctrl = controller;
    final shellBg = isGlass
        ? Colors.transparent
        : colorScheme.surfaceContainerLow;

    return Material(
      color: shellBg,
      child: SizedBox(
        height: 48,
        child: Stack(
          children: [
            Positioned.fill(
              child: WindowCaption(
                brightness: theme.brightness,
                backgroundColor: Colors.transparent,
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const MeridianBrandMark(size: 28),
                    const SizedBox(width: 10),
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: theme.textTheme.titleMedium?.fontFamily,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (ctrl != null)
              Positioned(
                right: 146,
                top: 0,
                bottom: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: isGlass
                            ? colorScheme.primary.withValues(
                                alpha: isDark ? 0.18 : 0.12,
                              )
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(
                          MeridianTheme.radiusControl,
                        ),
                        border: isGlass
                            ? Border.all(
                                color: colorScheme.primary.withValues(
                                  alpha: isDark ? 0.36 : 0.24,
                                ),
                                width: 1,
                              )
                            : null,
                      ),
                      child: IconButton(
                        tooltip: '外观与主题',
                        onPressed: () => _openThemeGallery(context, ctrl),
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.palette_outlined,
                          size: 18,
                          color: isGlass
                              ? colorScheme.primary
                              : mc.inkSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    ValueListenableBuilder<bool>(
                      valueListenable: ctrl.darkModeListenable,
                      builder: (context, darkMode, _) {
                        return IconButton(
                          tooltip: darkMode ? '切换浅色主题' : '切换暗色主题',
                          onPressed: ctrl.toggleDarkMode,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 34,
                          ),
                          padding: EdgeInsets.zero,
                          icon: AnimatedSwitcher(
                            duration: MeridianMotion.duration(
                              context,
                              MeridianMotion.short2,
                            ),
                            switchInCurve: MeridianMotion.emphasizedDecelerate,
                            switchOutCurve: MeridianMotion.emphasizedAccelerate,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: RotationTransition(
                                    turns: Tween<double>(
                                      begin: 0.85,
                                      end: 1.0,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: Icon(
                              darkMode
                                  ? Icons.light_mode_outlined
                                  : Icons.dark_mode_outlined,
                              key: ValueKey<bool>(darkMode),
                              size: 19,
                              color: mc.inkSecondary,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
