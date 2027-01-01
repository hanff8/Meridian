import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/meridian_theme.dart';

/// JSON 语法高亮配色。
///
/// 全部取自 [MeridianColors]，亮/暗主题各自成立：Key 用信号蓝，
/// 字符串用绿色，模板占位符 `{...}` 用强调色加粗，数字用橙色，
/// 布尔值 / null 用次级文字色，标点用弱化色。
class _JsonPalette {
  const _JsonPalette({
    required this.key,
    required this.string,
    required this.placeholder,
    required this.number,
    required this.literal,
    required this.punctuation,
    required this.plain,
  });

  final Color key;
  final Color string;
  final Color placeholder;
  final Color number;
  final Color literal;
  final Color punctuation;
  final Color plain;

  factory _JsonPalette.of(BuildContext context) {
    final mc = context.mc;
    return _JsonPalette(
      key: mc.accent,
      string: mc.signalUp,
      placeholder: mc.accentEnd,
      number: mc.warning,
      literal: mc.inkSecondary,
      punctuation: mc.inkMuted,
      plain: mc.inkPrimary,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is _JsonPalette &&
            key == other.key &&
            string == other.string &&
            placeholder == other.placeholder &&
            number == other.number &&
            literal == other.literal &&
            punctuation == other.punctuation &&
            plain == other.plain;
  }

  @override
  int get hashCode => Object.hash(
        key,
        string,
        placeholder,
        number,
        literal,
        punctuation,
        plain,
      );
}

/// 预计算的 7 种语法样式，避免为每个 token 反复调用 `base.copyWith(...)`。
class _JsonStyles {
  _JsonStyles(TextStyle base, _JsonPalette palette)
      : plain = base.copyWith(color: palette.plain),
        key = base.copyWith(color: palette.key),
        string = base.copyWith(color: palette.string),
        placeholder = base.copyWith(
          color: palette.placeholder,
          fontWeight: FontWeight.w700,
        ),
        number = base.copyWith(color: palette.number),
        literal = base.copyWith(color: palette.literal),
        punctuation = base.copyWith(color: palette.punctuation);

  final TextStyle plain;
  final TextStyle key;
  final TextStyle string;
  final TextStyle placeholder;
  final TextStyle number;
  final TextStyle literal;
  final TextStyle punctuation;
}

final RegExp _placeholderRegex = RegExp(r'\{[^{}\r\n]+\}');
final RegExp _numberRegex = RegExp(r'-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?');

const int _chQuote = 34; // "
const int _chBackslash = 92; // \
const int _chSpace = 32; // ' '
const int _chColon = 58; // :
const int _chComma = 44; // ,
const int _chMinus = 45; // -
const int _chLBrace = 123; // {
const int _chRBrace = 125; // }
const int _chLBracket = 91; // [
const int _chRBracket = 93; // ]

bool _isPunctuationCode(int code) {
  return code == _chLBrace ||
      code == _chRBrace ||
      code == _chLBracket ||
      code == _chRBracket ||
      code == _chComma ||
      code == _chColon;
}

bool _isDigitCode(int code) => code >= 48 && code <= 57;

bool _isWordCode(int code) {
  return _isDigitCode(code) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 95; // _
}

/// 把一行文本切成带颜色的 [TextSpan]。
List<TextSpan> _spansForLine(
  String line,
  _JsonStyles styles,
) {
  final spans = <TextSpan>[];
  final length = line.length;
  var plainStart = -1;

  void flushPlain(int end) {
    if (plainStart < 0) return;
    spans.add(TextSpan(
      text: line.substring(plainStart, end),
      style: styles.plain,
    ));
    plainStart = -1;
  }

  void addString(String token) {
    if (!token.contains('{')) {
      spans.add(TextSpan(text: token, style: styles.string));
      return;
    }
    var cursor = 0;
    for (final match in _placeholderRegex.allMatches(token)) {
      if (match.start > cursor) {
        spans.add(TextSpan(
          text: token.substring(cursor, match.start),
          style: styles.string,
        ));
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: styles.placeholder,
      ));
      cursor = match.end;
    }
    if (cursor < token.length) {
      spans.add(TextSpan(
        text: token.substring(cursor),
        style: styles.string,
      ));
    }
  }

