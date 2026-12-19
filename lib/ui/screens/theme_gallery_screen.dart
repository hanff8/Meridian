import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

/// 可选外观与主题工坊页面：对比 Material 3 与 Liquid Glass、切换明暗与背景氛围并实时预览。
class ThemeGalleryScreen extends StatelessWidget {
  const ThemeGalleryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.darkModeListenable,
        controller.visualStyleListenable,
        controller.glassBackdropListenable,
      ]),
      builder: (context, _) {
        final dark = controller.darkModeListenable.value;
        final style = controller.visualStyle;
        final backdrop = controller.glassBackdrop;
        final useGlassBg = style == AppVisualStyle.liquidGlass;
        final mc = context.mc;

        final scrollBody = SingleChildScrollView(
          padding: MeridianTheme.pagePadding(context),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1060),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StyleSection(
                    controller: controller,
                    currentStyle: style,
                    backdrop: backdrop,
                    dark: dark,
                  ),
                  const SizedBox(height: 16),
                  _AppearanceModeCard(controller: controller, dark: dark),
                  const SizedBox(height: 16),
                  _BackdropSection(
                    controller: controller,
                    currentBackdrop: backdrop,
                    currentStyle: style,
                    dark: dark,
                  ),
                  const SizedBox(height: 16),
                  _LiveGlassPreviewStage(
                    controller: controller,
                    backdrop: backdrop,
                    dark: dark,
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        );

        final isDesktop =
            !kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

        final content = SafeArea(
          top: false,
          child: scrollBody,
        );

        final headerDividerColor = useGlassBg
            ? Colors.white.withValues(alpha: dark ? 0.12 : 0.65)
            : mc.borderSubtle.withValues(alpha: 0.7);

        final styleBadge = MeridianPill(
          text: style.label,
          dotColor: useGlassBg ? mc.accent : mc.signalUp,
          fg: useGlassBg ? mc.accent : mc.signalUp,
          bg: useGlassBg ? mc.accentSoft : mc.signalUpSoft,
        );

        final scaffold = isDesktop
            ? Scaffold(
                backgroundColor: useGlassBg ? Colors.transparent : mc.canvas,
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 36,
                      child: WindowCaption(
                        brightness: Theme.of(context).brightness,
                        backgroundColor: Colors.transparent,
                      ),
                    ),
                    SizedBox(
                      height: 48,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: '返回',
                              icon: const Icon(Icons.arrow_back_rounded),
                              color: mc.inkPrimary,
                              onPressed: () =>
                                  Navigator.of(context).maybePop(),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                '外观与主题',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: styleBadge,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1, color: headerDividerColor),
                    Expanded(child: content),
                  ],
                ),
              )
            : Scaffold(
                backgroundColor: useGlassBg ? Colors.transparent : mc.canvas,
                appBar: AppBar(
                  backgroundColor: useGlassBg ? Colors.transparent : mc.surface,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  toolbarHeight: 52,
                  title: Text(
                    '外观与主题',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: mc.inkPrimary,
                    ),
                  ),
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Center(child: styleBadge),
                    ),
                  ],
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(1),
                    child: Divider(height: 1, color: headerDividerColor),
                  ),
                ),
                body: content,
              );

        return useGlassBg
            ? MeridianGlassBackground(
                backdrop: backdrop,
                dark: dark,
                child: scaffold,
              )
            : scaffold;
      },
    );
  }
}

class _StyleSection extends StatelessWidget {
  const _StyleSection({
    required this.controller,
    required this.currentStyle,
    required this.backdrop,
    required this.dark,
  });

