import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../theme/meridian_theme.dart';
import 'meridian_dialog.dart';
import 'rule_set_picker.dart';

/// 新增 / 编辑路由规则的对话框。
///
/// 与 DNS 规则编辑器一致的交互：已启用字段列表 + 按分类添加匹配条件 +
/// 官方英文 `action` Chip 联动参数面板。7 种动作（route / route-options /
/// bypass / reject / hijack-dns / sniff / resolve）与 sing-box v1.14 文档
/// 一一对应，界面不翻译成中文。
class RouteRuleEditorDialog extends StatefulWidget {
  const RouteRuleEditorDialog({
    super.key,
    required this.title,
    required this.initial,
    this.availableOutbounds = const ['proxy', 'direct'],
    this.availableDnsServers = const ['dns-remote', 'dns-direct', 'dns-local'],
    this.availableInbounds = const ['mixed-in', 'tun-in'],
    this.availableRuleSets = const [],
  });

  final String title;
  final RouteRule initial;

  /// 出站候选：逻辑出口 proxy / direct 与当前配置的真实出站 tag。
  final List<String> availableOutbounds;
  final List<String> availableDnsServers;
  final List<String> availableInbounds;

  /// 规则集候选：当前已有的 `route.rule_set` tag。
  final List<String> availableRuleSets;

  @override
  State<RouteRuleEditorDialog> createState() => _RouteRuleEditorDialogState();
}

class _RouteRuleEditorDialogState extends State<RouteRuleEditorDialog> {
  final GlobalKey<RouteRuleFormBodyState> _formKey =
      GlobalKey<RouteRuleFormBodyState>();

  void _save() {
    final result = _formKey.currentState?.buildRuleOrError();
    if (result == null) return;
    if (result.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
      return;
    }
    Navigator.of(context).pop(result.rule);
  }

