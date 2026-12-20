import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/config/node_grouper.dart';

const int _riStart = 0x1F1E6; // Regional Indicator Symbol Letter A
const int _riEnd = 0x1F1FF; // Regional Indicator Symbol Letter Z

final RegExp _legacyRegionRegex = RegExp(r'^region-([a-z]{2})$', caseSensitive: false);
final RegExp _groupSuffixRegex = RegExp(r'(策略组|地区组|节点组|专线|节点|组)$');
final Set<String> _reservedNonRegionGroupTags = <String>{
  'connect',
  'proxy',
  'auto',
  'final',
  'direct',
  'block',
  'dns-out',
  'reject',
  'global',
  'select',
  'fallback',
  'urltest',
  'load-balance',
};

const List<({String id, List<String> keywords})> _extraRegionKeywords = [
  (id: 'my', keywords: ['马来西亚', '馬來西亞', '吉隆坡', 'malaysia', 'kuala lumpur', 'my', 'kul']),
  (id: 'th', keywords: ['泰国', '泰國', '曼谷', 'thailand', 'bangkok', 'th', 'bkk']),
  (id: 'vn', keywords: ['越南', '胡志明', '河内', 'vietnam', 'hanoi', 'ho chi minh', 'vn', 'sgn']),
  (id: 'id', keywords: ['印尼', '印度尼西亚', '雅加达', 'indonesia', 'jakarta', 'id', 'cgk']),
  (id: 'ph', keywords: ['菲律宾', '菲律賓', '马尼拉', 'philippines', 'manila', 'ph', 'mnl']),
  (id: 'ch', keywords: ['瑞士', '苏黎世', '蘇黎世', 'switzerland', 'zurich', 'ch', 'zrh']),
  (id: 'se', keywords: ['瑞典', '斯德哥尔摩', 'sweden', 'stockholm', 'se', 'arn']),
  (id: 'it', keywords: ['意大利', '米兰', '米蘭', '罗马', 'italy', 'milan', 'rome', 'it', 'mxp']),
  (id: 'es', keywords: ['西班牙', '马德里', '巴塞罗那', 'spain', 'madrid', 'barcelona', 'es', 'mad']),
  (id: 'ua', keywords: ['乌克兰', '烏克蘭', '基辅', 'ukraine', 'kyiv', 'ua']),
  (id: 'pl', keywords: ['波兰', '波蘭', '华沙', 'poland', 'warsaw', 'pl', 'waw']),
  (id: 'fi', keywords: ['芬兰', '芬蘭', '赫尔辛基', 'finland', 'helsinki', 'fi', 'hel']),
  (id: 'no', keywords: ['挪威', '奥斯陆', 'norway', 'oslo', 'no', 'osl']),
  (id: 'ie', keywords: ['爱尔兰', '愛爾蘭', '都柏林', 'ireland', 'dublin', 'ie', 'dub']),
  (id: 'br', keywords: ['巴西', '圣保罗', 'brazil', 'sao paulo', 'br', 'gru']),
  (id: 'ae', keywords: ['阿联酋', '迪拜', '阿布扎比', 'uae', 'dubai', 'ae', 'dxb']),
  (id: 'at', keywords: ['奥地利', '維也納', '维也纳', 'austria', 'vienna', 'at', 'vie']),
  (id: 'be', keywords: ['比利时', '比利時', '布鲁塞尔', 'belgium', 'brussels', 'be', 'bru']),
  (id: 'dk', keywords: ['丹麦', '丹麥', '哥本哈根', 'denmark', 'copenhagen', 'dk', 'cph']),
  (id: 'pt', keywords: ['葡萄牙', '里斯本', 'portugal', 'lisbon', 'pt', 'lis']),
  (id: 'nz', keywords: ['新西兰', '紐西蘭', '奥克兰', 'new zealand', 'auckland', 'nz', 'akl']),
  (id: 'ar', keywords: ['阿根廷', '布宜诺斯艾利斯', 'argentina', 'buenos aires', 'ar', 'eze']),
];

bool _isRegionalIndicator(int rune) => rune >= _riStart && rune <= _riEnd;

