import 'package:flutter/material.dart';

import '../theme/meridian_theme.dart';

/// 单选已有规则集下拉框（用于快速规则 / `RULE-SET` 单值选择）。
class SingleRuleSetDropdown extends StatelessWidget {
  const SingleRuleSetDropdown({
    super.key,
    required this.availableTags,
    required this.value,
    required this.onChanged,
    this.hintText = '请选择当前已有规则集',
    this.emptyHint = '当前暂无可用规则集，请先在「规则集」页签添加',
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
    this.emptyHint = '当前暂无可用规则集，请先在「规则集」页签添加',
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