  @override
  Widget build(BuildContext context) {
    return MeridianDialog(
      title: widget.title,
      icon: Icons.alt_route_rounded,
      maxWidth: 580,
      content: RouteRuleFormBody(
        key: _formKey,
        initial: widget.initial,
        availableOutbounds: widget.availableOutbounds,
        availableDnsServers: widget.availableDnsServers,
        availableInbounds: widget.availableInbounds,
        availableRuleSets: widget.availableRuleSets,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

/// 可复用的 sing-box 路由规则表单主体：同时供「编辑路由规则」弹窗与
/// 统一「新增路由规则」弹窗的「高级规则」页签复用。
class RouteRuleFormBody extends StatefulWidget {
  const RouteRuleFormBody({
    super.key,
    required this.initial,
    this.availableOutbounds = const ['proxy', 'direct'],
    this.availableDnsServers = const ['dns-remote', 'dns-direct', 'dns-local'],
    this.availableInbounds = const ['mixed-in', 'tun-in'],
    this.availableRuleSets = const [],
  });

  final RouteRule initial;
  final List<String> availableOutbounds;
  final List<String> availableDnsServers;
  final List<String> availableInbounds;
  final List<String> availableRuleSets;

  @override
  State<RouteRuleFormBody> createState() => RouteRuleFormBodyState();
}

class RouteRuleFormBodyState extends State<RouteRuleFormBody> {
  late final TextEditingController _outboundController =
      TextEditingController(text: widget.initial.outbound ?? '');
  late final TextEditingController _overrideAddressController =
      TextEditingController(text: widget.initial.overrideAddress ?? '');
  late final TextEditingController _overridePortController = TextEditingController(
    text: widget.initial.overridePort?.toString() ?? '',
  );
  late final TextEditingController _udpTimeoutController =
      TextEditingController(text: widget.initial.udpTimeout ?? '');
  late final TextEditingController _sniffTimeoutController =
      TextEditingController(text: widget.initial.sniffTimeout ?? '');
  late final TextEditingController _resolveServerController =
      TextEditingController(text: widget.initial.resolveServer ?? '');
  late final TextEditingController _resolveRewriteTtlController =
      TextEditingController(text: widget.initial.resolveRewriteTtl?.toString() ?? '');
  late final TextEditingController _resolveClientSubnetController =
      TextEditingController(text: widget.initial.resolveClientSubnet ?? '');

  late RouteRuleAction _action = widget.initial.effectiveAction;
  late bool _udpDisableDomainUnmapping = widget.initial.udpDisableDomainUnmapping;
  late bool _udpConnect = widget.initial.udpConnect;
  late bool _tlsFragment = widget.initial.tlsFragment;
  late bool _tlsRecordFragment = widget.initial.tlsRecordFragment;
  late String? _rejectMethod = widget.initial.rejectMethod;
  late bool _rejectNoDrop = widget.initial.rejectNoDrop;
  late List<String> _sniffers = [...widget.initial.sniffers];
  late String? _resolveStrategy = widget.initial.resolveStrategy;
  late bool _resolveDisableCache = widget.initial.resolveDisableCache;

  late final Map<String, dynamic> _values = _routeFieldValues(widget.initial);
  late final Set<String> _active = {
    for (final entry in _values.entries)
      if (_isNonEmpty(entry.value)) entry.key,
  };

  final Map<String, TextEditingController> _controllers = {};

  @override
  void initState() {
    super.initState();
    if (_active.isEmpty) _active.add('domain_suffix');
  }

  @override
  void dispose() {
    _outboundController.dispose();
    _overrideAddressController.dispose();
    _overridePortController.dispose();
    _udpTimeoutController.dispose();
    _sniffTimeoutController.dispose();
    _resolveServerController.dispose();
    _resolveRewriteTtlController.dispose();
    _resolveClientSubnetController.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(_MatchField spec) {
    return _controllers.putIfAbsent(
      spec.key,
      () => TextEditingController(text: _textOf(_values[spec.key])),
    );
  }

  Future<void> _showAddFieldDialog() async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => _AddMatchFieldDialog(
        fields: _routeMatchFields
            .where((field) => !_active.contains(field.key))
            .toList(growable: false),
      ),
    );
    if (key != null) setState(() => _active.add(key));
  }

  void _removeField(String key) {
    final spec = _routeFieldByKey[key];
    if (spec == null) return;
    setState(() {
      _active.remove(key);
      _values[key] = _emptyValue(spec.kind);
      _controllers.remove(key)?.dispose();
    });
  }

  bool get _routeOptionsEmpty =>
      _overrideAddressController.text.trim().isEmpty &&
      _overridePortController.text.trim().isEmpty &&
      !_udpDisableDomainUnmapping &&
      !_udpConnect &&
      _udpTimeoutController.text.trim().isEmpty &&
      !_tlsFragment &&
      !_tlsRecordFragment;

  /// 校验当前表单并返回构建好的 [RouteRule]，失败时返回错误文案。
  ({RouteRule? rule, String? error}) buildRuleOrError() {
    if (_action == RouteRuleAction.routeOptions && _routeOptionsEmpty) {
      return (rule: null, error: 'route-options 至少需要一项参数');
    }
    final outbound = _outboundController.text.trim().isEmpty
        ? (widget.availableOutbounds.isNotEmpty
            ? widget.availableOutbounds.first
            : 'proxy')
        : _outboundController.text.trim();
    return (rule: _buildRule(outbound), error: null);
  }

  RouteRule _buildRule(String outbound) {
    return RouteRule(
      id: widget.initial.id,
      enabled: widget.initial.enabled,
      domains: _list('domain'),
      domainSuffixes: _list('domain_suffix'),
      domainKeywords: _list('domain_keyword'),
      domainRegexes: _list('domain_regex'),
      ipVersion: _single('ip_version'),
      ipCidrs: _list('ip_cidr'),
      sourceIpCidrs: _list('source_ip_cidr'),
      ipIsPrivate: _bool('ip_is_private'),
      sourceIpIsPrivate: _bool('source_ip_is_private'),
      ipAcceptAny: _bool('ip_accept_any'),
      ports: _ints('port'),
      sourcePorts: _ints('source_port'),
      portRanges: _list('port_range'),
      sourcePortRanges: _list('source_port_range'),
      networks: _list('network'),
      protocols: _list('protocol'),
      inboundTags: _list('inbound'),
      client: _single('client'),
      authUser: _single('auth_user'),
      processName: _single('process_name'),
      processPath: _single('process_path'),
      processPathRegex: _single('process_path_regex'),
      packageName: _single('package_name'),
      networkTypes: _list('network_type'),
      networkIsExpensive: _bool('network_is_expensive'),
      networkIsConstrained: _bool('network_is_constrained'),
      wifiSsid: _single('wifi_ssid'),
      wifiBssid: _single('wifi_bssid'),
      clashMode: _single('clash_mode'),
      ruleSets: _list('rule_set'),
      ruleSetIpCidrMatchSource: _bool('rule_set_ip_cidr_match_source'),
      invert: _bool('invert'),
      action: _action,
      outbound: _action == RouteRuleAction.route ||
              _action == RouteRuleAction.bypass
          ? outbound
          : null,
      overrideAddress: _emptyToNull(_overrideAddressController.text),
      overridePort: int.tryParse(_overridePortController.text.trim()),
      udpDisableDomainUnmapping: _udpDisableDomainUnmapping,
      udpConnect: _udpConnect,
      udpTimeout: _emptyToNull(_udpTimeoutController.text),
      tlsFragment: _tlsFragment,
      tlsRecordFragment: _tlsRecordFragment,
      rejectMethod: _rejectMethod,
      rejectNoDrop: _rejectMethod == 'drop' ? false : _rejectNoDrop,
      sniffers: _sniffers,
      sniffTimeout: _emptyToNull(_sniffTimeoutController.text),
      resolveServer: _emptyToNull(_resolveServerController.text),
      resolveStrategy: _resolveStrategy,
      resolveDisableCache: _resolveDisableCache,
      resolveRewriteTtl:
          int.tryParse(_resolveRewriteTtlController.text.trim()),
      resolveClientSubnet:
          _emptyToNull(_resolveClientSubnetController.text),
    );
  }

  List<String> _list(String key) {
    final value = _values[key];
    if (value is List) return value.map((e) => e.toString()).toList();
    return const [];
  }

  List<int> _ints(String key) {
    final value = _values[key];
    if (value is List) {
      return [
        for (final item in value)
          if (item is num) item.toInt(),
      ];
    }
    return const [];
  }

  String? _single(String key) {
    final value = _values[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }

  bool _bool(String key) => _values[key] == true;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(mc, '动作 action'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in RouteRuleAction.values)
              ChoiceChip(
                label: Text(
                  action.id,
                  style: const TextStyle(fontSize: 12.5),
                ),
                selected: _action == action,
                onSelected: (_) => setState(() => _action = action),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _buildActionPanel(mc),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: _sectionTitle(mc, '匹配条件')),
            OutlinedButton.icon(
              onPressed: _showAddFieldDialog,
              icon: const Icon(Icons.add_rounded, size: 15),
              label: const Text(
                '添加匹配条件',
                style: TextStyle(fontSize: 12.5),
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 30),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_active.isEmpty)
          Text(
            '未添加匹配条件：这条规则会匹配全部流量。',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
          )
        else
          for (final spec in _routeMatchFields)
            if (_active.contains(spec.key))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _buildField(mc, spec),
              ),
      ],
    );
  }