/// 从文本中提取首个成对出现的 Regional Indicator Symbol（国旗 Emoji），
/// 返回小写两位 ISO 国家/地区码。
String? _extractFlagEmojiCode(String text) {
  final runes = text.runes.toList();
  for (var i = 0; i < runes.length - 1; i++) {
    final first = runes[i];
    final second = runes[i + 1];
    if (_isRegionalIndicator(first) && _isRegionalIndicator(second)) {
      final a = String.fromCharCode(0x61 + (first - _riStart));
      final b = String.fromCharCode(0x61 + (second - _riStart));
      return '$a$b';
    }
  }
  return null;
}

/// 移除文本开头的国旗 Emoji 及其紧随空白/变体选择符。
String stripLeadingFlagEmoji(String text) {
  final trimmed = text.trimLeft();
  final runes = trimmed.runes.toList();
  var index = 0;
  if (runes.length >= 2 &&
      _isRegionalIndicator(runes[0]) &&
      _isRegionalIndicator(runes[1])) {
    index = 2;
    while (index < runes.length) {
      final r = runes[index];
      if (r == 0x20 || r == 0x09 || r == 0x3000 || r == 0xFE0F || r == 0x200D) {
        index++;
      } else {
        break;
      }
    }
    return String.fromCharCodes(runes.sublist(index));
  }
  return text;
}

bool _isExactKeywordMatch(String candidate, String keyword) {
  if (candidate == keyword) return true;
  final stripped = candidate.replaceAll(_groupSuffixRegex, '').trim();
  return stripped.isNotEmpty && stripped == keyword;
}

String? _matchExtraRegionKeyword(String haystack, {required bool exactOnly}) {
  for (final entry in _extraRegionKeywords) {
    for (final keyword in entry.keywords) {
      if (exactOnly) {
        if (_isExactKeywordMatch(haystack, keyword)) return entry.id;
      } else {
        final isShortAscii =
            keyword.length <= 3 && RegExp(r'^[a-z]+$').hasMatch(keyword);
        if (!isShortAscii) {
          if (haystack.contains(keyword)) return entry.id;
        } else {
          final pattern = RegExp(
            '(^|[^a-z0-9])${RegExp.escape(keyword)}([^a-z0-9]|\$)',
          );
          if (pattern.hasMatch(haystack)) return entry.id;
        }
      }
    }
  }
  return null;
}

/// 判断策略组名称是否明确表示一个国家/地区组，返回小写两位 ISO 代码。
///
/// 解析优先级：
/// 1. `regionByGroupTag(tag)?.id`（精确匹配 `🇭🇰 香港` 或 `region-hk`）
/// 2. `^region-([a-z]{2})$`
/// 3. 国旗 Emoji Regional Indicator Symbol 对（`U+1F1E6..U+1F1FF`）
/// 4. 仅当名称明确等于地区名/关键词（可选尾随「组/节点/专线」等后缀）时命中
///    `regionCatalog` / 常见扩展地区表。
String? resolveRegionCodeForGroup(String tag) {
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return null;

  final byCatalogTag = regionByGroupTag(trimmed);
  if (byCatalogTag != null) return byCatalogTag.id;

  final legacyMatch = _legacyRegionRegex.firstMatch(trimmed);
  if (legacyMatch != null) return legacyMatch.group(1)!.toLowerCase();

  final lower = trimmed.toLowerCase();
  if (lower.startsWith('app-') || _reservedNonRegionGroupTags.contains(lower)) {
    return null;
  }

  final flagCode = _extractFlagEmojiCode(trimmed);
  if (flagCode != null) return flagCode;

  final normalized = stripLeadingFlagEmoji(trimmed).trim().toLowerCase();
  if (normalized.isEmpty) return null;

  for (final region in regionCatalog) {
    if (_isExactKeywordMatch(normalized, region.label.toLowerCase()) ||
        _isExactKeywordMatch(normalized, region.id)) {
      return region.id;
    }
    for (final keyword in region.keywords) {
      if (_isExactKeywordMatch(normalized, keyword.toLowerCase())) {
        return region.id;
      }
    }
  }

  final extra = _matchExtraRegionKeyword(normalized, exactOnly: true);
  if (extra != null) return extra;

  final strippedSuffix = normalized.replaceAll(_groupSuffixRegex, '').trim();
  if (strippedSuffix.isNotEmpty && strippedSuffix != normalized) {
    return regionOfTag(strippedSuffix);
  }
  return null;
}