  var index = 0;
  while (index < length) {
    final code = line.codeUnitAt(index);
    if (code == _chQuote) {
      flushPlain(index);
      final end = _stringEnd(line, index);
      final token = line.substring(index, end);
      var probe = end;
      while (probe < length && line.codeUnitAt(probe) == _chSpace) {
        probe++;
      }
      final isKey = probe < length && line.codeUnitAt(probe) == _chColon;
      if (isKey) {
        spans.add(TextSpan(text: token, style: styles.key));
      } else {
        addString(token);
      }
      index = end;
      continue;
    }

    if (_isPunctuationCode(code)) {
      flushPlain(index);
      final start = index;
      index++;
      while (index < length && _isPunctuationCode(line.codeUnitAt(index))) {
        index++;
      }
      spans.add(TextSpan(
        text: line.substring(start, index),
        style: styles.punctuation,
      ));
      continue;
    }

    if (code == _chMinus || _isDigitCode(code)) {
      final match = _numberRegex.matchAsPrefix(line, index);
      if (match != null) {
        flushPlain(index);
        spans.add(TextSpan(
          text: match.group(0),
          style: styles.number,
        ));
        index = match.end;
        continue;
      }
    }

    if (code == 116 || code == 102 || code == 110) {
      // 't' / 'f' / 'n'
      final literal = _literalAt(line, index);
      if (literal != null) {
        flushPlain(index);
        spans.add(TextSpan(text: literal, style: styles.literal));
        index += literal.length;
        continue;
      }
    }

    if (plainStart < 0) plainStart = index;
    index++;
  }
  flushPlain(length);
  return spans;
}

int _stringEnd(String line, int start) {
  var escaped = false;
  for (var i = start + 1; i < line.length; i++) {
    final code = line.codeUnitAt(i);
    if (escaped) {
      escaped = false;
      continue;
    }
    if (code == _chBackslash) {
      escaped = true;
      continue;
    }
    if (code == _chQuote) return i + 1;
  }
  return line.length;
}

String? _literalAt(String line, int index) {
  for (final literal in const ['true', 'false', 'null']) {
    if (!line.startsWith(literal, index)) continue;
    final end = index + literal.length;
    if (end < line.length && _isWordCode(line.codeUnitAt(end))) continue;
    return literal;
  }
  return null;
}

/// 编辑态 JSON 语法高亮控制器。
///
/// 它是 [TextEditingController] 的完全兼容子类，可直接交给 `TextField`，
/// 也兼容依赖 `TextEditingController` 的既有组件（如路由编辑器）。
///
/// 内部按 `(text, style, palette)` 缓存 [TextSpan]，避免页面切换动画、
/// 悬停或焦点变化时重复分词与重新排版；超长文本（默认 > 40KB）自动退回
/// 单段纯文本渲染，防止上万行节点配置拖慢 `TextField` 的 `ParagraphBuilder`。
class JsonSyntaxEditingController extends TextEditingController {
  JsonSyntaxEditingController({
    super.text,
    this.maxHighlightLength = defaultMaxHighlightLength,
  });

  /// 编辑态开启逐 token 语法高亮的字符上限。
  static const int defaultMaxHighlightLength = 40000;

  final int maxHighlightLength;

  String? _cachedText;
  TextStyle? _cachedStyle;
  _JsonPalette? _cachedPalette;
  TextSpan? _cachedSpan;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final hasActiveComposing = withComposing &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed;
    if (hasActiveComposing) {
      return super.buildTextSpan(
        context: context,
        style: base,
        withComposing: true,
      );
    }

    final currentText = text;
    final palette = _JsonPalette.of(context);
    if (_cachedSpan != null &&
        _cachedText == currentText &&
        _cachedStyle == base &&
        _cachedPalette == palette) {
      return _cachedSpan!;
    }

    final TextSpan built;
    if (currentText.isEmpty || currentText.length > maxHighlightLength) {
      built = TextSpan(text: currentText, style: base);
    } else {
      final styles = _JsonStyles(base, palette);
      final children = <TextSpan>[];
      var start = 0;
      final len = currentText.length;
      while (start <= len) {
        final newline = currentText.indexOf('\n', start);
        final end = newline < 0 ? len : newline;
        if (start > 0) children.add(TextSpan(text: '\n', style: base));
        if (end > start) {
          children.addAll(
            _spansForLine(currentText.substring(start, end), styles),
          );
        }
        if (newline < 0) break;
        start = newline + 1;
      }
      built = TextSpan(style: base, children: children);
    }

