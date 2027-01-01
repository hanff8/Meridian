import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'meridian_tokens.dart';

export 'meridian_tokens.dart';

@immutable
class MeridianColors extends ThemeExtension<MeridianColors> {
  const MeridianColors({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceRecessed,
    required this.surfaceHover,
    required this.sidebarBg,
    required this.border,
    required this.borderSubtle,
    required this.borderStrong,
    required this.cardShadow,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.accentEnd,
    required this.accentSoft,
    required this.signalUp,
    required this.signalUpEnd,
    required this.signalUpSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceRecessed;
  final Color surfaceHover;
  final Color sidebarBg;
  final Color border;
  final Color borderSubtle;
  final Color borderStrong;
  final Color cardShadow;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color accentEnd;
  final Color accentSoft;
  final Color signalUp;
  final Color signalUpEnd;
  final Color signalUpSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;

  static const light = MeridianColors(
    canvas: Color(0xFFF3F6FC),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceRecessed: Color(0xFFF0F4FA),
    surfaceHover: Color(0xFFEAF0FB),
    sidebarBg: Color(0xFFFFFFFF),
    border: Color(0xFFDFE6F1),
    borderSubtle: Color(0xFFE9EEF6),
    borderStrong: Color(0xFFBDCADE),
    cardShadow: Color(0x090D285F),
    inkPrimary: Color(0xFF13223E),
    inkSecondary: Color(0xFF45546F),
    inkMuted: Color(0xFF60708A),
    accent: Color(0xFF2357DC),
    accentEnd: Color(0xFF4159DA),
    accentSoft: Color(0x142657E5),
    signalUp: Color(0xFF00836B),
    signalUpEnd: Color(0xFF079C89),
    signalUpSoft: Color(0x14008A74),
    warning: Color(0xFFB15C09),
    warningSoft: Color(0x16DA750A),
    danger: Color(0xFFCA334B),
    dangerSoft: Color(0x13CF3451),
  );

  static const dark = MeridianColors(
    canvas: Color(0xFF0B1120),
    surface: Color(0xFF141E32),
    surfaceElevated: Color(0xFF1C2941),
    surfaceRecessed: Color(0xFF10182A),
    surfaceHover: Color(0xFF20314D),
    sidebarBg: Color(0xFF10192B),
    border: Color(0xFF27354F),
    borderSubtle: Color(0xFF202E46),
    borderStrong: Color(0xFF465775),
    cardShadow: Color(0x16040710),
    inkPrimary: Color(0xFFF0F5FF),
    inkSecondary: Color(0xFFB5C4DD),
    inkMuted: Color(0xFF92A5C1),
    accent: Color(0xFF82AAFF),
    accentEnd: Color(0xFFA9A4FF),
    accentSoft: Color(0x26648CFF),
    signalUp: Color(0xFF4CD9B7),
    signalUpEnd: Color(0xFF60E0C0),
    signalUpSoft: Color(0x194CE4BE),
    warning: Color(0xFFFFC26C),
    warningSoft: Color(0x1DF3AD41),
    danger: Color(0xFFFF8091),
    dangerSoft: Color(0x1EF45676),
  );

  // 控制台的经纬网与主按钮共用高对比度的品牌色。
  Color get ocean => canvas.computeLuminance() < .4
      ? const Color(0xFF0D2468)
      : const Color(0xFF153AB4);
  Color get sky => canvas.computeLuminance() < .4
      ? const Color(0xFF2354BC)
      : const Color(0xFF267AEE);
  Color get onOcean => const Color(0xFFFFFFFF);
  Color get routeLight => const Color(0xFF8EEAFF);
  Color get brand => const Color(0xFF204DD1);

  Color latencyColor(int? ms) {
    if (ms == null || ms <= 0) return inkMuted;
    if (ms < 130) return signalUp;
    if (ms < 280) return warning;
    return danger;
  }

  Color latencyBg(int? ms) {
    if (ms == null || ms <= 0) return surfaceRecessed;
    if (ms < 130) return signalUpSoft;
    if (ms < 280) return warningSoft;
    return dangerSoft;
  }

  @override
  MeridianColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceRecessed,
    Color? surfaceHover,
    Color? sidebarBg,
    Color? border,
    Color? borderSubtle,
    Color? borderStrong,
    Color? cardShadow,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
    Color? accent,
    Color? accentEnd,
    Color? accentSoft,
    Color? signalUp,
    Color? signalUpEnd,
    Color? signalUpSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
  }) {
    return MeridianColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceRecessed: surfaceRecessed ?? this.surfaceRecessed,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      sidebarBg: sidebarBg ?? this.sidebarBg,
      border: border ?? this.border,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      cardShadow: cardShadow ?? this.cardShadow,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      accent: accent ?? this.accent,
      accentEnd: accentEnd ?? this.accentEnd,
      accentSoft: accentSoft ?? this.accentSoft,
      signalUp: signalUp ?? this.signalUp,
      signalUpEnd: signalUpEnd ?? this.signalUpEnd,
      signalUpSoft: signalUpSoft ?? this.signalUpSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
    );
  }

  @override
  MeridianColors lerp(ThemeExtension<MeridianColors>? other, double t) {
    if (other is! MeridianColors) return this;
    return MeridianColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceRecessed: Color.lerp(surfaceRecessed, other.surfaceRecessed, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      sidebarBg: Color.lerp(sidebarBg, other.sidebarBg, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      cardShadow: Color.lerp(cardShadow, other.cardShadow, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentEnd: Color.lerp(accentEnd, other.accentEnd, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      signalUp: Color.lerp(signalUp, other.signalUp, t)!,
      signalUpEnd: Color.lerp(signalUpEnd, other.signalUpEnd, t)!,
      signalUpSoft: Color.lerp(signalUpSoft, other.signalUpSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
    );
  }
}

extension MeridianContextExt on BuildContext {
  MeridianColors get mc =>
      Theme.of(this).extension<MeridianColors>() ?? MeridianColors.light;
}

class MeridianTheme {
  /// 统一圆角令牌（供卡片、浮层舞台、悬浮导航栏、控件与徽章复用）。
  static const double radiusFloatingRail = MeridianRadius.xl;
  static const double radiusStage = MeridianRadius.lg;
  static const double radiusCard = MeridianRadius.lg;
  static const double radiusControl = MeridianRadius.md;
  static const double radiusBadge = MeridianRadius.sm;

  static List<String> get _sansFallback => <String>[
    'MeridianSans',
    if (!kIsWeb && Platform.isMacOS) ...['.AppleSystemUIFont', 'PingFang SC'],
    if (!kIsWeb && Platform.isWindows) ...['Microsoft YaHei UI', 'Segoe UI'],
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  static List<String> get monoFamilies => <String>[
    if (!kIsWeb && (Platform.isMacOS || Platform.isIOS)) 'SF Mono',
    'JetBrains Mono',
    'Menlo',
    'Consolas',
    'monospace',
  ];

  /// 窄屏（手机竖屏）判定，与各页自适应边距和紧凑布局保持统一。
  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 600;

  /// 页面外边距：宽屏（>= 960）24px，窄屏 16px，严格落在 4/8pt 栅格上。
  static EdgeInsets pagePadding(BuildContext context) => EdgeInsets.all(
    MediaQuery.sizeOf(context).width >= 960
        ? MeridianSpace.lg
        : MeridianSpace.md,
  );

  /// 使用 M3 tonal surface 层级与 1px 细描边替代高斯模糊阴影，
  /// 消除滚动列表中大量卡片的 GPU 离屏模糊开销。
  static List<BoxShadow> cardShadowFor(MeridianColors mc) => const <BoxShadow>[];

  static TextStyle mono({
    double size = MeridianType.label,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double height = 1.35,
  }) {
    return TextStyle(
      fontFamily: monoFamilies.first,
      fontFamilyFallback: [...monoFamilies, ..._sansFallback],
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle tabular({
    double size = MeridianType.body,
    FontWeight weight = FontWeight.w600,
    Color? color,
    double height = 1.25,
  }) {
    return TextStyle(
      fontFamily: _sansFallback.first,
      fontFamilyFallback: _sansFallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static final ThemeData _lightTheme = _buildTheme(dark: false);
  static final ThemeData _darkTheme = _buildTheme(dark: true);
  static final ThemeData _lightGlassTheme = _buildTheme(
    dark: false,
    liquidGlass: true,
  );
  static final ThemeData _darkGlassTheme = _buildTheme(
    dark: true,
    liquidGlass: true,
  );

  static ThemeData build({required bool dark, bool liquidGlass = false}) {
    if (liquidGlass) {
      return dark ? _darkGlassTheme : _lightGlassTheme;
    }
    return dark ? _darkTheme : _lightTheme;
  }

  static ThemeData _buildTheme({required bool dark, bool liquidGlass = false}) {
    final palette = dark ? MeridianColors.dark : MeridianColors.light;
    final brightness = dark ? Brightness.dark : Brightness.light;
    final sans = _sansFallback;
    final primaryFont = sans.first;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: palette.accent,
      onPrimary: dark ? palette.canvas : palette.onOcean,
      primaryContainer: dark
          ? const Color(0xFF1F3A6D)
          : const Color(0xFFDCE6FF),
      onPrimaryContainer: dark
          ? const Color(0xFFDCE6FF)
          : const Color(0xFF0C2566),
      secondary: palette.signalUp,
      onSecondary: dark ? const Color(0xFF062821) : Colors.white,
      secondaryContainer: dark
          ? const Color(0xFF223456)
          : const Color(0xFFDCE6FA),
      onSecondaryContainer: dark
          ? const Color(0xFFD6E4FF)
          : const Color(0xFF112B5E),
      tertiary: palette.accentEnd,
      onTertiary: dark ? const Color(0xFF18144A) : Colors.white,
      tertiaryContainer: dark
          ? const Color(0xFF2C2F66)
          : const Color(0xFFE2E6FF),
      onTertiaryContainer: dark
          ? const Color(0xFFE2E6FF)
          : const Color(0xFF1A2264),
      error: palette.danger,
      onError: dark ? const Color(0xFF450A17) : Colors.white,
      errorContainer: dark
          ? const Color(0xFF521825)
          : const Color(0xFFFDE4E8),
      onErrorContainer: dark
          ? const Color(0xFFFFD8DE)
          : const Color(0xFF691122),
      surface: palette.surface,
      onSurface: palette.inkPrimary,
      onSurfaceVariant: palette.inkSecondary,
      surfaceContainerLowest: dark
          ? const Color(0xFF090E1B)
          : const Color(0xFFFFFFFF),
      surfaceContainerLow: dark
          ? palette.surface
          : const Color(0xFFFCFDFF),
      surfaceContainer: dark
          ? const Color(0xFF182339)
          : const Color(0xFFF1F5FB),
      surfaceContainerHigh: dark
          ? palette.surfaceElevated
          : const Color(0xFFFAFBFD),
      surfaceContainerHighest: dark
          ? const Color(0xFF233350)
          : const Color(0xFFE6ECF5),
      outline: palette.borderStrong,
      outlineVariant: palette.border,
      inverseSurface: palette.inkPrimary,
      onInverseSurface: palette.surface,
      inversePrimary: dark
          ? const Color(0xFF2357DC)
          : const Color(0xFFA6C1FF),
      scrim: const Color(0xFF000000),
      shadow: const Color(0xFF000000),
    );

    final textTheme = TextTheme(
      titleLarge: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
        color: colorScheme.onSurface,
      ),
      titleMedium: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.15,
        color: colorScheme.onSurface,
      ),
      titleSmall: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
      ),
      bodyLarge: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: colorScheme.onSurface,
      ),
      bodyMedium: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: colorScheme.onSurfaceVariant,
      ),
      bodySmall: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: palette.inkMuted,
      ),
      labelLarge: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
      ),
      labelMedium: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurfaceVariant,
      ),
      labelSmall: TextStyle(
        fontFamily: primaryFont,
        fontFamilyFallback: sans,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: palette.inkMuted,
      ),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: primaryFont,
      fontFamilyFallback: sans,
      scaffoldBackgroundColor: palette.canvas,
      colorScheme: colorScheme,
      textTheme: textTheme,
    );

    final buttonRadius = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusControl),
    );

    return base.copyWith(
      extensions: <ThemeExtension<dynamic>>[palette],
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.canvas,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: textTheme.titleMedium,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorShape: const StadiumBorder(),
        indicatorColor: colorScheme.secondaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: primaryFont,
            fontFamilyFallback: sans,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            color: selected
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: MeridianIconSize.lg,
            color: states.contains(WidgetState.selected)
                ? colorScheme.onSecondaryContainer
                : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: colorScheme.primary,
        unselectedLabelColor: colorScheme.onSurfaceVariant,
        dividerColor: colorScheme.outlineVariant,
        indicatorColor: colorScheme.primary,
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(MeridianRadius.xs),
          ),
        ),
        splashBorderRadius: MeridianRadius.rMd,
        labelStyle: textTheme.labelLarge,
        unselectedLabelStyle: textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w400,
        ),
      ),
      dividerColor: palette.borderSubtle.withValues(alpha: 0.7),
      dividerTheme: DividerThemeData(
        color: palette.borderSubtle.withValues(alpha: 0.7),
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          side: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          minimumSize: const Size(0, 36),
          textStyle: TextStyle(
            fontFamily: primaryFont,
            fontFamilyFallback: sans,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          backgroundColor: colorScheme.surfaceContainerLow,
          side: BorderSide(color: colorScheme.outlineVariant),
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          minimumSize: const Size(0, 36),
          textStyle: TextStyle(
            fontFamily: primaryFont,
            fontFamilyFallback: sans,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.primary,
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(0, 36),
          textStyle: TextStyle(
            fontFamily: primaryFont,
            fontFamilyFallback: sans,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: colorScheme.onSurfaceVariant,
          shape: const RoundedRectangleBorder(
            borderRadius: MeridianRadius.rSm,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(buttonRadius),
          side: WidgetStateProperty.all(
            BorderSide(color: colorScheme.outlineVariant),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.secondaryContainer;
            }
            return colorScheme.surfaceContainerLow;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colorScheme.onSecondaryContainer;
            }
            return colorScheme.onSurfaceVariant;
          }),
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          minimumSize: WidgetStateProperty.all(const Size(0, 36)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStateProperty.all(textTheme.labelMedium),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        selectedColor: colorScheme.secondaryContainer,
        disabledColor: colorScheme.surfaceContainer,
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: TextStyle(
          fontFamily: primaryFont,
          fontFamilyFallback: sans,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: colorScheme.onSurfaceVariant,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: primaryFont,
          fontFamilyFallback: sans,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colorScheme.onSecondaryContainer,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusBadge),
        ),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(
              color: colorScheme.primary.withValues(alpha: 0.28),
            );
          }
          return BorderSide(color: colorScheme.outlineVariant);
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const RoundedRectangleBorder(borderRadius: MeridianRadius.rXs),
        side: BorderSide(
          color: colorScheme.outline,
          width: MeridianElevation.focusBorderWidth,
        ),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return colorScheme.primary;
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(colorScheme.onPrimary),
      ),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.onSurface.withValues(alpha: 0.38);
          }
          if (states.contains(WidgetState.selected)) {
            return colorScheme.onPrimary;
          }
          return colorScheme.onSurfaceVariant;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.surfaceContainerHighest.withValues(alpha: 0.5);
          }
          if (states.contains(WidgetState.selected)) {
            return colorScheme.primary;
          }
          return colorScheme.surfaceContainerHighest;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          if (states.contains(WidgetState.disabled)) {
            return colorScheme.outlineVariant;
          }
          return colorScheme.outline;
        }),
        trackOutlineWidth: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return 0;
          }
          return 1.5;
        }),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(6),
        radius: const Radius.circular(MeridianRadius.full),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return palette.inkMuted.withValues(alpha: 0.5);
          }
          return palette.inkMuted.withValues(alpha: 0.25);
        }),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: MeridianRadius.rMd,
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface,
          borderRadius: MeridianRadius.rSm,
        ),
        textStyle: TextStyle(
          color: colorScheme.onInverseSurface,
          fontSize: MeridianType.label,
        ),
      ),
      inputDecorationTheme: liquidGlass
          ? InputDecorationTheme(
              filled: true,
              fillColor: dark
                  ? const Color(0x880B1324)
                  : const Color(0xB8FFFFFF),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              floatingLabelBehavior: FloatingLabelBehavior.auto,
              labelStyle: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: MeridianType.body,
                height: 1.2,
              ),
              floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
                final color = states.contains(WidgetState.error)
                    ? colorScheme.error
                    : states.contains(WidgetState.focused)
                    ? palette.accent
                    : states.contains(WidgetState.disabled)
                    ? palette.inkMuted.withValues(alpha: 0.65)
                    : colorScheme.onSurfaceVariant;
                return TextStyle(
                  fontFamily: primaryFont,
                  fontFamilyFallback: sans,
                  color: color,
                  fontSize: MeridianType.label,
                  fontWeight: FontWeight.w500,
                  height: 1.0,
                );
              }),
              hintStyle: TextStyle(
                color: palette.inkMuted,
                fontSize: MeridianType.body,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.24)
                      : const Color(0x3D13223E),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.24)
                      : const Color(0x3D13223E),
                ),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.12)
                      : const Color(0x2213223E),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: palette.accent,
                  width: MeridianElevation.focusBorderWidth,
                ),
              ),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.error.withValues(alpha: 0.85),
                ),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.error,
                  width: MeridianElevation.focusBorderWidth,
                ),
              ),
            )
          : InputDecorationTheme(
              filled: true,
              fillColor: dark
                  ? palette.surfaceRecessed
                  : colorScheme.surfaceContainerLowest,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              floatingLabelBehavior: FloatingLabelBehavior.auto,
              labelStyle: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: MeridianType.body,
                height: 1.2,
              ),
              floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
                final color = states.contains(WidgetState.error)
                    ? colorScheme.error
                    : states.contains(WidgetState.focused)
                    ? colorScheme.primary
                    : states.contains(WidgetState.disabled)
                    ? palette.inkMuted.withValues(alpha: 0.65)
                    : colorScheme.onSurfaceVariant;
                return TextStyle(
                  fontFamily: primaryFont,
                  fontFamilyFallback: sans,
                  color: color,
                  fontSize: MeridianType.label,
                  fontWeight: FontWeight.w500,
                  height: 1.0,
                );
              }),
              hintStyle: TextStyle(
                color: palette.inkMuted,
                fontSize: MeridianType.body,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.outline.withValues(
                    alpha: dark ? 0.72 : 0.68,
                  ),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.outline.withValues(
                    alpha: dark ? 0.72 : 0.68,
                  ),
                ),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.65),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.primary,
                  width: MeridianElevation.focusBorderWidth,
                ),
              ),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.error.withValues(alpha: 0.85),
                ),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(radiusControl),
                borderSide: BorderSide(
                  color: colorScheme.error,
                  width: MeridianElevation.focusBorderWidth,
                ),
              ),
            ),
      dialogTheme: DialogThemeData(
        backgroundColor: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titleTextStyle: textTheme.titleMedium,
        contentTextStyle: textTheme.bodyMedium?.copyWith(height: 1.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusStage),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colorScheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: colorScheme.surfaceContainerLow,
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: colorScheme.outlineVariant,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(MeridianRadius.xl),
          ),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: colorScheme.onSurfaceVariant,
        textColor: colorScheme.onSurface,
        titleTextStyle: textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w400,
        ),
        subtitleTextStyle: textTheme.bodySmall,
        shape: const RoundedRectangleBorder(borderRadius: MeridianRadius.rMd),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.secondaryContainer,
        circularTrackColor: colorScheme.secondaryContainer,
        borderRadius: MeridianRadius.rFull,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: colorScheme.inverseSurface,
        contentTextStyle: TextStyle(
          color: colorScheme.onInverseSurface,
          fontSize: MeridianType.body,
        ),
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: MeridianRadius.rMd),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