  Widget _sectionTitle(MeridianColors mc, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: mc.inkPrimary,
      ),
    );
  }

  TextStyle _labelStyle(MeridianColors mc) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: mc.inkSecondary,
      );

  Widget _buildActionPanel(MeridianColors mc) {
    final children = <Widget>[];
    switch (_action) {
      case RouteRuleAction.route:
        children.addAll([
          _outboundSelector(mc, '目标 outbound'),
          const SizedBox(height: 8),
          _overrideFields(),
        ]);
      case RouteRuleAction.routeOptions:
        children.addAll([
          _overrideFields(),
          _switchRow(
            mc,
            'udp_disable_domain_unmapping',
            _udpDisableDomainUnmapping,
            (v) => setState(() => _udpDisableDomainUnmapping = v),
          ),
          _switchRow(mc, 'udp_connect', _udpConnect,
              (v) => setState(() => _udpConnect = v)),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              controller: _udpTimeoutController,
              decoration: const InputDecoration(
                labelText: 'udp_timeout（可选）',
                hintText: '5m',
              ),
            ),
          ),
          _switchRow(
            mc,
            'tls_fragment',
            _tlsFragment,
            (v) => setState(() {
              _tlsFragment = v;
              if (v) _tlsRecordFragment = false;
            }),
          ),
          _switchRow(
            mc,
            'tls_record_fragment',
            _tlsRecordFragment,
            (v) => setState(() {
              _tlsRecordFragment = v;
              if (v) _tlsFragment = false;
            }),
            note: 'tls_fragment 与 tls_record_fragment 互斥',
          ),
          Text(
            'route-options 至少要填一项参数，否则内核会报 empty route option action。',
            style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
          ),
        ]);
      case RouteRuleAction.bypass:
        children.add(_outboundSelector(mc, 'outbound（可选）'));
      case RouteRuleAction.reject:
        children.addAll([
          Text('method', style: _labelStyle(mc)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final method in const ['default', 'drop'])
                ChoiceChip(
                  label: Text(method, style: const TextStyle(fontSize: 12.5)),
                  selected: _rejectMethod == method,
                  onSelected: (_) => setState(() {
                    _rejectMethod = method;
                    if (method == 'drop') _rejectNoDrop = false;
                  }),
                ),
            ],
          ),
          _switchRow(
            mc,
            'no_drop',
            _rejectNoDrop,
            _rejectMethod == 'drop'
                ? null
                : (v) => setState(() => _rejectNoDrop = v),
            note: _rejectMethod == 'drop' ? 'method 为 drop 时不可设置 no_drop' : null,
          ),
        ]);
      case RouteRuleAction.hijackDns:
        children.add(
          Text(
            'hijack-dns 动作不需要额外参数。',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
          ),
        );
      case RouteRuleAction.sniff:
        children.addAll([
          Text('sniffer（多选）', style: _labelStyle(mc)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final sniffer in _snifferOptions)
                FilterChip(
                  label: Text(sniffer, style: const TextStyle(fontSize: 12.5)),
                  selected: _sniffers.contains(sniffer),
                  onSelected: (on) => setState(() {
                    final next = [..._sniffers];
                    if (on) {
                      if (!next.contains(sniffer)) next.add(sniffer);
                    } else {
                      next.remove(sniffer);
                    }
                    _sniffers = next;
                  }),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              controller: _sniffTimeoutController,
              decoration: const InputDecoration(
                labelText: 'timeout（可选）',
                hintText: '300ms',
              ),
            ),
          ),
        ]);
      case RouteRuleAction.resolve:
        children.addAll([
          _resolveServerSelector(mc),
          const SizedBox(height: 8),
          Text('strategy', style: _labelStyle(mc)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('不限', style: TextStyle(fontSize: 12.5)),
                selected: _resolveStrategy == null,
                onSelected: (_) => setState(() => _resolveStrategy = null),
              ),
              for (final strategy in _dnsStrategies)
                ChoiceChip(
                  label: Text(strategy, style: const TextStyle(fontSize: 12.5)),
                  selected: _resolveStrategy == strategy,
                  onSelected: (_) => setState(() => _resolveStrategy = strategy),
                ),
            ],
          ),
          _switchRow(mc, 'disable_cache', _resolveDisableCache,
              (v) => setState(() => _resolveDisableCache = v)),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              controller: _resolveRewriteTtlController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'rewrite_ttl（秒，可选）',
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
              controller: _resolveClientSubnetController,
              decoration: const InputDecoration(
                labelText: 'client_subnet（可选）',
                hintText: '1.2.3.0/24',
              ),
            ),
          ),
        ]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _overrideFields() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _overrideAddressController,
            decoration: const InputDecoration(
              labelText: 'override_address（可选）',
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 140,
          child: TextField(
            controller: _overridePortController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'override_port',
            ),
          ),
        ),
      ],
    );
  }

  Widget _outboundSelector(MeridianColors mc, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _labelStyle(mc)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final outbound in widget.availableOutbounds)
              ChoiceChip(
                label: Text(outbound, style: const TextStyle(fontSize: 12.5)),
                selected: _outboundController.text.trim() == outbound,
                onSelected: (_) => setState(() {
                  _outboundController.text = outbound;
                }),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _outboundController,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: '自定义 outbound tag',
            hintText: 'proxy / direct / 当前配置中的出站',
          ),
        ),
      ],
    );
  }

  Widget _resolveServerSelector(MeridianColors mc) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('server', style: _labelStyle(mc)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final server in widget.availableDnsServers)
              ChoiceChip(
                label: Text(server, style: const TextStyle(fontSize: 12.5)),
                selected: _resolveServerController.text.trim() == server,
                onSelected: (_) => setState(() {
                  _resolveServerController.text = server;
                }),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _resolveServerController,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: '自定义 server tag',
            hintText: 'dns-remote',
          ),
        ),
      ],
    );
  }

  Widget _switchRow(
    MeridianColors mc,
    String label,
    bool value,
    ValueChanged<bool>? onChanged, {
    String? note,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: _labelStyle(mc)),
                if (note != null)
                  Text(
                    note,
                    style: TextStyle(fontSize: 10, color: mc.inkMuted),
                  ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            activeTrackColor: mc.accent,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildField(MeridianColors mc, _MatchField spec) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 10),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  spec.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: mc.inkSecondary,
                  ),
                ),
              ),
              IconButton(
                tooltip: '移除字段',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 16, color: mc.inkMuted),
                onPressed: () => _removeField(spec.key),
              ),
            ],
          ),
          const SizedBox(height: 2),
          _fieldInput(mc, spec),
        ],
      ),
    );
  }

  Widget _fieldInput(MeridianColors mc, _MatchField spec) {
    switch (spec.kind) {
      case _FieldKind.boolValue:
        return Row(
          children: [
            Text('启用', style: _labelStyle(mc)),
            const Spacer(),
            Switch.adaptive(
              value: _bool(spec.key),
              activeTrackColor: mc.accent,
              onChanged: (v) => setState(() => _values[spec.key] = v),
            ),
          ],
        );
      case _FieldKind.multiEnum:
        final selected = _list(spec.key);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in spec.options)
              FilterChip(
                label: Text(option, style: const TextStyle(fontSize: 12.5)),
                selected: selected.contains(option),
                onSelected: (on) => setState(() {
                  final next = [...selected];
                  if (on) {
                    if (!next.contains(option)) next.add(option);
                  } else {
                    next.remove(option);
                  }
                  _values[spec.key] = next;
                }),
              ),
          ],
        );
      case _FieldKind.singleEnum:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('不限', style: TextStyle(fontSize: 12.5)),
                  selected: _single(spec.key) == null,
                  onSelected: (_) => setState(() {
                    _values[spec.key] = null;
                    _controllerFor(spec).text = '';
                  }),
                ),
                for (final option in spec.options)
                  ChoiceChip(
                    label: Text(option, style: const TextStyle(fontSize: 12.5)),
                    selected: _single(spec.key) == option,
                    onSelected: (_) => setState(() {
                      _values[spec.key] = option;
                      _controllerFor(spec).text = '';
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _controllerFor(spec),
              onChanged: (v) => setState(() {
                final trimmed = v.trim();
                _values[spec.key] = trimmed.isEmpty ? null : trimmed;
              }),
              decoration: InputDecoration(
                labelText: '自定义 ${spec.key}',
                hintText: spec.hint,
              ),
            ),
          ],
        );
      case _FieldKind.intList:
        return TextField(
          controller: _controllerFor(spec),
          onChanged: (v) => setState(() => _values[spec.key] = _parseInts(v)),
          decoration: InputDecoration(
            labelText: '${spec.key}（逗号分隔）',
            hintText: spec.hint,
          ),
        );
      case _FieldKind.textSingle:
        return TextField(
          controller: _controllerFor(spec),
          onChanged: (v) => setState(() {
            final trimmed = v.trim();
            _values[spec.key] = trimmed.isEmpty ? null : trimmed;
          }),
          decoration: InputDecoration(labelText: spec.key, hintText: spec.hint),
        );
      case _FieldKind.textList:
        if (spec.key == 'rule_set') {
          return MultiRuleSetDropdown(
            availableTags: widget.availableRuleSets,
            selectedTags: _list('rule_set'),
            onChanged: (next) => setState(() => _values['rule_set'] = next),
          );
        }
        final field = TextField(
          controller: _controllerFor(spec),
          onChanged: (v) => setState(() => _values[spec.key] = _parseList(v)),
          decoration: InputDecoration(
            labelText: '${spec.key}（逗号分隔）',
            hintText: spec.hint,
          ),
        );
        final options =
            spec.key == 'inbound' ? widget.availableInbounds : const <String>[];
        if (options.isEmpty) return field;
        final selected = _list(spec.key);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in options)
                  FilterChip(
                    label: Text(option, style: const TextStyle(fontSize: 12.5)),
                    selected: selected.contains(option),
                    onSelected: (on) {
                      final next = [...selected];
                      if (on) {
                        if (!next.contains(option)) next.add(option);
                      } else {
                        next.remove(option);
                      }
                      setState(() {
                        _values[spec.key] = next;
                        _controllerFor(spec).text = next.join(', ');
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            field,
          ],
        );
    }
  }
}

