import 'package:flutter/material.dart';

import '../../../core/config/app_grouper.dart';
import '../../../core/models/config_generator_recipe.dart';
import '../../../core/models/profile_entry.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

part 'generator_fields.dart';
part 'generator_preview.dart';
part 'generator_sources.dart';

/// 宽屏并排调整和预览，窄屏在同一工作区切换，保留各自的滚动与输入状态。
class ConfigGeneratorTab extends StatelessWidget {
  const ConfigGeneratorTab({
    super.key,
    required this.loading,
    required this.draft,
    required this.copied,
    required this.profiles,
    required this.activeProfile,
    required this.foldPreview,
    required this.onFoldPreviewChanged,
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
  final bool foldPreview;
  final ValueChanged<bool> onFoldPreviewChanged;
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
        onRecipeChanged: onRecipeChanged,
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
      foldPreview: foldPreview,
      copied: copied,
      onFoldPreviewChanged: onFoldPreviewChanged,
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
          if (box.maxWidth < 900) {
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
                width: (box.maxWidth * .46).clamp(416.0, 640.0),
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
  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final onChanged = widget.onChanged;
    const sections = ['节点与分组', '入站与 DNS', '自动测速'];
    return ListView(
      key: ValueKey(_section),
      primary: false,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.zero,
      children: [
        widget.preset,
        const SizedBox(height: 14),
        Row(
          children: [
            for (final (i, label) in sections.indexed)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Material(
                    color: _section == i
                        ? context.mc.inkPrimary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _section = i),
                      child: Semantics(
                        selected: _section == i,
                        button: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: _section == i
                                  ? context.mc.surface
                                  : context.mc.inkSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_section == 0) ...widget.nodes,
        if (_section == 1) ...[
          _InboundControlCard(recipe: recipe, onChanged: onChanged),
          const SizedBox(height: 12),
          _DnsRoutingCard(recipe: recipe, onChanged: onChanged),
        ],
        if (_section == 2) _ProbeSettings(recipe: recipe, onChanged: onChanged),
      ],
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
                    : Icons.data_object_rounded,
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
    required this.onRecipeChanged,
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
  final ValueChanged<ConfigGeneratorRecipe> onRecipeChanged;
  final VoidCallback onSaveRecipe;
  final VoidCallback onSaveRecipeAs;
  final VoidCallback onDeleteRecipe;
  final VoidCallback onResetRecipe;
  final VoidCallback onGenerate;

  String get _orderHint {
    for (final section in ['dns', 'route']) {
      final patch = recipe.overrides[section];
      if (recipe.overrides.containsKey(section) &&
          (patch is! Map ||
              patch.containsKey('rules') ||
              patch.containsKey('final'))) {
        return '已设置高级覆盖。规则顺序和最终出口以 JSON 预览为准。';
      }
    }
    if (!recipe.enableDns) {
      return recipe.finalPolicy.defaultsToProxy
          ? '直连例外优先，未匹配时默认走代理。已关闭 DNS。'
          : '代理例外优先，未匹配时走直连。已关闭 DNS。';
    }
    if (!recipe.finalPolicy.defaultsToProxy) {
      return '代理例外优先，未匹配时走直连和直连 DNS。';
    }
    if (recipe.enableFakeIp) {
      return '直连例外优先，未匹配时默认走代理。地址查询使用 FakeIP。';
    }
    return '直连例外优先，未匹配时默认走代理和远程 DNS。';
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final busy = saving || generating;
    final compact = MeridianTheme.isCompact(context);
    return MeridianCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: compact ? 34 : 42,
                height: compact ? 34 : 42,
                decoration: BoxDecoration(
                  color: mc.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(switch (recipe.scenario) {
                  GeneratorScenario.openwrtRouter => Icons.router_outlined,
                  GeneratorScenario.tunDesktop =>
                    Icons.desktop_windows_outlined,
                  _ => Icons.layers_outlined,
                }, color: mc.accent),
              ),
              SizedBox(width: compact ? 8 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipe.isBuiltIn ? '内置方案' : '自定义方案',
                      style: TextStyle(color: mc.inkSecondary, fontSize: 12),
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
                              fontSize: compact ? 14 : null,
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
            const SizedBox(height: 10),
            Text(
              recipe.description,
              style: TextStyle(
                color: mc.inkSecondary,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 12),
          _LabeledMiniSelect<GeneratorFinalPolicy>(
            label: '默认出站 · DNS 与路由',
            width: double.infinity,
            value: recipe.finalPolicy,
            items: [
              for (final p in GeneratorFinalPolicy.values)
                DropdownMenuItem(value: p, child: Text(p.label)),
            ],
            onChanged: (v) {
              if (v != null) onRecipeChanged(recipe.copyWith(finalPolicy: v));
            },
          ),
          const SizedBox(height: 6),
          Text(
            _orderHint,
            style: TextStyle(color: mc.inkSecondary, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 14),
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
