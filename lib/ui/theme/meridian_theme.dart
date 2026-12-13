import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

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
  static List<String> get _sansFallback => <String>[
    if (!kIsWeb && Platform.isMacOS) ...['.AppleSystemUIFont', 'PingFang SC'],
    if (!kIsWeb && Platform.isWindows) ...['Segoe UI', 'Microsoft YaHei UI'],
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

  /// 页面外边距：桌面 20px，窄屏 14px，为 360dp 手机释放更多横向内容空间。
  static EdgeInsets pagePadding(BuildContext context) => EdgeInsets.all(
    isCompact(context)
        ? 16
        : (MediaQuery.sizeOf(context).width >= 1160 ? 26 : 18),
  );

  /// 浅色模式补充极轻的 1px 质感阴影；暗色模式保持纯表层色阶 + 柔细描边。
  static List<BoxShadow> cardShadowFor(MeridianColors mc) =>
      mc.cardShadow.a == 0
      ? const []
      : <BoxShadow>[
          BoxShadow(
            color: mc.cardShadow,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ];

  static TextStyle mono({
    double size = 12.5,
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
    double size = 14,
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

  static ThemeData build({required bool dark}) {
    final palette = dark ? MeridianColors.dark : MeridianColors.light;
    final brightness = dark ? Brightness.dark : Brightness.light;
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: _sansFallback.first,
      fontFamilyFallback: _sansFallback,
      scaffoldBackgroundColor: palette.canvas,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: palette.accent,
        onPrimary: dark ? palette.canvas : palette.onOcean,
        secondary: palette.signalUp,
        onSecondary: Colors.white,
        error: palette.danger,
        onError: Colors.white,
        surface: palette.surface,
        onSurface: palette.inkPrimary,
      ),
    );

    final buttonRadius = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );

    return base.copyWith(
      extensions: <ThemeExtension<dynamic>>[palette],
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? palette.accent : palette.inkSecondary,
            fontFamilyFallback: _sansFallback,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? palette.accent
                : palette.inkSecondary,
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: palette.accent,
        unselectedLabelColor: palette.inkSecondary,
        dividerColor: palette.border,
        indicatorColor: palette.accent,
      ),
      dividerColor: palette.borderSubtle,
      dividerTheme: DividerThemeData(
        color: palette.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border, width: 1),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          minimumSize: const Size(0, 36),
          textStyle: TextStyle(
            fontFamily: _sansFallback.first,
            fontFamilyFallback: _sansFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.inkPrimary,
          backgroundColor: palette.surface,
          side: BorderSide(color: palette.border),
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          minimumSize: const Size(0, 36),
          textStyle: TextStyle(
            fontFamily: _sansFallback.first,
            fontFamilyFallback: _sansFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.accent,
          shape: buttonRadius,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          textStyle: TextStyle(
            fontFamily: _sansFallback.first,
            fontFamilyFallback: _sansFallback,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surface,
        selectedColor: palette.accentSoft,
        disabledColor: palette.surfaceRecessed,
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: TextStyle(
          fontFamily: _sansFallback.first,
          fontFamilyFallback: _sansFallback,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: palette.inkSecondary,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: _sansFallback.first,
          fontFamilyFallback: _sansFallback,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.accent,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: palette.accent.withValues(alpha: 0.38));
          }
          return BorderSide(color: palette.border);
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: BorderSide(color: palette.borderStrong, width: 1.4),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return palette.accent;
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(Colors.white),
      ),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return palette.inkMuted.withValues(alpha: 0.45);
          }
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return dark ? const Color(0xFFCBD5E1) : Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return palette.surfaceRecessed;
          }
          if (states.contains(WidgetState.selected)) {
            return palette.accent;
          }
          return palette.borderStrong;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        trackOutlineWidth: WidgetStateProperty.all(0),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(6),
        radius: const Radius.circular(999),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return palette.inkMuted.withValues(alpha: 0.5);
          }
          return palette.inkMuted.withValues(alpha: 0.25);
        }),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: palette.border),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: palette.inkPrimary,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(color: palette.surface, fontSize: 11.5),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? palette.surfaceRecessed : palette.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        labelStyle: TextStyle(color: palette.inkSecondary, fontSize: 12.5),
        hintStyle: TextStyle(color: palette.inkMuted, fontSize: 12.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: palette.accent, width: 1.4),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: palette.inkPrimary,
        ),
        contentTextStyle: TextStyle(
          fontSize: 13,
          height: 1.5,
          color: palette.inkSecondary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: palette.border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.inkPrimary,
        contentTextStyle: TextStyle(color: palette.surface, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
