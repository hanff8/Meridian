part of 'config_generator_tab.dart';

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
    final selected = recipe.profileIds.toSet();
    final current = activeProfile;
    return MeridianCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianSectionHeader(title: '节点来源', icon: Icons.hub_outlined),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              MeridianFilterChip(
                label: '当前订阅',
                selected: recipe.usesActiveProfile,
                onSelected: () =>
                    onChanged(recipe.copyWith(profileIds: const [])),
              ),
              if (profiles.length > 1)
                MeridianFilterChip(
                  label: '合并全部 (${profiles.length})',
                  selected: recipe.usesAllProfiles,
                  onSelected: () => onChanged(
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
                    if (recipe.usesActiveProfile || recipe.usesAllProfiles) {
                      onChanged(
                        recipe.copyWith(
                          profileIds: [(current ?? profiles.first).id],
                        ),
                      );
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (recipe.usesActiveProfile || recipe.usesAllProfiles)
            Row(
              children: [
                Icon(Icons.layers_outlined, color: mc.inkMuted, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    recipe.usesAllProfiles
                        ? '全部 ${profiles.length} 个配置'
                        : current?.name ?? '请先导入订阅',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: mc.inkPrimary, fontSize: 13),
                  ),
                ),
                Text(
                  '${recipe.usesAllProfiles ? profiles.fold<int>(0, (n, p) => n + p.nodes.length) : current?.nodes.length ?? 0} 个节点',
                  style: TextStyle(fontSize: 12, color: mc.inkSecondary),
                ),
              ],
            )
          else
            for (final p in profiles)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                secondary: Text('${p.nodes.length} 个节点'),
                value: selected.contains(p.id),
                onChanged: (_) => _toggleProfile(p.id),
              ),
          Divider(height: 26, color: mc.borderSubtle),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _CompactToggle(
                label: '添加订阅名前缀',
                value: recipe.prefixWithProfileName,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(prefixWithProfileName: v)),
              ),
              _CompactToggle(
                label: '节点去重',
                value: recipe.deduplicateNodes,
                onChanged: (v) =>
                    onChanged(recipe.copyWith(deduplicateNodes: v)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _KeywordListField(
            label: '排除关键词',
            hint: '剩余流量, 过期, 官网, 重置',
            keywords: recipe.excludeKeywords,
            trailingActionLabel: '恢复默认',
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
            label: '仅保留关键词',
            hint: '多个关键词用逗号分隔，留空保留全部',
            keywords: recipe.includeKeywords,
            onCommitted: (list) =>
                onChanged(recipe.copyWith(includeKeywords: list)),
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
            title: '策略组',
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
          const SizedBox(height: 14),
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
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '应用分流 (${selectedApps.length}/${appCatalog.length})',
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
                  label: Text(
                    app.label,
                    style: TextStyle(
                      fontSize: 12,
                      color: selectedApps.contains(app.id)
                          ? mc.accent
                          : mc.inkSecondary,
                    ),
                  ),
                  selectedColor: mc.accentSoft,
                  checkmarkColor: mc.accent,
                  showCheckmark: true,
                  side: BorderSide(
                    color: selectedApps.contains(app.id)
                        ? mc.accentSoft
                        : mc.border,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