enum _FieldKind { textList, textSingle, intList, boolValue, multiEnum, singleEnum }

class _MatchField {
  const _MatchField(
    this.key,
    this.label,
    this.category,
    this.kind, {
    this.options = const [],
    this.hint,
  });

  final String key;
  final String label;
  final String category;
  final _FieldKind kind;
  final List<String> options;
  final String? hint;
}

const List<String> _dnsStrategies = [
  'prefer_ipv4',
  'prefer_ipv6',
  'ipv4_only',
  'ipv6_only',
];

const List<String> _protocolOptions = [
  'tls',
  'http',
  'quic',
  'dns',
  'stun',
  'bittorrent',
  'dtls',
  'ssh',
  'rdp',
  'ntp',
];

const List<String> _snifferOptions = [
  'tls',
  'http',
  'quic',
  'dns',
  'stun',
  'bittorrent',
  'dtls',
  'ssh',
  'rdp',
  'ntp',
];

const List<_MatchField> _routeMatchFields = [
  _MatchField('domain', '域名', '域名', _FieldKind.textList,
      hint: 'example.com'),
  _MatchField('domain_suffix', '域名后缀', '域名', _FieldKind.textList,
      hint: '.cn, qq.com'),
  _MatchField('domain_keyword', '域名关键字', '域名', _FieldKind.textList,
      hint: 'google, youtube'),
  _MatchField('domain_regex', '域名正则', '域名', _FieldKind.textList,
      hint: '^ads\\.'),
  _MatchField('ip_version', 'IP 版本 ip_version', 'IP 与端口',
      _FieldKind.singleEnum,
      options: ['4', '6']),
  _MatchField('ip_cidr', '目标 IP CIDR', 'IP 与端口', _FieldKind.textList,
      hint: '10.0.0.0/8'),
  _MatchField('source_ip_cidr', '来源 IP CIDR', 'IP 与端口', _FieldKind.textList,
      hint: '192.168.0.0/16'),
  _MatchField('ip_is_private', '目标为私有 IP', 'IP 与端口', _FieldKind.boolValue),
  _MatchField('source_ip_is_private', '来源为私有 IP', 'IP 与端口',
      _FieldKind.boolValue),
  _MatchField('ip_accept_any', '接受任意 IP', 'IP 与端口', _FieldKind.boolValue),
  _MatchField('port', '目标端口', 'IP 与端口', _FieldKind.intList,
      hint: '80, 443'),
  _MatchField('source_port', '来源端口', 'IP 与端口', _FieldKind.intList,
      hint: '1000, 2000'),
  _MatchField('port_range', '目标端口范围', 'IP 与端口', _FieldKind.textList,
      hint: '1000:2000'),
  _MatchField('source_port_range', '来源端口范围', 'IP 与端口',
      _FieldKind.textList,
      hint: '1000:2000'),
  _MatchField('network', '网络 network', '网络与协议', _FieldKind.multiEnum,
      options: ['tcp', 'udp', 'icmp']),
  _MatchField('protocol', '协议 protocol', '网络与协议', _FieldKind.multiEnum,
      options: _protocolOptions),
  _MatchField('inbound', '入站 inbound', '网络与协议', _FieldKind.textList,
      hint: 'mixed-in, tun-in'),
  _MatchField('client', '客户端 client', '网络与协议', _FieldKind.textSingle),
  _MatchField('auth_user', '认证用户 auth_user', '网络与协议',
      _FieldKind.textSingle),
  _MatchField('process_name', '进程名', '进程与环境', _FieldKind.textSingle),
  _MatchField('process_path', '进程路径', '进程与环境', _FieldKind.textSingle),
  _MatchField('process_path_regex', '进程路径正则', '进程与环境',
      _FieldKind.textSingle),
  _MatchField('package_name', '包名 package_name', '进程与环境',
      _FieldKind.textSingle),
  _MatchField('network_type', '网络类型 network_type', '进程与环境',
      _FieldKind.multiEnum,
      options: ['wifi', 'cellular', 'ethernet', 'other']),
  _MatchField('network_is_expensive', '计费网络', '进程与环境',
      _FieldKind.boolValue),
  _MatchField('network_is_constrained', '受限网络', '进程与环境',
      _FieldKind.boolValue),
  _MatchField('wifi_ssid', 'Wi-Fi SSID', '进程与环境', _FieldKind.textSingle),
  _MatchField('wifi_bssid', 'Wi-Fi BSSID', '进程与环境', _FieldKind.textSingle),
  _MatchField('clash_mode', 'Clash 模式 clash_mode', '其他',
      _FieldKind.singleEnum,
      options: ['rule', 'global', 'direct']),
  _MatchField('rule_set', '规则集 rule_set', '其他', _FieldKind.textList,
      hint: 'geosite-cn'),
  _MatchField('rule_set_ip_cidr_match_source', '规则集匹配来源 IP', '其他',
      _FieldKind.boolValue),
  _MatchField('invert', '取反匹配 invert', '其他', _FieldKind.boolValue),
];

