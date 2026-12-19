part of 'config_generator_tab.dart';

bool _isStageLocked(RulePipelineStage stage) =>
    stage.details.isNotEmpty && stage.details.every((d) => d.locked);

String? _stageKeyOf(RulePipelineStage stage) {
  for (final d in stage.details) {
    final key = d.stageKey;
    if (key != null && key.isNotEmpty) return key;
  }
  return null;
}

String _lockedTooltip(RulePipelineStage stage) {
  if (stage.kind == RuleStageKind.fakeIpFallback) {
    return '兜底锁定阶段：确保未匹配域名在 FakeIP 模式下始终先由 FakeIP 接管 A/AAAA 查询';
  }
  if (stage.kind == RuleStageKind.nodeBootstrap) {
    return '系统前置阶段：确保代理节点域名直连引导解析优先执行，避免代理或 FakeIP 死循环';
  }
  if (stage.kind == RuleStageKind.clashMode) {
    return '系统前置阶段：确保 Clash 全局/直连模式开关优先覆盖业务规则';
  }
  return '系统前置阶段：确保 sniff / DNS 劫持 / 局域网防环路优先执行，防止规则失效';
}

/// 实时可视化 sing-box 的 DNS 规则链与路由规则链（支持拖拽排序、锁定保护与冲突检测）。
class _RulePipelineView extends StatefulWidget {
  const _RulePipelineView({
    super.key,
    required this.report,
    required this.recipe,
    required this.reorderingEnabled,
    required this.onDnsOrderChanged,
    required this.onRouteOrderChanged,
    required this.onResetRuleOrder,
    required this.onSwitchToEdit,
  });

  final RulePipelineReport report;
  final ConfigGeneratorRecipe recipe;
  final bool reorderingEnabled;
  final ValueChanged<List<String>> onDnsOrderChanged;
  final ValueChanged<List<String>> onRouteOrderChanged;
  final VoidCallback onResetRuleOrder;
  final VoidCallback onSwitchToEdit;

  @override
  State<_RulePipelineView> createState() => _RulePipelineViewState();
}

class _RulePipelineViewState extends State<_RulePipelineView> {
  int _narrowTab = 0; // 0 = DNS, 1 = 路由
  final Set<String> _expandedKeys = <String>{};

  void _toggleExpanded(String key) {
    setState(() {
      if (!_expandedKeys.remove(key)) {
        _expandedKeys.add(key);
      }
    });
  }