  final AppController controller;
  final AppVisualStyle currentStyle;
  final LiquidGlassBackdrop backdrop;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MeridianSectionHeader(
          title: '主题风格',
          icon: Icons.palette_outlined,
        ),
        const SizedBox(height: 4),
        Text(
          '即时切换整站卡片、面板与视觉层级，设置自动保存至软件偏好。',
          style: TextStyle(fontSize: 12.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 680;
            final m3Card = _StylePreviewCard(
              style: AppVisualStyle.material3,
              selected: currentStyle == AppVisualStyle.material3,
              onTap: () => controller.setVisualStyle(AppVisualStyle.material3),
              preview: _Material3MiniPreview(dark: dark),
            );
            final glassCard = _StylePreviewCard(
              style: AppVisualStyle.liquidGlass,
              selected: currentStyle == AppVisualStyle.liquidGlass,
              onTap: () =>
                  controller.setVisualStyle(AppVisualStyle.liquidGlass),
              preview: _LiquidGlassMiniPreview(backdrop: backdrop, dark: dark),
            );
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: m3Card),
                  const SizedBox(width: 12),
                  Expanded(child: glassCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                m3Card,
                const SizedBox(height: 12),
                glassCard,
              ],
            );
          },
        ),
      ],
    );
  }
}

class _StylePreviewCard extends StatelessWidget {
  const _StylePreviewCard({
    required this.style,
    required this.selected,
    required this.onTap,
    required this.preview,
  });

