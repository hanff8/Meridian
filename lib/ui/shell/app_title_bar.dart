import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

/// 沉浸式桌面标题栏：承载品牌标识、核心状态与主题切换以及原生窗口控制按钮。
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
        height: 40,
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
                    const MeridianBrandMark(size: 22),
                    const SizedBox(width: 9),
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: mc.surface,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: mc.border),
                      ),
                      child: Text(
                        'sing-box',
                        style: MeridianTheme.mono(
                          size: 10,
                          weight: FontWeight.w600,
                          color: mc.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (ctrl != null)
              Positioned(
                right: 148,
                top: 0,
                bottom: 0,
                child: ListenableBuilder(
                  listenable: ctrl,
                  builder: (context, _) {
                    final connected = ctrl.isConnected;
                    final state = ctrl.lifecycleState;
                    final statusColor = switch (state) {
                      TunnelLifecycleState.connected => mc.signalUp,
                      TunnelLifecycleState.starting ||
                      TunnelLifecycleState.stopping => mc.warning,
                      TunnelLifecycleState.error => mc.danger,
                      TunnelLifecycleState.disconnected => mc.inkMuted,
                    };
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: connected ? mc.signalUpSoft : mc.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: connected
                                  ? mc.signalUp.withValues(alpha: 0.35)
                                  : mc.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                  boxShadow: connected
                                      ? [
                                          BoxShadow(
                                            color: mc.signalUp.withValues(
                                              alpha: 0.55,
                                            ),
                                            blurRadius: 5,
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${state.label} · :${ctrl.effectiveMixedPort}',
                                style: MeridianTheme.mono(
                                  size: 10.5,
                                  weight: FontWeight.w600,
                                  color: connected
                                      ? mc.signalUp
                                      : mc.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Tooltip(
                          message: ctrl.settings.darkMode ? '切换浅色主题' : '切换暗色主题',
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: ctrl.toggleDarkMode,
                              child: Container(
                                width: 28,
                                height: 26,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: mc.surface,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: mc.border),
                                ),
                                child: Icon(
                                  ctrl.settings.darkMode
                                      ? Icons.light_mode_outlined
                                      : Icons.dark_mode_outlined,
                                  size: 14,
                                  color: mc.inkSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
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
