import 'dart:convert';

/// 接管系统代理前捕获的原始系统设置。
///
/// 为什么必须先捕获再接管：Merdian 退出时要把系统代理恢复成用户原本的
/// 样子。原先的实现只做「关掉代理」（Windows 写 ProxyEnable=0、macOS
/// 把三项 state 设成 off、Linux 把 mode 设成 none），用户原本配置的代理
/// 服务器、绕过列表全部丢失。更糟的是 App 崩溃时系统会一直指向一个已经
/// 不存在的 Merdian 入站，整台机器断网直到用户手工修好。
///
/// 快照按平台保存原始字段值，恢复时原样写回，不做任何「智能化」推断。
class SystemProxySnapshot {
  const SystemProxySnapshot({
    required this.platform,
    required this.data,
    required this.capturedAt,
    this.ownedPort,
  });

  /// 捕获时的平台标识（`windows` / `macos` / `linux`）。
  final String platform;

  /// 平台相关的原始字段值，由 [SystemProxyManager] 解释。
  final Map<String, dynamic> data;

  final DateTime capturedAt;

  /// Merdian 接管时使用的端口；用于判断当前系统状态是否仍是我们设的。
  final int? ownedPort;

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'data': data,
        'capturedAt': capturedAt.millisecondsSinceEpoch,
        'ownedPort': ownedPort,
      };

  static SystemProxySnapshot? fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final platform = map['platform'];
      final data = map['data'];
      if (platform is! String || data is! Map) return null;
      return SystemProxySnapshot(
        platform: platform,
        data: Map<String, dynamic>.from(data),
        capturedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['capturedAt'] as num?)?.toInt() ?? 0,
        ),
        ownedPort: (map['ownedPort'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }

  String toJsonString() => jsonEncode(toJson());
}

/// 系统代理接管的落盘记录。
///
/// [dirty] 为 true 表示「Merdian 改过系统代理且尚未恢复」。它先于任何
/// 系统改动落盘：只有落盘成功才允许接管，否则一旦在改完系统设置后崩溃，
/// 恢复所需的信息就丢了。
class SystemProxyJournal {
  const SystemProxyJournal({
    required this.dirty,
    this.snapshot,
  });

  static const String clean = 'clean';

  /// 是否处于「已接管未恢复」状态。
  final bool dirty;

  final SystemProxySnapshot? snapshot;

  bool get hasSnapshot => snapshot != null;

  static SystemProxyJournal fromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const SystemProxyJournal(dirty: false);
      final map = Map<String, dynamic>.from(decoded);
      final snapshotRaw = map['snapshot'];
      return SystemProxyJournal(
        dirty: map['dirty'] == true,
        snapshot: snapshotRaw is String
            ? SystemProxySnapshot.fromJsonString(snapshotRaw)
            : null,
      );
    } catch (_) {
      return const SystemProxyJournal(dirty: false);
    }
  }

  String toJsonString() => jsonEncode({
        'dirty': dirty,
        'snapshot': snapshot?.toJsonString(),
      });
}
