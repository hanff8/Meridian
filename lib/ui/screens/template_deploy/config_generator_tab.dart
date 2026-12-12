import 'package:flutter/material.dart';

import '../../../core/config/app_grouper.dart';
import '../../../core/models/config_generator_recipe.dart';
import '../../../core/models/profile_entry.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

/// 页签 1「配置生成器」：响应式双栏工作台。
///
/// 宽屏左栏承载结构化配置配方（场景方案、节点来源与清洗、策略组编排、
/// 入站与控制面、DNS 与分流规则），右栏铺满高度展示实时编译出的 sing-box
/// v1.14 JSON 与保存操作；窄屏退化为单列列表，零横向溢出。
class ConfigGeneratorTab extends StatelessWidget {
  const ConfigGeneratorTab({
    super.key,
    required this.loading,
    required this.generating,
    required this.copied,
    required this.recipes,
    required this.recipe,
    required this.profiles,
    required this.activeProfile,
    required this.nodeCount,
    required this.filteredOutCount,
    required this.groupTags,
    required this.warnings,
    required this.jsonController,
    required this.foldPreview,
    required this.onFoldPreviewChanged,
    required this.onSelectRecipe,
    required this.onRecipeChanged,
    required this.onSaveRecipe,
    required this.onSaveRecipeAs,
    required this.onDeleteRecipe,
    required this.onResetBuiltInRecipe,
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
  final bool generating;
  final bool copied;
  final List<ConfigGeneratorRecipe> recipes;
  final ConfigGeneratorRecipe recipe;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final int nodeCount;
  final int filteredOutCount;
  final List<String> groupTags;
  final List<String> warnings;
  final TextEditingController jsonController;
  final bool foldPreview;
  final ValueChanged<bool> onFoldPreviewChanged;
  final ValueChanged<String> onSelectRecipe;
  final ValueChanged<ConfigGeneratorRecipe> onRecipeChanged;
  final VoidCallback onSaveRecipe;
  final VoidCallback onSaveRecipeAs;
  final VoidCallback onDeleteRecipe;
  final VoidCallback onResetBuiltInRecipe;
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
    final controls = <Widget>[
      _RecipePresetCard(
        loading: loading,
        generating: generating,
        recipes: recipes,
        recipe: recipe,
        onSelectRecipe: onSelectRecipe,
        onSaveRecipe: onSaveRecipe,
        onSaveRecipeAs: onSaveRecipeAs,
        onDeleteRecipe: onDeleteRecipe,
        onResetBuiltInRecipe: onResetBuiltInRecipe,
        onGenerate: onGenerate,
      ),
      const SizedBox(height: 12),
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
      const SizedBox(height: 12),
      _InboundControlCard(
        recipe: recipe,
        onChanged: onRecipeChanged,
      ),
      const SizedBox(height: 12),
      _DnsRoutingCard(
        recipe: recipe,
        onChanged: onRecipeChanged,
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
              ...controls,
              const SizedBox(height: 12),
              _ConfigPreviewCard(
                fillHeight: false,
                nodeCount: nodeCount,
                filteredOutCount: filteredOutCount,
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
        final leftWidth = (constraints.maxWidth - 16) * 0.45;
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
                  children: controls,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _ConfigPreviewCard(
                  fillHeight: true,
                  nodeCount: nodeCount,
                  filteredOutCount: filteredOutCount,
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

class _RecipePresetCard extends StatelessWidget {
  const _RecipePresetCard({
    required this.loading,
    required this.generating,
    required this.recipes,
    required this.recipe,
    required this.onSelectRecipe,
    required this.onSaveRecipe,
    required this.onSaveRecipeAs,
    required this.onDeleteRecipe,
    required this.onResetBuiltInRecipe,
    required this.onGenerate,
  });

  final bool loading;
  final bool generating;
  final List<ConfigGeneratorRecipe> recipes;
  final ConfigGeneratorRecipe recipe;
  final ValueChanged<String> onSelectRecipe;
  final VoidCallback onSaveRecipe;
  final VoidCallback onSaveRecipeAs;
  final VoidCallback onDeleteRecipe;
  final VoidCallback onResetBuiltInRecipe;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasCurrent = recipes.any((item) => item.id == recipe.id);
    final selectedId = hasCurrent
        ? recipe.id
        : (recipes.isNotEmpty ? recipes.first.id : null);

    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '生成方案',
            icon: Icons.layers_outlined,
            threshold: 340,
            trailing: [
              TemplateDeployActionButton(
                label: '保存方案',
                icon: Icons.save_outlined,
                compact: true,
                onPressed: loading ? null : onSaveRecipe,
              ),
              TemplateDeployActionButton(
                label: '另存为',
                icon: Icons.bookmark_add_outlined,
                compact: true,
                onPressed: loading ? null : onSaveRecipeAs,
              ),
              if (recipe.isBuiltIn)
                TemplateDeployActionButton(
                  label: '重置默认',
                  icon: Icons.restart_alt_rounded,
                  compact: true,
                  onPressed: loading ? null : onResetBuiltInRecipe,
                )
              else
                TemplateDeployActionButton(
                  label: '删除',
                  icon: Icons.delete_outline,
                  compact: true,
                  tone: mc.danger,
                  onPressed: loading ? null : onDeleteRecipe,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (loading || selectedId == null)
            Text(
              '正在加载生成方案…',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            )
          else ...[
            _RecipeDropdown(
              value: selectedId,
              recipes: recipes,
              onChanged: (value) {
                if (value != null) onSelectRecipe(value);
              },
            ),
            if (recipe.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                recipe.description,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: mc.inkSecondary,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TemplateDeployActionButton(
                label: generating ? '生成中…' : '立即生成配置',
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

class _RecipeDropdown extends StatelessWidget {
  const _RecipeDropdown({
    required this.value,
    required this.recipes,
    required this.onChanged,
  });

  final String value;
  final List<ConfigGeneratorRecipe> recipes;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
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
          items: recipes
              .map(
                (item) => DropdownMenuItem<String>(
                  value: item.id,
                  child: Text(
                    '${item.isBuiltIn ? '预设 · ' : '自建 · '}${item.name}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _NodeSourceCard extends StatelessWidget {
  const _NodeSourceCard({
    required this.recipe,
    required this.profiles,
    required this.activeProfile,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  void _toggleProfile(String profileId) {
    final current = recipe.usesActiveProfile || recipe.usesAllProfiles
        ? <String>{}
        : recipe.profileIds.toSet();
    if (current.contains(profileId)) {
      current.remove(profileId);
    } else {
      current.add(profileId);
    }
    onChanged(recipe.copyWith(profileIds: current.toList()));
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final activeLabel = activeProfile == null
        ? '当前活动订阅'
        : '当前活动 (${activeProfile!.name})';

    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            title: '节点来源与清洗',
            icon: Icons.hub_outlined,
            badge: MeridianPill(
              text: recipe.usesAllProfiles
                  ? '全部订阅'
                  : recipe.usesActiveProfile
                  ? '活动订阅'
                  : '${recipe.profileIds.length} 个订阅',
              mono: false,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(activeLabel, style: const TextStyle(fontSize: 12)),
                selected: recipe.usesActiveProfile,
                onSelected: (_) =>
                    onChanged(recipe.copyWith(profileIds: const <String>[])),
              ),
              if (profiles.length > 1)
                ChoiceChip(
                  label: Text(
                    '合并全部 (${profiles.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: recipe.usesAllProfiles,
                  onSelected: (_) => onChanged(
                    recipe.copyWith(
                      profileIds: const <String>[
                        ConfigGeneratorRecipe.allProfilesToken,
                      ],
                    ),
                  ),
                ),
              for (final p in profiles)
                FilterChip(
                  label: Text(
                    '${p.name} (${p.nodes.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected:
                      !recipe.usesAllProfiles &&
                      recipe.profileIds.contains(p.id),
                  onSelected: (_) => _toggleProfile(p.id),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _CompactToggle(
                label: '自动加订阅名前缀',
                value: recipe.prefixWithProfileName,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(prefixWithProfileName: v)),
              ),
              _CompactToggle(
                label: '去重相同节点',
                value: recipe.deduplicateNodes,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(deduplicateNodes: v)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _KeywordListField(
            label: '排除关键词（逗号分隔）',
            hint: '剩余流量, 过期, 官网, 重置',
            keywords: recipe.excludeKeywords,
            trailingActionLabel: '填入常用无效词',
            onTrailingAction: () => onChanged(
              recipe.copyWith(
                excludeKeywords: ConfigGeneratorRecipe.defaultNoiseKeywords,
              ),
            ),
            onCommitted: (list) =>
                onChanged(recipe.copyWith(excludeKeywords: list)),
          ),
          const SizedBox(height: 10),
          _KeywordListField(
            label: '仅保留关键词（可选，逗号分隔）',
            hint: '留空保留全部；例如：IEPL, 原生, 香港, 日本',
            keywords: recipe.includeKeywords,
            onCommitted: (list) =>
                onChanged(recipe.copyWith(includeKeywords: list)),
          ),
          const SizedBox(height: 2),
          Text(
            '改动输入后失焦或按回车立即刷新右侧配置。',
            style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _StrategyGroupsCard extends StatelessWidget {
  const _StrategyGroupsCard({
    required this.recipe,
    required this.onChanged,
    required this.onAddCustomGroup,
    required this.onEditCustomGroup,
    required this.onDeleteCustomGroup,
  });

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;
  final VoidCallback onAddCustomGroup;
  final ValueChanged<CustomGeneratorGroup> onEditCustomGroup;
  final ValueChanged<String> onDeleteCustomGroup;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selectedApps = recipe.enabledAppGroupIds.toSet();
    final allAppsSelected = selectedApps.length == appCatalog.length;

    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '策略组编排',
            icon: Icons.account_tree_outlined,
            threshold: 320,
            trailing: [
              TemplateDeployActionButton(
                label: '新增自定义组',
                icon: Icons.add_rounded,
                compact: true,
                onPressed: onAddCustomGroup,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _CompactToggle(
                label: '自动测速 (auto)',
                value: recipe.enableAutoGroup,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(enableAutoGroup: v)),
              ),
              _CompactToggle(
                label: '按地区自动分组',
                value: recipe.enableRegionGroups,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(enableRegionGroups: v)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (recipe.enableRegionGroups)
                _LabeledMiniSelect<GeneratorGroupType>(
                  label: '地区组类型',
                  width: 162,
                  value: recipe.regionGroupType,
                  items: [
                    for (final t in GeneratorGroupType.values)
                      DropdownMenuItem(value: t, child: Text(t.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      onChanged(recipe.copyWith(regionGroupType: v));
                    }
                  },
                ),
              _LabeledMiniSelect<GeneratorFinalPolicy>(
                label: '兜底策略',
                width: 178,
                value: recipe.finalPolicy,
                items: [
                  for (final p in GeneratorFinalPolicy.values)
                    DropdownMenuItem(value: p, child: Text(p.label)),
                ],
                onChanged: (v) {
                  if (v != null) onChanged(recipe.copyWith(finalPolicy: v));
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '应用分流分组 (${selectedApps.length}/${appCatalog.length})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: mc.inkSecondary,
                ),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => onChanged(
                  recipe.copyWith(
                    enabledAppGroupIds: allAppsSelected
                        ? const <String>[]
                        : ConfigGeneratorRecipe.defaultAppGroupIds,
                  ),
                ),
                child: Text(
                  allAppsSelected ? '清空' : '全选',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final app in appCatalog)
                FilterChip(
                  label: Text(app.label, style: const TextStyle(fontSize: 12)),
                  selected: selectedApps.contains(app.id),
                  onSelected: (selected) {
                    final next = List<String>.from(recipe.enabledAppGroupIds);
                    if (selected && !next.contains(app.id)) {
                      next.add(app.id);
                    } else if (!selected) {
                      next.remove(app.id);
                    }
                    onChanged(recipe.copyWith(enabledAppGroupIds: next));
                  },
                ),
            ],
          ),
          if (recipe.customGroups.isNotEmpty) ...[
            const SizedBox(height: 12),
            Divider(height: 1, thickness: 1, color: mc.borderSubtle),
            const SizedBox(height: 10),
            Text(
              '自定义策略组 (${recipe.customGroups.length})',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            for (final group in recipe.customGroups)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: mc.surfaceRecessed,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: mc.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${group.tag} · ${group.type.id}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: mc.inkPrimary,
                              ),
                            ),
                            if (group.includeKeywords.isNotEmpty ||
                                group.domainSuffixes.isNotEmpty)
                              Text(
                                [
                                  if (group.includeKeywords.isNotEmpty)
                                    '含: ${group.includeKeywords.join(", ")}',
                                  if (group.domainSuffixes.isNotEmpty)
                                    '域名: ${group.domainSuffixes.join(", ")}',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: mc.inkMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      TemplateDeployIconButton(
                        icon: Icons.edit_outlined,
                        tooltip: '编辑策略组',
                        onPressed: () => onEditCustomGroup(group),
                      ),
                      TemplateDeployIconButton(
                        icon: Icons.delete_outline,
                        tooltip: '删除策略组',
                        onPressed: () => onDeleteCustomGroup(group.id),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _InboundControlCard extends StatefulWidget {
  const _InboundControlCard({
    required this.recipe,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  State<_InboundControlCard> createState() => _InboundControlCardState();
}

class _InboundControlCardState extends State<_InboundControlCard> {
  bool _expanded = false;

  String _summary(ConfigGeneratorRecipe r) {
    final parts = <String>[
      if (r.enableMixedInbound) 'Mixed ${r.mixedListen}:${r.mixedPort}',
      if (r.enableTunInbound) 'TUN ${r.tunStack}',
      'API ${r.clashApiListen}',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final r = widget.recipe;
    return _CollapsibleSectionCard(
      title: '入站与控制面',
      subtitle: _summary(r),
      icon: Icons.router_outlined,
      expanded: _expanded,
      onToggle: () => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _CompactToggle(
                label: 'Mixed 混合代理',
                value: r.enableMixedInbound,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(enableMixedInbound: v)),
              ),
              _CompactToggle(
                label: 'TUN 虚拟网卡',
                value: r.enableTunInbound,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(enableTunInbound: v)),
              ),
              _CompactToggle(
                label: '启用 IPv6',
                value: r.enableIpv6,
                onChanged: (v) => widget.onChanged(r.copyWith(enableIpv6: v)),
              ),
            ],
          ),
          if (r.enableMixedInbound) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _LabeledMiniSelect<String>(
                  label: 'Mixed 监听',
                  width: 152,
                  value: const {'127.0.0.1', '0.0.0.0'}.contains(r.mixedListen)
                      ? r.mixedListen
                      : '127.0.0.1',
                  items: const [
                    DropdownMenuItem(value: '127.0.0.1', child: Text('127.0.0.1 (仅本机)')),
                    DropdownMenuItem(value: '0.0.0.0', child: Text('0.0.0.0 (局域网)')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      widget.onChanged(r.copyWith(mixedListen: v));
                    }
                  },
                ),
                SizedBox(
                  width: 112,
                  child: _InlineTextField(
                    label: 'Mixed 端口',
                    value: '${r.mixedPort}',
                    keyboardType: TextInputType.number,
                    onCommitted: (text) {
                      final p = int.tryParse(text.trim());
                      if (p != null && p >= 1 && p <= 65535) {
                        widget.onChanged(r.copyWith(mixedPort: p));
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
          if (r.enableTunInbound) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _LabeledMiniSelect<String>(
                  label: 'TUN 协议栈',
                  width: 120,
                  value: r.tunStack,
                  items: const [
                    DropdownMenuItem(value: 'mixed', child: Text('mixed')),
                    DropdownMenuItem(value: 'system', child: Text('system')),
                    DropdownMenuItem(value: 'gvisor', child: Text('gvisor')),
                  ],
                  onChanged: (v) {
                    if (v != null) widget.onChanged(r.copyWith(tunStack: v));
                  },
                ),
                SizedBox(
                  width: 104,
                  child: _InlineTextField(
                    label: 'MTU',
                    value: '${r.tunMtu}',
                    keyboardType: TextInputType.number,
                    onCommitted: (text) {
                      final mtu = int.tryParse(text.trim());
                      if (mtu != null && mtu >= 1280 && mtu <= 65535) {
                        widget.onChanged(r.copyWith(tunMtu: mtu));
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _CompactToggle(
                  label: 'auto_route',
                  value: r.tunAutoRoute,
                  onChanged: (v) =>
                      widget.onChanged(r.copyWith(tunAutoRoute: v)),
                ),
                _CompactToggle(
                  label: 'strict_route',
                  value: r.tunStrictRoute,
                  onChanged: (v) =>
                      widget.onChanged(r.copyWith(tunStrictRoute: v)),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 168,
                child: _InlineTextField(
                  label: 'Clash API 监听',
                  value: r.clashApiListen,
                  hint: '127.0.0.1:19090',
                  onCommitted: (text) {
                    if (text.trim().isNotEmpty) {
                      widget.onChanged(r.copyWith(clashApiListen: text.trim()));
                    }
                  },
                ),
              ),
              SizedBox(
                width: 140,
                child: _InlineTextField(
                  label: 'API Secret（可选）',
                  value: r.clashApiSecret,
                  hint: '留空无密钥',
                  onCommitted: (text) =>
                      widget.onChanged(r.copyWith(clashApiSecret: text.trim())),
                ),
              ),
              _LabeledMiniSelect<String>(
                label: '默认模式',
                width: 104,
                value: r.clashApiDefaultMode,
                items: const [
                  DropdownMenuItem(value: 'rule', child: Text('rule')),
                  DropdownMenuItem(value: 'global', child: Text('global')),
                  DropdownMenuItem(value: 'direct', child: Text('direct')),
                ],
                onChanged: (v) {
                  if (v != null) {
                    widget.onChanged(r.copyWith(clashApiDefaultMode: v));
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DnsRoutingCard extends StatefulWidget {
  const _DnsRoutingCard({
    required this.recipe,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  State<_DnsRoutingCard> createState() => _DnsRoutingCardState();
}

class _DnsRoutingCardState extends State<_DnsRoutingCard> {
  bool _expanded = false;

  String _summary(ConfigGeneratorRecipe r) {
    final parts = <String>[
      if (!r.enableDns)
        'DNS 关闭'
      else
        r.enableFakeIp ? 'DNS + FakeIP' : '国内外分离 DNS',
      r.ruleSource == GeneratorRuleSource.srsRuleSets ? '.srs 规则集' : '离线规则',
      if (r.bypassLanAndChina) '大陆直连',
      if (r.blockAds) '去广告',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.recipe;
    return _CollapsibleSectionCard(
      title: 'DNS 与分流规则',
      subtitle: _summary(r),
      icon: Icons.dns_outlined,
      expanded: _expanded,
      onToggle: () => setState(() => _expanded = !_expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _CompactToggle(
                label: '启用 DNS 分流',
                value: r.enableDns,
                onChanged: (v) => widget.onChanged(r.copyWith(enableDns: v)),
              ),
              if (r.enableDns)
                _CompactToggle(
                  label: '启用 FakeIP',
                  value: r.enableFakeIp,
                  onChanged: (v) =>
                      widget.onChanged(r.copyWith(enableFakeIp: v)),
                ),
            ],
          ),
          if (r.enableDns) ...[
            const SizedBox(height: 10),
            _InlineTextField(
              label: '直连 DNS（国内域名）',
              value: r.directDns,
              hint: '223.5.5.5',
              onCommitted: (text) {
                if (text.trim().isNotEmpty) {
                  widget.onChanged(r.copyWith(directDns: text.trim()));
                }
              },
            ),
            const SizedBox(height: 8),
            _InlineTextField(
              label: '远程 DNS（代理域名）',
              value: r.remoteDns,
              hint: 'https://1.1.1.1/dns-query',
              onCommitted: (text) {
                if (text.trim().isNotEmpty) {
                  widget.onChanged(r.copyWith(remoteDns: text.trim()));
                }
              },
            ),
            const SizedBox(height: 8),
            _LabeledMiniSelect<String>(
              label: '解析策略',
              width: 150,
              value: r.dnsStrategy,
              items: const [
                DropdownMenuItem(value: 'prefer_ipv4', child: Text('prefer_ipv4')),
                DropdownMenuItem(value: 'ipv4_only', child: Text('ipv4_only')),
                DropdownMenuItem(value: 'prefer_ipv6', child: Text('prefer_ipv6')),
              ],
              onChanged: (v) {
                if (v != null) widget.onChanged(r.copyWith(dnsStrategy: v));
              },
            ),
          ],
          const SizedBox(height: 10),
          _LabeledMiniSelect<GeneratorRuleSource>(
            label: '分流规则源',
            width: 240,
            value: r.ruleSource,
            items: [
              for (final src in GeneratorRuleSource.values)
                DropdownMenuItem(value: src, child: Text(src.label)),
            ],
            onChanged: (v) {
              if (v != null) widget.onChanged(r.copyWith(ruleSource: v));
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _CompactToggle(
                label: '绕过局域网与大陆',
                value: r.bypassLanAndChina,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(bypassLanAndChina: v)),
              ),
              _CompactToggle(
                label: '拦截广告域名',
                value: r.blockAds,
                onChanged: (v) => widget.onChanged(r.copyWith(blockAds: v)),
              ),
              _CompactToggle(
                label: '合并「路由与 DNS」自定义规则',
                value: r.includeSettingsUserRules,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(includeSettingsUserRules: v)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CollapsibleSectionCard extends StatelessWidget {
  const _CollapsibleSectionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: mc.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, size: 15, color: mc.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: mc.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: mc.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: mc.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, thickness: 1, color: mc.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

class _CompactToggle extends StatelessWidget {
  const _CompactToggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: mc.inkPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabeledMiniSelect<T> extends StatelessWidget {
  const _LabeledMiniSelect({
    required this.label,
    required this.width,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final double width;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 4),
          TemplateMiniSelect<T>(
            value: value,
            items: items,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _KeywordListField extends StatefulWidget {
  const _KeywordListField({
    required this.label,
    required this.hint,
    required this.keywords,
    required this.onCommitted,
    this.trailingActionLabel,
    this.onTrailingAction,
  });

  final String label;
  final String hint;
  final List<String> keywords;
  final ValueChanged<List<String>> onCommitted;
  final String? trailingActionLabel;
  final VoidCallback? onTrailingAction;

  @override
  State<_KeywordListField> createState() => _KeywordListFieldState();
}

class _KeywordListFieldState extends State<_KeywordListField> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.keywords.join(', '),
  );

  @override
  void didUpdateWidget(covariant _KeywordListField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final joined = widget.keywords.join(', ');
    if (oldWidget.keywords.join(', ') != joined && _ctrl.text != joined) {
      _ctrl.text = joined;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _commit() {
    final tokens = _ctrl.text
        .split(RegExp(r'[,，\n|]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (tokens.join(', ') != widget.keywords.join(', ')) {
      widget.onCommitted(tokens);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: mc.inkSecondary,
                ),
              ),
            ),
            if (widget.trailingActionLabel != null &&
                widget.onTrailingAction != null)
              GestureDetector(
                onTap: widget.onTrailingAction,
                child: Text(
                  widget.trailingActionLabel!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: mc.accent,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        TextField(
          controller: _ctrl,
          style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            filled: true,
            fillColor: mc.surfaceRecessed,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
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
          onEditingComplete: _commit,
          onTapOutside: (_) => _commit(),
        ),
      ],
    );
  }
}

class _InlineTextField extends StatefulWidget {
  const _InlineTextField({
    required this.label,
    required this.value,
    required this.onCommitted,
    this.hint,
    this.keyboardType,
  });

  final String label;
  final String value;
  final String? hint;
  final TextInputType? keyboardType;
  final ValueChanged<String> onCommitted;

  @override
  State<_InlineTextField> createState() => _InlineTextFieldState();
}

class _InlineTextFieldState extends State<_InlineTextField> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.value,
  );

  @override
  void didUpdateWidget(covariant _InlineTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _ctrl.text != widget.value) {
      _ctrl.text = widget.value;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _commit() {
    if (_ctrl.text.trim() != widget.value.trim()) {
      widget.onCommitted(_ctrl.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: _ctrl,
          keyboardType: widget.keyboardType,
          style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            filled: true,
            fillColor: mc.surfaceRecessed,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 8,
            ),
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
          onEditingComplete: _commit,
          onTapOutside: (_) => _commit(),
        ),
      ],
    );
  }
}

/// 右侧配置预览卡片：宽屏铺满高度，窄屏保持 360px 舒适高度。
class _ConfigPreviewCard extends StatelessWidget {
  const _ConfigPreviewCard({
    required this.fillHeight,
    required this.nodeCount,
    required this.filteredOutCount,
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
  final int filteredOutCount;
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
    final body = _buildBody(context, hasJson);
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
              MeridianPill(text: '$nodeCount 节点', icon: Icons.hub_outlined, mono: false),
              if (filteredOutCount > 0)
                MeridianPill(
                  text: '已滤除 $filteredOutCount',
                  icon: Icons.filter_alt_outlined,
                  mono: false,
                ),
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
                    tooltip: '清空草稿',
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

  Widget _buildBody(BuildContext context, bool hasJson) {
    if (foldPreview && hasJson) {
      if (!fillHeight) {
        return JsonCodeViewer(
          json: jsonController.text,
          isPreformatted: true,
          maxHeight: 360,
          showCopy: false,
        );
      }
      return LayoutBuilder(
        builder: (_, constraints) {
          // JsonCodeViewer 顶部工具条约占 38px，扣除后避免在宽屏 Expanded 内溢出。
          final bounded = constraints.maxHeight.isFinite &&
                  constraints.maxHeight > 80
              ? constraints.maxHeight - 40.0
              : 360.0;
          return JsonCodeViewer(
            json: jsonController.text,
            isPreformatted: true,
            maxHeight: bounded,
            showCopy: false,
          );
        },
      );
    }
    final mc = context.mc;
    return TextField(
      controller: jsonController,
      expands: fillHeight,
      minLines: fillHeight ? null : 14,
      maxLines: fillHeight ? null : 24,
      textAlignVertical: TextAlignVertical.top,
      style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
      decoration: InputDecoration(
        hintText: '配置生成器将在此实时输出 sing-box v1.14 配置 JSON',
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
            label: '编辑',
            selected: !foldPreview,
            enabled: true,
            onTap: () => onChanged(false),
          ),
          _ModeChip(
            label: '折叠视图',
            selected: foldPreview,
            enabled: enabled,
            onTap: enabled ? () => onChanged(true) : null,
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
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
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
