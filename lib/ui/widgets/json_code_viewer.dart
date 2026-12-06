import 'dart:convert';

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
}

final RegExp _placeholderRegex = RegExp(r'\{[^{}]*\}');
final RegExp _numberRegex = RegExp(r'-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?');

/// 把一行文本切成带颜色的 [TextSpan]。
List<TextSpan> _spansForLine(
  String line,
  _JsonPalette palette,
  TextStyle base,
) {
  final spans = <TextSpan>[];
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    spans.add(TextSpan(
      text: buffer.toString(),
      style: base.copyWith(color: palette.plain),
    ));
    buffer.clear();
  }

  void addString(String token) {
    var cursor = 0;
    for (final match in _placeholderRegex.allMatches(token)) {
      if (match.start > cursor) {
        spans.add(TextSpan(
          text: token.substring(cursor, match.start),
          style: base.copyWith(color: palette.string),
        ));
      }
      spans.add(TextSpan(
        text: match.group(0),
        style: base.copyWith(
          color: palette.placeholder,
          fontWeight: FontWeight.w700,
        ),
      ));
      cursor = match.end;
    }
    if (cursor < token.length) {
      spans.add(TextSpan(
        text: token.substring(cursor),
        style: base.copyWith(color: palette.string),
      ));
    }
  }

  var index = 0;
  while (index < line.length) {
    final ch = line[index];
    if (ch == '"') {
      flush();
      final end = _stringEnd(line, index);
      final token = line.substring(index, end);
      var probe = end;
      while (probe < line.length && line[probe] == ' ') {
        probe++;
      }
      final isKey = probe < line.length && line[probe] == ':';
      if (isKey) {
        spans.add(TextSpan(
          text: token,
          style: base.copyWith(color: palette.key),
        ));
      } else {
        addString(token);
      }
      index = end;
      continue;
    }

    if ('{}[],:'.contains(ch)) {
      flush();
      spans.add(TextSpan(
        text: ch,
        style: base.copyWith(color: palette.punctuation),
      ));
      index++;
      continue;
    }

    if (ch == '-' || _isDigit(ch)) {
      final match = _numberRegex.matchAsPrefix(line, index);
      if (match != null) {
        flush();
        spans.add(TextSpan(
          text: match.group(0),
          style: base.copyWith(color: palette.number),
        ));
        index = match.end;
        continue;
      }
    }

    final literal = _literalAt(line, index);
    if (literal != null) {
      flush();
      spans.add(TextSpan(
        text: literal,
        style: base.copyWith(color: palette.literal),
      ));
      index += literal.length;
      continue;
    }

    buffer.write(ch);
    index++;
  }
  flush();
  return spans;
}

