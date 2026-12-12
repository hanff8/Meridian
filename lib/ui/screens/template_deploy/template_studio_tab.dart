import 'package:flutter/material.dart';

import '../../../core/config/subscribe_template.dart';
import '../../../core/models/profile_entry.dart';
import '../../../core/models/template_variable.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

/// 页签 1「模板生成」：响应式双栏工作台。
///
/// 宽屏左栏负责配置源（模板 + 占位符变量），右栏铺满高度展示配置预览与
/// 保存操作，产物与主按钮始终留在首屏；窄屏退化为单列列表，零横向溢出。
class TemplateStudioTab extends StatelessWidget {
  const TemplateStudioTab({
    super.key,
    required this.loading,
    required this.generating,
    required this.copied,
    required this.templates,
    required this.selectedTemplateId,
    required this.selectedTemplate,
    required this.nodeCount,
    required this.groupTags,
    required this.warnings,
    required this.jsonController,
    required this.detectedPlaceholders,
    required this.variables,
    required this.explicitVariableKeys,
    required this.profiles,
    required this.foldPreview,
    required this.onFoldPreviewChanged,
    required this.onVariableDraftChanged,
    required this.onVariableCommitted,
    required this.onVariableChanged,
    required this.onVariableDeleted,
    required this.onAddVariable,
    required this.onSelectTemplate,
    required this.onGenerate,
    required this.onImport,
    required this.onImportFromUrl,
    required this.onPreviewTemplate,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final bool loading;
  final bool generating;
  final bool copied;
  final List<SubscribeTemplate> templates;
  final String? selectedTemplateId;
  final SubscribeTemplate? selectedTemplate;
  final int nodeCount;
  final List<String> groupTags;
  final List<String> warnings;
  final TextEditingController jsonController;
  final List<String> detectedPlaceholders;
  final List<TemplateVariable> variables;
  final Set<String> explicitVariableKeys;
  final List<ProfileEntry> profiles;
  final bool foldPreview;
  final ValueChanged<bool> onFoldPreviewChanged;
  final ValueChanged<TemplateVariable> onVariableDraftChanged;
  final Future<void> Function() onVariableCommitted;
  final ValueChanged<TemplateVariable> onVariableChanged;
  final ValueChanged<String> onVariableDeleted;
  final VoidCallback onAddVariable;
  final ValueChanged<String> onSelectTemplate;
  final VoidCallback onGenerate;
  final VoidCallback onImport;
  final VoidCallback onImportFromUrl;
  final VoidCallback onPreviewTemplate;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;
  final VoidCallback onCopyJson;
  final VoidCallback onFormatJson;
  final VoidCallback onClearJson;

  @override
  Widget build(BuildContext context) {
    final sourceColumn = <Widget>[
      _TemplateSelectionCard(
        loading: loading,
        generating: generating,
        templates: templates,
        selectedTemplateId: selectedTemplateId,
        selectedTemplate: selectedTemplate,
        onSelectTemplate: onSelectTemplate,
        onGenerate: onGenerate,
        onImport: onImport,
        onImportFromUrl: onImportFromUrl,
        onPreviewTemplate: onPreviewTemplate,
      ),
      const SizedBox(height: 12),
      _VariablesCard(
        variables: variables,
        detectedPlaceholders: detectedPlaceholders,
        explicitKeys: explicitVariableKeys,
        profiles: profiles,
        onDraftChanged: onVariableDraftChanged,
        onCommitted: onVariableCommitted,
        onChanged: onVariableChanged,
        onDeleted: onVariableDeleted,
        onAdd: onAddVariable,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1020;
        final hPad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
        if (!wide) {
          return ListView(
            primary: false,
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              ...sourceColumn,
              const SizedBox(height: 12),
              _ConfigPreviewCard(
                fillHeight: false,
                nodeCount: nodeCount,
                groupTags: groupTags,
                warnings: warnings,
                jsonController: jsonController,
                foldPreview: foldPreview,
                copied: copied,
                onFoldPreviewChanged: onFoldPreviewChanged,
                onImportConfig: onImportConfig,
                onSaveAsProfile: onSaveAsProfile,
                onCopyJson: onCopyJson,
                onFormatJson: onFormatJson,
                onClearJson: onClearJson,
              ),
            ],
          );
        }
        final leftWidth = (constraints.maxWidth - 16) * 0.42;
        return Padding(
          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: leftWidth,
                child: ListView(
                  primary: false,
                  padding: EdgeInsets.zero,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: sourceColumn,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _ConfigPreviewCard(
                  fillHeight: true,
                  nodeCount: nodeCount,
                  groupTags: groupTags,
                  warnings: warnings,
                  jsonController: jsonController,
                  foldPreview: foldPreview,
                  copied: copied,
                  onFoldPreviewChanged: onFoldPreviewChanged,
                  onImportConfig: onImportConfig,
                  onSaveAsProfile: onSaveAsProfile,
                  onCopyJson: onCopyJson,
                  onFormatJson: onFormatJson,
                  onClearJson: onClearJson,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TemplateSelectionCard extends StatelessWidget {
  const _TemplateSelectionCard({
    required this.loading,
    required this.generating,
    required this.templates,
    required this.selectedTemplateId,
    required this.selectedTemplate,
    required this.onSelectTemplate,
    required this.onGenerate,
    required this.onImport,
    required this.onImportFromUrl,
    required this.onPreviewTemplate,
  });

  final bool loading;
  final bool generating;
  final List<SubscribeTemplate> templates;
  final String? selectedTemplateId;
  final SubscribeTemplate? selectedTemplate;
  final ValueChanged<String> onSelectTemplate;
  final VoidCallback onGenerate;
  final VoidCallback onImport;
  final VoidCallback onImportFromUrl;
  final VoidCallback onPreviewTemplate;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '模板选择',
            icon: Icons.layers_outlined,
            trailing: [
              TemplateDeployActionButton(
                label: '预览模板',
                icon: Icons.visibility_outlined,
                compact: true,
                onPressed: selectedTemplate == null ? null : onPreviewTemplate,
              ),
              TemplateDeployActionButton(
                label: '导入模板',
                icon: Icons.file_upload_outlined,
                compact: true,
                onPressed: generating ? null : onImport,
              ),
              TemplateDeployActionButton(
                label: '从 URL 导入',
                icon: Icons.cloud_download_outlined,
                compact: true,
                onPressed: generating ? null : onImportFromUrl,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (loading)
            Text(
              '正在读取本机模板…',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            )
          else if (templates.isEmpty)
            Text(
              '暂无可用模板，请先导入模板 JSON。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            )
          else ...[
            Text(
              '模板',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            _TemplateSelect(
              value: selectedTemplateId ?? templates.first.id,
              templates: templates,
              onChanged: (value) {
                if (value != null) onSelectTemplate(value);
              },
            ),
            const SizedBox(height: 10),
            Text(
              selectedTemplate?.description ?? '导入模板后将在此显示说明。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: selectedTemplate == null ? mc.inkMuted : mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TemplateDeployActionButton(
                label: generating ? '生成中…' : '生成配置',
                icon: Icons.auto_awesome_outlined,
                filled: true,
                busy: generating,
                onPressed: generating || loading ? null : onGenerate,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TemplateSelect extends StatefulWidget {
  const _TemplateSelect({
    required this.value,
    required this.templates,
    required this.onChanged,
  });

  final String value;
  final List<SubscribeTemplate> templates;
  final ValueChanged<String?> onChanged;

  @override
  State<_TemplateSelect> createState() => _TemplateSelectState();
}

class _TemplateSelectState extends State<_TemplateSelect> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: mc.surfaceRecessed,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _hovered ? mc.borderStrong : mc.border,
            width: 1,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: widget.value,
            isExpanded: true,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: mc.inkSecondary,
            ),
            style: TextStyle(
              fontSize: 13,
              color: mc.inkPrimary,
              fontWeight: FontWeight.w500,
            ),
            dropdownColor: mc.surface,
            menuMaxHeight: 280,
            items: widget.templates
                .map(
                  (template) => DropdownMenuItem<String>(
                    value: template.id,
                    child: Text(
                      (template.isBuiltIn ? '内置 · ' : '自定义 · ') + template.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: widget.onChanged,
          ),
        ),
      ),
    );
  }
}

/// 占位符变量卡片。
///
/// 旧版在列表上方再渲染一排与每行完全重复的占位符徽章；这里只保留每行
/// 一个 `{key}` 徽章，信息密度不变、视觉噪音减半。
class _VariablesCard extends StatelessWidget {
  const _VariablesCard({
    required this.variables,
    required this.detectedPlaceholders,
    required this.explicitKeys,
    required this.profiles,
    required this.onDraftChanged,
    required this.onCommitted,
    required this.onChanged,
    required this.onDeleted,
    required this.onAdd,
  });

  final List<TemplateVariable> variables;
  final List<String> detectedPlaceholders;
  final Set<String> explicitKeys;
  final List<ProfileEntry> profiles;
  final ValueChanged<TemplateVariable> onDraftChanged;
  final Future<void> Function() onCommitted;
  final ValueChanged<TemplateVariable> onChanged;
  final ValueChanged<String> onDeleted;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '占位符变量',
            icon: Icons.tune_rounded,
            threshold: 320,
            badge: MeridianPill(text: '${variables.length} 项', mono: false),
            trailing: [
              TemplateDeployActionButton(
                label: '新增变量',
                icon: Icons.add_rounded,
                compact: true,
                onPressed: onAdd,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '把模板里的 {变量名} 绑定到订阅节点组或固定文本；'
            '自动检测到的占位符默认绑定当前活动订阅。',
            style: TextStyle(fontSize: 11, height: 1.45, color: mc.inkMuted),
          ),
          const SizedBox(height: 12),
          if (variables.isEmpty)
            Text(
              detectedPlaceholders.isEmpty
                  ? '当前模板没有检测到占位符，可手动新增 {变量名}。'
                  : '占位符将按当前活动订阅解析节点。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            )
          else
            for (var i = 0; i < variables.length; i++) ...[
              _VariableRow(
                key: ValueKey<String>('variable-${variables[i].key}'),
                variable: variables[i],
                explicit: explicitKeys.contains(variables[i].key),
                profiles: profiles,
                onDraftChanged: onDraftChanged,
                onCommitted: onCommitted,
                onChanged: onChanged,
                onDeleted: () => onDeleted(variables[i].key),
              ),
              if (i != variables.length - 1)
                Divider(height: 16, thickness: 1, color: mc.borderSubtle),
            ],
        ],
      ),
    );
  }
}

class _VariableRow extends StatelessWidget {
  const _VariableRow({
    super.key,
    required this.variable,
    required this.explicit,
    required this.profiles,
    required this.onDraftChanged,
    required this.onCommitted,
    required this.onChanged,
    required this.onDeleted,
  });

  final TemplateVariable variable;
  final bool explicit;
  final List<ProfileEntry> profiles;
  final ValueChanged<TemplateVariable> onDraftChanged;
  final Future<void> Function() onCommitted;
  final ValueChanged<TemplateVariable> onChanged;
  final VoidCallback onDeleted;

  String get _effectiveProfileId {
    if (variable.profileId == TemplateVariable.activeProfileToken ||
        variable.profileId == TemplateVariable.allProfilesToken ||
        profiles.any((profile) => profile.id == variable.profileId)) {
      return variable.profileId;
    }
    return TemplateVariable.activeProfileToken;
  }

  @override
  Widget build(BuildContext context) {
    // `{all}` 等节点组别名只允许绑定订阅，不能切换成文本变量。
    final isAlias = TemplateVariable.isNodeGroupAlias(variable.key);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _PlaceholderChip(label: variable.key, auto: !explicit),
        if (!isAlias)
          SizedBox(
            width: 106,
            child: TemplateMiniSelect<TemplateVariableKind>(
              value: variable.kind,
              items: [
                for (final kind in TemplateVariableKind.values)
                  DropdownMenuItem<TemplateVariableKind>(
                    value: kind,
                    child: Text(kind.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (kind) {
                if (kind == null) return;
                onChanged(
                  variable.copyWith(kind: kind, profileId: _effectiveProfileId),
                );
              },
            ),
          ),
        if (isAlias || variable.kind == TemplateVariableKind.nodeGroup)
          SizedBox(
            width: 172,
            child: TemplateMiniSelect<String>(
              value: _effectiveProfileId,
              items: [
                const DropdownMenuItem<String>(
                  value: TemplateVariable.activeProfileToken,
                  child: Text('当前活动订阅'),
                ),
                const DropdownMenuItem<String>(
                  value: TemplateVariable.allProfilesToken,
                  child: Text('合并全部订阅'),
                ),
                for (final profile in profiles)
                  DropdownMenuItem<String>(
                    value: profile.id,
                    child: Text(profile.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (profileId) {
                if (profileId == null) return;
                onChanged(variable.copyWith(profileId: profileId));
              },
            ),
          )
        else
          SizedBox(
            width: 186,
            child: _VariableTextInput(
              variable: variable,
              onChanged: onDraftChanged,
              onCommitted: onCommitted,
            ),
          ),
        if (explicit)
          TemplateDeployIconButton(
            icon: Icons.delete_outline,
            tooltip: '删除变量',
            onPressed: onDeleted,
          ),
      ],
    );
  }
}

class _PlaceholderChip extends StatelessWidget {
  const _PlaceholderChip({required this.label, required this.auto});

  final String label;
  final bool auto;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: auto ? '自动检测：默认绑定当前活动订阅' : '自定义变量',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: mc.accentSoft,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: mc.accent.withValues(alpha: 0.3)),
        ),
        child: Text(
          '{$label}',
          style: MeridianTheme.mono(
            size: 11.5,
            weight: FontWeight.w600,
            color: mc.accent,
          ),
        ),
      ),
    );
  }
}

/// 文本变量的输入框；编辑过程中只更新草稿，失焦/提交时落盘并刷新预览。
class _VariableTextInput extends StatefulWidget {
  const _VariableTextInput({
    required this.variable,
    required this.onChanged,
    required this.onCommitted,
  });

  final TemplateVariable variable;
  final ValueChanged<TemplateVariable> onChanged;
  final Future<void> Function() onCommitted;

  @override
  State<_VariableTextInput> createState() => _VariableTextInputState();
}

class _VariableTextInputState extends State<_VariableTextInput> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.variable.textValue,
  );

  @override
  void didUpdateWidget(covariant _VariableTextInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.variable.textValue != widget.variable.textValue &&
        _controller.text != widget.variable.textValue) {
      _controller.text = widget.variable.textValue;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return TextField(
      controller: _controller,
      style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: '替换文本',
        hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
        filled: true,
        fillColor: mc.surfaceRecessed,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.accent, width: 1.3),
        ),
      ),
      onChanged: (value) =>
          widget.onChanged(widget.variable.copyWith(textValue: value)),
      onEditingComplete: widget.onCommitted,
      onTapOutside: (_) => widget.onCommitted(),
    );
  }
}

/// 配置预览卡片：宽屏铺满右栏高度，窄屏保持 360px 舒适高度。
class _ConfigPreviewCard extends StatelessWidget {
  const _ConfigPreviewCard({
    required this.fillHeight,
    required this.nodeCount,
    required this.groupTags,
    required this.warnings,
    required this.jsonController,
    required this.foldPreview,
    required this.copied,
    required this.onFoldPreviewChanged,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final bool fillHeight;
  final int nodeCount;
  final List<String> groupTags;
  final List<String> warnings;
  final TextEditingController jsonController;
  final bool foldPreview;
  final bool copied;
  final ValueChanged<bool> onFoldPreviewChanged;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;
  final VoidCallback onCopyJson;
  final VoidCallback onFormatJson;
  final VoidCallback onClearJson;

  @override
  Widget build(BuildContext context) {
    final hasJson = TemplateConfigStore.hasNonWhitespace(jsonController.text);
    final header = _buildHeader(context, hasJson);
    final warningsBanner = warnings.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _WarningsBanner(warnings: warnings),
          );
    final body = _buildBody(hasJson);
    final footer = _PreviewFooter(
      hasJson: hasJson,
      onImportConfig: onImportConfig,
      onSaveAsProfile: onSaveAsProfile,
    );

    return MeridianCard(
      padding: EdgeInsets.zero,
      child: fillHeight
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                ?warningsBanner,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: body,
                  ),
                ),
                footer,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                ?warningsBanner,
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: SizedBox(height: 360, child: body),
                ),
                footer,
              ],
            ),
    );
  }

  Widget _buildHeader(BuildContext context, bool hasJson) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: mc.border, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '配置预览',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              MeridianPill(text: '$nodeCount', icon: Icons.hub_outlined),
              MeridianPill(
                text: groupTags.isEmpty ? '无策略组' : '${groupTags.length} 组',
                icon: Icons.account_tree_outlined,
                mono: false,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              _PreviewModeToggle(
                foldPreview: foldPreview,
                enabled: hasJson,
                onChanged: onFoldPreviewChanged,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TemplateDeployIconButton(
                    icon: copied
                        ? Icons.check_rounded
                        : Icons.copy_all_outlined,
                    tooltip: copied ? '已复制' : '复制',
                    active: copied,
                    onPressed: onCopyJson,
                  ),
                  TemplateDeployIconButton(
                    icon: Icons.format_align_left_outlined,
                    tooltip: '格式化 JSON',
                    onPressed: onFormatJson,
                  ),
                  TemplateDeployIconButton(
                    icon: Icons.delete_outline,
                    tooltip: '清空',
                    onPressed: onClearJson,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBody(bool hasJson) {
    if (foldPreview && hasJson) {
      return _FoldedPreview(controller: jsonController, fillHeight: fillHeight);
    }
    return _CodeEditor(controller: jsonController, hasContent: hasJson);
  }
}

class _PreviewModeToggle extends StatelessWidget {
  const _PreviewModeToggle({
    required this.foldPreview,
    required this.enabled,
    required this.onChanged,
  });

  final bool foldPreview;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    Widget tab(String label, bool selected, VoidCallback onTap) {
      return Semantics(
        button: true,
        selected: selected,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? mc.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: mc.cardShadow,
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: !enabled
                      ? mc.inkMuted
                      : selected
                      ? mc.inkPrimary
                      : mc.inkSecondary,
                ),
              ),
            ),
          ),
        ),
      );
    }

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
          tab('编辑 JSON', !foldPreview, () => onChanged(false)),
          tab('折叠预览', foldPreview, () => onChanged(true)),
        ],
      ),
    );
  }
}

