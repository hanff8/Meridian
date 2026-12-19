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
        icon: Icons.movie_outlined,
      ),
      StrategyGroupIconOption(
        key: 'ai',
        label: 'AI',
        icon: Icons.smart_toy_outlined,
      ),
      StrategyGroupIconOption(
        key: 'social',
        label: '社交',
        icon: Icons.forum_outlined,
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
        icon: Icons.sports_esports_outlined,
      ),
      StrategyGroupIconOption(
        key: 'shield',
        label: '兜底',
        icon: Icons.shield_outlined,
      ),
      StrategyGroupIconOption(
        key: 'work',
        label: '办公',
        icon: Icons.work_outline_rounded,
      ),
      StrategyGroupIconOption(
        key: 'cloud',
        label: '云端',
        icon: Icons.cloud_outlined,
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
        icon: Icons.home_outlined,
      ),
      StrategyGroupIconOption(
        key: 'lock',
        label: '加密',
        icon: Icons.lock_outline_rounded,
      ),
    ];

final Map<String, IconData> _iconByKey = <String, IconData>{
  for (final option in kStrategyGroupIcons) option.key: option.icon,
};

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

  final lower = groupName.trim().toLowerCase();
  if (lower == 'app-streaming') return Icons.movie_outlined;
  if (lower == 'app-ai') return Icons.smart_toy_outlined;
  if (lower == 'app-social') return Icons.forum_outlined;
  if (lower == 'app-google') return Icons.travel_explore_rounded;
  if (lower == 'app-dev') return Icons.code_rounded;
  if (lower == 'app-apple') return Icons.phone_iphone_rounded;
  if (lower == 'app-microsoft') return Icons.window_rounded;
  if (lower == 'app-game') return Icons.sports_esports_outlined;
  if (lower.startsWith('region-') || regionByGroupTag(groupName.trim()) != null) {
    return Icons.public_rounded;
  }
  if (lower == 'final') return Icons.shield_outlined;
  if (lower == 'auto') return Icons.bolt_rounded;
  return isSelectable ? Icons.alt_route_rounded : Icons.speed_rounded;
}

/// 弹出策略组图标选择对话框。
/// 返回 `null` 表示取消；返回 `''` 表示恢复默认；返回非空 key 表示选中该图标。
Future<String?> showStrategyGroupIconPickerDialog(
  BuildContext context, {
  required String groupName,
  String? currentKey,
}) async {
  var selected = currentKey?.trim() ?? '';
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) {
        final mc = context.mc;
        return MeridianDialog(
          title: '设置策略组图标 · $groupName',
          icon: Icons.palette_outlined,
          maxWidth: 460,
          content: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in kStrategyGroupIcons)
                InkWell(
                  key: ValueKey('icon-option-${option.key}'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setDialogState(() => selected = option.key),
                  child: Container(
                    width: 74,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected == option.key
                          ? mc.accentSoft
                          : mc.surfaceRecessed,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected == option.key
                            ? mc.accent
                            : mc.borderSubtle,
                        width: selected == option.key ? 1.4 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          option.icon,
                          size: 20,
                          color: selected == option.key
                              ? mc.accent
                              : mc.inkPrimary,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: selected == option.key
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected == option.key
                                ? mc.accent
                                : mc.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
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
