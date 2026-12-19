part of 'config_generator_tab.dart';

/// 专属「路由配置」分区：分流模式、兜底出口、规则源、核心开关、自定义策略与高级选项。
class _RoutingConfigPanel extends StatefulWidget {
  const _RoutingConfigPanel({
    required this.recipe,
    required this.lastProxyPolicy,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final GeneratorFinalPolicy lastProxyPolicy;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  State<_RoutingConfigPanel> createState() => _RoutingConfigPanelState();
}

class _RoutingConfigPanelState extends State<_RoutingConfigPanel> {
  bool _advancedRouteExpanded = false;
  bool _customRulesExpanded = false;

  @override
  void initState() {
    super.initState();
    _advancedRouteExpanded = _advancedRouteFieldCount(widget.recipe) > 0;
    _customRulesExpanded = _customDomainAndIpCount(widget.recipe) > 0;
  }

  int _advancedRouteFieldCount(ConfigGeneratorRecipe r) {
    var count = 0;
    if (r.routeDefaultInterface.trim().isNotEmpty) count++;
    if (r.routeDefaultMark != null && r.routeDefaultMark! > 0) count++;
    if (r.ruleSetDownloadDetour.trim().isNotEmpty) count++;
    if (r.ruleSetUpdateInterval.trim().isNotEmpty) count++;
    return count;
  }

  int _customDomainAndIpCount(ConfigGeneratorRecipe r) =>
      r.customDirectDomains.length +
      r.customDirectIps.length +
      r.customProxyDomains.length +
      r.customProxyIps.length +
      r.customRejectDomains.length +
      r.customRejectIps.length;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final r = widget.recipe;
    final onChanged = widget.onChanged;
    final advancedCount = _advancedRouteFieldCount(r);
    final customCount = _customDomainAndIpCount(r);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _RoutingModeCard(
          recipe: r,
          lastProxyPolicy: widget.lastProxyPolicy,
          onChanged: onChanged,
        ),
        const SizedBox(height: 12),
        MeridianCard(
          surface: MeridianCardSurface.solid,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MeridianSectionHeader(
                title: '兜底出口与规则源',
                icon: Icons.alt_route_rounded,
              ),
              const SizedBox(height: 12),
              Text(
                '兜底出口（未命中任何规则）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final policy in GeneratorFinalPolicy.values)
                    MeridianFilterChip(
                      label: policy.label,
                      selected: r.finalPolicy == policy,
                      onSelected: () =>
                          onChanged(r.copyWith(finalPolicy: policy)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _LabeledMiniSelect<GeneratorRuleSource>(
                label: '分流规则源',
                width: double.infinity,
                value: r.ruleSource,
                items: [
                  for (final src in GeneratorRuleSource.values)
                    DropdownMenuItem(value: src, child: Text(src.label)),
                ],
                onChanged: (v) {
                  if (v != null) onChanged(r.copyWith(ruleSource: v));
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        MeridianCard(
          surface: MeridianCardSurface.solid,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MeridianSectionHeader(
                title: '核心路由开关',
                icon: Icons.tune_rounded,
              ),
              const SizedBox(height: 6),
              _M3SwitchRow(
                label: '绕过局域网（私有 IP 与 .lan）',
                subtitle: '局域网私网网段与 .lan 等本地域名直连',
                value: r.bypassLan,
                onChanged: (v) => onChanged(r.copyWith(bypassLan: v)),
              ),
              _M3SwitchRow(
                label: '绕过中国大陆（域名与 IP）',
                subtitle: '国内常见域名后缀与大陆 IP 段直连',
                value: r.bypassChina,
                onChanged: (v) => onChanged(r.copyWith(bypassChina: v)),
              ),
              _M3SwitchRow(
                label: '进程匹配 (find_process)',
                subtitle: '按进程名或路径匹配流量规则（桌面端与 Android 生效）',
                value: r.findProcess,
                onChanged: (v) => onChanged(r.copyWith(findProcess: v)),
              ),
              _M3SwitchRow(
                label: '拦截广告域名',
                subtitle: '匹配常见广告与追踪域名并 reject',
                value: r.blockAds,
                onChanged: (v) => onChanged(r.copyWith(blockAds: v)),
              ),
              _M3SwitchRow(
                label: '屏蔽 QUIC (UDP 443)',
                subtitle: '强制浏览器回退 TCP 以提升稳定性',
                value: r.blockQuic,
                onChanged: (v) => onChanged(r.copyWith(blockQuic: v)),
              ),
              _M3SwitchRow(
                label: '协议嗅探',
                subtitle: '从连接流量识别域名与协议（sniff）',
                value: r.enableSniff,
                onChanged: (v) => onChanged(r.copyWith(enableSniff: v)),
              ),
              _M3SwitchRow(
                label: '劫持 DNS 请求',
                subtitle: '接管 53 端口查询至内置 DNS 模块',
                value: r.enableHijackDns,
                onChanged: (v) => onChanged(r.copyWith(enableHijackDns: v)),
              ),
              _M3SwitchRow(
                label: '自动探测出口网卡',
                subtitle: 'auto_detect_interface 防止 TUN 回环',
                value: r.routeAutoDetectInterface,
                onChanged: (v) =>
                    onChanged(r.copyWith(routeAutoDetectInterface: v)),
              ),
              _M3SwitchRow(
                label: '合并「路由与 DNS」自定义规则',
                subtitle: '附带应用设置页中的用户规则',
                value: r.includeSettingsUserRules,
                onChanged: (v) =>
                    onChanged(r.copyWith(includeSettingsUserRules: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _CustomRouteRulesCard(recipe: r, onChanged: onChanged),
        const SizedBox(height: 12),
        _CollapsibleSectionCard(
          title: '高级路由与规则集',
          subtitle: advancedCount == 0
              ? '出口网卡、路由标记、规则集下载出站与更新周期'
              : '已自定义 $advancedCount 项高级参数',
          icon: Icons.settings_ethernet_rounded,
          badge: advancedCount > 0
              ? MeridianPill(
                  text: '$advancedCount',
                  fg: colorScheme.onSecondaryContainer,
                  bg: colorScheme.secondaryContainer,
                  mono: true,
                )
              : null,
          expanded: _advancedRouteExpanded,
          onToggle: () => setState(
            () => _advancedRouteExpanded = !_advancedRouteExpanded,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final ifaceField = _InlineTextField(
                    label: '指定出口网卡 (default_interface)',
                    value: r.routeDefaultInterface,
                    hint: '留空自动选择，如 eth0 / en0',
                    allowEmpty: true,
                    onCommitted: (text) => onChanged(
                      r.copyWith(routeDefaultInterface: text.trim()),
                    ),
                  );
                  final markField = _InlineTextField(
                    label: '路由标记 (default_mark)',
                    value: r.routeDefaultMark?.toString() ?? '',
                    hint: '数字，留空不设置',
                    keyboardType: TextInputType.number,
                    minimum: 1,
                    maximum: 2147483647,
                    allowEmpty: true,
                    onCommitted: (text) {
                      final trimmed = text.trim();
                      onChanged(
                        r.copyWith(
                          routeDefaultMark: trimmed.isEmpty
                              ? null
                              : int.tryParse(trimmed),
                        ),
                      );
                    },
                  );
                  if (constraints.maxWidth < 340) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ifaceField,
                        const SizedBox(height: 10),
                        markField,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: ifaceField),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: markField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final detourField = _InlineTextField(
                    label: '规则集下载出站 (download_detour)',
                    value: r.ruleSetDownloadDetour,
                    hint: '留空默认走主代理',
                    allowEmpty: true,
                    onCommitted: (text) => onChanged(
                      r.copyWith(ruleSetDownloadDetour: text.trim()),
                    ),
                  );
                  final intervalField = _InlineTextField(
                    label: '规则集更新周期',
                    value: r.ruleSetUpdateInterval,
                    hint: '如 1d / 12h',
                    allowEmpty: true,
                    onCommitted: (text) => onChanged(
                      r.copyWith(ruleSetUpdateInterval: text.trim()),
                    ),
                  );
                  if (constraints.maxWidth < 340) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        detourField,
                        const SizedBox(height: 10),
                        intervalField,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: detourField),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: intervalField),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _CollapsibleSectionCard(
          title: '自定义域名与 IP 规则',
          subtitle: customCount == 0
              ? '按域名后缀或 IP CIDR 强制直连、代理或拦截'
              : '已配置 $customCount 条域名 / IP 规则',
          icon: Icons.rule_folder_outlined,
          badge: customCount > 0
              ? MeridianPill(
                  text: '$customCount',
                  fg: colorScheme.onSecondaryContainer,
                  bg: colorScheme.secondaryContainer,
                  mono: true,
                )
              : null,
          expanded: _customRulesExpanded,
          onToggle: () =>
              setState(() => _customRulesExpanded = !_customRulesExpanded),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _KeywordListField(
                label: '强制直连域名后缀',
                hint: '例如：example.cn, lan.internal',
                helperText: '逗号或换行分隔，同时写入路由与 DNS 直连规则',
                keywords: r.customDirectDomains,
                minLines: 2,
                maxLines: 4,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customDirectDomains: list)),
              ),
              const SizedBox(height: 10),
              _KeywordListField(
                label: '强制直连 IP CIDR',
                hint: '例如：192.168.100.0/24, 10.20.0.0/16',
                helperText: '逗号或换行分隔，匹配目标 IP 直接放行',
                keywords: r.customDirectIps,
                minLines: 1,
                maxLines: 3,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customDirectIps: list)),
              ),
              const SizedBox(height: 12),
              _KeywordListField(
                label: '强制代理域名后缀',
                hint: '例如：openai.com, github.com',
                helperText: '路由指向主代理出口；黑名单模式同步远程 DNS',
                keywords: r.customProxyDomains,
                minLines: 2,
                maxLines: 4,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customProxyDomains: list)),
              ),
              const SizedBox(height: 10),
              _KeywordListField(
                label: '强制代理 IP CIDR',
                hint: '例如：1.1.1.1/32, 8.8.8.0/24',
                helperText: '逗号或换行分隔，匹配目标 IP 走主代理出口',
                keywords: r.customProxyIps,
                minLines: 1,
                maxLines: 3,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customProxyIps: list)),
              ),
              const SizedBox(height: 12),
              _KeywordListField(
                label: '强制拦截域名后缀',
                hint: '例如：ads.example.com',
                helperText: '优先级最高，DNS 与路由均执行 reject',
                keywords: r.customRejectDomains,
                minLines: 2,
                maxLines: 4,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customRejectDomains: list)),
              ),
              const SizedBox(height: 10),
              _KeywordListField(
                label: '强制拦截 IP CIDR',
                hint: '例如：203.0.113.0/24',
                helperText: '逗号或换行分隔，匹配目标 IP 直接 reject',
                keywords: r.customRejectIps,
                minLines: 1,
                maxLines: 3,
                onCommitted: (list) =>
                    onChanged(r.copyWith(customRejectIps: list)),
              ),
            ],
          ),
        ),
      ],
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
      recipe.customGroups.isEmpty &&
      recipe.customProxyDomains.isEmpty;

  String get _contextNote {
    if (_hasRuleOverride) {
      return '已设置高级覆盖，实际生效顺序与最终出口以右侧规则链路及 JSON 为准。';
    }
    if (!recipe.enableDns) {
      return recipe.finalPolicy.defaultsToProxy
          ? '已关闭 DNS：路由按「国内直连优先 → 国际代理 → 兜底代理」生效。'
          : '已关闭 DNS：路由按「国际代理优先 → 国内直连 → 兜底直连」生效。';
    }
    if (_blacklistOfflineRisk) {
      return '黑名单模式下离线规则未勾选应用/自定义组，建议切换为 .srs 规则集或添加强制代理域名。';
    }
    if (recipe.finalPolicy.defaultsToProxy) {
      final base = '出站域名通过 default_domain_resolver 解析，无需节点引导规则；';
      return recipe.enableFakeIp
          ? '$base国内域名直连 DNS，其余 A/AAAA 由 FakeIP 接管，兜底走代理。'
          : '$base国内域名优先直连，未命中规则默认走代理与远程 DNS。';
    }
    return '国际/应用优先代理并前置节点域名引导解析；未命中规则默认直连与直连 DNS。';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final whitelist = recipe.finalPolicy.defaultsToProxy;
    final useGrouped =
        recipe.enableRegionGroups || recipe.enabledAppGroupIds.isNotEmpty;
    final warn = _hasRuleOverride || _blacklistOfflineRisk;

    final whitelistTile = _ModeOptionTile(
      title: '白名单模式',
      badge: '默认代理 · 绕过大陆',
      selected: whitelist,
      accent: colorScheme.primary,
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
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.swap_vert_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '分流模式',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              MeridianPill(
                text: '自上而下生效',
                icon: Icons.south_rounded,
                fg: colorScheme.onSecondaryContainer,
                bg: colorScheme.secondaryContainer,
              ),
            ],
          ),
          const SizedBox(height: 12),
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
                  const SizedBox(width: 10),
                  Expanded(child: blacklistTile),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: warn
                  ? mc.warningSoft
                  : colorScheme.surfaceContainerHighest.withValues(alpha: 0.48),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  warn
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline_rounded,
                  size: 15,
                  color: warn ? mc.warning : colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    _contextNote,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: warn ? mc.warning : colorScheme.onSurfaceVariant,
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
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.08)
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Semantics(
          selected: selected,
          button: true,
          child: AnimatedContainer(
            duration: duration,
            curve: MeridianMotion.standard,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? accent : colorScheme.outlineVariant,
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
                          color: selected
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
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
                            color: colorScheme.onSurface,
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
                        height: 6,
                        color: colorScheme.outlineVariant,
                      ),
                    ),
                ],
                const SizedBox(height: 7),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surface.withValues(
                      alpha: selected ? 0.88 : 0.55,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    fallbackLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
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

class _DnsSettingsCard extends StatelessWidget {
  const _DnsSettingsCard({required this.recipe, required this.onChanged});

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final r = recipe;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            title: 'DNS 服务器与解析',
            icon: Icons.dns_outlined,
            badge: r.enableDns && r.enableFakeIp
                ? MeridianPill(
                    text: 'FakeIP',
                    fg: mc.warning,
                    bg: mc.warningSoft,
                    mono: true,
                  )
                : null,
          ),
          const SizedBox(height: 8),
          _M3SwitchRow(
            label: '启用 DNS 分流',
            subtitle: '按规则分离直连与远程解析',
            value: r.enableDns,
            onChanged: (v) => onChanged(r.copyWith(enableDns: v)),
          ),
          MeridianExpandable(
            expanded: r.enableDns,
            unmountWhenCollapsed: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _M3SwitchRow(
                  label: '启用 FakeIP',
                  subtitle: '减少 DNS 泄漏并加快代理握手',
                  value: r.enableFakeIp,
                  onChanged: (v) => onChanged(r.copyWith(enableFakeIp: v)),
                ),
                const SizedBox(height: 10),
                _InlineTextField(
                  label: '直连 DNS（国内域名）',
                  value: r.directDns,
                  hint: '223.5.5.5',
                  onCommitted: (text) {
                    if (text.trim().isNotEmpty) {
                      onChanged(r.copyWith(directDns: text.trim()));
                    }
                  },
                ),
                const SizedBox(height: 10),
                _InlineTextField(
                  label: '远程 DNS（国际 / 代理域名）',
                  value: r.remoteDns,
                  hint: 'https://1.1.1.1/dns-query',
                  onCommitted: (text) {
                    if (text.trim().isNotEmpty) {
                      onChanged(r.copyWith(remoteDns: text.trim()));
                    }
                  },
                ),
                const SizedBox(height: 10),
                _LabeledMiniSelect<String>(
                  label: '解析策略',
                  width: double.infinity,
                  value: r.dnsStrategy,
                  items: const [
                    DropdownMenuItem(
                      value: 'prefer_ipv4',
                      child: Text('prefer_ipv4'),
                    ),
                    DropdownMenuItem(
                      value: 'ipv4_only',
                      child: Text('ipv4_only'),
                    ),
                    DropdownMenuItem(
                      value: 'prefer_ipv6',
                      child: Text('prefer_ipv6'),
                    ),
                    DropdownMenuItem(
                      value: 'ipv6_only',
                      child: Text('ipv6_only'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) onChanged(r.copyWith(dnsStrategy: v));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InboundControlCard extends StatefulWidget {
  const _InboundControlCard({required this.recipe, required this.onChanged});

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  State<_InboundControlCard> createState() => _InboundControlCardState();
}

class _InboundControlCardState extends State<_InboundControlCard> {
  bool _advancedExpanded = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final r = widget.recipe;
    final apiSummary = 'API ${r.clashApiListen} · ${r.clashApiDefaultMode}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          surface: MeridianCardSurface.solid,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MeridianSectionHeader(
                title: '入站设置',
                icon: Icons.router_outlined,
              ),
              const SizedBox(height: 6),
              _M3SwitchRow(
                label: 'Mixed 混合代理',
                subtitle: '同时提供 HTTP / SOCKS5 本地代理端口',
                value: r.enableMixedInbound,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(enableMixedInbound: v)),
              ),
              MeridianExpandable(
                expanded: r.enableMixedInbound,
                unmountWhenCollapsed: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: _LabeledMiniSelect<String>(
                          label: 'Mixed 监听',
                          width: double.infinity,
                          value:
                              const {
                                '127.0.0.1',
                                '0.0.0.0',
                              }.contains(r.mixedListen)
                              ? r.mixedListen
                              : '127.0.0.1',
                          items: const [
                            DropdownMenuItem(
                              value: '127.0.0.1',
                              child: Text('127.0.0.1 (仅本机)'),
                            ),
                            DropdownMenuItem(
                              value: '0.0.0.0',
                              child: Text('0.0.0.0 (局域网)'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              widget.onChanged(r.copyWith(mixedListen: v));
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: _InlineTextField(
                          label: 'Mixed 端口',
                          minimum: 1,
                          value: '${r.mixedPort}',
                          keyboardType: TextInputType.number,
                          onCommitted: (text) => widget.onChanged(
                            r.copyWith(mixedPort: int.parse(text)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: colorScheme.outlineVariant),
              _M3SwitchRow(
                label: 'TUN 虚拟网卡',
                subtitle: '接管全局系统流量与 UDP',
                value: r.enableTunInbound,
                onChanged: (v) =>
                    widget.onChanged(r.copyWith(enableTunInbound: v)),
              ),
              MeridianExpandable(
                expanded: r.enableTunInbound,
                unmountWhenCollapsed: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: _LabeledMiniSelect<String>(
                              label: 'TUN 协议栈',
                              width: double.infinity,
                              value: r.tunStack,
                              items: const [
                                DropdownMenuItem(
                                  value: 'mixed',
                                  child: Text('mixed'),
                                ),
                                DropdownMenuItem(
                                  value: 'system',
                                  child: Text('system'),
                                ),
                                DropdownMenuItem(
                                  value: 'gvisor',
                                  child: Text('gvisor'),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  widget.onChanged(r.copyWith(tunStack: v));
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: _InlineTextField(
                              label: 'MTU',
                              minimum: 1280,
                              value: '${r.tunMtu}',
                              keyboardType: TextInputType.number,
                              onCommitted: (text) => widget.onChanged(
                                r.copyWith(tunMtu: int.parse(text)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _M3SwitchRow(
                        label: 'auto_route',
                        subtitle: '自动添加系统路由表',
                        value: r.tunAutoRoute,
                        onChanged: (v) =>
                            widget.onChanged(r.copyWith(tunAutoRoute: v)),
                      ),
                      _M3SwitchRow(
                        label: 'strict_route',
                        subtitle: '严格路由防止绕行与泄漏',
                        value: r.tunStrictRoute,
                        onChanged: (v) =>
                            widget.onChanged(r.copyWith(tunStrictRoute: v)),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: colorScheme.outlineVariant),
              _M3SwitchRow(
                label: '启用 IPv6',
                subtitle: '允许入站与 DNS 处理 IPv6 流量',
                value: r.enableIpv6,
                onChanged: (v) => widget.onChanged(r.copyWith(enableIpv6: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _CollapsibleSectionCard(
          title: '控制面与外部面板（高级）',
          subtitle: apiSummary,
          icon: Icons.admin_panel_settings_outlined,
          expanded: _advancedExpanded,
          onToggle: () =>
              setState(() => _advancedExpanded = !_advancedExpanded),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: _InlineTextField(
                      label: 'Clash API 监听',
                      value: r.clashApiListen,
                      hint: '127.0.0.1:19090',
                      onCommitted: (text) {
                        if (text.trim().isNotEmpty) {
                          widget.onChanged(
                            r.copyWith(clashApiListen: text.trim()),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: _LabeledMiniSelect<String>(
                      label: '默认模式',
                      width: double.infinity,
                      value: r.clashApiDefaultMode,
                      items: const [
                        DropdownMenuItem(value: 'rule', child: Text('rule')),
                        DropdownMenuItem(
                          value: 'global',
                          child: Text('global'),
                        ),
                        DropdownMenuItem(
                          value: 'direct',
                          child: Text('direct'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          widget.onChanged(r.copyWith(clashApiDefaultMode: v));
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _InlineTextField(
                label: 'API Secret（可选）',
                value: r.clashApiSecret,
                hint: '留空沿用设置',
                obscureText: true,
                allowEmpty: true,
                onCommitted: (text) =>
                    widget.onChanged(r.copyWith(clashApiSecret: text.trim())),
              ),
              const SizedBox(height: 10),
              _InlineTextField(
                label: '外部面板目录（external_ui）',
                value: r.clashApiExternalUi,
                hint: '留空不加载面板',
                allowEmpty: true,
                onCommitted: (value) =>
                    widget.onChanged(r.copyWith(clashApiExternalUi: value)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ProbeSettings extends StatelessWidget {
  const _ProbeSettings({required this.recipe, required this.onChanged});
  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianSectionHeader(
            title: '测速参数',
            icon: Icons.speed_rounded,
          ),
          const SizedBox(height: 4),
          Text(
            '作用于所有 URLTest 组（auto、地区组与自定义组）。',
            style: TextStyle(
              color: colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 12),
          _InlineTextField(
            label: '测速地址',
            value: recipe.autoTestUrl,
            hint: '留空沿用本机测速地址',
            allowEmpty: true,
            onCommitted: (v) => onChanged(recipe.copyWith(autoTestUrl: v)),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _InlineTextField(
                  label: '测速间隔',
                  value: recipe.autoInterval,
                  hint: '3m',
                  onCommitted: (v) =>
                      onChanged(recipe.copyWith(autoInterval: v)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _InlineTextField(
                  label: '切换容差（ms）',
                  value: recipe.autoTolerance.toString(),
                  keyboardType: TextInputType.number,
                  minimum: 0,
                  maximum: 5000,
                  onCommitted: (v) =>
                      onChanged(recipe.copyWith(autoTolerance: int.parse(v))),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

List<String> _availableRouteOutbounds(ConfigGeneratorRecipe recipe) {
  final out = <String>[];
  final seen = <String>{};
  void add(String tag) {
    final trimmed = tag.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) out.add(trimmed);
  }

  for (final base in const [
    'connect',
    'final',
    'proxy',
    'auto',
    'direct',
    'reject',
  ]) {
    add(base);
  }
  for (final id in recipe.enabledAppGroupIds) {
    add('app-$id');
  }
  for (final g in recipe.customGroups) {
    add(g.tag);
  }
  if (recipe.enableRegionGroups) {
    for (final region in regionCatalog) {
      add(region.groupTag);
    }
  }
  return out;
}

List<String> _availableDnsServers(ConfigGeneratorRecipe recipe) => <String>[
  'dns-direct',
  'dns-remote',
  'dns-local',
  if (recipe.enableFakeIp) 'dns-fakeip',
];

List<String> _availableGeneratorRuleSets(ConfigGeneratorRecipe recipe) {
  if (recipe.ruleSource != GeneratorRuleSource.srsRuleSets) {
    return const <String>[];
  }
  return <String>[
    if (recipe.blockAds) 'category-ads-all',
    if (recipe.bypassChina) 'geosite-cn',
    if (recipe.bypassChina) 'geoip-cn',
    'geosite-geolocation-!cn',
  ];
}

String _formatCompactTokens(List<String> items) {
  if (items.length <= 2) return items.join(', ');
  return '${items.take(2).join(', ')} 等 ${items.length} 项';
}

String _summarizeDnsRule(DnsRule rule) {
  final parts = <String>[
    if (rule.domains.isNotEmpty) 'domain: ${_formatCompactTokens(rule.domains)}',
    if (rule.domainSuffixes.isNotEmpty)
      'suffix: ${_formatCompactTokens(rule.domainSuffixes)}',
    if (rule.domainKeywords.isNotEmpty)
      'keyword: ${_formatCompactTokens(rule.domainKeywords)}',
    if (rule.domainRegexes.isNotEmpty) 'regex(${rule.domainRegexes.length})',
    if (rule.ruleSets.isNotEmpty)
      'rule_set: ${_formatCompactTokens(rule.ruleSets)}',
    if (rule.queryTypes.isNotEmpty) 'qtype: ${rule.queryTypes.join('/')}',
    if (rule.networks.isNotEmpty) 'network: ${rule.networks.join('/')}',
    if (rule.protocols.isNotEmpty) 'protocol: ${rule.protocols.join('/')}',
    if (rule.inboundTags.isNotEmpty)
      'inbound: ${_formatCompactTokens(rule.inboundTags)}',
    if (rule.processName != null && rule.processName!.isNotEmpty)
      'process: ${rule.processName}',
    if (rule.clashMode != null && rule.clashMode!.isNotEmpty)
      'mode: ${rule.clashMode}',
  ];
  final matcher = parts.isEmpty ? '全部查询' : parts.join(' · ');
  final prefix = rule.invert ? 'NOT ($matcher)' : matcher;
  final target = switch (rule.action) {
    DnsRuleAction.route => rule.server,
    DnsRuleAction.routeOptions => 'route-options',
    DnsRuleAction.reject =>
      rule.rejectMethod == null ? 'reject' : 'reject(${rule.rejectMethod})',
    DnsRuleAction.predefined =>
      rule.predefinedRcode == null
          ? 'predefined'
          : 'predefined(${rule.predefinedRcode})',
    DnsRuleAction.evaluate => 'evaluate:${rule.server}',
    DnsRuleAction.respond => 'respond',
  };
  return '$prefix → $target';
}

String _summarizeRouteRule(RouteRule rule) {
  final parts = <String>[
    if (rule.domains.isNotEmpty) 'domain: ${_formatCompactTokens(rule.domains)}',
    if (rule.domainSuffixes.isNotEmpty)
      'suffix: ${_formatCompactTokens(rule.domainSuffixes)}',
    if (rule.domainKeywords.isNotEmpty)
      'keyword: ${_formatCompactTokens(rule.domainKeywords)}',
    if (rule.domainRegexes.isNotEmpty) 'regex(${rule.domainRegexes.length})',
    if (rule.ruleSets.isNotEmpty)
      'rule_set: ${_formatCompactTokens(rule.ruleSets)}',
    if (rule.ipCidrs.isNotEmpty)
      'ip_cidr: ${_formatCompactTokens(rule.ipCidrs)}',
    if (rule.sourceIpCidrs.isNotEmpty)
      'src_ip: ${_formatCompactTokens(rule.sourceIpCidrs)}',
    if (rule.ipIsPrivate) 'ip_is_private',
    if (rule.ports.isNotEmpty) 'port: ${rule.ports.join(',')}',
    if (rule.portRanges.isNotEmpty)
      'port_range: ${_formatCompactTokens(rule.portRanges)}',
    if (rule.networks.isNotEmpty) 'network: ${rule.networks.join('/')}',
    if (rule.protocols.isNotEmpty) 'protocol: ${rule.protocols.join('/')}',
    if (rule.inboundTags.isNotEmpty)
      'inbound: ${_formatCompactTokens(rule.inboundTags)}',
    if (rule.processName != null && rule.processName!.isNotEmpty)
      'process: ${rule.processName}',
    if (rule.processPath != null && rule.processPath!.isNotEmpty)
      'path: ${rule.processPath}',
    if (rule.packageName != null && rule.packageName!.isNotEmpty)
      'pkg: ${rule.packageName}',
    if (rule.clashMode != null && rule.clashMode!.isNotEmpty)
      'mode: ${rule.clashMode}',
  ];
  final matcher = parts.isEmpty ? '全部流量' : parts.join(' · ');
  final prefix = rule.invert ? 'NOT ($matcher)' : matcher;
  final action = rule.effectiveAction;
  final target = switch (action) {
    RouteRuleAction.route => rule.outbound ?? 'proxy',
    RouteRuleAction.routeOptions => 'route-options',
    RouteRuleAction.bypass =>
      rule.outbound == null ? 'bypass' : 'bypass:${rule.outbound}',
    RouteRuleAction.reject =>
      rule.rejectMethod == null ? 'reject' : 'reject(${rule.rejectMethod})',
    RouteRuleAction.hijackDns => 'hijack-dns',
    RouteRuleAction.sniff => 'sniff',
    RouteRuleAction.resolve =>
      rule.resolveServer == null ? 'resolve' : 'resolve:${rule.resolveServer}',
  };
  return '$prefix → $target';
}

class _CustomRouteRulesCard extends StatelessWidget {
  const _CustomRouteRulesCard({
    required this.recipe,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  Future<void> _addRule(BuildContext context) async {
    final created = await showMeridianDialog<RouteRule>(
      context: context,
      builder: (_) => RouteRuleEditorDialog(
        title: '添加路由策略',
        initial: RouteRule(
          id: 'gen-route-${DateTime.now().millisecondsSinceEpoch}',
          outbound: recipe.enableRegionGroups ||
                  recipe.enabledAppGroupIds.isNotEmpty
              ? 'connect'
              : 'proxy',
          enabled: true,
        ),
        availableOutbounds: _availableRouteOutbounds(recipe),
        availableDnsServers: _availableDnsServers(recipe),
        availableRuleSets: _availableGeneratorRuleSets(recipe),
      ),
    );
    if (created == null) return;
    onChanged(
      recipe.copyWith(
        customRouteRules: <RouteRule>[...recipe.customRouteRules, created],
      ),
    );
  }

  Future<void> _editRule(BuildContext context, RouteRule rule) async {
    final edited = await showMeridianDialog<RouteRule>(
      context: context,
      builder: (_) => RouteRuleEditorDialog(
        title: '编辑路由策略',
        initial: rule,
        availableOutbounds: _availableRouteOutbounds(recipe),
        availableDnsServers: _availableDnsServers(recipe),
        availableRuleSets: _availableGeneratorRuleSets(recipe),
      ),
    );
    if (edited == null) return;
    onChanged(
      recipe.copyWith(
        customRouteRules: <RouteRule>[
          for (final item in recipe.customRouteRules)
            item.id == rule.id ? edited : item,
        ],
      ),
    );
  }

  void _toggleRule(RouteRule rule, bool enabled) {
    onChanged(
      recipe.copyWith(
        customRouteRules: <RouteRule>[
          for (final item in recipe.customRouteRules)
            item.id == rule.id ? item.copyWith(enabled: enabled) : item,
        ],
      ),
    );
  }

  void _deleteRule(RouteRule rule) {
    onChanged(
      recipe.copyWith(
        customRouteRules: recipe.customRouteRules
            .where((item) => item.id != rule.id)
            .toList(growable: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final rules = recipe.customRouteRules;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.playlist_add_check_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '自定义路由策略',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (rules.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    MeridianPill(
                      text: '${rules.length}',
                      fg: colorScheme.onSecondaryContainer,
                      bg: colorScheme.secondaryContainer,
                      mono: true,
                    ),
                  ],
                ],
              ),
              FilledButton.tonalIcon(
                onPressed: () => _addRule(context),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('添加路由策略', style: TextStyle(fontSize: 12.5)),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (rules.isEmpty)
            Text(
              '暂无自定义路由策略。可按域名、IP、进程名、协议或端口精准分流到任意策略组。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted, height: 1.45),
            )
          else
            for (final (i, rule) in rules.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              _CustomRuleItemTile(
                summary: _summarizeRouteRule(rule),
                enabled: rule.enabled,
                onToggle: (v) => _toggleRule(rule, v),
                onEdit: () => _editRule(context, rule),
                onDelete: () => _deleteRule(rule),
              ),
            ],
        ],
      ),
    );
  }
}

class _CustomDnsRulesCard extends StatelessWidget {
  const _CustomDnsRulesCard({
    required this.recipe,
    required this.onChanged,
  });

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  Future<void> _addRule(BuildContext context) async {
    final servers = _availableDnsServers(recipe);
    final created = await showMeridianDialog<DnsRule>(
      context: context,
      builder: (_) => DnsRuleEditorDialog(
        title: '添加 DNS 策略',
        initial: DnsRule(
          id: 'gen-dns-${DateTime.now().millisecondsSinceEpoch}',
          server: servers.first,
          enabled: true,
        ),
        availableServers: servers,
        availableRuleSets: _availableGeneratorRuleSets(recipe),
      ),
    );
    if (created == null) return;
    onChanged(
      recipe.copyWith(
        customDnsRules: <DnsRule>[...recipe.customDnsRules, created],
      ),
    );
  }

  Future<void> _editRule(BuildContext context, DnsRule rule) async {
    final edited = await showMeridianDialog<DnsRule>(
      context: context,
      builder: (_) => DnsRuleEditorDialog(
        title: '编辑 DNS 策略',
        initial: rule,
        availableServers: _availableDnsServers(recipe),
        availableRuleSets: _availableGeneratorRuleSets(recipe),
      ),
    );
    if (edited == null) return;
    onChanged(
      recipe.copyWith(
        customDnsRules: <DnsRule>[
          for (final item in recipe.customDnsRules)
            item.id == rule.id ? edited : item,
        ],
      ),
    );
  }

  void _toggleRule(DnsRule rule, bool enabled) {
    onChanged(
      recipe.copyWith(
        customDnsRules: <DnsRule>[
          for (final item in recipe.customDnsRules)
            item.id == rule.id ? item.copyWith(enabled: enabled) : item,
        ],
      ),
    );
  }

  void _deleteRule(DnsRule rule) {
    onChanged(
      recipe.copyWith(
        customDnsRules: recipe.customDnsRules
            .where((item) => item.id != rule.id)
            .toList(growable: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final rules = recipe.customDnsRules;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.manage_search_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '自定义 DNS 策略',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (rules.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    MeridianPill(
                      text: '${rules.length}',
                      fg: colorScheme.onSecondaryContainer,
                      bg: colorScheme.secondaryContainer,
                      mono: true,
                    ),
                  ],
                ],
              ),
              FilledButton.tonalIcon(
                onPressed: recipe.enableDns ? () => _addRule(context) : null,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('添加 DNS 策略', style: TextStyle(fontSize: 12.5)),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 32),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!recipe.enableDns)
            Text(
              '当前已关闭 DNS 分流，开启后可添加并生效自定义 DNS 策略。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted, height: 1.45),
            )
          else if (rules.isEmpty)
            Text(
              '暂无自定义 DNS 策略。可针对指定域名、查询类型或规则集指定解析服务器或拒绝解析。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted, height: 1.45),
            )
          else
            for (final (i, rule) in rules.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              _CustomRuleItemTile(
                summary: _summarizeDnsRule(rule),
                enabled: rule.enabled,
                onToggle: (v) => _toggleRule(rule, v),
                onEdit: () => _editRule(context, rule),
                onDelete: () => _deleteRule(rule),
              ),
            ],
        ],
      ),
    );
  }
}

class _CustomRuleItemTile extends StatelessWidget {
  const _CustomRuleItemTile({
    required this.summary,
    required this.enabled,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final String summary;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final sep = summary.lastIndexOf(' → ');
    final criteria = sep >= 0 ? summary.substring(0, sep) : summary;
    final target = sep >= 0 ? summary.substring(sep + 3) : null;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(
          alpha: enabled ? 0.48 : 0.24,
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: enabled ? 1.0 : 0.6,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Transform.scale(
            scale: 0.78,
            alignment: Alignment.centerLeft,
            child: Switch(
              value: enabled,
              onChanged: onToggle,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Opacity(
              opacity: enabled ? 1.0 : 0.55,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    criteria,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 11.5,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (target != null) ...[
                    const SizedBox(height: 3),
                    MeridianPill(
                      text: '→ $target',
                      fg: target.startsWith('reject')
                          ? mc.danger
                          : target == 'direct' || target == 'dns-direct' || target == 'dns-local'
                          ? mc.signalUp
                          : colorScheme.primary,
                      bg: target.startsWith('reject')
                          ? mc.dangerSoft
                          : target == 'direct' || target == 'dns-direct' || target == 'dns-local'
                          ? mc.signalUpSoft
                          : colorScheme.primaryContainer.withValues(alpha: 0.55),
                      mono: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: '编辑策略',
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 17),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
          ),
          IconButton(
            tooltip: '删除策略',
            onPressed: onDelete,
            icon: Icon(Icons.delete_outline_rounded, size: 17, color: mc.danger),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

/// 紧凑 M3 开关行：无多余嵌套边框，适配 360px 窄屏。
class _M3SwitchRow extends StatelessWidget {
  const _M3SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.badge,
  });

  final String label;
  final String? subtitle;
  final Widget? badge;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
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
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      ?badge,
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Transform.scale(
              scale: 0.86,
              alignment: Alignment.centerRight,
              child: Switch(
                value: value,
                onChanged: onChanged,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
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
    this.badge,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final duration = MeridianMotion.duration(context, MeridianMotion.short2);
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      icon,
                      size: 16,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                            if (badge != null) ...[
                              const SizedBox(width: 6),
                              badge!,
                            ],
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0.0,
                    duration: duration,
                    curve: MeridianMotion.standard,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          MeridianExpandable(
            expanded: expanded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Divider(height: 1, color: colorScheme.outlineVariant),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: child,
                ),
              ],
            ),
          ),
        ],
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
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 5),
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
    this.helperText,
    this.minLines = 1,
    this.maxLines = 2,
    this.trailingActionLabel,
    this.onTrailingAction,
  });

  final String label;
  final String hint;
  final String? helperText;
  final List<String> keywords;
  final int minLines;
  final int maxLines;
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
    if (oldWidget.keywords.join(', ') != joined &&
        _tokens.join(', ') != joined) {
      _ctrl.text = joined;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<String> get _tokens => _ctrl.text
      .split(RegExp(r'[,，\n|]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  void _commit() {
    final tokens = _tokens;
    if (tokens.join(', ') != widget.keywords.join(', ')) {
      widget.onCommitted(tokens);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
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
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (widget.trailingActionLabel != null &&
                widget.onTrailingAction != null)
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: widget.onTrailingAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Text(
                    widget.trailingActionLabel!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 5),
        TextField(
          controller: _ctrl,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          style: MeridianTheme.mono(size: 12, color: colorScheme.onSurface),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            helperText: widget.helperText,
            helperMaxLines: widget.helperText == null ? null : 2,
            helperStyle: TextStyle(fontSize: 11, color: mc.inkMuted),
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
            ),
          ),
          onChanged: (_) => _commit(),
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
    this.obscureText = false,
    this.minimum,
    this.maximum = 65535,
    this.allowEmpty = false,
  });

  final String label;
  final String value;
  final String? hint;
  final TextInputType? keyboardType;
  final bool obscureText;
  final int? minimum;
  final int maximum;
  final bool allowEmpty;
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
    final value = _ctrl.text.trim();
    if (value == widget.value.trim()) return;
    final min = widget.minimum;
    final number = int.tryParse(value);
    String? reason;
    if (value.isEmpty && widget.allowEmpty) {
      widget.onCommitted(value);
      return;
    }
    if (min != null &&
        (number == null || number < min || number > widget.maximum)) {
      reason = '应为 $min 到 ${widget.maximum} 之间的整数';
    } else if (value.isEmpty && !widget.obscureText && !widget.allowEmpty) {
      reason = '不能为空';
    }
    if (reason != null) {
      _ctrl.text = widget.value;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${widget.label}$reason，已恢复上次的值')));
      return;
    }
    widget.onCommitted(value);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: _ctrl,
          keyboardType: widget.keyboardType,
          obscureText: widget.obscureText,
          style: MeridianTheme.mono(size: 12, color: colorScheme.onSurface),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.45,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.outlineVariant),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
            ),
          ),
          onSubmitted: (_) => _commit(),
          onTapOutside: (_) => _commit(),
        ),
      ],
    );
  }
}
