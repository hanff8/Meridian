import 'package:flutter/material.dart';

import '../../../core/config/app_grouper.dart';
import '../../../core/config/dns_route_builder.dart';
import '../../../core/config/node_grouper.dart';
import '../../../core/config/rule_pipeline_inspector.dart';
import '../../../core/models/config_generator_recipe.dart';
import '../../../core/models/profile_entry.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_glass.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/dns_rule_editor_dialog.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import '../../widgets/route_rule_editor_dialog.dart';
import 'template_deploy_chrome.dart';

part 'generator_fields.dart';
part 'generator_pipeline.dart';
part 'generator_preview.dart';
part 'generator_sources.dart';

/// 右侧配置预览面板的展示模式。
enum GeneratorPreviewMode { pipeline, edit, fold }

/// 宽屏并排调整参数与实时规则链路/JSON 预览，窄屏在同一工作区切换并保留滚动与输入状态。
class ConfigGeneratorTab extends StatelessWidget {
  const ConfigGeneratorTab({
    super.key,
    required this.loading,
    required this.draft,
    required this.copied,
    required this.profiles,
    required this.activeProfile,
    required this.previewMode,
    required this.onPreviewModeChanged,
    required this.onSelectRecipe,
    required this.onRecipeChanged,
    required this.onSaveRecipe,
    required this.onSaveRecipeAs,
    required this.onDeleteRecipe,
    required this.onResetRecipe,
    required this.onAddCustomGroup,
    required this.onEditCustomGroup,
    required this.onDeleteCustomGroup,
    required this.onGenerate,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final bool loading;
  final TemplateConfigStore draft;
  final bool copied;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final GeneratorPreviewMode previewMode;
  final ValueChanged<GeneratorPreviewMode> onPreviewModeChanged;
  final ValueChanged<String> onSelectRecipe;
  final ValueChanged<ConfigGeneratorRecipe> onRecipeChanged;
  final VoidCallback onSaveRecipe;
  final VoidCallback onSaveRecipeAs;
  final VoidCallback onDeleteRecipe;
  final VoidCallback onResetRecipe;
  final VoidCallback onAddCustomGroup;
  final ValueChanged<CustomGeneratorGroup> onEditCustomGroup;
  final ValueChanged<String> onDeleteCustomGroup;
  final VoidCallback onGenerate;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;
  final VoidCallback onCopyJson;
  final VoidCallback onFormatJson;
  final VoidCallback onClearJson;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final recipes = draft.cachedRecipes ?? ConfigGeneratorCatalog.builtIns;
    final recipe = draft.activeRecipe ?? recipes.first;
    final recipeBar = _RecipeToolbar(
      saving: draft.saving,
      generating: draft.generating,
      recipes: recipes,
      recipe: recipe,
      onSelectRecipe: onSelectRecipe,
      onSaveRecipe: onSaveRecipe,
      onSaveRecipeAs: onSaveRecipeAs,
      onDeleteRecipe: onDeleteRecipe,
      onResetRecipe: onResetRecipe,
      onGenerate: onGenerate,
    );
    final controls = _ParameterPanel(
      recipe: recipe,
      profiles: profiles,
      activeProfile: activeProfile,
      onChanged: onRecipeChanged,
      onAddCustomGroup: onAddCustomGroup,
      onEditCustomGroup: onEditCustomGroup,
      onDeleteCustomGroup: onDeleteCustomGroup,
    );
    final preview = _ConfigPreviewCard(
      draft: draft,
      recipe: recipe,
      previewMode: previewMode,
      copied: copied,
      onPreviewModeChanged: onPreviewModeChanged,
      onDnsOrderChanged: (next) =>
          onRecipeChanged(recipe.copyWith(dnsStageOrder: next)),
      onRouteOrderChanged: (next) =>
          onRecipeChanged(recipe.copyWith(routeStageOrder: next)),
      onResetRuleOrder: () => onRecipeChanged(
        recipe.copyWith(
          dnsStageOrder: const <String>[],
          routeStageOrder: const <String>[],
        ),
      ),
      onImportConfig: onImportConfig,
      onSaveAsProfile: onSaveAsProfile,
      onCopyJson: onCopyJson,
      onFormatJson: onFormatJson,
      onClearJson: onClearJson,
    );
    final inset = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 2, inset, inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          recipeBar,
          const SizedBox(height: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 960) {
                  return _CompactWorkspace(
                    controls: controls,
                    preview: preview,
                    draft: draft,
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: (box.maxWidth * .43).clamp(404.0, 560.0),
                      child: controls,
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: preview),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部全宽精简单行 M3 方案条，释放左侧纵向空间并在窄屏自动换行。
class _RecipeToolbar extends StatelessWidget {
  const _RecipeToolbar({
    required this.saving,
    required this.generating,
    required this.recipes,
    required this.recipe,
    required this.onSelectRecipe,
    required this.onSaveRecipe,
    required this.onSaveRecipeAs,
    required this.onDeleteRecipe,
    required this.onResetRecipe,
    required this.onGenerate,
  });

  final bool saving;
  final bool generating;
  final List<ConfigGeneratorRecipe> recipes;
  final ConfigGeneratorRecipe recipe;
  final ValueChanged<String> onSelectRecipe;
  final VoidCallback onSaveRecipe;
  final VoidCallback onSaveRecipeAs;
  final VoidCallback onDeleteRecipe;
  final VoidCallback onResetRecipe;
  final VoidCallback onGenerate;

  IconData get _scenarioIcon => switch (recipe.scenario) {
    GeneratorScenario.openwrtRouter => Icons.router_rounded,
    GeneratorScenario.tunDesktop => Icons.desktop_windows_rounded,
    _ => Icons.layers_rounded,
  };

  Widget _buildSelector(BuildContext context, double maxWidth) {
    final colorScheme = Theme.of(context).colorScheme;
    final dropdownMax = (maxWidth < 460 ? maxWidth - 52 : 250.0).clamp(
      140.0,
      280.0,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: Icon(
            _scenarioIcon,
            size: 16,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: dropdownMax),
          child: Tooltip(
            message: recipe.description.isNotEmpty
                ? recipe.description
                : recipe.name,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: recipe.id,
                isDense: true,
                isExpanded: true,
                borderRadius: BorderRadius.circular(12),
                icon: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
                dropdownColor: colorScheme.surfaceContainerHigh,
                items: [
                  for (final item in recipes)
                    DropdownMenuItem(
                      value: item.id,
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: saving
                    ? null
                    : (id) {
                        if (id != null && id != recipe.id) {
                          onSelectRecipe(id);
                        }
                      },
              ),
            ),
          ),
        ),
        if (maxWidth >= 560) ...[
          const SizedBox(width: 8),
          MeridianPill(
            text: recipe.scenario.label,
            fg: colorScheme.onSecondaryContainer,
            bg: colorScheme.secondaryContainer,
          ),
        ],
        if (!recipe.isBuiltIn && maxWidth >= 680) ...[
          const SizedBox(width: 6),
          MeridianPill(
            text: '自定义',
            fg: colorScheme.onTertiaryContainer,
            bg: colorScheme.tertiaryContainer,
          ),
        ],
      ],
    );
  }

  Widget _buildActions(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final busy = saving || generating;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TemplateDeployActionButton(
          label: '保存',
          icon: Icons.save_rounded,
          compact: true,
          onPressed: saving ? null : onSaveRecipe,
        ),
        TemplateDeployActionButton(
          label: '另存为',
          icon: Icons.file_copy_rounded,
          compact: true,
          onPressed: saving ? null : onSaveRecipeAs,
        ),
        TemplateDeployActionButton(
          label: '重置',
          icon: Icons.restart_alt_rounded,
          compact: true,
          onPressed: saving ? null : onResetRecipe,
        ),
        if (!recipe.isBuiltIn)
          TemplateDeployActionButton(
            label: '删除',
            icon: Icons.delete_outline_rounded,
            compact: true,
            tone: colorScheme.error,
            onPressed: saving ? null : onDeleteRecipe,
          ),
        TemplateDeployActionButton(
          label: generating ? '生成中…' : '重新生成',
          icon: Icons.refresh_rounded,
          compact: true,
          filled: true,
          busy: generating,
          onPressed: busy ? null : onGenerate,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final selector = _buildSelector(context, constraints.maxWidth);
          final actions = _buildActions(context);
          if (constraints.maxWidth >= 820) {
            return Row(
              children: [
                Flexible(child: selector),
                const SizedBox(width: 12),
                actions,
              ],
            );
          }
          return Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [selector, actions],
          );
        },
      ),
    );
  }
}