/// 为任意节点/成员 tag 解析国家/地区两位 ISO 代码。
String? resolveRegionCodeForTag(String tag) {
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return null;

  final asGroup = resolveRegionCodeForGroup(trimmed);
  if (asGroup != null) return asGroup;

  final lower = trimmed.toLowerCase();
  if (lower.startsWith('app-') || _reservedNonRegionGroupTags.contains(lower)) {
    return null;
  }

  final emoji = _extractFlagEmojiCode(trimmed);
  if (emoji != null) return emoji;

  final fromCatalog = regionOfTag(trimmed);
  if (fromCatalog != null) return fromCatalog;

  return _matchExtraRegionKeyword(lower, exactOnly: false);
}

/// 纯 Flutter `CustomPainter` 矢量国旗/地区徽章。
///
/// 在 Windows（Segoe UI Emoji 缺失国家旗帜）及所有桌面/移动平台上保持锐利、
/// 多彩、零资源依赖的矢量旗帜呈现。
class RegionFlagBadge extends StatelessWidget {
  const RegionFlagBadge({
    super.key,
    required this.regionCode,
    this.size = 38,
    this.borderRadius = 10,
  });

  final String regionCode;
  final double size;
  final double borderRadius;

  static const Set<String> _knownVectorCodes = <String>{
    // 17 regionCatalog regions
    'hk', 'mo', 'tw', 'sg', 'jp', 'kr', 'us', 'gb', 'de', 'nl',
    'fr', 'ca', 'au', 'ru', 'in', 'tr', 'cn',
    // 22 common extras
    'my', 'th', 'vn', 'id', 'ph', 'ch', 'se', 'it', 'es', 'ua',
    'pl', 'fi', 'no', 'ie', 'br', 'ae', 'at', 'be', 'dk', 'pt',
    'nz', 'ar',
  };

  @override
  Widget build(BuildContext context) {
    final code = regionCode.trim().toLowerCase();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.10);

    if (!_knownVectorCodes.contains(code)) {
      return _buildFallbackBadge(code, radius, borderColor);
    }

    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: borderColor, width: 0.75),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(math.max(0, borderRadius - 0.75)),
          child: CustomPaint(
            size: Size.square(size),
            painter: _RegionFlagPainter(code),
          ),
        ),
      ),
    );
  }

  Widget _buildFallbackBadge(
    String code,
    BorderRadius radius,
    Color borderColor,
  ) {
    final label = (code.length >= 2 ? code.substring(0, 2) : code)
        .toUpperCase();
    const palette = <Color>[
      Color(0xFF2563EB),
      Color(0xFF0D9488),
      Color(0xFF7C3AED),
      Color(0xFFD97706),
      Color(0xFFDC2626),
      Color(0xFF059669),
      Color(0xFF4F46E5),
      Color(0xFF0284C7),
    ];
    final hash = code.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    final base = palette[hash.abs() % palette.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: base.withValues(alpha: 0.18),
        borderRadius: radius,
        border: Border.all(
          color: base.withValues(alpha: 0.35),
          width: 0.75,
        ),
      ),
      child: Text(
        label.isEmpty ? '??' : label,
        maxLines: 1,
        style: TextStyle(
          fontSize: (size * 0.36).clamp(8.0, 15.0),
          fontWeight: FontWeight.w800,
          letterSpacing: -0.2,
          height: 1.0,
          color: base,
        ),
      ),
    );
  }
}

class _RegionFlagPainter extends CustomPainter {
  const _RegionFlagPainter(this.code);

  final String code;

  static const Color _white = Color(0xFFFFFFFF);
  static const Color _black = Color(0xFF1A1A1A);
  static const Color _red = Color(0xFFD92D20);
  static const Color _crimson = Color(0xFFDE2910);
  static const Color _navy = Color(0xFF1D3B8B);
  static const Color _blue = Color(0xFF0055A4);
  static const Color _sky = Color(0xFF0078D4);
  static const Color _yellow = Color(0xFFFFDE00);
  static const Color _gold = Color(0xFFFFCD00);
  static const Color _green = Color(0xFF007A3D);
  static const Color _emerald = Color(0xFF009B3A);
  static const Color _orange = Color(0xFFFF8F1C);
  static const Color _maroon = Color(0xFF8A1538);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;

