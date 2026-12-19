import 'package:flutter/material.dart';

import '../../../core/config/app_grouper.dart';
import '../../../core/config/rule_pipeline_inspector.dart';
import '../../../core/models/config_generator_recipe.dart';
import '../../../core/models/profile_entry.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

part 'generator_fields.dart';
part 'generator_pipeline.dart';
part 'generator_preview.dart';
part 'generator_sources.dart';

/// 右侧配置预览面板的展示模式。
enum GeneratorPreviewMode { pipeline, edit, fold }

/// 宽屏并排调整与实时规则链路/JSON 预览，窄屏在同一工作区切换并保留滚动与输入状态。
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
    final controls = _ParameterPanel(
      recipe: recipe,
      onChanged: onRecipeChanged,
      preset: _RecipePresetCard(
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
      ),
      nodes: [
        _NodeSourceCard(
          recipe: recipe,
          profiles: profiles,
          activeProfile: activeProfile,
          onChanged: onRecipeChanged,
        ),
        const SizedBox(height: 12),
        _StrategyGroupsCard(
          recipe: recipe,
          onChanged: onRecipeChanged,
          onAddCustomGroup: onAddCustomGroup,
          onEditCustomGroup: onEditCustomGroup,
          onDeleteCustomGroup: onDeleteCustomGroup,
        ),
      ],
    );
    final preview = _ConfigPreviewCard(
      draft: draft,
      previewMode: previewMode,
      copied: copied,
      onPreviewModeChanged: onPreviewModeChanged,
      onImportConfig: onImportConfig,
      onSaveAsProfile: onSaveAsProfile,
      onCopyJson: onCopyJson,
      onFormatJson: onFormatJson,
      onClearJson: onClearJson,
    );
    final inset = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 2, inset, inset),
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
    );
  }
}