    _cachedText = currentText;
    _cachedStyle = base;
    _cachedPalette = palette;
    _cachedSpan = built;
    return built;
  }
}

class _FoldRange {
  const _FoldRange({
    required this.startLine,
    required this.endLine,
    required this.isObject,
    required this.itemCount,
  });

  final int startLine;
  final int endLine;
  final bool isObject;
  final int itemCount;
}

class _DisplayLine {
  const _DisplayLine({
    required this.lineNumber,
    required this.text,
    this.fold,
  });

  final int lineNumber;
  final String text;
  final _FoldRange? fold;
}

class _VisibleRow {
  const _VisibleRow({
    required this.line,
    required this.displayText,
    required this.collapsed,
  });

  final _DisplayLine line;
  final String displayText;
  final bool collapsed;
}

class _OpenBracket {
  _OpenBracket(this.line, this.isObject, this.indent);
  final int line;
  final bool isObject;
  final int indent;
  int childCount = 0;
}

class _ParsedJsonPayload {
  const _ParsedJsonPayload({
    required this.formatted,
    required this.isJson,
    required this.rawLines,
    required this.folds,
  });

  final String formatted;
  final bool isJson;
  final List<String> rawLines;
  final List<_FoldRange> folds;
}

/// 单趟 O(N) 计算所有多行对象/数组折叠区间及其直接子项数。
///
/// 顶层函数便于 `Isolate.run` 安全调用而不捕获 Widget State。
List<_FoldRange> _computeJsonFolds(List<String> lines) {
  final folds = <_FoldRange>[];
  final stack = <_OpenBracket>[];
  for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    final line = lines[lineIndex];
    final length = line.length;
    var indent = 0;
    while (indent < length && line.codeUnitAt(indent) == _chSpace) {
      indent++;
    }

    if (indent < length && stack.isNotEmpty) {
      final top = stack.last;
      final first = line.codeUnitAt(indent);
      if (indent == top.indent + 2 &&
          first != _chRBrace &&
          first != _chRBracket) {
        top.childCount++;
      }
    }

    var inString = false;
    var escaped = false;
    for (var i = indent; i < length; i++) {
      final code = line.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (code == _chBackslash) {
          escaped = true;
        } else if (code == _chQuote) {
          inString = false;
        }
        continue;
      }
      if (code == _chQuote) {
        inString = true;
        continue;
      }
      if (code == _chLBrace || code == _chLBracket) {
        stack.add(_OpenBracket(lineIndex, code == _chLBrace, indent));
      } else if (code == _chRBrace || code == _chRBracket) {
        if (stack.isEmpty) continue;
        final open = stack.removeLast();
        if (open.line == lineIndex) continue;
        folds.add(_FoldRange(
          startLine: open.line,
          endLine: lineIndex,
          isObject: open.isObject,
          itemCount: open.childCount,
        ));
      }
    }
  }
  return folds;
}

