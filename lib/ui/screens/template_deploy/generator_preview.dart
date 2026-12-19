part of 'config_generator_tab.dart';

class _ConfigPreviewCard extends StatefulWidget {
  const _ConfigPreviewCard({
    required this.draft,
    required this.recipe,
    required this.previewMode,
    required this.copied,
    required this.onPreviewModeChanged,
    required this.onDnsOrderChanged,
    required this.onRouteOrderChanged,
    required this.onResetRuleOrder,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final TemplateConfigStore draft;
  final ConfigGeneratorRecipe recipe;
  final GeneratorPreviewMode previewMode;
  final bool copied;
  final ValueChanged<GeneratorPreviewMode> onPreviewModeChanged;
  final ValueChanged<List<String>> onDnsOrderChanged;
  final ValueChanged<List<String>> onRouteOrderChanged;
  final VoidCallback onResetRuleOrder;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;
  final VoidCallback onCopyJson;
  final VoidCallback onFormatJson;
  final VoidCallback onClearJson;

  @override
  State<_ConfigPreviewCard> createState() => _ConfigPreviewCardState();
}

class _ConfigPreviewCardState extends State<_ConfigPreviewCard> {
  int _cachedRevision = -1;
  String _cachedText = '';
  RulePipelineReport? _cachedReport;

  RulePipelineReport _reportFor(TemplateConfigStore draft) {
    final text = draft.text;
    if (_cachedReport != null &&
        _cachedRevision == draft.revision &&
        identical(_cachedText, text)) {
      return _cachedReport!;
    }
    _cachedRevision = draft.revision;
    _cachedText = text;
    return _cachedReport = RulePipelineInspector.inspect(text);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final draft = widget.draft;
    final hasJson = draft.hasConfig;
    final report = hasJson ? _reportFor(draft) : null;
    final messages = [
      if (draft.error != null) draft.error!,
      if (draft.manual && hasJson)
        '手动草稿已暂停自动更新。用「编辑字段」继续修改，或重新生成以恢复方案。',
      ...draft.warnings,
    ];
    final dnsCount = report?.valid == true ? report!.dns.totalRules : 0;
    final routeCount = report?.valid == true ? report!.route.totalRules : 0;

    final panel = MeridianCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.data_object_rounded,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'config.json',
                      style: MeridianTheme.mono(
                        size: 14,
                        weight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 8),
                    MeridianPill(
                      text: draft.generating
                          ? '生成中…'
                          : draft.error != null
                          ? '生成失败'
                          : draft.manual
                          ? '手动编辑'
                          : hasJson
                          ? '已生成'
                          : '空草稿',
                      dotColor: draft.error != null
                          ? mc.danger
                          : draft.canUse
                          ? mc.signalUp
                          : mc.inkMuted,
                      fg: draft.error != null
                          ? mc.danger
                          : draft.canUse
                          ? mc.signalUp
                          : colorScheme.onSurfaceVariant,
                      bg: draft.error != null
                          ? mc.dangerSoft
                          : draft.canUse
                          ? mc.signalUpSoft
                          : colorScheme.surfaceContainerHighest,
                    ),
                  ],
                ),
                if (draft.error == null && hasJson)
                  _InlineMetricsStrip(
                    showNodes: !draft.manual,
                    nodeCount: draft.nodeCount,
                    groupCount: draft.groupTags.length,
                    dnsCount: dnsCount,
                    routeCount: routeCount,
                  ),
              ],
            ),
          ),
          MeridianAnimatedVisibility(
            visible: draft.generating,
            child: LinearProgressIndicator(
              minHeight: 2.5,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          if (!draft.manual &&
              draft.error == null &&
              hasJson &&
              (draft.filteredOutCount > 0 || draft.duplicateCount > 0))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                '节点清洗：已滤除 ${draft.filteredOutCount} 个（其中重复 ${draft.duplicateCount} 个）',
                style: TextStyle(fontSize: 11, color: mc.inkMuted),
              ),
            ),
          if (messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 80),
                child: SingleChildScrollView(
                  primary: false,
                  child: _WarningsBanner(warnings: messages),
                ),
              ),
            ),
          Divider(height: 1, color: colorScheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                _PreviewModeToggle(
                  mode: widget.previewMode,
                  enabled: hasJson,
                  onChanged: widget.onPreviewModeChanged,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TemplateDeployIconButton(
                      icon: widget.copied
                          ? Icons.check_rounded
                          : Icons.copy_all_outlined,
                      tooltip: widget.copied ? '已复制' : '复制',
                      active: widget.copied,
                      onPressed: widget.onCopyJson,
                    ),
                    TemplateDeployIconButton(
                      icon: Icons.format_align_left_outlined,
                      tooltip: '格式化 JSON',
                      onPressed: widget.onFormatJson,
                    ),
                    TemplateDeployIconButton(
                      icon: Icons.delete_outline,
                      tooltip: '清空草稿',
                      onPressed: widget.onClearJson,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: _buildBody(context, hasJson, report),
            ),
          ),
          _PreviewFooter(
            hasJson: draft.canUse,
            onImportConfig: widget.onImportConfig,
            onSaveAsProfile: widget.onSaveAsProfile,
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final minHeight = box.maxWidth < 430 ? 520.0 : 420.0;
        if (box.maxHeight >= minHeight) return panel;
        return SingleChildScrollView(
          primary: false,
          child: SizedBox(height: minHeight, child: panel),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    bool hasJson,
    RulePipelineReport? report,
  ) {
    final draft = widget.draft;
    if (widget.previewMode == GeneratorPreviewMode.pipeline &&
        hasJson &&
        report != null) {
      return _RulePipelineView(
        key: const ValueKey('rule-pipeline-view'),
        report: report,
        recipe: widget.recipe,
        reorderingEnabled: !draft.manual,
        onDnsOrderChanged: widget.onDnsOrderChanged,
        onRouteOrderChanged: widget.onRouteOrderChanged,
        onResetRuleOrder: widget.onResetRuleOrder,
        onSwitchToEdit: () =>
            widget.onPreviewModeChanged(GeneratorPreviewMode.edit),
      );
    }
    if (widget.previewMode == GeneratorPreviewMode.fold && hasJson) {
      return LayoutBuilder(
        builder: (_, constraints) {
          // JsonCodeViewer 顶部工具条约占 38px，扣除后避免在宽屏 Expanded 内溢出。
          final bounded =
              constraints.maxHeight.isFinite && constraints.maxHeight > 80
              ? constraints.maxHeight - 40.0
              : 360.0;
          return JsonCodeViewer(
            json: draft.controller.text,
            isPreformatted: true,
            maxHeight: bounded,
            showCopy: false,
          );
        },
      );
    }
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return TextField(
      controller: draft.controller,
      expands: true,
      minLines: null,
      maxLines: null,
      textAlignVertical: TextAlignVertical.top,
      style: MeridianTheme.mono(
        size: 13,
        color: colorScheme.onSurface,
      ).copyWith(height: 1.55),
      decoration: InputDecoration(
        hintText: '在这里粘贴 JSON，或选择方案生成配置',
        hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.42),
        contentPadding: const EdgeInsets.all(12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
      ),
    );
  }
}

/// 紧凑内联指标条，自动换行不裁切。
class _InlineMetricsStrip extends StatelessWidget {
  const _InlineMetricsStrip({
    required this.showNodes,
    required this.nodeCount,
    required this.groupCount,
    required this.dnsCount,
    required this.routeCount,
  });

  final bool showNodes;
  final int nodeCount;
  final int groupCount;
  final int dnsCount;
  final int routeCount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final items = <String>[
      if (showNodes) '有效节点 $nodeCount',
      if (showNodes) '策略组 $groupCount',
      'DNS $dnsCount',
      '路由 $routeCount',
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        items.join(' · '),
        style: MeridianTheme.tabular(
          size: 11.5,
          weight: FontWeight.w600,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _PreviewModeToggle extends StatelessWidget {
  const _PreviewModeToggle({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final GeneratorPreviewMode mode;
  final bool enabled;
  final ValueChanged<GeneratorPreviewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isGlass
            ? (isDark ? const Color(0x6609101E) : const Color(0x2613223E))
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: isGlass
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.white.withValues(alpha: 0.55),
              )
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModeChip(
            label: '规则顺序',
            selected: mode == GeneratorPreviewMode.pipeline,
            enabled: enabled,
            onTap: enabled
                ? () => onChanged(GeneratorPreviewMode.pipeline)
                : null,
          ),
          _ModeChip(
            label: '编辑',
            selected: mode == GeneratorPreviewMode.edit,
            enabled: true,
            onTap: () => onChanged(GeneratorPreviewMode.edit),
          ),
          _ModeChip(
            label: '折叠视图',
            selected: mode == GeneratorPreviewMode.fold,
            enabled: enabled,
            onTap: enabled ? () => onChanged(GeneratorPreviewMode.fold) : null,
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    final selectedBg = isGlass
        ? (isDark
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.90))
        : (isDark
              ? colorScheme.primaryContainer
              : colorScheme.secondaryContainer);
    final selectedBorder = isGlass
        ? Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.26)
                : const Color(0x2413223E),
          )
        : (isDark ? Border.all(color: colorScheme.outlineVariant) : null);
    final selectedFg = isGlass
        ? (isDark ? Colors.white : colorScheme.onSurface)
        : (isDark
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSecondaryContainer);
    final unselectedFg = isGlass && isDark
        ? Colors.white.withValues(alpha: 0.72)
        : colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: AnimatedContainer(
        duration: duration,
        curve: MeridianMotion.standard,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: selected ? selectedBorder : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: !enabled
                ? colorScheme.onSurface.withValues(alpha: 0.35)
                : selected
                ? selectedFg
                : unselectedFg,
          ),
        ),
      ),
    );
  }
}

class _WarningsBanner extends StatelessWidget {
  const _WarningsBanner({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '• $w',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: mc.warning,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PreviewFooter extends StatelessWidget {
  const _PreviewFooter({
    required this.hasJson,
    required this.onImportConfig,
    required this.onSaveAsProfile,
  });

  final bool hasJson;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          OutlinedButton.icon(
            onPressed: hasJson ? onSaveAsProfile : null,
            icon: const Icon(Icons.save_as_outlined, size: 17),
            label: const Text('保存为本地配置文件'),
          ),
          FilledButton.icon(
            onPressed: hasJson ? onImportConfig : null,
            icon: const Icon(Icons.check_circle_outline, size: 17),
            label: const Text('导入为当前配置'),
          ),
        ],
      ),
    );
  }
}
