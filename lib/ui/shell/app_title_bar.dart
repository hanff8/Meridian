import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

/// 极简桌面标题栏：承载品牌标识、亮暗主题切换与原生窗口控制按钮。
///
/// 运行状态与端口统一由侧边栏底部状态坞展示，标题栏不再重复堆叠状态胶囊。
class AppTitleBar extends StatelessWidget {
  const AppTitleBar({super.key, required this.title, this.controller});

  final String title;
  final AppController? controller;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final ctrl = controller;

    return Material(
      color: mc.sidebarBg,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: mc.border, width: 1)),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: WindowCaption(
                brightness: Theme.of(context).brightness,
                backgroundColor: mc.sidebarBg,
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const MeridianBrandMark(size: 28),
                    const SizedBox(width: 10),
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: Theme.of(
                          context,
                        ).textTheme.titleMedium?.fontFamily,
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
                child: ValueListenableBuilder<bool>(
                  valueListenable: ctrl.darkModeListenable,
                  builder: (context, isDark, _) {
                    return Center(
                      child: IconButton(
                        tooltip: isDark ? '切换浅色主题' : '切换暗色主题',
                        onPressed: ctrl.toggleDarkMode,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 38,
                          height: 36,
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
                            isDark
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined,
                            key: ValueKey<bool>(isDark),
                            size: 19,
                            color: mc.inkSecondary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
