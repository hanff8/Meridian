part of 'config_generator_tab.dart';

/// 实时可视化 sing-box 的 DNS 规则链与路由规则链（严格按自上而下首条命中顺序展示）。
class _RulePipelineView extends StatefulWidget {
  const _RulePipelineView({
    super.key,
    required this.report,
    required this.onSwitchToEdit,
  });

  final RulePipelineReport report;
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

    final bannerAccent = report.defaultsToProxy
        ? colorScheme.primary
        : mc.signalUp;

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
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      _orderBannerText(report),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    if (report.fakeIpEnabled)
                      MeridianPill(
                        text: 'FakeIP',
                        fg: mc.warning,
                        bg: mc.warningSoft,
                        mono: true,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 仅在超宽预览区（>= 760px）双列并排；普通桌面窗口用全宽分段标签彻底杜绝裁切。
              if (constraints.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _PipelineColumn(
                        idPrefix: 'dns',
                        title: 'DNS 规则',
                        subtitle: 'dns.rules → dns.final',
                        icon: Icons.dns_outlined,
                        pipeline: report.dns,
                        expandedKeys: _expandedKeys,
                        onToggleExpand: _toggleExpanded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _PipelineColumn(
                        idPrefix: 'route',
                        title: '路由规则',
                        subtitle: 'route.rules → route.final',
                        icon: Icons.alt_route_rounded,
                        pipeline: report.route,
                        expandedKeys: _expandedKeys,
                        onToggleExpand: _toggleExpanded,
                      ),
                    ),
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
                    child: _narrowTab == 0
                        ? _PipelineColumn(
                            idPrefix: 'dns',
                            title: 'DNS 规则',
                            subtitle: 'dns.rules → dns.final',
                            icon: Icons.dns_outlined,
                            pipeline: report.dns,
                            expandedKeys: _expandedKeys,
                            onToggleExpand: _toggleExpanded,
                          )
                        : _PipelineColumn(
                            idPrefix: 'route',
                            title: '路由规则',
                            subtitle: 'route.rules → route.final',
                            icon: Icons.alt_route_rounded,
                            pipeline: report.route,
                            expandedKeys: _expandedKeys,
                            onToggleExpand: _toggleExpanded,
                          ),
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
  });

  final String idPrefix;
  final String title;
  final String subtitle;
  final IconData icon;
  final RulePipeline pipeline;
  final Set<String> expandedKeys;
  final ValueChanged<String> onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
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
                      for (final stage in pipeline.stages) ...[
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
    this.onToggleExpand,
  });

  final RulePipelineStage stage;
  final bool expanded;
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
      color: colorScheme.surfaceContainerLow,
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
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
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
                              if (canExpand) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  expanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 16,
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
                          if (expanded && stage.details.length > 1) ...[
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                                          color: colorScheme.onSurfaceVariant,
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