String _stripJsonCommentsAndTrailingCommas(String input) {
  final out = StringBuffer();
  final len = input.length;
  var i = 0;
  var inString = false;
  var escaped = false;
  while (i < len) {
    final code = input.codeUnitAt(i);
    if (inString) {
      out.writeCharCode(code);
      if (escaped) {
        escaped = false;
      } else if (code == _chBackslash) {
        escaped = true;
      } else if (code == _chQuote) {
        inString = false;
      }
      i++;
      continue;
    }
    if (code == _chQuote) {
      inString = true;
      out.writeCharCode(code);
      i++;
      continue;
    }
    // Single-line comment //
    if (code == 47 && i + 1 < len && input.codeUnitAt(i + 1) == 47) {
      i += 2;
      while (i < len && input.codeUnitAt(i) != 10) {
        i++;
      }
      continue;
    }
    // Block comment /* ... */
    if (code == 47 && i + 1 < len && input.codeUnitAt(i + 1) == 42) {
      i += 2;
      while (i + 1 < len &&
          !(input.codeUnitAt(i) == 42 && input.codeUnitAt(i + 1) == 47)) {
        i++;
      }
      i = i + 1 < len ? i + 2 : len;
      continue;
    }
    // Trailing comma before } or ]
    if (code == _chComma) {
      var probe = i + 1;
      while (probe < len) {
        final next = input.codeUnitAt(probe);
        if (next == 32 || next == 9 || next == 10 || next == 13) {
          probe++;
          continue;
        }
        if (next == 47 && probe + 1 < len && input.codeUnitAt(probe + 1) == 47) {
          probe += 2;
          while (probe < len && input.codeUnitAt(probe) != 10) {
            probe++;
          }
          continue;
        }
        if (next == 47 && probe + 1 < len && input.codeUnitAt(probe + 1) == 42) {
          probe += 2;
          while (probe + 1 < len &&
              !(input.codeUnitAt(probe) == 42 &&
                  input.codeUnitAt(probe + 1) == 47)) {
            probe++;
          }
          probe = probe + 1 < len ? probe + 2 : len;
          continue;
        }
        break;
      }
      if (probe < len &&
          (input.codeUnitAt(probe) == _chRBrace ||
              input.codeUnitAt(probe) == _chRBracket)) {
        i++;
        continue;
      }
    }
    out.writeCharCode(code);
    i++;
  }
  return out.toString();
}

_ParsedJsonPayload _parseJsonPayload(
  String original,
  String trimmed,
  bool isPreformatted,
) {
  var formatted = original;
  var valid = false;
  if (isPreformatted) {
    valid = true;
  } else {
    try {
      formatted = const JsonEncoder.withIndent('  ').convert(jsonDecode(trimmed));
      valid = true;
    } catch (_) {
      try {
        final cleaned = _stripJsonCommentsAndTrailingCommas(trimmed);
        formatted =
            const JsonEncoder.withIndent('  ').convert(jsonDecode(cleaned));
        valid = true;
      } catch (_) {
        // 非合法 JSON：保留原文，按纯文本展示。
      }
    }
  }
  final rawLines = formatted.split('\n');
  final folds = valid ? _computeJsonFolds(rawLines) : const <_FoldRange>[];
  return _ParsedJsonPayload(
    formatted: formatted,
    isJson: valid,
    rawLines: rawLines,
    folds: folds,
  );
}

/// 只读 JSON 查看器：行号、语法高亮、代码折叠。
///
/// - 空文本或非法 JSON 会优雅回退（不抛异常），非法 JSON 按纯文本展示；
/// - 折叠箭头在行号右侧，折叠后显示 `{ … N 行 }` / `[ … N 项 ]` 摘要；
/// - 顶部工具条提供「全部展开」「全部折叠」（可选复制）；
/// - 超过 24 行时以 `ListView.builder` 虚拟化按需渲染可见行，并按行缓存高亮结果。
class JsonCodeViewer extends StatefulWidget {
  const JsonCodeViewer({
    super.key,
    required this.json,
    this.maxHeight = 380,
    this.showToolbar = true,
    this.showCopy = false,
    this.isPreformatted = false,
  });

  final String json;

  /// 纵向最大高度；为 null 时不限制。
  final double? maxHeight;

  final bool showToolbar;
  final bool showCopy;

  /// 为 true 时跳过重复 `jsonDecode` / `JsonEncoder` 格式化（调用方已确保是
  /// 2 空格缩进的合法 JSON）。
  final bool isPreformatted;

  @override
  State<JsonCodeViewer> createState() => _JsonCodeViewerState();
}

class _JsonCodeViewerState extends State<JsonCodeViewer> {
  static const int _compactRowThreshold = 40;
  static const int _asyncFormatThreshold = 40 * 1024;
  static const double _rowExtent = 20.0;

  final Set<int> _collapsed = <int>{};
  int _parseGeneration = 0;
  bool _isParsing = false;
  String _formatted = '';
  bool _isJson = false;
  bool _hasFolds = false;
  double _gutterWidth = 19.0;
  List<_DisplayLine> _lines = const [];
  List<_VisibleRow> _visibleRows = const [];

