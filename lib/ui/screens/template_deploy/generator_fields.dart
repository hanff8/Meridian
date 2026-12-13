part of 'config_generator_tab.dart';

class _InboundControlCard extends StatefulWidget {
  const _InboundControlCard({required this.recipe, required this.onChanged});

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  State<_InboundControlCard> createState() => _InboundControlCardState();
}

class _InboundControlCardState extends State<_InboundControlCard> {
  bool _expanded = true;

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
          const SizedBox(height: 10),
          _InlineTextField(
            label: '外部面板目录（external_ui）',
            value: r.clashApiExternalUi,
            hint: '留空不加载面板',
            allowEmpty: true,
            onCommitted: (value) =>
                widget.onChanged(r.copyWith(clashApiExternalUi: value)),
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
                SizedBox(
                  width: 112,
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
                    minimum: 1280,
                    value: '${r.tunMtu}',
                    keyboardType: TextInputType.number,
                    onCommitted: (text) =>
                        widget.onChanged(r.copyWith(tunMtu: int.parse(text))),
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
                  hint: '留空沿用设置',
                  obscureText: true,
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

class _DnsRoutingCard extends StatelessWidget {
  const _DnsRoutingCard({required this.recipe, required this.onChanged});

  final ConfigGeneratorRecipe recipe;
  final ValueChanged<ConfigGeneratorRecipe> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final r = recipe;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MeridianSectionHeader(
                title: '分流规则配置',
                icon: Icons.alt_route_rounded,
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
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  _CompactToggle(
                    label: '绕过局域网与大陆',
                    value: r.bypassLanAndChina,
                    onChanged: (v) =>
                        onChanged(r.copyWith(bypassLanAndChina: v)),
                  ),
                  _CompactToggle(
                    label: '拦截广告域名',
                    value: r.blockAds,
                    onChanged: (v) => onChanged(r.copyWith(blockAds: v)),
                  ),
                  _CompactToggle(
                    label: '合并「路由与 DNS」自定义规则',
                    value: r.includeSettingsUserRules,
                    onChanged: (v) =>
                        onChanged(r.copyWith(includeSettingsUserRules: v)),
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
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  _CompactToggle(
                    label: '启用 DNS 分流',
                    value: r.enableDns,
                    onChanged: (v) => onChanged(r.copyWith(enableDns: v)),
                  ),
                  if (r.enableDns)
                    _CompactToggle(
                      label: '启用 FakeIP',
                      value: r.enableFakeIp,
                      onChanged: (v) => onChanged(r.copyWith(enableFakeIp: v)),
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
                      onChanged(r.copyWith(directDns: text.trim()));
                    }
                  },
                ),
                const SizedBox(height: 8),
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
                const SizedBox(height: 8),
                _LabeledMiniSelect<String>(
                  label: '解析策略',
                  width: 156,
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
            ],
          ),
        ),
      ],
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
                          style: TextStyle(fontSize: 12, color: mc.inkMuted),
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
            Text(label, style: TextStyle(fontSize: 12, color: mc.inkPrimary)),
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
              fontSize: 12,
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
                    fontSize: 12,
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
          onChanged: (_) => _commit(),
          onTapOutside: (_) => _commit(),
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
  Widget build(BuildContext context) => MeridianCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CompactToggle(
          label: '启用自动测速组（auto）',
          value: recipe.enableAutoGroup,
          onChanged: (v) => onChanged(recipe.copyWith(enableAutoGroup: v)),
        ),
        const SizedBox(height: 6),
        Text(
          '以下参数作用于所有 URLTest 组，包括地区组和自定义组。',
          style: TextStyle(color: context.mc.inkSecondary, fontSize: 13),
        ),
        const SizedBox(height: 16),
        _InlineTextField(
          label: '测速地址',
          value: recipe.autoTestUrl,
          hint: '留空沿用本机测速地址',
          allowEmpty: true,
          onCommitted: (v) => onChanged(recipe.copyWith(autoTestUrl: v)),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _InlineTextField(
                label: '测速间隔',
                value: recipe.autoInterval,
                hint: '3m',
                onCommitted: (v) => onChanged(recipe.copyWith(autoInterval: v)),
              ),
            ),
            const SizedBox(width: 12),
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
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: _ctrl,
          keyboardType: widget.keyboardType,
          obscureText: widget.obscureText,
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
          onSubmitted: (_) => _commit(),
          onTapOutside: (_) => _commit(),
        ),
      ],
    );
  }
}
