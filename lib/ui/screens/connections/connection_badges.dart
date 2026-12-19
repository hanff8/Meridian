import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/platform/process_icon_service.dart';
import '../../theme/meridian_theme.dart';
import 'connection_models.dart';

/// 连接行语义状态圆点（纯静态展示，无动画开销）。
class ConnectionStatusDot extends StatelessWidget {
  const ConnectionStatusDot({
    super.key,
    required this.policyKind,
    required this.network,
    this.method = '',
    this.speed = 0,
    this.closed = false,
    this.size = 7,
  });

  final ConnectionPolicyKind policyKind;
  final String network;
  final String method;
  final int speed;
  final bool closed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final Color color;

    if (closed) {
      color = mc.inkMuted.withValues(alpha: 0.45);
    } else if (policyKind == ConnectionPolicyKind.block) {
      color = mc.inkMuted;
    } else if (policyKind == ConnectionPolicyKind.direct) {
      color = const Color(0xFF22C55E);
    } else {
      final netUpper = network.trim().toUpperCase();
      final methodUpper = method.trim().toUpperCase();
      if (netUpper == 'UDP') {
        color = const Color(0xFFEF4444);
      } else if (speed > 0) {
        color = const Color(0xFF22C55E);
      } else if (methodUpper == 'HTTPS') {
        color = const Color(0xFFF59E0B);
      } else {
        color = colorScheme.primary;
      }
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 进程 / 主机圆角方形微徽章（确定性矢量图标或柔和首字母色块）。
class ConnectionProcessBadge extends StatelessWidget {
  const ConnectionProcessBadge({
    super.key,
    required this.label,
    this.size = 20,
    this.isHost = false,
    this.processPath = '',
  });

  final String label;
  final double size;
  final bool isHost;

  /// 进程可执行文件完整路径；非空时优先尝试展示系统原生图标。
  final String processPath;

  static const List<Color> _fallbackSwatches = <Color>[
    Color(0xFF2563EB),
    Color(0xFF0891B2),
    Color(0xFF059669),
    Color(0xFF7C3AED),
    Color(0xFFD97706),
    Color(0xFFDB2777),
    Color(0xFF4F46E5),
    Color(0xFF0D9488),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final borderRadius = BorderRadius.circular(5);

    if (isHost) {
      final tint = isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
      return _BadgeFrame(
        size: size,
        borderRadius: borderRadius,
        background: tint.withValues(alpha: isDark ? 0.20 : 0.11),
        child: Icon(
          Icons.language_rounded,
          size: size * 0.62,
          color: tint,
        ),
      );
    }

    final trimmed = label.trim();
    final lower = trimmed.toLowerCase();
    if (trimmed.isEmpty ||
        trimmed == '—' ||
        lower == 'unknown' ||
        trimmed == '未知进程' ||
        trimmed == '未知主机') {
      return _BadgeFrame(
        size: size,
        borderRadius: borderRadius,
        background: colorScheme.surfaceContainerHighest,
        child: Icon(
          Icons.apps_rounded,
          size: size * 0.6,
          color: mc.inkMuted,
        ),
      );
    }

    return _ProcessIconDisplay(
      label: trimmed,
      processPath: processPath.trim(),
      size: size,
      borderRadius: borderRadius,
      fallback: _buildFallback(context, trimmed, lower),
    );
  }

  Widget _buildFallback(BuildContext context, String trimmed, String lower) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(5);
    final spec = _matchProcessIcon(lower);
    if (spec != null) {
      final fg = isDark ? spec.darkColor : spec.lightColor;
      return _BadgeFrame(
        size: size,
        borderRadius: borderRadius,
        background: fg.withValues(alpha: isDark ? 0.20 : 0.12),
        child: Icon(
          spec.icon,
          size: size * 0.62,
          color: fg,
        ),
      );
    }

    final hash = _deterministicHash(lower);
    final baseColor = _fallbackSwatches[hash % _fallbackSwatches.length];
    final initial = String.fromCharCode(trimmed.runes.first).toUpperCase();
    final fg = isDark
        ? Color.lerp(baseColor, Colors.white, 0.35)!
        : baseColor;

    return _BadgeFrame(
      size: size,
      borderRadius: borderRadius,
      background: baseColor.withValues(alpha: isDark ? 0.24 : 0.12),
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.52,
          fontWeight: FontWeight.w700,
          color: fg,
          height: 1.0,
        ),
      ),
    );
  }

  static int _deterministicHash(String text) {
    var hash = 0x811c9dc5;
    for (final unit in text.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static _ProcessIconSpec? _matchProcessIcon(String lower) {
    final exact = lower.endsWith('.exe')
        ? lower.substring(0, lower.length - 4)
        : lower;
    if (_exactTerminalNames.contains(exact)) {
      return const _ProcessIconSpec(
        icon: Icons.terminal_rounded,
        lightColor: Color(0xFF4F46E5),
        darkColor: Color(0xFFA5B4FC),
      );
    }
    if (_containsAny(lower, const [
      'spotify',
      'cloudmusic',
      'qqmusic',
      'itunes',
      'applemusic',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.music_note_rounded,
        lightColor: Color(0xFF059669),
        darkColor: Color(0xFF34D399),
      );
    }
    if (_containsAny(lower, const [
      'chrome',
      'edge',
      'safari',
      'firefox',
      'arc',
      'browser',
      'brave',
      'opera',
      'vivaldi',
      'chromium',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.public_rounded,
        lightColor: Color(0xFF2563EB),
        darkColor: Color(0xFF60A5FA),
      );
    }
    if (_containsAny(lower, const [
      'code',
      'cursor',
      'zed',
      'terminal',
      'pwsh',
      'powershell',
      'cmd',
      'bash',
      'zsh',
      'git',
      'gh',
      'node',
      'python',
      'cargo',
      'flutter',
      'dart',
      'warp',
      'iterm',
      'rust',
      'java',
      'antigravity',
      'electron',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.terminal_rounded,
        lightColor: Color(0xFF4F46E5),
        darkColor: Color(0xFFA5B4FC),
      );
    }
    if (_containsAny(lower, const [
      'qq',
      'wechat',
      'weixin',
      'telegram',
      'discord',
      'slack',
      'chatgpt',
      'claude',
      'codex',
      'teams',
      'feishu',
      'lark',
      'dingtalk',
      'whatsapp',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.chat_bubble_outline_rounded,
        lightColor: Color(0xFF059669),
        darkColor: Color(0xFF34D399),
      );
    }
    if (_containsAny(lower, const [
      'steam',
      'game',
      'moonlight',
      'epic',
      'parsec',
      'xbox',
      'battlenet',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.sports_esports_rounded,
        lightColor: Color(0xFF7C3AED),
        darkColor: Color(0xFFC4B5FD),
      );
    }
    if (_containsAny(lower, const [
      'loon',
      'clash',
      'sing-box',
      'singbox',
      'meridian',
      'surge',
      'v2ray',
      'xray',
      'mihomo',
      'shadowrocket',
      'nekobox',
    ])) {
      return const _ProcessIconSpec(
        icon: Icons.shield_outlined,
        lightColor: Color(0xFF0891B2),
        darkColor: Color(0xFF22D3EE),
      );
    }
    return null;
  }

  static bool _containsAny(String source, List<String> keywords) {
    for (final keyword in keywords) {
      if (source.contains(keyword)) return true;
    }
    return false;
  }

  /// 太短、不适合做子串匹配的进程名（如 `go` 会误匹配 `google`），按完整名匹配。
  static const Set<String> _exactTerminalNames = <String>{
    'go',
    'rustc',
    'rustup',
    'java',
    'javaw',
    'node',
    'python',
    'pythonw',
    'python3',
  };
}

/// 原生进程图标：缓存命中时同步渲染（零闪烁），否则异步加载，
/// 加载期间与失败时都展示组合好的矢量/首字母徽章。
class _ProcessIconDisplay extends StatefulWidget {
  const _ProcessIconDisplay({
    required this.label,
    required this.processPath,
    required this.size,
    required this.borderRadius,
    required this.fallback,
  });

  final String label;
  final String processPath;
  final double size;
  final BorderRadius borderRadius;
  final Widget fallback;

  @override
  State<_ProcessIconDisplay> createState() => _ProcessIconDisplayState();
}

class _ProcessIconDisplayState extends State<_ProcessIconDisplay> {
  Uint8List? _bytes;
  String _key = '';

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _ProcessIconDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.processPath != widget.processPath ||
        oldWidget.label != widget.label) {
      _resolve();
    }
  }

  void _resolve() {
    final service = ProcessIconService.instance;
    final path = widget.processPath;
    final name = widget.label;
    final key = ProcessIconService.cacheKey(
      processPath: path,
      processName: name,
    );
    _key = key;
    _bytes = service.getCached(processPath: path, processName: name);
    if (_bytes != null || key.isEmpty) return;
    if (service.hasResult(processPath: path, processName: name)) return;
    if (path.isEmpty && name.isEmpty) return;

    service.load(processPath: path, processName: name).then((bytes) {
      if (!mounted || bytes == null || _key != key) return;
      setState(() => _bytes = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return widget.fallback;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: Image.memory(
          bytes,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => widget.fallback,
        ),
      ),
    );
  }
}

class _ProcessIconSpec {
  const _ProcessIconSpec({
    required this.icon,
    required this.lightColor,
    required this.darkColor,
  });

  final IconData icon;
  final Color lightColor;
  final Color darkColor;
}

class _BadgeFrame extends StatelessWidget {
  const _BadgeFrame({
    required this.size,
    required this.borderRadius,
    required this.background,
    required this.child,
  });

  final double size;
  final BorderRadius borderRadius;
  final Color background;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: borderRadius,
      ),
      child: child,
    );
  }
}

/// 规则类型徽章 + 可选负载文本，如 `[RULE-SET] adg.list`。
class ConnectionRuleBadge extends StatelessWidget {
  const ConnectionRuleBadge({
    super.key,
    required this.type,
    required this.payload,
  });

  final String type;
  final String payload;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    final displayType = type.trim().isEmpty ? '—' : type.trim();
    final trimmedPayload = payload.trim();

    final pill = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 108),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: colorScheme.outlineVariant,
            width: 0.75,
          ),
        ),
        child: Text(
          displayType,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: MeridianTheme.mono(
            size: 9.5,
            weight: FontWeight.w700,
            color: mc.inkSecondary,
            height: 1.2,
          ),
        ),
      ),
    );

    if (trimmedPayload.isEmpty) return ClipRect(child: pill);

    return ClipRect(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          pill,
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              trimmedPayload,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(
                size: 11.5,
                weight: FontWeight.w500,
                color: mc.inkPrimary,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 标志性彩色协议胶囊：`UDP` / `HTTPS` / `TCP` / `HTTP` / `QUIC`。
class ConnectionMethodPill extends StatelessWidget {
  const ConnectionMethodPill({super.key, required this.method});

  final String method;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final normalized = method.trim().toUpperCase();
    final (Color bg, Color fg) = switch (normalized) {
      'UDP' => (const Color(0xFFA855F7), Colors.white),
      // 琥珀黄背景配深棕文字，保证 WCAG 对比度。
      'HTTPS' => (const Color(0xFFFACC15), const Color(0xFF422006)),
      'TCP' => (const Color(0xFF14B8A6), Colors.white),
      'HTTP' => (const Color(0xFF3B82F6), Colors.white),
      'QUIC' => (const Color(0xFF6366F1), Colors.white),
      _ => (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        normalized.isEmpty ? 'TCP' : normalized,
        maxLines: 1,
        softWrap: false,
        style: MeridianTheme.mono(
          size: 10,
          weight: FontWeight.w700,
          color: fg,
          height: 1.15,
        ),
      ),
    );
  }
}

/// 语义着色的单行策略链文本，支持可选前置图标。
class ConnectionPolicyText extends StatelessWidget {
  const ConnectionPolicyText({
    super.key,
    required this.text,
    required this.policyKind,
    this.prefixIcon,
    this.fontSize = 12,
    this.fontWeight = FontWeight.w500,
  });

  final String text;
  final ConnectionPolicyKind policyKind;
  final IconData? prefixIcon;
  final double fontSize;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final color = switch (policyKind) {
      ConnectionPolicyKind.block => mc.danger,
      ConnectionPolicyKind.direct => mc.signalUp,
      ConnectionPolicyKind.proxy => mc.inkPrimary,
    };

    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: 1.25,
      ),
    );

    if (prefixIcon == null) return label;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(prefixIcon, size: fontSize + 1, color: color),
        const SizedBox(width: 4),
        Flexible(child: label),
      ],
    );
  }
}

/// 简洁的「已关闭」历史连接徽章。
class ConnectionClosedPill extends StatelessWidget {
  const ConnectionClosedPill({super.key, this.label = '已关闭'});

  final String label;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: colorScheme.outlineVariant,
          width: 0.75,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: mc.inkMuted,
          height: 1.15,
        ),
      ),
    );
  }
}