class _FoldedPreview extends StatelessWidget {
  const _FoldedPreview({required this.controller, required this.fillHeight});

  final TextEditingController controller;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    if (!fillHeight) {
      return JsonCodeViewer(json: controller.text, maxHeight: 360);
    }
    return LayoutBuilder(
      builder: (context, constraints) => JsonCodeViewer(
        json: controller.text,
        maxHeight: constraints.maxHeight,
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
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.warning.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 14, color: mc.warning),
              const SizedBox(width: 6),
              Text(
                '生成提示',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: mc.warning,
                ),
              ),
            ],
          ),
          for (final warning in warnings)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                warning,
                style: TextStyle(fontSize: 11.5, color: mc.inkPrimary),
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

  static const String _hint = '「保存为本地配置文件」可直接写入「订阅与配置」，之后仍可继续编辑 JSON。';

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final buttons = <Widget>[
      TemplateDeployActionButton(
        label: '导入为当前配置',
        icon: Icons.playlist_add_check_circle_outlined,
        onPressed: hasJson ? onImportConfig : null,
      ),
      TemplateDeployActionButton(
        label: '保存为本地配置文件',
        icon: Icons.save_alt_rounded,
        filled: true,
        onPressed: hasJson ? onSaveAsProfile : null,
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: mc.border, width: 1)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 560) {
            return Row(
              children: [
                Expanded(
                  child: Text(
                    _hint,
                    style: TextStyle(fontSize: 11, color: mc.inkMuted),
                  ),
                ),
                const SizedBox(width: 12),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [buttons[0], const SizedBox(width: 8), buttons[1]],
                ),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_hint, style: TextStyle(fontSize: 11, color: mc.inkMuted)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: buttons,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CodeEditor extends StatelessWidget {
  const _CodeEditor({required this.controller, required this.hasContent});

  final TextEditingController controller;
  final bool hasContent;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border, width: 1),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                child: TextField(
                  controller: controller,
                  minLines: null,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  style: MeridianTheme.mono(size: 12.5, height: 1.5),
                  cursorColor: mc.accent,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    filled: false,
                  ),
                ),
              ),
            ),
          ),
          if (!hasContent)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.data_object_outlined,
                          size: 28,
                          color: mc.inkMuted.withValues(alpha: 0.7),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '尚未生成配置',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: mc.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '选择模板后点击「生成配置」，结果会显示在这里。',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