  _JsonPalette? _cachedPalette;
  TextStyle? _cachedBaseStyle;
  _JsonStyles? _cachedStyles;
  final Map<String, List<TextSpan>> _spanCache = <String, List<TextSpan>>{};

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(covariant JsonCodeViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.json != widget.json ||
        oldWidget.isPreformatted != widget.isPreformatted) {
      _collapsed.clear();
      _rebuild();
    }
  }

  @override
  void dispose() {
    _parseGeneration++;
    super.dispose();
  }

  static Future<_ParsedJsonPayload> _parseInIsolate(
    String original,
    String trimmed,
    bool isPreformatted,
  ) =>
      Isolate.run(() => _parseJsonPayload(original, trimmed, isPreformatted));

  void _rebuild() {
    _spanCache.clear();
    final generation = ++_parseGeneration;
    final original = widget.json;
    final raw = original.trim();
    if (raw.isEmpty) {
      _isParsing = false;
      _formatted = '';
      _isJson = false;
      _hasFolds = false;
      _gutterWidth = 19.0;
      _lines = const [];
      _visibleRows = const [];
      return;
    }

    if (raw.length <= _asyncFormatThreshold) {
      _isParsing = false;
      _applyPayload(_parseJsonPayload(original, raw, widget.isPreformatted));
      return;
    }

    _isParsing = true;
    _formatted = '';
    _isJson = true;
    _hasFolds = false;
    _lines = const [];
    _visibleRows = const [];
    final isPreformatted = widget.isPreformatted;
    _parseInIsolate(original, raw, isPreformatted).then(
      (payload) {
        if (!mounted || generation != _parseGeneration) return;
        setState(() {
          _isParsing = false;
          _applyPayload(payload);
        });
      },
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('JsonCodeViewer isolate parse failed: $error\n$stackTrace');
        if (!mounted || generation != _parseGeneration) return;
        setState(() {
          _isParsing = false;
          _applyPayload(
            _ParsedJsonPayload(
              formatted: original,
              isJson: false,
              rawLines: original.split('\n'),
              folds: const <_FoldRange>[],
            ),
          );
        });
      },
    );
  }

  void _applyPayload(_ParsedJsonPayload payload) {
    _formatted = payload.formatted;
    _isJson = payload.isJson;
    final rawLines = payload.rawLines;
    _gutterWidth = 12.0 + '${rawLines.length}'.length * 7.0;
    if (!payload.isJson) {
      _hasFolds = false;
      _lines = [
        for (var i = 0; i < rawLines.length; i++)
          _DisplayLine(lineNumber: i + 1, text: rawLines[i]),
      ];
      _rebuildVisibleRows();
      return;
    }

    final folds = payload.folds;
    _hasFolds = folds.isNotEmpty;
    final foldByStart = <int, _FoldRange>{
      for (final fold in folds) fold.startLine: fold,
    };
    _lines = [
      for (var i = 0; i < rawLines.length; i++)
        _DisplayLine(
          lineNumber: i + 1,
          text: rawLines[i],
          fold: foldByStart[i],
        ),
    ];
    _rebuildVisibleRows();
  }

  void _rebuildVisibleRows() {
    final rows = <_VisibleRow>[];
    var index = 0;
    while (index < _lines.length) {
      final line = _lines[index];
      final fold = line.fold;
      if (fold != null && _collapsed.contains(index)) {
        rows.add(_VisibleRow(
          line: line,
          displayText: _summaryFor(line, fold),
          collapsed: true,
        ));
        index = fold.endLine + 1;
      } else {
        rows.add(_VisibleRow(
          line: line,
          displayText: line.text,
          collapsed: false,
        ));
        index++;
      }
    }
    _visibleRows = rows;
  }

  String _summaryFor(_DisplayLine line, _FoldRange fold) {
    final open = fold.isObject ? '{' : '[';
    final close = fold.isObject ? '}' : ']';
    final index = line.text.lastIndexOf(open);
    final prefix = index >= 0 ? line.text.substring(0, index + 1) : line.text;
    // 对象用被隐藏的行数，数组用元素个数，摘要与实际折叠内容一致。
    final unit = fold.isObject ? '行' : '项';
    final count =
        fold.isObject ? fold.endLine - fold.startLine - 1 : fold.itemCount;
    return '$prefix … $count $unit $close';
  }

  void _toggle(int startLine) {
    setState(() {
      if (!_collapsed.remove(startLine)) _collapsed.add(startLine);
      _rebuildVisibleRows();
    });
  }

  void _expandAll() {
    if (_collapsed.isEmpty) return;
    setState(() {
      _collapsed.clear();
      _rebuildVisibleRows();
    });
  }

  void _collapseAll() {
    setState(() {
      _collapsed
        ..clear()
        ..addAll(
          _lines
              .where((line) => line.fold != null)
              .map((line) => line.lineNumber - 1),
        );
      _rebuildVisibleRows();
    });
  }

  Future<void> _copy() async {
    if (_formatted.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _formatted));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制 JSON 到剪贴板')),
    );
  }

  _JsonStyles _ensureStyles(_JsonPalette palette, TextStyle base) {
    if (_cachedStyles == null ||
        _cachedPalette != palette ||
        _cachedBaseStyle != base) {
      _cachedPalette = palette;
      _cachedBaseStyle = base;
      _cachedStyles = _JsonStyles(base, palette);
      _spanCache.clear();
    }
    return _cachedStyles!;
  }

  List<TextSpan> _cachedSpansFor(String text, _JsonStyles styles) {
    return _spanCache.putIfAbsent(text, () => _spansForLine(text, styles));
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final base = MeridianTheme.mono(
      size: MeridianType.label,
      color: mc.inkPrimary,
      height: 1.5,
    );
    final palette = _JsonPalette.of(context);
    final styles = _ensureStyles(palette, base);
    final lineNumberStyle = MeridianTheme.mono(
      size: MeridianType.label,
      color: mc.inkMuted.withValues(alpha: 0.8),
      height: 1.5,
    );
    final foldArrowStyle = TextStyle(
      fontSize: MeridianType.label,
      height: 1.5,
      color: mc.inkSecondary,
    );

    return Container(
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: MeridianRadius.rSm,
        border: Border.all(color: mc.border, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showToolbar) _buildToolbar(context),
          if (_isParsing)
            SizedBox(
              height: widget.maxHeight ?? 120,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: MeridianIconSize.sm,
                      height: MeridianIconSize.sm,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: mc.accent,
                      ),
                    ),
                    const SizedBox(width: MeridianSpace.xs),
                    Text(
                      '正在格式化 JSON…',
                      style: TextStyle(
                        fontSize: MeridianType.label,
                        color: mc.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_formatted.isEmpty)
            Padding(
              padding: MeridianSpace.allMd,
              child: Text(
                '（暂无 JSON 内容）',
                style: TextStyle(
                  fontSize: MeridianType.label,
                  color: mc.inkMuted,
                ),
              ),
            )
          else ...[
            if (!_isJson)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  MeridianSpace.sm,
                  MeridianSpace.xs,
                  MeridianSpace.sm,
                  0,
                ),
                child: Text(
                  '内容不是合法 JSON，已按纯文本显示。',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    color: mc.warning,
                  ),
                ),
              ),
            _buildCodeBody(
              base: base,
              styles: styles,
              lineNumberStyle: lineNumberStyle,
              foldArrowStyle: foldArrowStyle,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCodeBody({
    required TextStyle base,
    required _JsonStyles styles,
    required TextStyle lineNumberStyle,
    required TextStyle foldArrowStyle,
  }) {
    Widget buildCompactColumn() {
      return RepaintBoundary(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            MeridianSpace.sm,
            MeridianSpace.xs,
            MeridianSpace.sm,
            MeridianSpace.xs,
          ),
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in _visibleRows)
                  _buildRow(
                    row,
                    base: base,
                    styles: styles,
                    lineNumberStyle: lineNumberStyle,
                    foldArrowStyle: foldArrowStyle,
                  ),
              ],
            ),
          ),
        ),
      );
    }

    Widget buildVirtualizedList({
      required bool shrinkWrap,
      ScrollPhysics? physics,
    }) {
      return RepaintBoundary(
        child: SelectionArea(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(
              MeridianSpace.sm,
              MeridianSpace.xs,
              MeridianSpace.sm,
              MeridianSpace.xs,
            ),
            shrinkWrap: shrinkWrap,
            physics: physics,
            itemExtent: _rowExtent,
            itemCount: _visibleRows.length,
            itemBuilder: (context, index) => _buildRow(
              _visibleRows[index],
              base: base,
              styles: styles,
              lineNumberStyle: lineNumberStyle,
              foldArrowStyle: foldArrowStyle,
              singleLine: true,
            ),
          ),
        ),
      );
    }

    final maxHeight = widget.maxHeight;
    if (maxHeight != null) {
      if (_visibleRows.length <= _compactRowThreshold) {
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: buildCompactColumn(),
        );
      }
      return SizedBox(
        height: maxHeight,
        child: buildVirtualizedList(shrinkWrap: false),
      );
    }

    if (_visibleRows.length <= _compactRowThreshold) {
      return buildCompactColumn();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.hasBoundedHeight) {
          return buildVirtualizedList(shrinkWrap: false);
        }
        return buildVirtualizedList(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
        );
      },
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final mc = context.mc;
    final collapsedCount = _collapsed.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        MeridianSpace.sm,
        MeridianSpace.xxs,
        MeridianSpace.xs,
        MeridianSpace.xxs,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: mc.border, width: 1)),
      ),
      child: Row(
        children: [
          Text(
            _isJson ? 'JSON' : '纯文本',
            style: MeridianTheme.mono(
              size: MeridianType.label,
              color: mc.inkMuted,
            ),
          ),
          if (collapsedCount > 0) ...[
            const SizedBox(width: MeridianSpace.xs),
            Text(
              '已折叠 $collapsedCount 处',
              style: TextStyle(
                fontSize: MeridianType.label,
                color: mc.inkMuted,
              ),
            ),
          ],
          const Spacer(),
          _ViewerToolButton(
            icon: Icons.unfold_more_rounded,
            tooltip: '全部展开',
            onPressed: _hasFolds ? _expandAll : null,
          ),
          _ViewerToolButton(
            icon: Icons.unfold_less_rounded,
            tooltip: '全部折叠',
            onPressed: _hasFolds ? _collapseAll : null,
          ),
          if (widget.showCopy)
            _ViewerToolButton(
              icon: Icons.copy_all_rounded,
              tooltip: '复制',
              onPressed: _formatted.isEmpty ? null : _copy,
            ),
        ],
      ),
    );
  }

  Widget _buildRow(
    _VisibleRow row, {
    required TextStyle base,
    required _JsonStyles styles,
    required TextStyle lineNumberStyle,
    required TextStyle foldArrowStyle,
    bool singleLine = false,
  }) {
    final line = row.line;
    final fold = line.fold;
    final collapsed = row.collapsed;
    final displayText = row.displayText;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _gutterWidth,
          child: Text(
            '${line.lineNumber}',
            textAlign: TextAlign.right,
            style: lineNumberStyle,
          ),
        ),
        SizedBox(
          width: 18,
          child: fold == null
              ? const SizedBox.shrink()
              : Semantics(
                  button: true,
                  label: collapsed
                      ? '展开第 ${line.lineNumber} 行'
                      : '折叠第 ${line.lineNumber} 行',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggle(line.lineNumber - 1),
                    child: Text(
                      collapsed ? '▸' : '▾',
                      textAlign: TextAlign.center,
                      style: foldArrowStyle,
                    ),
                  ),
                ),
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 展开态不整行折叠，避免误触影响文本选择；折叠摘要可点击展开。
            onTap: fold != null && collapsed
                ? () => _toggle(line.lineNumber - 1)
                : null,
            child: Text.rich(
              TextSpan(
                children: displayText.isEmpty
                    ? <TextSpan>[TextSpan(text: ' ', style: base)]
                    : _cachedSpansFor(displayText, styles),
              ),
              style: base,
              maxLines: singleLine ? 1 : null,
              softWrap: !singleLine,
              overflow: singleLine ? TextOverflow.ellipsis : TextOverflow.clip,
            ),
          ),
        ),
      ],
    );
  }
}

class _ViewerToolButton extends StatelessWidget {
  const _ViewerToolButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: MeridianRadius.rXs,
        onTap: onPressed,
        child: Padding(
          padding: MeridianSpace.allXxs,
          child: Icon(
            icon,
            size: MeridianIconSize.sm,
            color: onPressed == null
                ? mc.inkMuted.withValues(alpha: 0.5)
                : mc.inkSecondary,
          ),
        ),
      ),
    );
  }
}