int _stringEnd(String line, int start) {
  var escaped = false;
  for (var i = start + 1; i < line.length; i++) {
    final ch = line[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (ch == r'\') {
      escaped = true;
      continue;
    }
    if (ch == '"') return i + 1;
  }
  return line.length;
}

String? _literalAt(String line, int index) {
  for (final literal in const ['true', 'false', 'null']) {
    if (!line.startsWith(literal, index)) continue;
    final end = index + literal.length;
    if (end < line.length && _isWordChar(line[end])) continue;
    return literal;
  }
  return null;
}

bool _isDigit(String ch) => ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;

bool _isWordChar(String ch) {
  final code = ch.codeUnitAt(0);
  return _isDigit(ch) ||
      (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      ch == '_';
}

/// 编辑态 JSON 语法高亮控制器。
///
/// 它是 [TextEditingController] 的完全兼容子类，可直接交给 `TextField`，
/// 也兼容依赖 `TextEditingController` 的既有组件（如路由编辑器）。
class JsonSyntaxEditingController extends TextEditingController {
  JsonSyntaxEditingController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final palette = _JsonPalette.of(context);
    final lines = text.split('\n');
    final children = <TextSpan>[];
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) children.add(TextSpan(text: '\n', style: base));
      children.addAll(_spansForLine(lines[i], palette, base));
    }
    return TextSpan(style: base, children: children);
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

class _OpenBracket {
  const _OpenBracket(this.line, this.char);
  final int line;
  final String char;
}

/// 只读 JSON 查看器：行号、语法高亮、代码折叠。
///
/// - 空文本或非法 JSON 会优雅回退（不抛异常），非法 JSON 按纯文本展示；
/// - 折叠箭头在行号右侧，折叠后显示 `{ … N 行 }` / `[ … N 项 ]` 摘要；
/// - 顶部工具条提供「全部展开」「全部折叠」（可选复制）。
class JsonCodeViewer extends StatefulWidget {
  const JsonCodeViewer({
    super.key,
    required this.json,
    this.maxHeight = 380,
    this.showToolbar = true,
    this.showCopy = false,
  });

  final String json;

  /// 纵向最大高度；为 null 时不限制。
  final double? maxHeight;

  final bool showToolbar;
  final bool showCopy;

  @override
  State<JsonCodeViewer> createState() => _JsonCodeViewerState();
}

class _JsonCodeViewerState extends State<JsonCodeViewer> {
  final Set<int> _collapsed = <int>{};
  String _formatted = '';
  bool _isJson = false;
  List<_DisplayLine> _lines = const [];

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(covariant JsonCodeViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.json != widget.json) {
      _collapsed.clear();
      _rebuild();
    }
  }

  void _rebuild() {
    final raw = widget.json.trim();
    if (raw.isEmpty) {
      _formatted = '';
      _isJson = false;
      _lines = const [];
      return;
    }
    var formatted = widget.json;
    var valid = false;
    try {
      formatted = const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
      valid = true;
    } catch (_) {
      // 非合法 JSON：保留原文，按纯文本展示。
    }
    _formatted = formatted;
    _isJson = valid;

    final rawLines = formatted.split('\n');
    if (!valid) {
      _lines = [
        for (var i = 0; i < rawLines.length; i++)
          _DisplayLine(lineNumber: i + 1, text: rawLines[i]),
      ];
      return;
    }

    final folds = _computeFolds(rawLines);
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
  }

  static List<_FoldRange> _computeFolds(List<String> lines) {
    final folds = <_FoldRange>[];
    final stack = <_OpenBracket>[];
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      var inString = false;
      var escaped = false;
      for (var i = 0; i < line.length; i++) {
        final ch = line[i];
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == r'\') {
            escaped = true;
          } else if (ch == '"') {
            inString = false;
          }
          continue;
        }
        if (ch == '"') {
          inString = true;
          continue;
        }
        if (ch == '{' || ch == '[') {
          stack.add(_OpenBracket(lineIndex, ch));
        } else if (ch == '}' || ch == ']') {
          if (stack.isEmpty) continue;
          final open = stack.removeLast();
          if (open.line == lineIndex) continue;
          folds.add(_FoldRange(
            startLine: open.line,
            endLine: lineIndex,
            isObject: open.char == '{',
            itemCount: _countDirectChildren(lines, open.line, lineIndex),
          ));
        }
      }
    }
    return folds;
  }

  static int _countDirectChildren(List<String> lines, int start, int end) {
    final childIndent = _indentOf(lines[start]) + 2;
    var count = 0;
    for (var i = start + 1; i < end; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) continue;
      if (_indentOf(line) != childIndent) continue;
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('}') || trimmed.startsWith(']')) continue;
      count++;
    }
    return count;
  }

  static int _indentOf(String line) {
    var count = 0;
    for (var i = 0; i < line.length; i++) {
      if (line[i] != ' ') break;
      count++;
    }
    return count;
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
    });
  }

  void _expandAll() => setState(_collapsed.clear);

  void _collapseAll() {
    setState(() {
      _collapsed
        ..clear()
        ..addAll(_lines.where((line) => line.fold != null).map((line) => line.lineNumber - 1));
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

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final base = MeridianTheme.mono(size: 12, color: mc.inkPrimary, height: 1.5);

    return Container(
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showToolbar) _buildToolbar(context),
          if (_formatted.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '（暂无 JSON 内容）',
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              ),
            )
          else ...[
            if (!_isJson)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  '内容不是合法 JSON，已按纯文本显示。',
                  style: TextStyle(fontSize: 11.5, color: mc.warning),
                ),
              ),
            ConstrainedBox(
              constraints: widget.maxHeight == null
                  ? const BoxConstraints()
                  : BoxConstraints(maxHeight: widget.maxHeight!),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(10, 8, 12, 10),
                child: SelectionArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _buildRows(base),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final mc = context.mc;
    final collapsedCount = _collapsed.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: mc.border, width: 1)),
      ),
      child: Row(
        children: [
          Text(
            _isJson ? 'JSON' : '纯文本',
            style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
          ),
          if (collapsedCount > 0) ...[
            const SizedBox(width: 8),
            Text(
              '已折叠 $collapsedCount 处',
              style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
            ),
          ],
          const Spacer(),
          _ViewerToolButton(
            icon: Icons.unfold_more_rounded,
            tooltip: '全部展开',
            onPressed: _lines.any((line) => line.fold != null) ? _expandAll : null,
          ),
          _ViewerToolButton(
            icon: Icons.unfold_less_rounded,
            tooltip: '全部折叠',
            onPressed: _lines.any((line) => line.fold != null) ? _collapseAll : null,
          ),
          if (widget.showCopy)
            _ViewerToolButton(
              icon: Icons.copy_all_outlined,
              tooltip: '复制',
              onPressed: _formatted.isEmpty ? null : _copy,
            ),
        ],
      ),
    );
  }

  List<Widget> _buildRows(TextStyle base) {
    final rows = <Widget>[];
    var index = 0;
    while (index < _lines.length) {
      final line = _lines[index];
      final fold = line.fold;
      if (fold != null && _collapsed.contains(index)) {
        rows.add(_buildRow(line, _summaryFor(line, fold), base, collapsed: true));
        index = fold.endLine + 1;
      } else {
        rows.add(_buildRow(line, line.text, base, collapsed: false));
        index++;
      }
    }
    return rows;
  }

  Widget _buildRow(
    _DisplayLine line,
    String displayText,
    TextStyle base, {
    required bool collapsed,
  }) {
    final mc = context.mc;
    final palette = _JsonPalette.of(context);
    final fold = line.fold;
    final gutterWidth = 12.0 + '${_lines.length}'.length * 7.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: gutterWidth,
          child: Text(
            '${line.lineNumber}',
            textAlign: TextAlign.right,
            style: MeridianTheme.mono(
              size: 11,
              color: mc.inkMuted.withValues(alpha: 0.8),
              height: 1.5,
            ),
          ),
        ),
        SizedBox(
          width: 18,
          child: fold == null
              ? const SizedBox.shrink()
              : Semantics(
                  button: true,
                  label: collapsed ? '展开第 ${line.lineNumber} 行' : '折叠第 ${line.lineNumber} 行',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggle(line.lineNumber - 1),
                    child: Text(
                      collapsed ? '▸' : '▾',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: mc.inkSecondary,
                      ),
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
                    : _spansForLine(displayText, palette, base),
              ),
              style: base,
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
        borderRadius: BorderRadius.circular(6),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            icon,
            size: 15,
            color: onPressed == null ? mc.inkMuted.withValues(alpha: 0.5) : mc.inkSecondary,
          ),
        ),
      ),
    );
  }
}
