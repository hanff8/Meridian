import 'package:flutter/material.dart';

import '../../core/models/dns_route_options.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'meridian_dialog.dart';

/// 弹窗从「规则集」商店中引用已添加的规则集（禁止就地新建自定义规则集）。
Future<RouteRuleSetEntry?> showRuleSetStorePickerDialog(
  BuildContext context, {
  required List<RouteRuleSetEntry> storeEntries,
  Set<String> existingTags = const {},
}) {
  return showMeridianDialog<RouteRuleSetEntry>(
    context: context,
    builder: (_) => _RuleSetStorePickerDialog(
      storeEntries: storeEntries,
      existingTags: existingTags,
    ),
  );
}

class _RuleSetStorePickerDialog extends StatefulWidget {
  const _RuleSetStorePickerDialog({
    required this.storeEntries,
    required this.existingTags,
  });

  final List<RouteRuleSetEntry> storeEntries;
  final Set<String> existingTags;

  @override
  State<_RuleSetStorePickerDialog> createState() =>
      _RuleSetStorePickerDialogState();
}

class _RuleSetStorePickerDialogState extends State<_RuleSetStorePickerDialog> {
  late final List<RouteRuleSetEntry> _availableEntries = _computeAvailable();
  String? _selectedTag;

  List<RouteRuleSetEntry> _computeAvailable() {
    final excluded = {
      for (final tag in widget.existingTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    };
    final seen = <String>{};
    final result = <RouteRuleSetEntry>[];
    for (final entry in widget.storeEntries) {
      final tag = entry.tag.trim();
      if (tag.isEmpty || excluded.contains(tag)) continue;
      if (seen.add(tag)) result.add(entry);
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    if (_availableEntries.isNotEmpty) {
      _selectedTag = _availableEntries.first.tag.trim();
    }
  }

  RouteRuleSetEntry? get _selectedEntry {
    final tag = _selectedTag?.trim() ?? '';
    if (tag.isEmpty) return null;
    for (final entry in _availableEntries) {
      if (entry.tag.trim() == tag) return entry;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selected = _selectedEntry;
    final tags = [for (final entry in _availableEntries) entry.tag.trim()];
    final emptyHint = widget.storeEntries.isEmpty
        ? '尚未在「规则集」商店添加规则集，请先前往侧边栏「规则集」添加'
        : '商店中的规则集已全部引用，请先前往侧边栏「规则集」添加';

    return MeridianDialog(
      title: '引用已添加的规则集',
      icon: Icons.rule_folder_outlined,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleRuleSetDropdown(
            availableTags: tags,
            value: _selectedTag,
            hintText: '请选择要引用的规则集',
            emptyHint: emptyHint,
            onChanged: (tag) => setState(() => _selectedTag = tag),
          ),
          if (selected != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: mc.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${selected.type.id} · ${selected.format.id}'
                    '${selected.updateInterval.trim().isNotEmpty ? ' · ${selected.updateInterval.trim()}' : ''}',
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    selected.type == RouteRuleSetType.local
                        ? (selected.path.trim().isEmpty
                              ? '未设置本地路径'
                              : selected.path.trim())
                        : (selected.url.trim().isEmpty
                              ? '未设置远程地址'
                              : selected.url.trim()),
                    style: MeridianTheme.mono(
                      size: 12,
                      color: mc.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('ruleset-store-picker-confirm'),
          onPressed: selected == null
              ? null
              : () => Navigator.of(context).pop(selected),
          child: const Text('引用'),
        ),
      ],
    );
  }
}

/// 单选已有规则集下拉框（用于快速规则 / `RULE-SET` 单值选择）。
class SingleRuleSetDropdown extends StatelessWidget {
  const SingleRuleSetDropdown({
    super.key,
    required this.availableTags,
    required this.value,
    required this.onChanged,
    this.hintText = '请选择当前已有规则集',
    this.emptyHint = '当前暂无可用规则集，请先前往侧边栏「规则集」商店添加',
  });

  final List<String> availableTags;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String hintText;
  final String emptyHint;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final trimmed = value?.trim() ?? '';
    final options = <String>[
      for (final tag in availableTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
    final deduped = <String>[];
    final seen = <String>{};
    for (final tag in options) {
      if (seen.add(tag)) deduped.add(tag);
    }
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      deduped.insert(0, trimmed);
    }

    if (deduped.isEmpty) {
      return _EmptyRuleSetHint(message: emptyHint);
    }

    final current = deduped.contains(trimmed) ? trimmed : null;
    return DropdownButtonFormField<String>(
      key: ValueKey('single-ruleset-$current-${deduped.length}'),
      initialValue: current,
      isExpanded: true,
      hint: Text(
        hintText,
        style: TextStyle(fontSize: 12.5, color: mc.inkMuted),
      ),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: [
        for (final tag in deduped)
          DropdownMenuItem<String>(
            value: tag,
            child: Text(
              tag,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
            ),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

/// 多选已有规则集下拉选择器（用于 sing-box `rule_set` 列表字段）。
///
/// 展示已选中的规则集标签（可点击移除），并通过下拉框从当前已有规则集中
/// 选择追加，避免手输拼错或写出不存在的 `rule_set` 引用。
class MultiRuleSetDropdown extends StatelessWidget {
  const MultiRuleSetDropdown({
    super.key,
    required this.availableTags,
    required this.selectedTags,
    required this.onChanged,
    this.emptyHint = '当前暂无可用规则集，请先前往侧边栏「规则集」商店添加',
  });

  final List<String> availableTags;
  final List<String> selectedTags;
  final ValueChanged<List<String>> onChanged;
  final String emptyHint;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selected = <String>[];
    final selectedSet = <String>{};
    for (final tag in selectedTags) {
      final t = tag.trim();
      if (t.isNotEmpty && selectedSet.add(t)) selected.add(t);
    }

    final remaining = <String>[];
    final seen = <String>{};
    for (final tag in availableTags) {
      final t = tag.trim();
      if (t.isNotEmpty && !selectedSet.contains(t) && seen.add(t)) {
        remaining.add(t);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selected.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in selected)
                InputChip(
                  label: Text(
                    tag,
                    style: MeridianTheme.mono(size: 11.5, color: mc.accent),
                  ),
                  backgroundColor: mc.accentSoft,
                  side: BorderSide(color: mc.accent.withValues(alpha: 0.4)),
                  deleteIconColor: mc.accent,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onDeleted: () {
                    final next = selected.where((item) => item != tag).toList();
                    onChanged(next);
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (remaining.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey(
              'multi-ruleset-${selected.join(",")}-${remaining.length}',
            ),
            initialValue: null,
            isExpanded: true,
            hint: Text(
              selected.isEmpty ? '从当前已有规则集中选择' : '继续添加已有规则集',
              style: TextStyle(fontSize: 12.5, color: mc.inkMuted),
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
            ),
            items: [
              for (final tag in remaining)
                DropdownMenuItem<String>(
                  value: tag,
                  child: Text(
                    tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
                  ),
                ),
            ],
            onChanged: (picked) {
              if (picked == null || picked.trim().isEmpty) return;
              if (selectedSet.contains(picked)) return;
              onChanged([...selected, picked]);
            },
          )
        else if (selected.isEmpty)
          _EmptyRuleSetHint(message: emptyHint)
        else
          Text(
            '已选择全部可用规则集',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
          ),
      ],
    );
  }
}

class _EmptyRuleSetHint extends StatelessWidget {
  const _EmptyRuleSetHint({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: mc.inkMuted),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}