final Map<String, _MatchField> _routeFieldByKey = {
  for (final field in _routeMatchFields) field.key: field,
};

Map<String, dynamic> _routeFieldValues(RouteRule rule) => {
      'domain': rule.domains,
      'domain_suffix': rule.domainSuffixes,
      'domain_keyword': rule.domainKeywords,
      'domain_regex': rule.domainRegexes,
      'ip_version': rule.ipVersion,
      'ip_cidr': rule.ipCidrs,
      'source_ip_cidr': rule.sourceIpCidrs,
      'ip_is_private': rule.ipIsPrivate,
      'source_ip_is_private': rule.sourceIpIsPrivate,
      'ip_accept_any': rule.ipAcceptAny,
      'port': rule.ports,
      'source_port': rule.sourcePorts,
      'port_range': rule.portRanges,
      'source_port_range': rule.sourcePortRanges,
      'network': rule.networks,
      'protocol': rule.protocols,
      'inbound': rule.inboundTags,
      'client': rule.client,
      'auth_user': rule.authUser,
      'process_name': rule.processName,
      'process_path': rule.processPath,
      'process_path_regex': rule.processPathRegex,
      'package_name': rule.packageName,
      'network_type': rule.networkTypes,
      'network_is_expensive': rule.networkIsExpensive,
      'network_is_constrained': rule.networkIsConstrained,
      'wifi_ssid': rule.wifiSsid,
      'wifi_bssid': rule.wifiBssid,
      'clash_mode': rule.clashMode,
      'rule_set': rule.ruleSets,
      'rule_set_ip_cidr_match_source': rule.ruleSetIpCidrMatchSource,
      'invert': rule.invert,
    };

