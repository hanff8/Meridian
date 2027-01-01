import 'package:flutter/material.dart';

import '../../core/config/node_grouper.dart';
import '../theme/meridian_theme.dart';
import 'meridian_dialog.dart';

/// 策略组可选图标定义。
class StrategyGroupIconOption {
  const StrategyGroupIconOption({
    required this.key,
    required this.label,
    required this.icon,
  });

  final String key;
  final String label;
  final IconData icon;
}

/// 内置策略组图标目录。
const List<StrategyGroupIconOption> kStrategyGroupIcons =
    <StrategyGroupIconOption>[
      StrategyGroupIconOption(
        key: 'route',
        label: '分流',
        icon: Icons.alt_route_rounded,
      ),
      StrategyGroupIconOption(
        key: 'speed',
        label: '测速',
        icon: Icons.speed_rounded,
      ),
      StrategyGroupIconOption(
        key: 'bolt',
        label: '极速',
        icon: Icons.bolt_rounded,
      ),
      StrategyGroupIconOption(
        key: 'public',
        label: '全球',
        icon: Icons.public_rounded,
      ),
      StrategyGroupIconOption(
        key: 'movie',
        label: '流媒体',
        icon: Icons.movie_rounded,
      ),
      StrategyGroupIconOption(
        key: 'ai',
        label: 'AI',
        icon: Icons.smart_toy_rounded,
      ),
      StrategyGroupIconOption(
        key: 'social',
        label: '社交',
        icon: Icons.forum_rounded,
      ),
      StrategyGroupIconOption(
        key: 'search',
        label: '搜索',
        icon: Icons.travel_explore_rounded,
      ),
      StrategyGroupIconOption(
        key: 'code',
        label: '开发',
        icon: Icons.code_rounded,
      ),
      StrategyGroupIconOption(
        key: 'apple',
        label: 'Apple',
        icon: Icons.phone_iphone_rounded,
      ),
      StrategyGroupIconOption(
        key: 'microsoft',
        label: '微软',
        icon: Icons.window_rounded,
      ),
      StrategyGroupIconOption(
        key: 'game',
        label: '游戏',
        icon: Icons.sports_esports_rounded,
      ),
      StrategyGroupIconOption(
        key: 'shield',
        label: '兜底',
        icon: Icons.shield_rounded,
      ),
      StrategyGroupIconOption(
        key: 'work',
        label: '办公',
        icon: Icons.work_rounded,
      ),
      StrategyGroupIconOption(
        key: 'cloud',
        label: '云端',
        icon: Icons.cloud_rounded,
      ),
      StrategyGroupIconOption(
        key: 'flight',
        label: '专线',
        icon: Icons.flight_takeoff_rounded,
      ),
      StrategyGroupIconOption(
        key: 'star',
        label: '精选',
        icon: Icons.star_outline_rounded,
      ),
      StrategyGroupIconOption(
        key: 'music',
        label: '影音',
        icon: Icons.music_note_rounded,
      ),
      StrategyGroupIconOption(
        key: 'home',
        label: '家庭',
        icon: Icons.home_rounded,
      ),
      StrategyGroupIconOption(
        key: 'lock',
        label: '加密',
        icon: Icons.lock_rounded,
      ),
    ];

final Map<String, IconData> _iconByKey = <String, IconData>{
  for (final option in kStrategyGroupIcons) option.key: option.icon,
};

String resolveDefaultStrategyGroupIconKey({
  required String groupName,
  bool isSelectable = true,
}) {
  final lower = groupName.trim().toLowerCase();
  if (lower == 'app-streaming') return 'movie';
  if (lower == 'app-ai') return 'ai';
  if (lower == 'app-social') return 'social';
  if (lower == 'app-google') return 'search';
  if (lower == 'app-dev') return 'code';
  if (lower == 'app-apple') return 'apple';
  if (lower == 'app-microsoft') return 'microsoft';
  if (lower == 'app-game') return 'game';
  if (lower.startsWith('region-') || regionByGroupTag(groupName.trim()) != null) {
    return 'public';
  }
  if (lower == 'final') return 'shield';
  if (lower == 'auto') return 'bolt';
  return isSelectable ? 'route' : 'speed';
}

/// 按用户自定义图标 key 或策略组名称解析最终展示的 [IconData]。
IconData resolveStrategyGroupIcon({
  required String groupName,
  required bool isSelectable,
  String? customIconKey,
}) {
  final key = customIconKey?.trim() ?? '';
  if (key.isNotEmpty) {
    final mapped = _iconByKey[key];
    if (mapped != null) return mapped;
  }

  final defaultKey = resolveDefaultStrategyGroupIconKey(
    groupName: groupName,
    isSelectable: isSelectable,
  );
  return _iconByKey[defaultKey] ??
      (isSelectable ? Icons.alt_route_rounded : Icons.speed_rounded);
}

/// 弹出策略组图标选择对话框。
/// 返回 `null` 表示取消；返回 `''` 表示恢复默认；返回非空 key 表示选中该图标。
Future<String?> showStrategyGroupIconPickerDialog(
  BuildContext context, {
  required String groupName,
  String? currentKey,
  bool isSelectable = true,
}) async {
  var selected = currentKey?.trim() ?? '';
  final defaultKey = resolveDefaultStrategyGroupIconKey(
    groupName: groupName,
    isSelectable: isSelectable,
  );
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final mc = context.mc;
        final activeKey = selected.isEmpty ? defaultKey : selected;
        return MeridianDialog(
          title: '设置策略组图标 · $groupName',
          icon: Icons.palette_rounded,
          maxWidth: 460,
          content: Wrap(
            spacing: MeridianSpace.xs,
            runSpacing: MeridianSpace.xs,
            children: [
              for (final option in kStrategyGroupIcons)
                () {
                  final isSelected = activeKey == option.key;
                  final isDefault = option.key == defaultKey;
                  return InkWell(
                    key: ValueKey('icon-option-${option.key}'),
                    borderRadius: MeridianRadius.rMd,
                    onTap: () => setDialogState(() => selected = option.key),
                    child: Container(
                      width: 74,
                      padding: const EdgeInsets.symmetric(
                        horizontal: MeridianSpace.xxs,
                        vertical: MeridianSpace.xs,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? mc.accentSoft : mc.surfaceRecessed,
                        borderRadius: MeridianRadius.rMd,
                        border: Border.all(
                          color: isSelected ? mc.accent : mc.borderSubtle,
                          width: isSelected
                              ? MeridianElevation.focusBorderWidth
                              : MeridianElevation.cardBorderWidth,
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                option.icon,
                                size: MeridianIconSize.md,
                                color: isSelected ? mc.accent : mc.inkPrimary,
                              ),
                              const SizedBox(height: MeridianSpace.xxs),
                              Text(
                                option.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: MeridianType.label,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: isSelected
                                      ? mc.accent
                                      : mc.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                          if (isDefault && selected.isEmpty)
                            Positioned(
                              top: -MeridianSpace.xxs,
                              right: 0,
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: mc.accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                }(),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, ''),
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected),
              child: const Text('确定'),
            ),
          ],
        );
      },
    ),
  );
}
