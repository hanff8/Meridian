part of 'config_generator_tab.dart';

class _ConfigPreviewCard extends StatefulWidget {
  const _ConfigPreviewCard({
    required this.draft,
    required this.previewMode,
    required this.copied,
    required this.onPreviewModeChanged,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final TemplateConfigStore draft;
  final GeneratorPreviewMode previewMode;
  final bool copied;
  final ValueChanged<GeneratorPreviewMode> onPreviewModeChanged;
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
    final panel = MeridianCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                Icon(Icons.data_object_rounded, size: 19, color: mc.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'config.json',
                    style: MeridianTheme.mono(
                      size: 14,
                      weight: FontWeight.w600,
                      color: mc.inkPrimary,
                    ),
                  ),
                ),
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
                      : mc.inkSecondary,
                  bg: draft.error != null
                      ? mc.dangerSoft
                      : draft.canUse
                      ? mc.signalUpSoft
                      : mc.surfaceRecessed,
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
          if (draft.error == null && hasJson)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                children: [
                  if (!draft.manual) ...[
                    _stat(context, '有效节点', draft.nodeCount),
                    _stat(context, '策略组', draft.groupTags.length),
                  ],
                  _stat(
                    context,
                    'DNS 规则',
                    report?.valid == true ? report!.dns.totalRules : 0,
                  ),
                  _stat(
                    context,
                    '路由规则',
                    report?.valid == true ? report!.route.totalRules : 0,
                  ),
                ],
              ),
            ),
          if (!draft.manual &&
              draft.error == null &&
              hasJson &&
              (draft.filteredOutCount > 0 || draft.duplicateCount > 0))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                '节点清洗：已滤除 ${draft.filteredOutCount} 个（其中重复 ${draft.duplicateCount} 个）',
                style: TextStyle(fontSize: 11, color: mc.inkMuted),
              ),
            ),
          if (messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 84),
                child: SingleChildScrollView(
                  primary: false,
                  child: _WarningsBanner(warnings: messages),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
        final minHeight = box.maxWidth < 430 ? 530.0 : 420.0;
        if (box.maxHeight >= minHeight) return panel;
        return SingleChildScrollView(
          primary: false,
          child: SizedBox(height: minHeight, child: panel),
        );
      },
    );
  }

  Widget _stat(BuildContext context, String label, int count) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: context.mc.inkSecondary),
            ),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: MeridianTheme.tabular(
                size: 14.5,
                weight: FontWeight.w700,
                color: context.mc.inkPrimary,
              ),
            ),
          ],
        ),
      ),
    ),
  );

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
    final mc = context.mc;
    return TextField(
      controller: draft.controller,
      expands: true,
      minLines: null,
      maxLines: null,
      textAlignVertical: TextAlignVertical.top,
      style: MeridianTheme.mono(
        size: 13,
        color: mc.inkPrimary,
      ).copyWith(height: 1.55),
      decoration: InputDecoration(
        hintText: '在这里粘贴 JSON，或选择方案生成配置',
        hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
        filled: true,
        fillColor: mc.surfaceRecessed,
        contentPadding: const EdgeInsets.all(12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: mc.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: mc.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: mc.accent, width: 1.3),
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
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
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
    final mc = context.mc;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? mc.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: !enabled
                ? mc.inkMuted.withValues(alpha: 0.5)
                : selected
                ? mc.inkPrimary
                : mc.inkSecondary,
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
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.warning.withValues(alpha: 0.35)),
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
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: mc.border, width: 1)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        children: [
          TemplateDeployActionButton(
            label: '保存为本地配置文件',
            icon: Icons.save_as_outlined,
            onPressed: hasJson ? onSaveAsProfile : null,
          ),
          TemplateDeployActionButton(
            label: '导入为当前配置',
            icon: Icons.check_circle_outline,
            filled: true,
            onPressed: hasJson ? onImportConfig : null,
          ),
        ],
      ),
    );
  }
}