dynamic _emptyValue(_FieldKind kind) {
  switch (kind) {
    case _FieldKind.textList:
    case _FieldKind.intList:
    case _FieldKind.multiEnum:
      return <dynamic>[];
    case _FieldKind.textSingle:
    case _FieldKind.singleEnum:
      return null;
    case _FieldKind.boolValue:
      return false;
  }
}

bool _isNonEmpty(Object? value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is String) return value.trim().isNotEmpty;
  if (value is List) return value.isNotEmpty;
  return true;
}

List<String> _parseList(String raw) => raw
    .split(RegExp(r'[,\n]'))
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList(growable: false);

List<int> _parseInts(String raw) => [
      for (final part in _parseList(raw))
        if (int.tryParse(part) != null) int.parse(part),
    ];

String _textOf(Object? value) {
  if (value == null) return '';
  if (value is List) return value.join(', ');
  return value.toString();
}

String? _emptyToNull(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 规则卡片摘要：匹配条件 → 官方英文动作（如 `route (direct)`）。
String formatRouteRuleSummary(RouteRule rule) {
  final parts = <String>[];
  void addList(String label, List<String> values) {
    if (values.isNotEmpty) parts.add('$label ${values.join(", ")}');
  }

  addList('domain', rule.domains);
  addList('domain_suffix', rule.domainSuffixes);
  addList('domain_keyword', rule.domainKeywords);
  addList('domain_regex', rule.domainRegexes);
  if (rule.ipVersion != null) parts.add('ip_version ${rule.ipVersion}');
  addList('ip_cidr', rule.ipCidrs);
  addList('source_ip_cidr', rule.sourceIpCidrs);
  if (rule.ipIsPrivate) parts.add('ip_is_private');
  if (rule.sourceIpIsPrivate) parts.add('source_ip_is_private');
  if (rule.ipAcceptAny) parts.add('ip_accept_any');
  addList('port', rule.ports.map((e) => '$e').toList());
  addList('source_port', rule.sourcePorts.map((e) => '$e').toList());
  addList('port_range', rule.portRanges);
  addList('source_port_range', rule.sourcePortRanges);
  addList('network', rule.networks);
  addList('protocol', rule.protocols);
  addList('inbound', rule.inboundTags);
  if (rule.client != null) parts.add('client ${rule.client}');
  if (rule.authUser != null) parts.add('auth_user ${rule.authUser}');
  if (rule.processName != null) parts.add('process_name ${rule.processName}');
  if (rule.processPath != null) parts.add('process_path ${rule.processPath}');
  if (rule.processPathRegex != null) {
    parts.add('process_path_regex ${rule.processPathRegex}');
  }
  if (rule.packageName != null) parts.add('package_name ${rule.packageName}');
  addList('network_type', rule.networkTypes);
  if (rule.networkIsExpensive) parts.add('network_is_expensive');
  if (rule.networkIsConstrained) parts.add('network_is_constrained');
  if (rule.wifiSsid != null) parts.add('wifi_ssid ${rule.wifiSsid}');
  if (rule.wifiBssid != null) parts.add('wifi_bssid ${rule.wifiBssid}');
  if (rule.clashMode != null) parts.add('clash_mode ${rule.clashMode}');
  addList('rule_set', rule.ruleSets);
  if (rule.invert) parts.add('invert');

  final criteria = parts.isEmpty ? '匹配全部' : parts.join(' · ');
  final action = switch (rule.effectiveAction) {
    RouteRuleAction.route => rule.outbound == null
        ? 'route'
        : 'route (${rule.outbound})',
    RouteRuleAction.bypass => rule.outbound == null
        ? 'bypass'
        : 'bypass (${rule.outbound})',
    RouteRuleAction.reject => rule.rejectMethod == null
        ? 'reject'
        : 'reject (${rule.rejectMethod})',
    RouteRuleAction.resolve => rule.resolveServer == null
        ? 'resolve'
        : 'resolve (${rule.resolveServer})',
    RouteRuleAction.routeOptions => 'route-options',
    RouteRuleAction.hijackDns => 'hijack-dns',
    RouteRuleAction.sniff => 'sniff',
  };
  return '$criteria → $action';
}

/// 添加匹配条件：按分类列出尚未启用的字段。
class _AddMatchFieldDialog extends StatelessWidget {
  const _AddMatchFieldDialog({required this.fields});

  final List<_MatchField> fields;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final categories = <String, List<_MatchField>>{};
    for (final field in fields) {
      categories.putIfAbsent(field.category, () => []).add(field);
    }
    return MeridianDialog(
      title: '添加匹配条件',
      icon: Icons.filter_alt_outlined,
      maxWidth: 480,
      maxHeightFactor: 0.68,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (fields.isEmpty)
            Text(
              '所有可用字段都已添加。',
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            )
          else
            for (final entry in categories.entries) ...[
              Text(
                entry.key,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: mc.inkSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final field in entry.value)
                    ActionChip(
                      label: Text(
                        field.label,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onPressed: () => Navigator.of(context).pop(field.key),
                    ),
                ],
              ),
              const SizedBox(height: 12),
            ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