    switch (code) {
      case 'hk':
        _fill(canvas, rect, const Color(0xFFD62828));
        _drawBauhinia(canvas, Offset(w * 0.5, h * 0.5), w * 0.30, _white);
      case 'mo':
        _fill(canvas, rect, const Color(0xFF00785E));
        _drawArcStarRow(canvas, w, h);
        _drawLotus(canvas, Offset(w * 0.5, h * 0.58), w * 0.24);
      case 'tw':
        _fill(canvas, rect, const Color(0xFFFE0000));
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w * 0.52, h * 0.52),
          Paint()..color = const Color(0xFF000095),
        );
        _drawSun(
          canvas,
          Offset(w * 0.26, h * 0.26),
          w * 0.085,
          w * 0.16,
          12,
          _white,
        );
      case 'sg':
        _hStripes(canvas, w, h, const [Color(0xFFEF3340), _white]);
        _drawCrescent(
          canvas,
          Offset(w * 0.25, h * 0.25),
          h * 0.15,
          const Color(0xFFEF3340),
          _white,
          shiftX: h * 0.045,
        );
        _drawStarRing(canvas, Offset(w * 0.36, h * 0.25), h * 0.075, h * 0.032, _white);
      case 'jp':
        _fill(canvas, rect, _white);
        canvas.drawCircle(
          Offset(w * 0.5, h * 0.5),
          h * 0.28,
          Paint()..color = const Color(0xFFBC002D),
        );
      case 'kr':
        _fill(canvas, rect, _white);
        _drawTaegeuk(canvas, Offset(w * 0.5, h * 0.5), h * 0.24);
        _drawTrigrams(canvas, w, h);
      case 'us':
        _drawUsFlag(canvas, w, h);
      case 'gb':
        _drawUnionJack(canvas, w, h);
      case 'de':
        _hStripes(canvas, w, h, const [_black, Color(0xFFDD0000), Color(0xFFFFCE00)]);
      case 'nl':
        _hStripes(canvas, w, h, const [Color(0xFFAE1C28), _white, Color(0xFF21468B)]);
      case 'fr':
        _vStripes(canvas, w, h, const [Color(0xFF0055A4), _white, Color(0xFFEF4135)]);
      case 'ca':
        _fill(canvas, rect, _white);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.24, h), Paint()..color = _red);
        canvas.drawRect(Rect.fromLTWH(w * 0.76, 0, w * 0.24, h), Paint()..color = _red);
        _drawMapleLeaf(canvas, Offset(w * 0.5, h * 0.52), w * 0.26, _red);
      case 'au':
        _fill(canvas, rect, const Color(0xFF012169));
        _drawMiniUnionJack(canvas, Rect.fromLTWH(0, 0, w * 0.52, h * 0.5));
        _drawStar(canvas, Offset(w * 0.26, h * 0.73), w * 0.085, _white, points: 7);
        _drawSouthernCross(canvas, w, h);
      case 'ru':
        _hStripes(canvas, w, h, const [_white, Color(0xFF0039A6), Color(0xFFD52B1E)]);
      case 'in':
        _hStripes(canvas, w, h, const [Color(0xFFFF9933), _white, Color(0xFF138808)]);
        _drawAshokaChakra(canvas, Offset(w * 0.5, h * 0.5), h * 0.125);
      case 'tr':
        _fill(canvas, rect, const Color(0xFFE30A17));
        _drawCrescent(
          canvas,
          Offset(w * 0.41, h * 0.5),
          h * 0.24,
          const Color(0xFFE30A17),
          _white,
          shiftX: h * 0.065,
        );
        _drawStar(canvas, Offset(w * 0.65, h * 0.5), h * 0.11, _white);
      case 'cn':
        _fill(canvas, rect, _crimson);
        _drawStar(canvas, Offset(w * 0.23, h * 0.27), h * 0.145, _yellow);
        _drawStar(canvas, Offset(w * 0.43, h * 0.15), h * 0.05, _yellow);
        _drawStar(canvas, Offset(w * 0.50, h * 0.26), h * 0.05, _yellow);
        _drawStar(canvas, Offset(w * 0.49, h * 0.39), h * 0.05, _yellow);
        _drawStar(canvas, Offset(w * 0.41, h * 0.48), h * 0.05, _yellow);
      case 'my':
        _drawAlternatingStripes(canvas, w, h, 8, const Color(0xFFCC0001), _white);
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w * 0.54, h * 0.52),
          Paint()..color = const Color(0xFF010066),
        );
        _drawCrescent(
          canvas,
          Offset(w * 0.21, h * 0.26),
          h * 0.145,
          const Color(0xFF010066),
          _gold,
          shiftX: h * 0.045,
        );
        _drawStar(canvas, Offset(w * 0.37, h * 0.26), h * 0.085, _gold, points: 8);
      case 'th':
        _weightedHStripes(canvas, w, h, const [
          (1.0, Color(0xFFA51931)),
          (1.0, _white),
          (2.0, Color(0xFF2D2A4A)),
          (1.0, _white),
          (1.0, Color(0xFFA51931)),
        ]);
      case 'vn':
        _fill(canvas, rect, const Color(0xFFDA251D));
        _drawStar(canvas, Offset(w * 0.5, h * 0.5), h * 0.27, _yellow);
      case 'id':
        _hStripes(canvas, w, h, const [Color(0xFFCE1126), _white]);
      case 'ph':
        _hStripes(canvas, w, h, const [Color(0xFF0038A8), Color(0xFFCE1126)]);
        final tri = Path()
          ..moveTo(0, 0)
          ..lineTo(w * 0.46, h * 0.5)
          ..lineTo(0, h)
          ..close();
        canvas.drawPath(tri, Paint()..color = _white);
        _drawSun(canvas, Offset(w * 0.18, h * 0.5), w * 0.07, w * 0.13, 8, const Color(0xFFFCD116));
      case 'ch':
        _fill(canvas, rect, const Color(0xFFFF0000));
        final p = Paint()..color = _white;
        canvas.drawRect(Rect.fromCenter(center: Offset(w * 0.5, h * 0.5), width: w * 0.56, height: h * 0.18), p);
        canvas.drawRect(Rect.fromCenter(center: Offset(w * 0.5, h * 0.5), width: w * 0.18, height: h * 0.56), p);
      case 'se':
        _nordicCross(canvas, w, h, const Color(0xFF006AA7), const Color(0xFFFECC00));
      case 'it':
        _vStripes(canvas, w, h, const [Color(0xFF009246), _white, Color(0xFFCE2B37)]);
      case 'es':
        _weightedHStripes(canvas, w, h, const [
          (1.0, Color(0xFFAA151B)),
          (2.0, Color(0xFFF1BF00)),
          (1.0, Color(0xFFAA151B)),
        ]);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(w * 0.30, h * 0.5), width: w * 0.14, height: h * 0.22),
            Radius.circular(w * 0.04),
          ),
          Paint()..color = const Color(0xFFAA151B),
        );
      case 'ua':
        _hStripes(canvas, w, h, const [Color(0xFF005BBB), Color(0xFFFFD500)]);
      case 'pl':
        _hStripes(canvas, w, h, const [_white, Color(0xFFDC143C)]);
      case 'fi':
        _nordicCross(canvas, w, h, _white, const Color(0xFF003580));
      case 'no':
        _fill(canvas, rect, const Color(0xFFBA0C2F));
        _drawCross(canvas, w, h, 0.38, 0.5, 0.22, _white);
        _drawCross(canvas, w, h, 0.38, 0.5, 0.11, const Color(0xFF00205B));
      case 'ie':
        _vStripes(canvas, w, h, const [Color(0xFF169B62), _white, Color(0xFFFF883E)]);
      case 'br':
        _fill(canvas, rect, _emerald);
        final diamond = Path()
          ..moveTo(w * 0.5, h * 0.14)
          ..lineTo(w * 0.88, h * 0.5)
          ..lineTo(w * 0.5, h * 0.86)
          ..lineTo(w * 0.12, h * 0.5)
          ..close();
        canvas.drawPath(diamond, Paint()..color = const Color(0xFFFEDF00));
        canvas.drawCircle(Offset(w * 0.5, h * 0.5), h * 0.19, Paint()..color = const Color(0xFF002776));
        canvas.drawArc(
          Rect.fromCenter(center: Offset(w * 0.5, h * 0.62), width: w * 0.44, height: h * 0.28),
          -math.pi * 0.82,
          math.pi * 0.64,
          false,
          Paint()
            ..color = _white
            ..style = PaintingStyle.stroke
            ..strokeWidth = h * 0.04,
        );
      case 'ae':
        _hStripes(canvas, w, h, const [_green, _white, _black]);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.26, h), Paint()..color = const Color(0xFFFF0000));
      case 'at':
        _hStripes(canvas, w, h, const [Color(0xFFED2939), _white, Color(0xFFED2939)]);
      case 'be':
        _vStripes(canvas, w, h, const [_black, Color(0xFFFDDA24), Color(0xFFEF3340)]);
      case 'dk':
        _nordicCross(canvas, w, h, const Color(0xFFC60C30), _white);
      case 'pt':
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.40, h), Paint()..color = const Color(0xFF006600));
        canvas.drawRect(Rect.fromLTWH(w * 0.40, 0, w * 0.60, h), Paint()..color = const Color(0xFFFF0000));
        canvas.drawCircle(Offset(w * 0.40, h * 0.5), h * 0.18, Paint()..color = const Color(0xFFFFCC00));
        canvas.drawCircle(Offset(w * 0.40, h * 0.5), h * 0.11, Paint()..color = const Color(0xFFFF0000));
      case 'nz':
        _fill(canvas, rect, const Color(0xFF012169));
        _drawMiniUnionJack(canvas, Rect.fromLTWH(0, 0, w * 0.52, h * 0.5));
        for (final p in const <Offset>[
          Offset(0.75, 0.26),
          Offset(0.86, 0.44),
          Offset(0.64, 0.48),
          Offset(0.75, 0.74),
        ]) {
          _drawStar(canvas, Offset(w * p.dx, h * p.dy), w * 0.068, _white);
          _drawStar(canvas, Offset(w * p.dx, h * p.dy), w * 0.045, const Color(0xFFCC142B));
        }
      case 'ar':
        _hStripes(canvas, w, h, const [Color(0xFF74ACDF), _white, Color(0xFF74ACDF)]);
        _drawSun(canvas, Offset(w * 0.5, h * 0.5), h * 0.08, h * 0.125, 10, const Color(0xFFF6B40E));
      default:
        _fill(canvas, rect, _sky);
        canvas.drawCircle(Offset(w * 0.5, h * 0.5), h * 0.2, Paint()..color = _orange);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h * 0.08), Paint()..color = _navy);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.92, w, h * 0.08), Paint()..color = _blue);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.46, w, h * 0.08), Paint()..color = _maroon);
    }
  }

  void _fill(Canvas canvas, Rect rect, Color color) {
    canvas.drawRect(rect, Paint()..color = color);
  }

  void _hStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final sh = h / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, i * sh, w, sh + 0.5),
        Paint()..color = colors[i],
      );
    }
  }

  void _vStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final sw = w / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(i * sw, 0, sw + 0.5, h),
        Paint()..color = colors[i],
      );
    }
  }

  void _weightedHStripes(
    Canvas canvas,
    double w,
    double h,
    List<(double, Color)> bands,
  ) {
    final total = bands.fold<double>(0, (acc, b) => acc + b.$1);
    var y = 0.0;
    for (final (weight, color) in bands) {
      final bh = h * weight / total;
      canvas.drawRect(
        Rect.fromLTWH(0, y, w, bh + 0.5),
        Paint()..color = color,
      );
      y += bh;
    }
  }

  void _drawAlternatingStripes(
    Canvas canvas,
    double w,
    double h,
    int count,
    Color a,
    Color b,
  ) {
    final sh = h / count;
    for (var i = 0; i < count; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, i * sh, w, sh + 0.5),
        Paint()..color = i.isEven ? a : b,
      );
    }
  }

  void _nordicCross(Canvas canvas, double w, double h, Color bg, Color cross) {
    _fill(canvas, Rect.fromLTWH(0, 0, w, h), bg);
    _drawCross(canvas, w, h, 0.36, 0.5, 0.16, cross);
  }

  void _drawCross(
    Canvas canvas,
    double w,
    double h,
    double cxRatio,
    double cyRatio,
    double thicknessRatio,
    Color color,
  ) {
    final t = math.min(w, h) * thicknessRatio;
    final p = Paint()..color = color;
    canvas.drawRect(Rect.fromLTWH(w * cxRatio - t / 2, 0, t, h), p);
    canvas.drawRect(Rect.fromLTWH(0, h * cyRatio - t / 2, w, t), p);
  }

  void _drawUsFlag(Canvas canvas, double w, double h) {
    _drawAlternatingStripes(canvas, w, h, 7, const Color(0xFFB22234), _white);
    final cantonW = w * 0.50;
    final cantonH = h * (4 / 7);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, cantonW, cantonH),
      Paint()..color = const Color(0xFF3C3B6E),
    );
    final starPaint = Paint()..color = _white;
    final r = math.min(w, h) * 0.032;
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 3; col++) {
        final cx = cantonW * (col + 0.5) / 3;
        final cy = cantonH * (row + 0.5) / 3;
        canvas.drawCircle(Offset(cx, cy), r, starPaint);
      }
    }
  }

  void _drawUnionJack(Canvas canvas, double w, double h) {
    _drawMiniUnionJack(canvas, Rect.fromLTWH(0, 0, w, h));
  }

  void _drawMiniUnionJack(Canvas canvas, Rect rect) {
    canvas.save();
    canvas.clipRect(rect);
    final w = rect.width;
    final h = rect.height;
    final ox = rect.left;
    final oy = rect.top;

    _fill(canvas, rect, const Color(0xFF012169));

    final whiteDiag = Paint()
      ..color = _white
      ..strokeWidth = math.min(w, h) * 0.20;
    final redDiag = Paint()
      ..color = const Color(0xFFC8102E)
      ..strokeWidth = math.min(w, h) * 0.095;
    canvas.drawLine(Offset(ox, oy), Offset(ox + w, oy + h), whiteDiag);
    canvas.drawLine(Offset(ox + w, oy), Offset(ox, oy + h), whiteDiag);
    canvas.drawLine(Offset(ox, oy), Offset(ox + w, oy + h), redDiag);
    canvas.drawLine(Offset(ox + w, oy), Offset(ox, oy + h), redDiag);

    final whiteCrossW = w * 0.28;
    final whiteCrossH = h * 0.28;
    final redCrossW = w * 0.16;
    final redCrossH = h * 0.16;
    final wp = Paint()..color = _white;
    final rp = Paint()..color = const Color(0xFFC8102E);
    canvas.drawRect(Rect.fromLTWH(ox + (w - whiteCrossW) / 2, oy, whiteCrossW, h), wp);
    canvas.drawRect(Rect.fromLTWH(ox, oy + (h - whiteCrossH) / 2, w, whiteCrossH), wp);
    canvas.drawRect(Rect.fromLTWH(ox + (w - redCrossW) / 2, oy, redCrossW, h), rp);
    canvas.drawRect(Rect.fromLTWH(ox, oy + (h - redCrossH) / 2, w, redCrossH), rp);
    canvas.restore();
  }

  void _drawCrescent(
    Canvas canvas,
    Offset center,
    double radius,
    Color bgColor,
    Color fgColor, {
    required double shiftX,
  }) {
    canvas.drawCircle(center, radius, Paint()..color = fgColor);
    canvas.drawCircle(
      Offset(center.dx + shiftX, center.dy),
      radius * 0.84,
      Paint()..color = bgColor,
    );
  }

  void _drawStar(
    Canvas canvas,
    Offset center,
    double outerRadius,
    Color color, {
    int points = 5,
  }) {
    final path = Path();
    final innerRadius = outerRadius * (points == 5 ? 0.38 : 0.45);
    for (var i = 0; i < points * 2; i++) {
      final angle = -math.pi / 2 + i * math.pi / points;
      final r = i.isEven ? outerRadius : innerRadius;
      final x = center.dx + r * math.cos(angle);
      final y = center.dy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawStarRing(
    Canvas canvas,
    Offset center,
    double ringRadius,
    double starRadius,
    Color color,
  ) {
    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / 5;
      final c = Offset(
        center.dx + ringRadius * math.cos(angle),
        center.dy + ringRadius * math.sin(angle),
      );
      _drawStar(canvas, c, starRadius, color);
    }
  }

  void _drawSun(
    Canvas canvas,
    Offset center,
    double coreRadius,
    double rayRadius,
    int rays,
    Color color,
  ) {
    final path = Path();
    for (var i = 0; i < rays * 2; i++) {
      final angle = -math.pi / 2 + i * math.pi / rays;
      final r = i.isEven ? rayRadius : coreRadius;
      final x = center.dx + r * math.cos(angle);
      final y = center.dy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawBauhinia(Canvas canvas, Offset center, double radius, Color color) {
    final petalPaint = Paint()..color = color;
    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / 5;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(0, -radius * 0.56),
          width: radius * 0.44,
          height: radius * 0.88,
        ),
        petalPaint,
      );
      canvas.restore();
    }
    canvas.drawCircle(center, radius * 0.16, Paint()..color = const Color(0xFFD62828));
  }

  void _drawLotus(Canvas canvas, Offset center, double radius) {
    final p = Paint()..color = _white;
    for (final angle in const [-0.65, 0.0, 0.65]) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(0, -radius * 0.42),
          width: radius * 0.48,
          height: radius * 0.96,
        ),
        p,
      );
      canvas.restore();
    }
    canvas.drawRect(
      Rect.fromCenter(center: Offset(center.dx, center.dy + radius * 0.25), width: radius * 1.5, height: radius * 0.16),
      p,
    );
  }

  void _drawArcStarRow(Canvas canvas, double w, double h) {
    final offsets = const [
      (0.32, 0.30, 0.036),
      (0.40, 0.22, 0.036),
      (0.50, 0.18, 0.052),
      (0.60, 0.22, 0.036),
      (0.68, 0.30, 0.036),
    ];
    for (final (dx, dy, r) in offsets) {
      _drawStar(canvas, Offset(w * dx, h * dy), h * r, _gold);
    }
  }

  void _drawTaegeuk(Canvas canvas, Offset center, double r) {
    final rect = Rect.fromCircle(center: center, radius: r);
    canvas.drawArc(rect, math.pi, math.pi, true, Paint()..color = const Color(0xFFCD2E3A));
    canvas.drawArc(rect, 0, math.pi, true, Paint()..color = const Color(0xFF0047A0));
    canvas.drawCircle(Offset(center.dx - r / 2, center.dy), r / 2, Paint()..color = const Color(0xFFCD2E3A));
    canvas.drawCircle(Offset(center.dx + r / 2, center.dy), r / 2, Paint()..color = const Color(0xFF0047A0));
  }

  void _drawTrigrams(Canvas canvas, double w, double h) {
    final p = Paint()
      ..color = _black
      ..strokeWidth = h * 0.036
      ..strokeCap = StrokeCap.square;
    final spots = const [
      (0.20, 0.22, 0.65),
      (0.80, 0.22, -0.65),
      (0.20, 0.78, -0.65),
      (0.80, 0.78, 0.65),
    ];
    for (final (dx, dy, angle) in spots) {
      canvas.save();
      canvas.translate(w * dx, h * dy);
      canvas.rotate(angle);
      for (final y in [-h * 0.06, 0.0, h * 0.06]) {
        canvas.drawLine(Offset(-w * 0.08, y), Offset(w * 0.08, y), p);
      }
      canvas.restore();
    }
  }

  void _drawMapleLeaf(Canvas canvas, Offset center, double r, Color color) {
    final path = Path()
      ..moveTo(center.dx, center.dy - r)
      ..lineTo(center.dx + r * 0.22, center.dy - r * 0.42)
      ..lineTo(center.dx + r * 0.56, center.dy - r * 0.58)
      ..lineTo(center.dx + r * 0.44, center.dy - r * 0.14)
      ..lineTo(center.dx + r * 0.85, center.dy + r * 0.02)
      ..lineTo(center.dx + r * 0.34, center.dy + r * 0.34)
      ..lineTo(center.dx + r * 0.10, center.dy + r * 0.34)
      ..lineTo(center.dx + r * 0.10, center.dy + r * 0.78)
      ..lineTo(center.dx - r * 0.10, center.dy + r * 0.78)
      ..lineTo(center.dx - r * 0.10, center.dy + r * 0.34)
      ..lineTo(center.dx - r * 0.34, center.dy + r * 0.34)
      ..lineTo(center.dx - r * 0.85, center.dy + r * 0.02)
      ..lineTo(center.dx - r * 0.44, center.dy - r * 0.14)
      ..lineTo(center.dx - r * 0.56, center.dy - r * 0.58)
      ..lineTo(center.dx - r * 0.22, center.dy - r * 0.42)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawSouthernCross(Canvas canvas, double w, double h) {
    for (final (dx, dy, r) in const [
      (0.76, 0.22, 0.055),
      (0.87, 0.42, 0.050),
      (0.65, 0.46, 0.050),
      (0.76, 0.76, 0.058),
      (0.82, 0.58, 0.032),
    ]) {
      _drawStar(canvas, Offset(w * dx, h * dy), w * r, _white, points: 7);
    }
  }

  void _drawAshokaChakra(Canvas canvas, Offset center, double r) {
    final p = Paint()
      ..color = const Color(0xFF000080)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.22;
    canvas.drawCircle(center, r, p);
    final spoke = Paint()
      ..color = const Color(0xFF000080)
      ..strokeWidth = r * 0.1;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      canvas.drawLine(
        center,
        Offset(center.dx + r * math.cos(a), center.dy + r * math.sin(a)),
        spoke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RegionFlagPainter oldDelegate) =>
      oldDelegate.code != code;
}