class _ParameterPanel extends StatefulWidget {
  const _ParameterPanel({
    required this.recipe,
    required this.onChanged,
    required this.preset,
    required this.nodes,
  });
  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;
  final Widget preset;
  final List<Widget> nodes;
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

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final onChanged = widget.onChanged;
    const sections = [
      (label: '节点与分组', icon: Icons.hub_outlined),
      (label: '分流与 DNS', icon: Icons.dns_outlined),
      (label: '入站与测速', icon: Icons.tune_rounded),
    ];
    return ListView(
      key: ValueKey(_section),
      primary: false,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.zero,
      children: [
        widget.preset,
        const SizedBox(height: 12),
        _RoutingModeCard(
          recipe: recipe,
          lastProxyPolicy: _lastProxyPolicy,
          onChanged: (next) {
            if (next.finalPolicy.defaultsToProxy) {
              _lastProxyPolicy = next.finalPolicy;
            }
            onChanged(next);
          },
        ),
        const SizedBox(height: 12),
        _SectionSwitcherBar(
          selected: _section,
          items: sections,
          onSelected: (index) => setState(() => _section = index),
        ),
        const SizedBox(height: 10),
        if (_section == 0) ...widget.nodes,
        if (_section == 1) _DnsRoutingCard(recipe: recipe, onChanged: onChanged),
        if (_section == 2) ...[
          _InboundControlCard(recipe: recipe, onChanged: onChanged),
          const SizedBox(height: 12),
          _ProbeSettings(recipe: recipe, onChanged: onChanged),
        ],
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
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        children: [
          for (final (i, item) in items.indexed)
            Expanded(
              child: Material(
                color: selected == i ? mc.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => onSelected(i),
                  child: Semantics(
                    selected: selected == i,
                    button: true,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected == i
                              ? mc.border
                              : Colors.transparent,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            item.icon,
                            size: 15,
                            color: selected == i ? mc.accent : mc.inkMuted,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: selected == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                fontSize: 12.5,
                                color: selected == i
                                    ? mc.inkPrimary
                                    : mc.inkSecondary,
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
  }
}

class _RoutingModeCard extends StatelessWidget {
  const _RoutingModeCard({
    required this.recipe,
    required this.lastProxyPolicy,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final GeneratorFinalPolicy lastProxyPolicy;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  bool get _hasRuleOverride {
    for (final section in const ['dns', 'route']) {
      final patch = recipe.overrides[section];
      if (recipe.overrides.containsKey(section) &&
          (patch is! Map ||
              patch.containsKey('rules') ||
              patch.containsKey('final'))) {
        return true;
      }
    }
    return false;
  }

  bool get _blacklistOfflineRisk =>
      !recipe.finalPolicy.defaultsToProxy &&
      recipe.ruleSource == GeneratorRuleSource.builtinOffline &&
      recipe.enabledAppGroupIds.isEmpty &&
      recipe.customGroups.isEmpty;

  String get _contextNote {
    if (_hasRuleOverride) {
      return '已设置高级覆盖，实际生效顺序与最终出口以右侧规则链路及 JSON 为准。';
    }
    if (!recipe.enableDns) {
      return recipe.finalPolicy.defaultsToProxy
          ? '已关闭 DNS：路由按「国内直连优先 → 国际代理 → 兜底代理」顺序生效。'
          : '已关闭 DNS：路由按「国际代理优先 → 国内直连 → 兜底直连」顺序生效。';
    }
    if (_blacklistOfflineRisk) {
      return '黑名单模式下离线规则未勾选应用/自定义组，建议在「分流与 DNS」中切换为 .srs 规则集以匹配国际域名。';
    }
    if (recipe.finalPolicy.defaultsToProxy) {
      return recipe.enableFakeIp
          ? '国内域名优先直连 DNS；国际/应用与未命中域名的 A/AAAA 由 FakeIP 接管，兜底走代理。'
          : '同一域名重叠时优先命中上方国内直连；未命中规则默认走代理与远程 DNS。';
    }
    return '同一域名重叠时优先命中上方国际/应用代理；未命中规则默认直连与直连 DNS。';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final whitelist = recipe.finalPolicy.defaultsToProxy;
    final useGrouped =
        recipe.enableRegionGroups || recipe.enabledAppGroupIds.isNotEmpty;
    final warn = _hasRuleOverride || _blacklistOfflineRisk;

    final whitelistTile = _ModeOptionTile(
      title: '白名单模式',
      badge: '默认代理 · 绕过大陆',
      selected: whitelist,
      accent: mc.accent,
      steps: [
        (order: '1', label: '国内域名', action: '直连', color: mc.signalUp),
        (order: '2', label: '国际 / 应用', action: '代理', color: mc.accent),
      ],
      fallbackLabel: '兜底：代理出口',
      onTap: () {
        if (whitelist) return;
        final next = useGrouped
            ? (lastProxyPolicy.defaultsToProxy
                  ? lastProxyPolicy
                  : GeneratorFinalPolicy.selector)
            : GeneratorFinalPolicy.proxy;
        onChanged(recipe.copyWith(finalPolicy: next));
      },
    );

    final blacklistTile = _ModeOptionTile(
      title: '黑名单模式',
      badge: '默认直连 · 仅代理名单',
      selected: !whitelist,
      accent: mc.signalUp,
      steps: [
        (order: '1', label: '国际 / 应用', action: '代理', color: mc.accent),
        (order: '2', label: '国内域名', action: '直连', color: mc.signalUp),
      ],
      fallbackLabel: '兜底：直连 (direct)',
      onTap: () {
        if (!whitelist) return;
        onChanged(recipe.copyWith(finalPolicy: GeneratorFinalPolicy.direct));
      },
    );

    return MeridianCard(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.swap_vert_rounded, size: 17, color: mc.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '分流模式与规则排序',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              MeridianPill(
                text: '自上而下生效',
                icon: Icons.south_rounded,
                fg: mc.accent,
                bg: mc.accentSoft,
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 340) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    whitelistTile,
                    const SizedBox(height: 8),
                    blacklistTile,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: whitelistTile),
                  const SizedBox(width: 8),
                  Expanded(child: blacklistTile),
                ],
              );
            },
          ),
          if (whitelist) ...[
            const SizedBox(height: 10),
            Text(
              '默认代理兜底',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MeridianFilterChip(
                  label: GeneratorFinalPolicy.selector.label,
                  selected: recipe.finalPolicy == GeneratorFinalPolicy.selector,
                  onSelected: () => onChanged(
                    recipe.copyWith(finalPolicy: GeneratorFinalPolicy.selector),
                  ),
                ),
                MeridianFilterChip(
                  label: GeneratorFinalPolicy.proxy.label,
                  selected: recipe.finalPolicy == GeneratorFinalPolicy.proxy,
                  onSelected: () => onChanged(
                    recipe.copyWith(finalPolicy: GeneratorFinalPolicy.proxy),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: warn ? mc.warningSoft : mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: warn ? mc.warning.withValues(alpha: 0.35) : mc.borderSubtle,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  warn
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline_rounded,
                  size: 14,
                  color: warn ? mc.warning : mc.inkSecondary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _contextNote,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: warn ? mc.warning : mc.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeOptionTile extends StatelessWidget {
  const _ModeOptionTile({
    required this.title,
    required this.badge,
    required this.selected,
    required this.accent,
    required this.steps,
    required this.fallbackLabel,
    required this.onTap,
  });

  final String title;
  final String badge;
  final bool selected;
  final Color accent;
  final List<({String order, String label, String action, Color color})> steps;
  final String fallbackLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: selected ? accent.withValues(alpha: 0.06) : mc.surfaceRecessed,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Semantics(
          selected: selected,
          button: true,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected ? accent : mc.border,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      size: 16,
                      color: selected ? accent : mc.inkMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: selected ? mc.inkPrimary : mc.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: selected ? accent : mc.inkMuted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final (i, step) in steps.indexed) ...[
                  Row(
                    children: [
                      Container(
                        width: 16,
                        height: 16,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: step.color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          step.order,
                          style: MeridianTheme.mono(
                            size: 10,
                            weight: FontWeight.w700,
                            color: step.color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          step.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: i == 0
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: mc.inkPrimary,
                          ),
                        ),
                      ),
                      Text(
                        step.action,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: step.color,
                        ),
                      ),
                    ],
                  ),
                  if (i == 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 7, top: 2, bottom: 2),
                      child: Container(
                        width: 1.5,
                        height: 7,
                        color: mc.borderStrong,
                      ),
                    ),
                ],
                const SizedBox(height: 7),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: mc.surface.withValues(alpha: selected ? 0.9 : 0.65),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: mc.borderSubtle),
                  ),
                  child: Text(
                    fallbackLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: mc.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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
    return Column(
      children: [
        SegmentedButton<bool>(
          expandedInsets: EdgeInsets.zero,
          style: SegmentedButton.styleFrom(
            backgroundColor: context.mc.surface,
            foregroundColor: context.mc.inkSecondary,
            selectedBackgroundColor: context.mc.accent,
            selectedForegroundColor: Theme.of(context).colorScheme.onPrimary,
            side: BorderSide(color: context.mc.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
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
                    : Icons.account_tree_outlined,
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
          child: IndexedStack(
            index: _preview ? 1 : 0,
            children: [widget.controls, widget.preview],
          ),
        ),
      ],
    );
  }
}

class _RecipePresetCard extends StatelessWidget {
  const _RecipePresetCard({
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

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final busy = saving || generating;
    final compact = MeridianTheme.isCompact(context);
    return MeridianCard(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: compact ? 34 : 38,
                height: compact ? 34 : 38,
                decoration: BoxDecoration(
                  color: mc.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  switch (recipe.scenario) {
                    GeneratorScenario.openwrtRouter => Icons.router_outlined,
                    GeneratorScenario.tunDesktop =>
                      Icons.desktop_windows_outlined,
                    _ => Icons.layers_outlined,
                  },
                  size: compact ? 18 : 20,
                  color: mc.accent,
                ),
              ),
              SizedBox(width: compact ? 8 : 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipe.isBuiltIn ? '内置方案' : '自定义方案',
                      style: TextStyle(color: mc.inkMuted, fontSize: 11.5),
                    ),
                    DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: recipe.id,
                        isDense: true,
                        isExpanded: true,
                        icon: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: mc.accent,
                        ),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontSize: compact ? 14 : 15,
                              fontWeight: FontWeight.w700,
                              color: mc.inkPrimary,
                            ),
                        dropdownColor: mc.surface,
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
                  ],
                ),
              ),
              PopupMenuButton<VoidCallback>(
                enabled: !saving,
                tooltip: '更多方案操作',
                icon: const Icon(Icons.more_horiz_rounded, size: 20),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: onSaveRecipeAs,
                    child: const Text('另存为'),
                  ),
                  if (!recipe.isBuiltIn)
                    PopupMenuItem(
                      value: onDeleteRecipe,
                      child: Text('删除方案', style: TextStyle(color: mc.danger)),
                    ),
                ],
              ),
            ],
          ),
          if (recipe.description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              recipe.description,
              style: TextStyle(
                color: mc.inkSecondary,
                fontSize: 12,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TemplateDeployActionButton(
                label: generating ? '生成中…' : '重新生成',
                icon: Icons.refresh_rounded,
                compact: compact,
                filled: true,
                busy: generating,
                onPressed: busy ? null : onGenerate,
              ),
              TemplateDeployActionButton(
                label: '保存方案',
                icon: Icons.save_outlined,
                compact: compact,
                onPressed: saving ? null : onSaveRecipe,
              ),
              TemplateDeployActionButton(
                label: '重置设置',
                icon: Icons.restart_alt_rounded,
                compact: compact,
                onPressed: saving ? null : onResetRecipe,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
