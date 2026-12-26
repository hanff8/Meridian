import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'core/engine/core_watchdog.dart';
import 'core/models/app_settings.dart';
import 'state/app_controller.dart';
import 'ui/shell/meridian_shell.dart';
import 'ui/theme/meridian_glass.dart';
import 'ui/theme/meridian_motion.dart';
import 'ui/theme/meridian_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.environment.containsKey('FLUTTER_TEST')) {
    try {
      await LiquidGlassWidgets.initialize(enablePerformanceMonitor: kDebugMode);
    } catch (_) {}
  }
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await windowManager.ensureInitialized();
    const WindowOptions windowOptions = WindowOptions(
      size: Size(1280, 820),
      minimumSize: Size(920, 640),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
  final controller = AppController();
  try {
    await controller.initialize();
  } catch (error, stack) {
    // 启动期异常（典型是数据目录不可写）不能让窗口停在白屏：
    // 记录后继续进入 UI，由顶部告警条呈现原因。
    controller.reportStartupError(error, stack);
  }
  final storageError = controller.storage.lastWriteError;
  if (storageError != null) {
    controller.reportStorageWarning(storageError);
  }
  runApp(MeridianApp(controller: controller));
}

class MeridianApp extends StatefulWidget {
  const MeridianApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<MeridianApp> createState() => _MeridianAppState();
}

class _MeridianAppState extends State<MeridianApp> with WindowListener {
  AppLifecycleListener? _lifecycleListener;
  ProcessSignalGuard? _signalGuard;
  bool _windowListenerAttached = false;
  bool _windowVisible = true;
  bool _windowMinimized = false;

  static bool get _supportsWindowManager =>
      !kIsWeb &&
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  void _updateVisibility({bool? visible, bool? minimized}) {
    if (visible != null) _windowVisible = visible;
    if (minimized != null) _windowMinimized = minimized;
    widget.controller.setWindowVisibility(
      visible: _windowVisible,
      minimized: _windowMinimized,
    );
  }

  @override
  void initState() {
    super.initState();
    if (_supportsWindowManager) {
      windowManager.addListener(this);
      _windowListenerAttached = true;
    }
    _lifecycleListener = AppLifecycleListener(
      onHide: () => _updateVisibility(visible: false),
      onShow: () => _updateVisibility(visible: true),
      onPause: () => _updateVisibility(visible: false),
      onResume: () => _updateVisibility(visible: true, minimized: false),
      onExitRequested: () async {
        await widget.controller.shutdown();
        return AppExitResponse.exit;
      },
    );
    // 用户主动关窗由 onExitRequested 覆盖；SIGTERM/SIGINT（注销、supervisor
    // 停止、终端 Ctrl-C）不会触发它，必须单独接管，否则系统代理与内核会
    // 被留在后台。
    _signalGuard = ProcessSignalGuard(onShutdown: widget.controller.shutdown)
      ..start();
  }

  @override
  void onWindowMinimize() {
    _updateVisibility(minimized: true);
  }

  @override
  void onWindowRestore() {
    _updateVisibility(visible: true, minimized: false);
  }

  @override
  void onWindowFocus() {
    _updateVisibility(visible: true, minimized: false);
  }

  @override
  void dispose() {
    if (_windowListenerAttached) {
      windowManager.removeListener(this);
      _windowListenerAttached = false;
    }
    _signalGuard?.dispose();
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    // 根节点只监听主题明暗与视觉风格：其余状态由页面 / 子 Notifier 局部监听，
    // 高频遥测与日志不会再把整个 MaterialApp 重建一遍。
    return ListenableBuilder(
      listenable: Listenable.merge([
        ctrl.darkModeListenable,
        ctrl.visualStyleListenable,
        ctrl.glassBackdropListenable,
      ]),
      builder: (context, _) {
        final dark = ctrl.darkModeListenable.value;
        final isGlass = ctrl.visualStyle == AppVisualStyle.liquidGlass;
        return LiquidGlassWidgets.wrap(
          adaptiveQuality: MeridianGlassTheme.shouldUseAdaptiveQuality,
          adaptiveConfig: const GlassAdaptiveScopeConfig(
            initialQuality: GlassQuality.premium,
            minQuality: GlassQuality.minimal,
            maxQuality: GlassQuality.premium,
            allowStepUp: true,
          ),
          theme: MeridianGlassTheme.themeData(dark: dark),
          child: MeridianThemeStyleScope(
            visualStyle: ctrl.visualStyle,
            glassBackdrop: ctrl.glassBackdrop,
            child: MaterialApp(
              title: 'Meridian',
              debugShowCheckedModeBanner: false,
              locale: const Locale('zh', 'CN'),
              supportedLocales: const <Locale>[
                Locale('zh', 'CN'),
                Locale('en', 'US'),
              ],
              localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: MeridianTheme.build(dark: false, liquidGlass: isGlass),
              darkTheme: MeridianTheme.build(dark: true, liquidGlass: isGlass),
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              themeAnimationDuration: const Duration(milliseconds: 220),
              themeAnimationCurve: Curves.easeOutCubic,
              home: MeridianGlassLightHost(
                child: _StartupNoticeGate(
                  controller: ctrl,
                  child: MeridianShell(controller: ctrl),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 启动期异常的可视提示：仍进入主界面，但顶部常驻一条可关闭的告警条，
/// 避免数据目录不可写时用户只看到白屏、无从判断原因。
class _StartupNoticeGate extends StatelessWidget {
  const _StartupNoticeGate({required this.controller, required this.child});

  final AppController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 只重建告警条本身；`child` 是同一个 widget 实例，MeridianShell 子树
    // 不会因为 controller 通知而重建。
    return ListenableBuilder(
      listenable: controller,
      child: child,
      builder: (context, child) {
        final message = controller.startupWarning;
        final mc = context.mc;
        return Column(
          children: [
            MeridianAnimatedVisibility(
              visible: message != null,
              child: message == null
                  ? const SizedBox.shrink()
                  : Material(
                      color: mc.warningSoft,
                      child: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: mc.warning,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  message,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    color: mc.inkPrimary,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: '关闭提示',
                                iconSize: 16,
                                color: mc.inkSecondary,
                                onPressed: controller.dismissStartupWarning,
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            Expanded(child: child!),
          ],
        );
      },
    );
  }
}