  String _orderBannerText(RulePipelineReport report) {
    final dnsOrder = report.dns.enabled
        ? report.dns.domainOrder
        : report.route.domainOrder;
    final routeOrder = report.route.domainOrder;
    if (dnsOrder == PipelineDomainOrder.chinaFirst &&
        routeOrder == PipelineDomainOrder.chinaFirst) {
      return '自上而下首条命中 · 白名单排序：国内域名优先直连 → 国际 / 应用分流代理 → 兜底代理';
    }
    if (dnsOrder == PipelineDomainOrder.chinaOnly &&
        routeOrder == PipelineDomainOrder.chinaFirst) {
      return '自上而下首条命中 · 白名单排序：DNS 仅匹配国内直连并由远程/FakeIP 兜底，路由优先放行国内再匹配应用代理';
    }
    if (dnsOrder == PipelineDomainOrder.intlFirst &&
        routeOrder == PipelineDomainOrder.intlFirst) {
      return '自上而下首条命中 · 黑名单排序：国际 / 应用优先代理 → 国内域名直连 → 兜底直连';
    }
    if (routeOrder == PipelineDomainOrder.chinaFirst) {
      return '自上而下首条命中 · 路由优先放行国内直连，再匹配国际 / 应用代理';
    }
    if (routeOrder == PipelineDomainOrder.intlFirst) {
      return '自上而下首条命中 · 路由优先匹配国际 / 应用代理，再匹配国内直连';
    }
    return '自上而下首条命中 · 按 config.json 中的真实规则数组顺序执行';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final report = widget.report;
    if (!report.valid) {
      return Center(
        child: MeridianEmptyState(
          icon: Icons.data_object_rounded,
          title: '无法解析规则链路',
          subtitle: report.parseError ?? '请检查 JSON 语法或切换到「编辑」视图修改。',
          action: TemplateDeployActionButton(
            label: '切换到 JSON 编辑',
            icon: Icons.edit_outlined,
            filled: true,
            onPressed: widget.onSwitchToEdit,
          ),
        ),
      );
    }

    final recipe = widget.recipe;
    final whitelist = recipe.finalPolicy.defaultsToProxy;
    final hasCustomOrder =
        recipe.dnsStageOrder.isNotEmpty || recipe.routeStageOrder.isNotEmpty;
    final issues = validateRuleStageOrder(
      whitelist: whitelist,
      dnsOrder: recipe.dnsStageOrder,
      routeOrder: recipe.routeStageOrder,
    );
    final bannerAccent = report.defaultsToProxy
        ? colorScheme.primary
        : mc.signalUp;
    final orderLabel = hasCustomOrder
        ? '自定义顺序'
        : (whitelist ? '白名单推荐序' : '黑名单推荐序');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bannerAccent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(Icons.south_rounded, size: 15, color: bannerAccent),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        MeridianPill(
                          text: orderLabel,
                          fg: hasCustomOrder ? mc.warning : bannerAccent,
                          bg: hasCustomOrder
                              ? mc.warningSoft
                              : bannerAccent.withValues(alpha: 0.14),
                          mono: false,
                        ),
                        if (report.fakeIpEnabled)
                          MeridianPill(
                            text: 'FakeIP',
                            fg: mc.warning,
                            bg: mc.warningSoft,
                            mono: true,
                          ),
                        Text(
                          _orderBannerText(report),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                    MeridianAnimatedVisibility(
                      visible: hasCustomOrder && widget.reorderingEnabled,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: widget.onResetRuleOrder,
                            icon: const Icon(Icons.restore_rounded, size: 14),
                            label: const Text(
                              '恢复默认顺序',
                              style: TextStyle(fontSize: 12),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        MeridianAnimatedVisibility(
          visible: issues.isNotEmpty,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _OrderConflictBanner(
              issues: issues,
              onFix: widget.reorderingEnabled ? widget.onResetRuleOrder : null,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final dnsColumn = _PipelineColumn(
                idPrefix: 'dns',
                title: 'DNS 规则',
                subtitle: 'dns.rules → dns.final',
                icon: Icons.dns_outlined,
                pipeline: report.dns,
                expandedKeys: _expandedKeys,
                onToggleExpand: _toggleExpanded,
                reorderingEnabled: widget.reorderingEnabled,
                customOrder: recipe.dnsStageOrder,
                defaultOrder: defaultDnsStageOrder(whitelist: whitelist),
                onOrderChanged: widget.onDnsOrderChanged,
              );
              final routeColumn = _PipelineColumn(
                idPrefix: 'route',
                title: '路由规则',
                subtitle: 'route.rules → route.final',
                icon: Icons.alt_route_rounded,
                pipeline: report.route,
                expandedKeys: _expandedKeys,
                onToggleExpand: _toggleExpanded,
                reorderingEnabled: widget.reorderingEnabled,
                customOrder: recipe.routeStageOrder,
                defaultOrder: defaultRouteStageOrder(whitelist: whitelist),
                onOrderChanged: widget.onRouteOrderChanged,
              );
              // 仅在超宽预览区（>= 760px）双列并排；普通桌面窗口用全宽分段标签彻底杜绝裁切。
              if (constraints.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: dnsColumn),
                    const SizedBox(width: 12),
                    Expanded(child: routeColumn),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.7,
                      ),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _PipelineSubTab(
                            icon: Icons.dns_outlined,
                            label: 'DNS 规则 (${report.dns.totalRules})',
                            selected: _narrowTab == 0,
                            onTap: () => setState(() => _narrowTab = 0),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: _PipelineSubTab(
                            icon: Icons.alt_route_rounded,
                            label: '路由规则 (${report.route.totalRules})',
                            selected: _narrowTab == 1,
                            onTap: () => setState(() => _narrowTab = 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: _narrowTab == 0 ? dnsColumn : routeColumn,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _OrderConflictBanner extends StatelessWidget {
  const _OrderConflictBanner({required this.issues, required this.onFix});

  final List<RuleOrderIssue> issues;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: mc.warningSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: mc.warning.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: mc.warning,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '检测到 ${issues.length} 处规则顺序风险',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: mc.warning,
                    ),
                  ),
                ],
              ),
              if (onFix != null)
                FilledButton.tonalIcon(
                  onPressed: onFix,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 14),
                  label: const Text(
                    '一键修复推荐顺序',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (final (i, issue) in issues.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
              child: Text(
                '[${issue.isRoute ? '路由' : 'DNS'}] ${issue.title}：${issue.detail}',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PipelineSubTab extends StatelessWidget {
  const _PipelineSubTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Semantics(
          selected: selected,
          button: true,
          child: AnimatedContainer(
            duration: duration,
            curve: MeridianMotion.standard,
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
            decoration: BoxDecoration(
              color: selected
                  ? colorScheme.secondaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14.5,
                  color: selected
                      ? colorScheme.onSecondaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant,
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

class _PipelineColumn extends StatelessWidget {
  const _PipelineColumn({
    required this.idPrefix,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.pipeline,
    required this.expandedKeys,
    required this.onToggleExpand,
    required this.reorderingEnabled,
    required this.customOrder,
    required this.defaultOrder,
    required this.onOrderChanged,
  });

  final String idPrefix;
  final String title;
  final String subtitle;
  final IconData icon;
  final RulePipeline pipeline;
  final Set<String> expandedKeys;
  final ValueChanged<String> onToggleExpand;
  final bool reorderingEnabled;
  final List<String> customOrder;
  final List<String> defaultOrder;
  final ValueChanged<List<String>> onOrderChanged;

  void _moveStageKey(String movingKey, String targetKey, {required bool after}) {
    if (movingKey == targetKey) return;
    final nextOrder = normalizeStageOrder(customOrder, defaultOrder);
    if (!nextOrder.contains(movingKey) || !nextOrder.contains(targetKey)) {
      return;
    }
    nextOrder.remove(movingKey);
    var insertAt = nextOrder.indexOf(targetKey);
    if (after) insertAt += 1;
    insertAt = insertAt.clamp(0, nextOrder.length);
    nextOrder.insert(insertAt, movingKey);
    onOrderChanged(nextOrder);
  }

  void _handleReorder(
    List<RulePipelineStage> reorderable,
    int oldIndex,
    int newIndex,
  ) {
    if (!reorderingEnabled) return;
    var adjusted = newIndex;
    if (adjusted > oldIndex) adjusted -= 1;
    if (oldIndex == adjusted ||
        oldIndex < 0 ||
        oldIndex >= reorderable.length ||
        adjusted < 0 ||
        adjusted >= reorderable.length) {
      return;
    }
    final movingKey = _stageKeyOf(reorderable[oldIndex]);
    final targetKey = _stageKeyOf(reorderable[adjusted]);
    if (movingKey == null || targetKey == null || movingKey == targetKey) {
      return;
    }
    _moveStageKey(movingKey, targetKey, after: adjusted > oldIndex);
  }

  String? _findPrevDistinctKey(List<RulePipelineStage> list, int index) {
    final currentKey = _stageKeyOf(list[index]);
    for (var i = index - 1; i >= 0; i--) {
      final k = _stageKeyOf(list[i]);
      if (k != null && k != currentKey) return k;
    }
    return null;
  }

  String? _findNextDistinctKey(List<RulePipelineStage> list, int index) {
    final currentKey = _stageKeyOf(list[index]);
    for (var i = index + 1; i < list.length; i++) {
      final k = _stageKeyOf(list[i]);
      if (k != null && k != currentKey) return k;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;

    final topLocked = <RulePipelineStage>[];
    final reorderable = <RulePipelineStage>[];
    final otherStages = <RulePipelineStage>[];
    final bottomLocked = <RulePipelineStage>[];

    for (final stage in pipeline.stages) {
      if (_isStageLocked(stage)) {
        if (stage.kind == RuleStageKind.fakeIpFallback) {
          bottomLocked.add(stage);
        } else {
          topLocked.add(stage);
        }
      } else if (_stageKeyOf(stage) != null) {
        reorderable.add(stage);
      } else {
        otherStages.add(stage);
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(
              children: [
                Icon(icon, size: 16, color: colorScheme.primary),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.mono(
                          size: 10.5,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                MeridianPill(
                  text: pipeline.enabled ? '${pipeline.totalRules} 条' : '已关闭',
                  fg: pipeline.enabled
                      ? colorScheme.onSurfaceVariant
                      : mc.inkMuted,
                  bg: colorScheme.surfaceContainerLow,
                  borderColor: colorScheme.outlineVariant,
                  mono: true,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.outlineVariant),
          Expanded(
            child: !pipeline.enabled
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        idPrefix == 'dns'
                            ? '当前方案已关闭 DNS 分流'
                            : '当前配置未包含 route 块',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: mc.inkMuted),
                      ),
                    ),
                  )
                : ListView(
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                    children: [
                      // 1. 顶部系统前置锁定区
                      for (final stage in topLocked) ...[
                        _PipelineStageCard(
                          stage: stage,
                          expanded: expandedKeys.contains(
                            '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                          ),
                          locked: true,
                          lockTooltip: _lockedTooltip(stage),
                          onToggleExpand: stage.details.length > 1
                              ? () => onToggleExpand(
                                  '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                                )
                              : null,
                        ),
                        _FlowArrowDivider(color: colorScheme.outlineVariant),
                      ],
                      // 2. 中间可重排业务规则区
                      if (reorderable.isNotEmpty) ...[
                        ReorderableListView(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: false,
                          onReorder: (oldIndex, newIndex) =>
                              _handleReorder(reorderable, oldIndex, newIndex),
                          proxyDecorator: (child, index, animation) {
                            return AnimatedBuilder(
                              animation: animation,
                              child: child,
                              builder: (context, child) {
                                final t = MeridianMotion.standardDecelerate
                                    .transform(animation.value.clamp(0.0, 1.0));
                                return Transform.scale(
                                  scale: 1.0 + 0.015 * t,
                                  child: Material(
                                    elevation: 6.0 * t,
                                    color: Colors.transparent,
                                    borderRadius: BorderRadius.circular(11),
                                    shadowColor: colorScheme.shadow.withValues(
                                      alpha: 0.25,
                                    ),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.72 * t,
                                          ),
                                          width: 1.5,
                                        ),
                                      ),
                                      child: child,
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                          children: [
                            for (final (i, stage) in reorderable.indexed)
                              Padding(
                                key: ValueKey(
                                  '$idPrefix-reorder-${stage.startIndex}-${stage.endIndex}-${_stageKeyOf(stage)}',
                                ),
                                padding: const EdgeInsets.only(bottom: 0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _PipelineStageCard(
                                      stage: stage,
                                      expanded: expandedKeys.contains(
                                        '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                                      ),
                                      dragHandle: reorderingEnabled
                                          ? ReorderableDragStartListener(
                                              index: i,
                                              child: Tooltip(
                                                message: '拖拽调整顺序',
                                                child: Padding(
                                                  padding: const EdgeInsets.only(
                                                    right: 4,
                                                  ),
                                                  child: Icon(
                                                    Icons.drag_indicator_rounded,
                                                    size: 16,
                                                    color: mc.inkMuted,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : null,
                                      onMoveUp: reorderingEnabled
                                          ? () {
                                              final prevKey =
                                                  _findPrevDistinctKey(
                                                    reorderable,
                                                    i,
                                                  );
                                              final curKey = _stageKeyOf(stage);
                                              if (prevKey != null &&
                                                  curKey != null) {
                                                _moveStageKey(
                                                  curKey,
                                                  prevKey,
                                                  after: false,
                                                );
                                              }
                                            }
                                          : null,
                                      canMoveUp:
                                          reorderingEnabled &&
                                          _findPrevDistinctKey(
                                                reorderable,
                                                i,
                                              ) !=
                                              null,
                                      onMoveDown: reorderingEnabled
                                          ? () {
                                              final nextKey =
                                                  _findNextDistinctKey(
                                                    reorderable,
                                                    i,
                                                  );
                                              final curKey = _stageKeyOf(stage);
                                              if (nextKey != null &&
                                                  curKey != null) {
                                                _moveStageKey(
                                                  curKey,
                                                  nextKey,
                                                  after: true,
                                                );
                                              }
                                            }
                                          : null,
                                      canMoveDown:
                                          reorderingEnabled &&
                                          _findNextDistinctKey(
                                                reorderable,
                                                i,
                                              ) !=
                                              null,
                                      onToggleExpand: stage.details.length > 1
                                          ? () => onToggleExpand(
                                              '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                                            )
                                          : null,
                                    ),
                                    _FlowArrowDivider(
                                      color: colorScheme.outlineVariant,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                      // 其余既无 stageKey 又未锁定的说明性卡片
                      for (final stage in otherStages) ...[
                        _PipelineStageCard(
                          stage: stage,
                          expanded: expandedKeys.contains(
                            '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                          ),
                          onToggleExpand: stage.details.length > 1
                              ? () => onToggleExpand(
                                  '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                                )
                              : null,
                        ),
                        _FlowArrowDivider(color: colorScheme.outlineVariant),
                      ],
                      // 3. 末尾兜底锁定区 + FINAL
                      for (final stage in bottomLocked) ...[
                        _PipelineStageCard(
                          stage: stage,
                          expanded: expandedKeys.contains(
                            '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                          ),
                          locked: true,
                          lockTooltip: _lockedTooltip(stage),
                          onToggleExpand: stage.details.length > 1
                              ? () => onToggleExpand(
                                  '$idPrefix-${stage.startIndex}-${stage.endIndex}',
                                )
                              : null,
                        ),
                        _FlowArrowDivider(color: colorScheme.outlineVariant),
                      ],
                      _FinalFallbackCard(pipeline: pipeline),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _FlowArrowDivider extends StatelessWidget {
  const _FlowArrowDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, top: 2, bottom: 2),
      child: Row(
        children: [Icon(Icons.arrow_downward_rounded, size: 12, color: color)],
      ),
    );
  }
}

class _PipelineStageCard extends StatelessWidget {
  const _PipelineStageCard({
    required this.stage,
    required this.expanded,
    this.locked = false,
    this.lockTooltip,
    this.dragHandle,
    this.onMoveUp,
    this.onMoveDown,
    this.canMoveUp = false,
    this.canMoveDown = false,
    this.onToggleExpand,
  });

  final RulePipelineStage stage;
  final bool expanded;
  final bool locked;
  final String? lockTooltip;
  final Widget? dragHandle;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback? onToggleExpand;

  Color _toneColor(MeridianColors mc, RuleStageTone tone) => switch (tone) {
    RuleStageTone.direct => mc.signalUp,
    RuleStageTone.proxy => mc.accent,
    RuleStageTone.reject => mc.danger,
    RuleStageTone.fakeip => mc.warning,
    RuleStageTone.system => mc.inkSecondary,
  };

  Color _toneSoft(MeridianColors mc, RuleStageTone tone) => switch (tone) {
    RuleStageTone.direct => mc.signalUpSoft,
    RuleStageTone.proxy => mc.accentSoft,
    RuleStageTone.reject => mc.dangerSoft,
    RuleStageTone.fakeip => mc.warningSoft,
    RuleStageTone.system => mc.surfaceRecessed,
  };

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final toneColor = _toneColor(mc, stage.tone);
    final highlighted = stage.isDomainPriorityStage;
    final canExpand = onToggleExpand != null;

    return Material(
      color: locked
          ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.45)
          : colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onToggleExpand,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: highlighted
                  ? toneColor.withValues(alpha: 0.42)
                  : colorScheme.outlineVariant,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: highlighted ? 3.5 : 2.5,
                    color: highlighted
                        ? toneColor
                        : toneColor.withValues(alpha: 0.38),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ?dragHandle,
                              if (locked)
                                Tooltip(
                                  message:
                                      lockTooltip ?? '系统前置锁定阶段，不可调整顺序',
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 13.5,
                                      color: mc.inkMuted,
                                    ),
                                  ),
                                ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: _toneSoft(mc, stage.tone),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  stage.indexBadge,
                                  style: MeridianTheme.mono(
                                    size: 10,
                                    weight: FontWeight.w700,
                                    color: toneColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  stage.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: highlighted
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              if (stage.priorityTag != null) ...[
                                const SizedBox(width: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _toneSoft(mc, stage.tone),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    stage.priorityTag!,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: toneColor,
                                    ),
                                  ),
                                ),
                              ],
                              if (onMoveUp != null) ...[
                                const SizedBox(width: 2),
                                IconButton(
                                  tooltip: '上移阶段',
                                  onPressed: canMoveUp ? onMoveUp : null,
                                  icon: const Icon(
                                    Icons.keyboard_arrow_up_rounded,
                                    size: 16,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 24,
                                    height: 24,
                                  ),
                                  padding: EdgeInsets.zero,
                                ),
                              ],
                              if (onMoveDown != null)
                                IconButton(
                                  tooltip: '下移阶段',
                                  onPressed: canMoveDown ? onMoveDown : null,
                                  icon: const Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 16,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 24,
                                    height: 24,
                                  ),
                                  padding: EdgeInsets.zero,
                                ),
                              if (canExpand) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  expanded
                                      ? Icons.unfold_less_rounded
                                      : Icons.unfold_more_rounded,
                                  size: 15,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                stage.matcher,
                                style: MeridianTheme.mono(
                                  size: 10.5,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              for (final target in stage.targets)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _toneSoft(mc, stage.tone),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    '→ $target',
                                    style: MeridianTheme.mono(
                                      size: 10.5,
                                      weight: FontWeight.w600,
                                      color: toneColor,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (stage.note != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              stage.note!,
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.35,
                                color: mc.inkMuted,
                              ),
                            ),
                          ],
                          MeridianExpandable(
                            expanded: expanded && stage.details.length > 1,
                            unmountWhenCollapsed: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: 7),
                                Divider(
                                  height: 1,
                                  color: colorScheme.outlineVariant,
                                ),
                                const SizedBox(height: 6),
                                for (final detail in stage.details)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '#${detail.index}',
                                          style: MeridianTheme.mono(
                                            size: 10,
                                            color: mc.inkMuted,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '${detail.label} · ${detail.matcher}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          detail.target,
                                          style: MeridianTheme.mono(
                                            size: 10.5,
                                            weight: FontWeight.w600,
                                            color: _toneColor(mc, detail.tone),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FinalFallbackCard extends StatelessWidget {
  const _FinalFallbackCard({required this.pipeline});

  final RulePipeline pipeline;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final color = switch (pipeline.finalTone) {
      RuleStageTone.direct => mc.signalUp,
      RuleStageTone.proxy => mc.accent,
      RuleStageTone.fakeip => mc.warning,
      RuleStageTone.reject => mc.danger,
      RuleStageTone.system => mc.inkSecondary,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'FINAL',
                  style: MeridianTheme.mono(
                    size: 10,
                    weight: FontWeight.w700,
                    color: colorScheme.onPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '未命中兜底出口',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '→ ${pipeline.finalTarget}',
                style: MeridianTheme.mono(
                  size: 11,
                  weight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
          if (pipeline.finalNote != null) ...[
            const SizedBox(height: 4),
            Text(
              pipeline.finalNote!,
              style: TextStyle(
                fontSize: 11,
                height: 1.4,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
