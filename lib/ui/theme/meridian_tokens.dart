import 'package:flutter/widgets.dart';

/// Meridian Design System v2：间距令牌（4/8pt 栅格）。
///
/// 所有页面、卡片、弹窗的内外边距与元素间隙只允许取这里的档位，
/// 不再手写 3 / 5 / 6 / 7 / 9 / 10 / 11 / 13 / 15 / 17 / 18 / 21 / 26 等离网格数值。
class MeridianSpace {
  const MeridianSpace._();

  static const double xxs = 4.0;
  static const double xs = 8.0;
  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 24.0;
  static const double xl = 32.0;
  static const double xxl = 48.0;

  static const EdgeInsets allXxs = EdgeInsets.all(xxs);
  static const EdgeInsets allXs = EdgeInsets.all(xs);
  static const EdgeInsets allSm = EdgeInsets.all(sm);
  static const EdgeInsets allMd = EdgeInsets.all(md);
  static const EdgeInsets allLg = EdgeInsets.all(lg);

  /// 卡片默认内边距。
  static const EdgeInsets cardPadding = EdgeInsets.all(16);

  /// 弹窗外层内边距。
  static const EdgeInsets dialogPadding = EdgeInsets.all(24);
}

/// Meridian Design System v2：六级圆角阶梯。
class MeridianRadius {
  const MeridianRadius._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
  static const double full = 999.0;

  static const BorderRadius rXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius rSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius rMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius rLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius rXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius rFull = BorderRadius.all(Radius.circular(full));
}

/// Meridian Design System v2：图标尺寸，统一使用 Material Rounded 图标族。
class MeridianIconSize {
  const MeridianIconSize._();

  static const double xs = 14.0;
  static const double sm = 16.0;
  static const double md = 20.0;
  static const double lg = 24.0;
  static const double hero = 32.0;
}

/// Meridian Design System v2：八档整数排版层级。
///
/// 字号只取 12 / 14 / 16 / 20 / 24 / 32；`*Style` 不带颜色与字体族，
/// 使用时由主题或调用方补充。数字密集区域请使用 `MeridianTheme.mono` /
/// `MeridianTheme.tabular` 等宽数字样式。
class MeridianType {
  const MeridianType._();

  static const double hero = 32.0;
  static const double display = 24.0;
  static const double headline = 20.0;
  static const double title = 16.0;
  static const double subtitle = 14.0;
  static const double body = 14.0;
  static const double label = 12.0;
  static const double caption = 12.0;

  static const TextStyle heroStyle = TextStyle(
    fontSize: hero,
    fontWeight: FontWeight.w700,
    height: 1.15,
  );
  static const TextStyle displayStyle = TextStyle(
    fontSize: display,
    fontWeight: FontWeight.w700,
    height: 1.25,
  );
  static const TextStyle headlineStyle = TextStyle(
    fontSize: headline,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );
  static const TextStyle titleStyle = TextStyle(
    fontSize: title,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );
  static const TextStyle subtitleStyle = TextStyle(
    fontSize: subtitle,
    fontWeight: FontWeight.w600,
    height: 1.4,
  );
  static const TextStyle bodyStyle = TextStyle(
    fontSize: body,
    fontWeight: FontWeight.w400,
    height: 1.5,
  );
  static const TextStyle labelStyle = TextStyle(
    fontSize: label,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );
  static const TextStyle captionStyle = TextStyle(
    fontSize: caption,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );
}

/// Meridian Design System v2：描边与阴影层级。
class MeridianElevation {
  const MeridianElevation._();

  /// 卡片 / 面板默认 1px 细描边。
  static const double cardBorderWidth = 1.0;

  /// 键盘焦点与输入框聚焦描边。
  static const double focusBorderWidth = 1.5;

  /// 仅用于悬浮导航、弹窗等 chrome 层的柔和阴影；普通卡片不使用阴影。
  static List<BoxShadow> chromeShadow({
    required bool dark,
    required Color shadowColor,
  }) {
    return <BoxShadow>[
      BoxShadow(
        color: shadowColor.withValues(alpha: dark ? 0.32 : 0.10),
        blurRadius: 24,
        offset: const Offset(0, 8),
      ),
    ];
  }
}