  final AppVisualStyle style;
  final bool selected;
  final VoidCallback onTap;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      button: true,
      selected: selected,
      label: style.label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(MeridianTheme.radiusCard),
          onTap: onTap,
          child: MeridianCard(
            radius: MeridianTheme.radiusCard,
            highlighted: selected,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(MeridianTheme.radiusControl),
                  child: SizedBox(height: 132, child: preview),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            style.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: mc.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            style.summary,
                            style: TextStyle(
                              fontSize: 12,
                              color: mc.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (selected)
                      MeridianPill(
                        text: '当前使用',
                        icon: Icons.check_rounded,
                        fg: mc.accent,
                        bg: mc.accentSoft,
                      )
                    else
                      MeridianPill(
                        text: '切换',
                        fg: mc.inkMuted,
                        bg: mc.surfaceRecessed,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Material3MiniPreview extends StatelessWidget {
  const _Material3MiniPreview({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final colors = dark ? MeridianColors.dark : MeridianColors.light;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.canvas,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors.signalUp,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Tonal Surface',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: colors.inkPrimary,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '默认',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: colors.accent,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius:
                          BorderRadius.circular(MeridianTheme.radiusControl),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 44,
                          height: 6,
                          decoration: BoxDecoration(
                            color: colors.inkPrimary.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 72,
                          height: 5,
                          decoration: BoxDecoration(
                            color: colors.inkMuted.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 64,
                  height: 46,
                  decoration: BoxDecoration(
                    color: colors.accent,
                    borderRadius:
                        BorderRadius.circular(MeridianTheme.radiusControl),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '连接',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LiquidGlassMiniPreview extends StatelessWidget {
  const _LiquidGlassMiniPreview({
    required this.backdrop,
    required this.dark,
  });

  final LiquidGlassBackdrop backdrop;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final colors = dark ? MeridianColors.dark : MeridianColors.light;
    final glassSettings = MeridianGlassSurface.settingsFor(
      dark: dark,
      accent: colors.accent,
    );
    return MeridianGlassBackground(
      backdrop: backdrop,
      dark: dark,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 13, color: colors.accent),
                const SizedBox(width: 5),
                Text(
                  'Glass Specular',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: colors.inkPrimary,
                  ),
                ),
              ],
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: GlassCard(
                    useOwnLayer: true,
                    quality: GlassQuality.standard,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    shape: const LiquidRoundedSuperellipse(
                      borderRadius: MeridianTheme.radiusControl,
                    ),
                    settings: glassSettings,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 6,
                          decoration: BoxDecoration(
                            color: colors.inkPrimary.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 68,
                          height: 5,
                          decoration: BoxDecoration(
                            color: colors.inkSecondary.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GlassButton.custom(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  height: 40,
                  width: 64,
                  stretch: 0.15,
                  style: GlassButtonStyle.prominent,
                  shape: const LiquidRoundedSuperellipse(
                    borderRadius: MeridianTheme.radiusControl,
                  ),
                  settings: MeridianGlassSurface.settingsFor(
                    dark: dark,
                    accent: colors.accent,
                    highlighted: true,
                  ),
                  onTap: () {},
                  child: Text(
                    '预览',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppearanceModeCard extends StatelessWidget {
  const _AppearanceModeCard({required this.controller, required this.dark});

  final AppController controller;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: MeridianTheme.radiusCard,
      padding: EdgeInsets.all(MeridianTheme.isCompact(context) ? 14 : 18),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '明暗外观',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                dark ? '当前为深色外观' : '当前为浅色外观',
                style: TextStyle(fontSize: 12, color: mc.inkMuted),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.light_mode_outlined, size: 16),
                label: const Text('浅色外观'),
                selected: !dark,
                onSelected: (_) {
                  if (dark) controller.toggleDarkMode();
                },
              ),
              ChoiceChip(
                avatar: const Icon(Icons.dark_mode_outlined, size: 16),
                label: const Text('深色外观'),
                selected: dark,
                onSelected: (_) {
                  if (!dark) controller.toggleDarkMode();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BackdropSection extends StatelessWidget {
  const _BackdropSection({
    required this.controller,
    required this.currentBackdrop,
    required this.currentStyle,
    required this.dark,
  });

  final AppController controller;
  final LiquidGlassBackdrop currentBackdrop;
  final AppVisualStyle currentStyle;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianSectionHeader(
          title: 'Liquid Glass 背景氛围',
          icon: Icons.gradient_rounded,
          badge: currentStyle == AppVisualStyle.liquidGlass
              ? null
              : MeridianPill(
                  text: '切换为液态玻璃后生效',
                  fg: mc.inkMuted,
                  bg: mc.surfaceRecessed,
                ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final crossCount = constraints.maxWidth >= 680 ? 4 : 2;
            final spacing = 10.0;
            final itemWidth =
                (constraints.maxWidth - spacing * (crossCount - 1)) /
                crossCount;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final item in LiquidGlassBackdrop.values)
                  SizedBox(
                    width: itemWidth,
                    child: _BackdropSwatchCard(
                      backdrop: item,
                      dark: dark,
                      selected: item == currentBackdrop,
                      onTap: () => controller.setGlassBackdrop(item),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _BackdropSwatchCard extends StatelessWidget {
  const _BackdropSwatchCard({
    required this.backdrop,
    required this.dark,
    required this.selected,
    required this.onTap,
  });

  final LiquidGlassBackdrop backdrop;
  final bool dark;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      button: true,
      selected: selected,
      label: backdrop.label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: mc.surface,
              borderRadius: BorderRadius.circular(MeridianTheme.radiusControl),
              border: Border.all(
                color: selected ? mc.accent : mc.borderSubtle,
                width: selected ? 1.5 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(MeridianTheme.radiusBadge),
                  child: SizedBox(
                    height: 54,
                    child: MeridianGlassBackground(
                      backdrop: backdrop,
                      dark: dark,
                      child: selected
                          ? Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: mc.accent,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check_rounded,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    backdrop.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? mc.accent : mc.inkPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveGlassPreviewStage extends StatefulWidget {
  const _LiveGlassPreviewStage({
    required this.controller,
    required this.backdrop,
    required this.dark,
  });

  final AppController controller;
  final LiquidGlassBackdrop backdrop;
  final bool dark;

  @override
  State<_LiveGlassPreviewStage> createState() => _LiveGlassPreviewStageState();
}

class _LiveGlassPreviewStageState extends State<_LiveGlassPreviewStage> {
  static const List<String> _modeLabels = ['规则', '全局', '直连'];

  int _previewModeIndex = 0;
  bool _previewSystemProxy = true;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final dark = widget.dark;
    final compact = MeridianTheme.isCompact(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final connected = widget.controller.isConnected;
        final activeConfigName =
            widget.controller.activeKernelConfig?.name ?? '未选择配置';
        final statusColor = connected ? mc.signalUp : mc.inkMuted;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MeridianSectionHeader(
              title: '实时 Liquid Glass 组件预览台',
              icon: Icons.layers_outlined,
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(MeridianTheme.radiusStage),
              child: MeridianGlassBackground(
                backdrop: widget.backdrop,
                dark: dark,
                child: Padding(
                  padding: EdgeInsets.all(compact ? 14 : 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: dark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.white.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: dark
                                  ? Colors.white.withValues(alpha: 0.18)
                                  : Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.layers_rounded,
                                size: 13,
                                color: mc.accent,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  '静态浮层 Premium 折光 · 滚动卡片 Standard 轻量着色器',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: mc.inkPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      MeridianGlassChromePanel(
                        radius: MeridianTheme.radiusFloatingRail,
                        padding: EdgeInsets.all(compact ? 14 : 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const MeridianBrandMark(size: 24),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Meridian 控制面',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: mc.inkPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(
                                      alpha: dark ? 0.18 : 0.14,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: statusColor.withValues(alpha: 0.32),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 7,
                                        height: 7,
                                        decoration: BoxDecoration(
                                          color: statusColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        connected ? '已连接' : '未连接',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: connected
                                              ? mc.signalUp
                                              : mc.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final segmentedWidth =
                                    constraints.maxWidth < 252
                                    ? constraints.maxWidth
                                    : 240.0;
                                return Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: segmentedWidth,
                                      // GlassContainer 会向子树注入 avoidsRefraction: true，
                                      // 导致 AnimatedGlassIndicator 在静止态隐藏背景指示胶囊；
                                      // 这里显式覆写为 false 并使用 standard 路径，在不额外
                                      // 创建 AdaptiveLiquidGlassLayer 的前提下确保滑块清晰可见。
                                      child: InheritedLiquidGlass(
                                        settings:
                                            MeridianGlassSurface.settingsFor(
                                              dark: dark,
                                              accent: mc.accent,
                                            ),
                                        quality: GlassQuality.standard,
                                        avoidsRefraction: false,
                                        child: GlassSegmentedControl(
                                          useOwnLayer: false,
                                          quality: GlassQuality.standard,
                                          height: 36,
                                          borderRadius:
                                              MeridianTheme.radiusControl,
                                          selectedIndex: _previewModeIndex,
                                          onSegmentSelected: (index) {
                                            setState(
                                              () => _previewModeIndex = index,
                                            );
                                          },
                                          selectedTextStyle: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                          unselectedTextStyle: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: dark
                                                ? Colors.white.withValues(
                                                    alpha: 0.74,
                                                  )
                                                : mc.inkPrimary.withValues(
                                                    alpha: 0.78,
                                                  ),
                                          ),
                                          backgroundColor: dark
                                              ? const Color(0xA6060D1C)
                                              : Colors.white.withValues(
                                                  alpha: 0.56,
                                                ),
                                          indicatorColor: dark
                                              ? Colors.white.withValues(
                                                  alpha: 0.36,
                                                )
                                              : mc.accent.withValues(
                                                  alpha: 0.92,
                                                ),
                                          segments: const [
                                            GlassSegment(label: '规则'),
                                            GlassSegment(label: '全局'),
                                            GlassSegment(label: '直连'),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '系统代理',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: mc.inkPrimary,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        GlassSwitch(
                                          value: _previewSystemProxy,
                                          useOwnLayer: false,
                                          enableHaptics: false,
                                          activeColor: mc.accent,
                                          onChanged: (value) {
                                            setState(
                                              () => _previewSystemProxy = value,
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                    GlassButton.custom(
                                      useOwnLayer: false,
                                      height: 36,
                                      stretch: 0.15,
                                      style: GlassButtonStyle.prominent,
                                      shape: const LiquidRoundedSuperellipse(
                                        borderRadius:
                                            MeridianTheme.radiusControl,
                                      ),
                                      onTap: () => widget.controller
                                          .setVisualStyle(
                                            AppVisualStyle.liquidGlass,
                                          ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                        child: Text(
                                          '应用液态玻璃',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: mc.inkPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '当前激活配置：$activeConfigName',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: mc.inkSecondary,
                                  ),
                                ),
                                Text(
                                  '模式：${_modeLabels[_previewModeIndex]} · '
                                  '${_previewSystemProxy ? '代理已开启' : '代理已关闭'} · 共享单层采样',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: mc.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
