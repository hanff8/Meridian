import 'package:flutter/material.dart';

/// 控制台 Bento 磁贴尺寸档位。
enum DashboardTileSize {
  compact('compact', '小', 4, 6),
  medium('medium', '中', 6, 6),
  wide('wide', '宽', 12, 12);

  const DashboardTileSize(
    this.id,
    this.shortLabel,
    this.desktopCols,
    this.mediumCols,
  );

  final String id;
  final String shortLabel;

  /// 12 列桌面网格所占列数（>=960px）。
  final int desktopCols;

  /// 12 列中等网格所占列数（>=680px）。
  final int mediumCols;

  DashboardTileSize get nextSize => switch (this) {
    DashboardTileSize.compact => DashboardTileSize.medium,
    DashboardTileSize.medium => DashboardTileSize.wide,
    DashboardTileSize.wide => DashboardTileSize.compact,
  };

  static DashboardTileSize fromId(
    String? raw, {
    DashboardTileSize fallback = DashboardTileSize.medium,
  }) {
    final normalized = raw?.trim().toLowerCase();
    for (final size in values) {
      if (size.id == normalized) return size;
    }
    return fallback;
  }
}

/// 控制台可自定义排序、显隐与尺寸的磁贴标识。
enum DashboardTileId {
  hero(
    'hero',
    '状态与连接',
    Icons.power_settings_new_rounded,
    DashboardTileSize.medium,
  ),
  controls(
    'controls',
    '快捷控制',
    Icons.tune_rounded,
    DashboardTileSize.medium,
  ),
  traffic(
    'traffic',
    '实时流量',
    Icons.show_chart_rounded,
    DashboardTileSize.wide,
  ),
  outlet(
    'outlet',
    '当前出口',
    Icons.account_tree_outlined,
    DashboardTileSize.medium,
  ),
  ip(
    'ip',
    '出口 IP 信息',
    Icons.radar_rounded,
    DashboardTileSize.medium,
  ),
  metrics(
    'metrics',
    '运行指标',
    Icons.speed_rounded,
    DashboardTileSize.wide,
  );

  const DashboardTileId(this.id, this.label, this.icon, this.defaultSize);

  final String id;
  final String label;
  final IconData icon;
  final DashboardTileSize defaultSize;

  static DashboardTileId? fromId(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final tile in values) {
      if (tile.id == normalized) return tile;
    }
    return null;
  }
}

/// 单张控制台磁贴的布局配置。
class DashboardTileConfig {
  const DashboardTileConfig({
    required this.id,
    this.visible = true,
    required this.size,
  });

  final DashboardTileId id;
  final bool visible;
  final DashboardTileSize size;

  DashboardTileConfig copyWith({
    DashboardTileId? id,
    bool? visible,
    DashboardTileSize? size,
  }) {
    return DashboardTileConfig(
      id: id ?? this.id,
      visible: visible ?? this.visible,
      size: size ?? this.size,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id.id,
    'visible': visible,
    'size': size.id,
  };

  static DashboardTileConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = DashboardTileId.fromId(raw['id'] as String?);
    if (id == null) return null;
    final visible = raw['visible'] is bool ? raw['visible'] as bool : true;
    final size = DashboardTileSize.fromId(
      raw['size'] as String?,
      fallback: id.defaultSize,
    );
    return DashboardTileConfig(id: id, visible: visible, size: size);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DashboardTileConfig &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          visible == other.visible &&
          size == other.size;

  @override
  int get hashCode => Object.hash(id, visible, size);

  @override
  String toString() =>
      'DashboardTileConfig(id: ${id.id}, visible: $visible, size: ${size.id})';
}

/// 默认控制台磁贴布局。
const List<DashboardTileConfig> kDefaultDashboardLayout = <DashboardTileConfig>[
  DashboardTileConfig(id: DashboardTileId.hero, size: DashboardTileSize.medium),
  DashboardTileConfig(
    id: DashboardTileId.controls,
    size: DashboardTileSize.medium,
  ),
  DashboardTileConfig(
    id: DashboardTileId.traffic,
    size: DashboardTileSize.wide,
  ),
  DashboardTileConfig(
    id: DashboardTileId.outlet,
    size: DashboardTileSize.medium,
  ),
  DashboardTileConfig(id: DashboardTileId.ip, size: DashboardTileSize.medium),
  DashboardTileConfig(
    id: DashboardTileId.metrics,
    size: DashboardTileSize.wide,
  ),
];

/// 去重并补齐缺失的 [DashboardTileId]，保证布局始终包含全部已知磁贴。
List<DashboardTileConfig> normalizeDashboardLayout(
  List<DashboardTileConfig> raw,
) {
  final seen = <DashboardTileId>{};
  final result = <DashboardTileConfig>[];
  for (final item in raw) {
    if (seen.add(item.id)) {
      result.add(item);
    }
  }
  for (final fallback in kDefaultDashboardLayout) {
    if (seen.add(fallback.id)) {
      result.add(fallback);
    }
  }
  return result;
}