class _ParameterPanel extends StatefulWidget {
  const _ParameterPanel({
    required this.recipe,
    required this.profiles,
    required this.activeProfile,
    required this.onChanged,
    required this.onAddCustomGroup,
    required this.onEditCustomGroup,
    required this.onDeleteCustomGroup,
  });

  final ConfigGeneratorRecipe recipe;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;
  final VoidCallback onAddCustomGroup;
  final ValueChanged<CustomGeneratorGroup> onEditCustomGroup;
  final ValueChanged<String> onDeleteCustomGroup;

  @override
  State<_ParameterPanel> createState() => _ParameterPanelState();
}

class _ParameterPanelState extends State<_ParameterPanel> {
  int _section = 0;
  GeneratorFinalPolicy _lastProxyPolicy = GeneratorFinalPolicy.selector;

  @override
  void didUpdateWidget(covariant _ParameterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.recipe.finalPolicy.defaultsToProxy) {
      _lastProxyPolicy = widget.recipe.finalPolicy;
    }
  }

  void _handleRecipeChanged(ConfigGeneratorRecipe next) {
    if (next.finalPolicy.defaultsToProxy) {
      _lastProxyPolicy = next.finalPolicy;
    }
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    const sections = [
      (label: '节点来源', icon: Icons.hub_rounded),
      (label: '策略组', icon: Icons.account_tree_rounded),
      (label: '路由配置', icon: Icons.alt_route_rounded),
      (label: 'DNS 与入站', icon: Icons.dns_rounded),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionSwitcherBar(
          selected: _section,
          items: sections,
          onSelected: (index) => setState(() => _section = index),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0x00FFFFFF),
              ],
              stops: [0.0, 0.93, 1.0],
            ).createShader(bounds),
            child: MeridianFadeThrough(
              child: ListView(
                key: ValueKey(_section),
                primary: false,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (_section == 0)
                    _NodeSourceCard(
                      recipe: recipe,
                      profiles: widget.profiles,
                      activeProfile: widget.activeProfile,
                      onChanged: _handleRecipeChanged,
                    ),
                  if (_section == 1)
                    _StrategyGroupsCard(
                      recipe: recipe,
                      onChanged: _handleRecipeChanged,
                      onAddCustomGroup: widget.onAddCustomGroup,
                      onEditCustomGroup: widget.onEditCustomGroup,
                      onDeleteCustomGroup: widget.onDeleteCustomGroup,
                    ),
                  if (_section == 2)
                    _RoutingConfigPanel(
                      recipe: recipe,
                      lastProxyPolicy: _lastProxyPolicy,
                      onChanged: _handleRecipeChanged,
                    ),
                  if (_section == 3) ...[
                    _DnsSettingsCard(
                      recipe: recipe,
                      onChanged: _handleRecipeChanged,
                    ),
                    const SizedBox(height: 12),
                    _CustomDnsRulesCard(
                      recipe: recipe,
                      onChanged: _handleRecipeChanged,
                    ),
                    const SizedBox(height: 12),
                    _InboundControlCard(
                      recipe: recipe,
                      onChanged: _handleRecipeChanged,
                    ),
                    const SizedBox(height: 12),
                    _ProbeSettings(
                      recipe: recipe,
                      onChanged: _handleRecipeChanged,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionSwitcherBar extends StatelessWidget {
  const _SectionSwitcherBar({
    required this.selected,
    required this.items,
    required this.onSelected,
  });

  final int selected;
  final List<({String label, IconData icon})> items;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    final trackColor = isGlass
        ? (isDark ? const Color(0x6609101E) : const Color(0x2613223E))
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.72);
    final trackBorder = isGlass
        ? Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.55),
          )
        : null;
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < 430;
        return Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(13),
            border: trackBorder,
          ),
          child: Row(
            children: [
              for (final (i, item) in items.indexed)
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => onSelected(i),
                      child: Semantics(
                        selected: selected == i,
                        button: true,
                        child: AnimatedContainer(
                          duration: duration,
                          curve: MeridianMotion.standard,
                          padding: EdgeInsets.symmetric(
                            vertical: stacked ? 7 : 8,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: selected == i
                                ? selectedBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                            border: selected == i ? selectedBorder : null,
                          ),
                          child: stacked
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 15,
                                      color: selected == i
                                          ? selectedFg
                                          : unselectedFg,
                                    ),
                                    const SizedBox(height: 2),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        item.label,
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontWeight: selected == i
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          fontSize: 11,
                                          color: selected == i
                                              ? selectedFg
                                              : unselectedFg,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 15,
                                      color: selected == i
                                          ? selectedFg
                                          : unselectedFg,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          style: TextStyle(
                                            fontWeight: selected == i
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            fontSize: 12,
                                            color: selected == i
                                                ? selectedFg
                                                : unselectedFg,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CompactWorkspace extends StatefulWidget {
  const _CompactWorkspace({
    required this.controls,
    required this.preview,
    required this.draft,
  });
  final Widget controls;
  final Widget preview;
  final TemplateConfigStore draft;

  @override
  State<_CompactWorkspace> createState() => _CompactWorkspaceState();
}

class _CompactWorkspaceState extends State<_CompactWorkspace> {
  bool _preview = false;
  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SegmentedButton<bool>(
          expandedInsets: EdgeInsets.zero,
          style: SegmentedButton.styleFrom(
            backgroundColor: colorScheme.surfaceContainerLow,
            foregroundColor: colorScheme.onSurfaceVariant,
            selectedBackgroundColor: colorScheme.secondaryContainer,
            selectedForegroundColor: colorScheme.onSecondaryContainer,
            side: BorderSide(color: colorScheme.outlineVariant),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(
              value: false,
              label: Text('方案参数'),
              icon: Icon(Icons.tune_rounded),
            ),
            ButtonSegment(
              value: true,
              label: const Text('配置预览'),
              icon: Icon(
                draft.error != null
                    ? Icons.warning_amber_rounded
                    : Icons.account_tree_rounded,
              ),
            ),
          ],
          selected: {_preview},
          onSelectionChanged: (selection) {
            FocusScope.of(context).unfocus();
            setState(() => _preview = selection.first);
          },
        ),
        const SizedBox(height: 10),
        Expanded(
          child: MeridianCrossFadeStack(
            index: _preview ? 1 : 0,
            children: [widget.controls, widget.preview],
          ),
        ),
      ],
    );
  }
}
