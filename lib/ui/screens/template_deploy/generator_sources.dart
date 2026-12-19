part of 'config_generator_tab.dart';

class _NodeSourceCard extends StatefulWidget {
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

  @override
  State<_NodeSourceCard> createState() => _NodeSourceCardState();
}

class _NodeSourceCardState extends State<_NodeSourceCard> {
  bool _filtersExpanded = false;

  @override
  void initState() {
    super.initState();
    _filtersExpanded = widget.recipe.includeKeywords.isNotEmpty;
  }

  void _toggleProfile(String profileId) {
    final recipe = widget.recipe;
    final current = recipe.usesActiveProfile || recipe.usesAllProfiles
        ? <String>{}
        : recipe.profileIds.toSet();
    if (current.contains(profileId)) {
      current.remove(profileId);
    } else {
      current.add(profileId);
    }
    widget.onChanged(recipe.copyWith(profileIds: current.toList()));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final recipe = widget.recipe;
    final profiles = widget.profiles;
    final activeProfile = widget.activeProfile;
    final selected = recipe.profileIds.toSet();
    final activeNodeCount = recipe.usesAllProfiles
        ? profiles.fold<int>(0, (n, p) => n + p.nodes.length)
        : activeProfile?.nodes.length ?? 0;
    final filterSummary =
        '排除 ${recipe.excludeKeywords.length} 项'
        ' · 仅保留 ${recipe.includeKeywords.length} 项';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MeridianSectionHeader(
                title: '订阅来源',
                icon: Icons.hub_outlined,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  MeridianFilterChip(
                    label: '当前订阅',
                    selected: recipe.usesActiveProfile,
                    onSelected: () =>
                        widget.onChanged(recipe.copyWith(profileIds: const [])),
                  ),
                  if (profiles.length > 1)
                    MeridianFilterChip(
                      label: '合并全部 (${profiles.length})',
                      selected: recipe.usesAllProfiles,
                      onSelected: () => widget.onChanged(
                        recipe.copyWith(
                          profileIds: const [
                            ConfigGeneratorRecipe.allProfilesToken,
                          ],
                        ),
                      ),
                    ),
                  if (profiles.isNotEmpty)
                    MeridianFilterChip(
                      label: '指定订阅',
                      selected:
                          !recipe.usesActiveProfile && !recipe.usesAllProfiles,
                      onSelected: () {
                        if (recipe.usesActiveProfile ||
                            recipe.usesAllProfiles) {
                          widget.onChanged(
                            recipe.copyWith(
                              profileIds: [(activeProfile ?? profiles.first).id],
                            ),
                          );
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (recipe.usesActiveProfile || recipe.usesAllProfiles)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.45,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.layers_outlined,
                        color: colorScheme.onSurfaceVariant,
                        size: 17,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          recipe.usesAllProfiles
                              ? '合并全部 ${profiles.length} 个订阅'
                              : activeProfile?.name ?? '请先导入订阅',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colorScheme.onSurface,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      MeridianPill(
                        text: '$activeNodeCount 个节点',
                        fg: colorScheme.onSecondaryContainer,
                        bg: colorScheme.secondaryContainer,
                        mono: true,
                      ),
                    ],
                  ),
                )
              else
                Column(
                  children: [
                    for (final p in profiles)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        secondary: Text(
                          '${p.nodes.length} 节点',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        value: selected.contains(p.id),
                        onChanged: (_) => _toggleProfile(p.id),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
              Divider(height: 1, color: colorScheme.outlineVariant),
              const SizedBox(height: 4),
              _M3SwitchRow(
                label: '添加订阅名前缀',
                subtitle: '合并多订阅时避免节点重名',
                value: recipe.prefixWithProfileName,
                onChanged: (v) =>
                    widget.onChanged(recipe.copyWith(prefixWithProfileName: v)),
              ),
              _M3SwitchRow(
                label: '节点去重',
                subtitle: '按完整出站参数自动过滤重复节点',
                value: recipe.deduplicateNodes,
                onChanged: (v) =>
                    widget.onChanged(recipe.copyWith(deduplicateNodes: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _CollapsibleSectionCard(
          title: '关键词筛选',
          subtitle: filterSummary,
          icon: Icons.filter_alt_outlined,
          expanded: _filtersExpanded,
          onToggle: () => setState(() => _filtersExpanded = !_filtersExpanded),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _KeywordListField(
                label: '排除关键词',
                hint: '剩余流量, 过期, 官网, 重置',
                keywords: recipe.excludeKeywords,
                trailingActionLabel: '恢复默认',
                onTrailingAction: () => widget.onChanged(
                  recipe.copyWith(
                    excludeKeywords: ConfigGeneratorRecipe.defaultNoiseKeywords,
                  ),
                ),
                onCommitted: (list) =>
                    widget.onChanged(recipe.copyWith(excludeKeywords: list)),
              ),
              const SizedBox(height: 12),
              _KeywordListField(
                label: '仅保留关键词',
                hint: '多个关键词用逗号分隔，留空保留全部',
                keywords: recipe.includeKeywords,
                onCommitted: (list) =>
                    widget.onChanged(recipe.copyWith(includeKeywords: list)),
              ),
            ],
          ),
        ),
      ],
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
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final selectedApps = recipe.enabledAppGroupIds.toSet();
    final allAppsSelected = selectedApps.length == appCatalog.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TemplateSectionHeaderWithTrailing(
                title: '自动与地区分组',
                icon: Icons.account_tree_outlined,
                threshold: 310,
                trailing: [
                  TemplateDeployActionButton(
                    label: '新增自定义组',
                    icon: Icons.add_rounded,
                    tonal: true,
                    compact: true,
                    onPressed: onAddCustomGroup,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _M3SwitchRow(
                label: '自动测速 (auto)',
                subtitle: '自动选择延迟最低的节点',
                value: recipe.enableAutoGroup,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(enableAutoGroup: v)),
              ),
              _M3SwitchRow(
                label: '按地区自动分组',
                subtitle: '地区策略组自动携带国旗图标',
                badge: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '🇭🇰 🇯🇵 🇺🇸 🇸🇬 🇹🇼 …',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                value: recipe.enableRegionGroups,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(enableRegionGroups: v)),
              ),
              MeridianExpandable(
                expanded: recipe.enableRegionGroups,
                unmountWhenCollapsed: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: _LabeledMiniSelect<GeneratorGroupType>(
                    label: '地区组类型',
                    width: double.infinity,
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
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        MeridianCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '应用分流 (${selectedApps.length}/${appCatalog.length})',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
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
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final app in appCatalog)
                    FilterChip(
                      label: Text(
                        app.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selectedApps.contains(app.id)
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: selectedApps.contains(app.id)
                              ? colorScheme.onSecondaryContainer
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                      selectedColor: colorScheme.secondaryContainer,
                      checkmarkColor: colorScheme.onSecondaryContainer,
                      showCheckmark: true,
                      side: BorderSide(
                        color: selectedApps.contains(app.id)
                            ? colorScheme.primary.withValues(alpha: 0.25)
                            : colorScheme.outlineVariant,
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      selected: selectedApps.contains(app.id),
                      onSelected: (selected) {
                        final next = List<String>.from(
                          recipe.enabledAppGroupIds,
                        );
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
            ],
          ),
        ),
        const SizedBox(height: 12),
        MeridianCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '自定义策略组 (${recipe.customGroups.length})',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              if (recipe.customGroups.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.4,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '暂未添加自定义组，点击上方「新增自定义组」可按关键词筛选节点并绑定域名规则。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: mc.inkMuted,
                    ),
                  ),
                )
              else
                for (final group in recipe.customGroups)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.45,
                        ),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      group.tag,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                    MeridianPill(
                                      text: group.type.id,
                                      fg: colorScheme.onSecondaryContainer,
                                      bg: colorScheme.secondaryContainer,
                                      mono: true,
                                    ),
                                  ],
                                ),
                                if (group.includeKeywords.isNotEmpty ||
                                    group.domainSuffixes.isNotEmpty) ...[
                                  const SizedBox(height: 2),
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
                                      fontSize: 11.5,
                                      color: mc.inkMuted,
                                    ),
                                  ),
                                ],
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
          ),
        ),
      ],
    );
  }
}
