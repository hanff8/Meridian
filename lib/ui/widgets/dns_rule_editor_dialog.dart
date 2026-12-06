import 'package:flutter/material.dart';

import '../../core/config/dns_route_builder.dart';
import '../theme/meridian_theme.dart';

/// 新增 / 编辑 DNS 规则的对话框。
///
/// 设计要点：不堆砌几十个空输入框，而是「已启用字段列表 + 按分类枚举添加
/// 匹配条件」。编辑已有规则时自动展开它已配置的字段；新增规则默认只展示
/// 最常用的 `domain_suffix`，其余字段通过「添加匹配条件」按分类选择。
///
/// 所有 sing-box 官方枚举型字段（动作、strategy、query_type、network、
/// protocol、rcode 等）一律用 Chip / Dropdown 选择，避免用户拼错枚举值。
class DnsRuleEditorDialog extends StatefulWidget {
  const DnsRuleEditorDialog({
    super.key,
    required this.title,
    required this.initial,
    this.availableServers = const ['dns-remote', 'dns-direct', 'dns-local'],
    this.availableInbounds = const ['mixed-in', 'tun-in'],
  });

  final String title;
  final DnsRule initial;

  /// 目标 DNS server 候选（点选或自定义输入）。
  final List<String> availableServers;

  /// 已知入站 tag（点选或自定义输入）。
  final List<String> availableInbounds;

  @override
  State<DnsRuleEditorDialog> createState() => _DnsRuleEditorDialogState();
}

class _DnsRuleEditorDialogState extends State<DnsRuleEditorDialog> {
  late final TextEditingController _nameController =
      TextEditingController(text: widget.initial.name);
  late final TextEditingController _serverController =
      TextEditingController(text: widget.initial.server);
  late final TextEditingController _rewriteTtlController =
      TextEditingController(text: widget.initial.rewriteTtl?.toString() ?? '');
  late final TextEditingController _clientSubnetController =
      TextEditingController(text: widget.initial.clientSubnet ?? '');
  late final TextEditingController _answersController =
      TextEditingController(text: widget.initial.predefinedAnswers.join('\n'));

  late DnsRuleAction _action = widget.initial.action;
  late String? _strategy = widget.initial.strategy;
  late bool _disableCache = widget.initial.disableCache;
  late bool _disableOptimisticCache = widget.initial.disableOptimisticCache;
  late String? _rejectMethod = widget.initial.rejectMethod;
  late bool _rejectNoDrop = widget.initial.rejectNoDrop;
  late String? _rcode = widget.initial.predefinedRcode;

  late final Map<String, dynamic> _values = _dnsFieldValues(widget.initial);
  late final Set<String> _active = {
    for (final entry in _values.entries)
      if (_isNonEmpty(entry.value)) entry.key,
  };

  final Map<String, TextEditingController> _controllers = {};

  @override
  void initState() {
    super.initState();
    // 新增规则（无任何匹配条件）默认展开最常用的 domain_suffix。
    if (_active.isEmpty) _active.add('domain_suffix');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _serverController.dispose();
    _rewriteTtlController.dispose();
    _clientSubnetController.dispose();
    _answersController.dispose();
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

  void _addField(String key) {
    final spec = _dnsFieldByKey[key];
    if (spec == null) return;
    setState(() => _active.add(key));
  }

  void _removeField(String key) {
    final spec = _dnsFieldByKey[key];
    if (spec == null) return;
    setState(() {
      _active.remove(key);
      _values[key] = _emptyValue(spec.kind);
      _controllers.remove(key)?.dispose();
    });
  }

  Future<void> _showAddFieldDialog() async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => _AddMatchFieldDialog(
        fields: _dnsMatchFields
            .where((field) => !_active.contains(field.key))
            .toList(growable: false),
      ),
    );
    if (key != null) _addField(key);
  }

  bool get _routeOptionsEmpty =>
      _strategy == null &&
      !_disableCache &&
      !_disableOptimisticCache &&
      _rewriteTtlController.text.trim().isEmpty &&
      _clientSubnetController.text.trim().isEmpty;

  void _save() {
    if (_action == DnsRuleAction.routeOptions && _routeOptionsEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('route-options 至少需要一项参数')),
      );
      return;
    }
    final server = _serverController.text.trim().isEmpty
        ? (widget.availableServers.isNotEmpty
            ? widget.availableServers.first
            : 'dns-remote')
        : _serverController.text.trim();
    if ((_action == DnsRuleAction.route ||
            _action == DnsRuleAction.evaluate) &&
        server.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请选择或输入目标 DNS server')),
      );
      return;
    }
    Navigator.of(context).pop(_buildRule(server));
  }

  DnsRule _buildRule(String server) {
    return DnsRule(
      id: widget.initial.id,
      name: _nameController.text.trim(),
      enabled: widget.initial.enabled,
      domains: _list('domain'),
      domainSuffixes: _list('domain_suffix'),
      domainKeywords: _list('domain_keyword'),
      domainRegexes: _list('domain_regex'),
      queryTypes: _list('query_type'),
      ipVersion: _single('ip_version'),
      networks: _list('network'),
      protocols: _list('protocol'),
      sourceIpCidrs: _list('source_ip_cidr'),
      ipCidrs: _list('ip_cidr'),
      sourceIpIsPrivate: _bool('source_ip_is_private'),
      ipIsPrivate: _bool('ip_is_private'),
      ipAcceptAny: _bool('ip_accept_any'),
      sourcePorts: _ints('source_port'),
      ports: _ints('port'),
      sourcePortRanges: _list('source_port_range'),
      portRanges: _list('port_range'),
      inboundTags: _list('inbound'),
      processName: _single('process_name'),
      processPath: _single('process_path'),
      processPathRegex: _single('process_path_regex'),
      packageName: _single('package_name'),
      authUser: _single('auth_user'),
      networkTypes: _list('network_type'),
      networkIsExpensive: _bool('network_is_expensive'),
      networkIsConstrained: _bool('network_is_constrained'),
      wifiSsid: _single('wifi_ssid'),
      wifiBssid: _single('wifi_bssid'),
      ruleSets: _list('rule_set'),
      ruleSetIpCidrMatchSource: _bool('rule_set_ip_cidr_match_source'),
      invert: _bool('invert'),
      clashMode: _single('clash_mode'),
      server: server,
      action: _action,
      strategy: _strategy,
      disableCache: _disableCache,
      disableOptimisticCache: _disableOptimisticCache,
      rewriteTtl: int.tryParse(_rewriteTtlController.text.trim()),
      clientSubnet: _emptyToNull(_clientSubnetController.text),
      rejectMethod: _rejectMethod,
      rejectNoDrop: _rejectMethod == 'drop' ? false : _rejectNoDrop,
      predefinedRcode: _rcode,
      predefinedAnswers: _answersController.text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList(growable: false),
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
    return AlertDialog(
      title: Text(
        widget.title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: mc.inkPrimary,
        ),
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: '规则名称'),
              ),
              const SizedBox(height: 14),
              _sectionTitle(mc, '动作 action'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in DnsRuleAction.values)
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
                  '未添加匹配条件：这条规则会匹配全部 DNS 查询。',
                  style: TextStyle(fontSize: 11, color: mc.inkMuted),
                )
              else
                for (final key in _orderedActiveKeys())
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _buildField(mc, _dnsFieldByKey[key]!),
                  ),
            ],
          ),
        ),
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

  /// 按字段定义顺序展示，避免 Set 的插入顺序随编辑历史漂移。
  List<String> _orderedActiveKeys() => [
        for (final spec in _dnsMatchFields)
          if (_active.contains(spec.key)) spec.key,
      ];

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

  Widget _buildActionPanel(MeridianColors mc) {
    final children = <Widget>[];
    switch (_action) {
      case DnsRuleAction.route:
        children.addAll([
          _serverSelector(mc, '目标 server'),
          const SizedBox(height: 10),
          _strategySelector(mc),
          const SizedBox(height: 8),
          _switchRow(mc, 'disable_cache', _disableCache,
              (v) => setState(() => _disableCache = v)),
          _switchRow(mc, 'disable_optimistic_cache', _disableOptimisticCache,
              (v) => setState(() => _disableOptimisticCache = v)),
          _rewriteTtlField(),
          _clientSubnetField(),
        ]);
      case DnsRuleAction.routeOptions:
        children.addAll([
          _switchRow(mc, 'disable_cache', _disableCache,
              (v) => setState(() => _disableCache = v)),
          _switchRow(mc, 'disable_optimistic_cache', _disableOptimisticCache,
              (v) => setState(() => _disableOptimisticCache = v)),
          _rewriteTtlField(),
          _clientSubnetField(),
          Text(
            'route-options 至少要填一项参数，否则内核会报 empty route option action。',
            style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
          ),
        ]);
      case DnsRuleAction.reject:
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
          const SizedBox(height: 6),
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
      case DnsRuleAction.predefined:
        children.addAll([
          Text('rcode', style: _labelStyle(mc)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final rcode in _dnsRcodes)
                ChoiceChip(
                  label: Text(rcode, style: const TextStyle(fontSize: 12.5)),
                  selected: _rcode == rcode,
                  onSelected: (_) => setState(() => _rcode = rcode),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _answersController,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'answer（每行一条，可选）',
              hintText: 'localhost. IN A 127.0.0.1',
            ),
          ),
        ]);
      case DnsRuleAction.evaluate:
        children.add(_serverSelector(mc, 'evaluate server'));
      case DnsRuleAction.respond:
        children.add(
          Text(
            'respond 动作不需要额外参数，直接返回空响应。',
            style: TextStyle(fontSize: 11, color: mc.inkMuted),
          ),
        );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  TextStyle _labelStyle(MeridianColors mc) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: mc.inkSecondary,
      );

  Widget _serverSelector(MeridianColors mc, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _labelStyle(mc)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final server in widget.availableServers)
              ChoiceChip(
                label: Text(server, style: const TextStyle(fontSize: 12.5)),
                selected: _serverController.text.trim() == server,
                onSelected: (_) => setState(() {
                  _serverController.text = server;
                }),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _serverController,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: '自定义 server tag',
            hintText: 'dns-remote / dns-direct / dns-local',
          ),
        ),
      ],
    );
  }

  Widget _strategySelector(MeridianColors mc) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('strategy', style: _labelStyle(mc)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('不限', style: TextStyle(fontSize: 12.5)),
              selected: _strategy == null,
              onSelected: (_) => setState(() => _strategy = null),
            ),
            for (final strategy in _dnsStrategies)
              ChoiceChip(
                label: Text(strategy, style: const TextStyle(fontSize: 12.5)),
                selected: _strategy == strategy,
                onSelected: (_) => setState(() => _strategy = strategy),
              ),
          ],
        ),
      ],
    );
  }

  Widget _rewriteTtlField() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: _rewriteTtlController,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'rewrite_ttl（秒，可选）',
        ),
      ),
    );
  }

  Widget _clientSubnetField() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: _clientSubnetController,
        decoration: const InputDecoration(
          labelText: 'client_subnet（可选）',
          hintText: '1.2.3.0/24',
        ),
      ),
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
        final field = TextField(
          controller: _controllerFor(spec),
          onChanged: (v) => setState(() => _values[spec.key] = _parseList(v)),
          decoration: InputDecoration(
            labelText: '${spec.key}（逗号分隔）',
            hintText: spec.hint,
          ),
        );
        if (spec.key != 'inbound' || widget.availableInbounds.isEmpty) {
          return field;
        }
        // inbound：已知入站快捷 Chip + 自定义输入。
        final selected = _list(spec.key);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final inbound in widget.availableInbounds)
                  FilterChip(
                    label: Text(inbound, style: const TextStyle(fontSize: 12.5)),
                    selected: selected.contains(inbound),
                    onSelected: (on) {
                      final next = [...selected];
                      if (on) {
                        if (!next.contains(inbound)) next.add(inbound);
                      } else {
                        next.remove(inbound);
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

/// 字段类型决定 UI 控件与空值形态。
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

const List<String> _dnsRcodes = [
  'NOERROR',
  'FORMERR',
  'SERVFAIL',
  'NXDOMAIN',
  'NOTIMP',
  'REFUSED',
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

const List<_MatchField> _dnsMatchFields = [
  _MatchField('domain', '域名', '域名', _FieldKind.textList,
      hint: 'example.com'),
  _MatchField('domain_suffix', '域名后缀', '域名', _FieldKind.textList,
      hint: '.cn, baidu.com'),
  _MatchField('domain_keyword', '域名关键字', '域名', _FieldKind.textList,
      hint: 'google, youtube'),
  _MatchField('domain_regex', '域名正则', '域名', _FieldKind.textList,
      hint: '^ads\\.'),
  _MatchField('query_type', '查询类型 query_type', '查询与协议',
      _FieldKind.multiEnum,
      options: [
        'A',
        'AAAA',
        'HTTPS',
        'SVCB',
        'TXT',
        'CNAME',
        'MX',
        'NS',
        'PTR',
        'SRV',
        'SOA',
        'ANY',
      ]),
  _MatchField('ip_version', 'IP 版本 ip_version', '查询与协议',
      _FieldKind.singleEnum,
      options: ['4', '6']),
  _MatchField('network', '网络 network', '查询与协议', _FieldKind.multiEnum,
      options: ['tcp', 'udp']),
  _MatchField('protocol', '协议 protocol', '查询与协议', _FieldKind.multiEnum,
      options: _protocolOptions),
  _MatchField('source_ip_cidr', '来源 IP CIDR', '来源与目标', _FieldKind.textList,
      hint: '192.168.0.0/16'),
  _MatchField('ip_cidr', '目标 IP CIDR', '来源与目标', _FieldKind.textList,
      hint: '10.0.0.0/8'),
  _MatchField('source_ip_is_private', '来源为私有 IP', '来源与目标',
      _FieldKind.boolValue),
  _MatchField('ip_is_private', '目标为私有 IP', '来源与目标', _FieldKind.boolValue),
  _MatchField('ip_accept_any', '接受任意 IP', '来源与目标', _FieldKind.boolValue),
  _MatchField('source_port', '来源端口', '来源与目标', _FieldKind.intList,
      hint: '1000, 2000'),
  _MatchField('port', '目标端口', '来源与目标', _FieldKind.intList,
      hint: '80, 443'),
  _MatchField('source_port_range', '来源端口范围', '来源与目标',
      _FieldKind.textList,
      hint: '1000:2000'),
  _MatchField('port_range', '目标端口范围', '来源与目标', _FieldKind.textList,
      hint: '1000:2000'),
  _MatchField('inbound', '入站 inbound', '入站与进程', _FieldKind.textList,
      hint: 'mixed-in, tun-in'),
  _MatchField('process_name', '进程名', '入站与进程', _FieldKind.textSingle),
  _MatchField('process_path', '进程路径', '入站与进程', _FieldKind.textSingle),
  _MatchField('process_path_regex', '进程路径正则', '入站与进程',
      _FieldKind.textSingle),
  _MatchField('package_name', '包名 package_name', '入站与进程',
      _FieldKind.textSingle),
  _MatchField('auth_user', '认证用户 auth_user', '入站与进程',
      _FieldKind.textSingle),
  _MatchField('network_type', '网络类型 network_type', '网络与环境',
      _FieldKind.multiEnum,
      options: ['wifi', 'cellular', 'ethernet', 'other']),
  _MatchField('network_is_expensive', '计费网络', '网络与环境',
      _FieldKind.boolValue),
  _MatchField('network_is_constrained', '受限网络', '网络与环境',
      _FieldKind.boolValue),
  _MatchField('wifi_ssid', 'Wi-Fi SSID', '网络与环境', _FieldKind.textSingle),
  _MatchField('wifi_bssid', 'Wi-Fi BSSID', '网络与环境', _FieldKind.textSingle),
  _MatchField('clash_mode', 'Clash 模式 clash_mode', '其他',
      _FieldKind.singleEnum,
      options: ['rule', 'global', 'direct']),
  _MatchField('rule_set', '规则集 rule_set', '其他', _FieldKind.textList,
      hint: 'geosite-cn'),
  _MatchField('rule_set_ip_cidr_match_source', '规则集匹配来源 IP', '其他',
      _FieldKind.boolValue),
  _MatchField('invert', '取反匹配 invert', '其他', _FieldKind.boolValue),
];

final Map<String, _MatchField> _dnsFieldByKey = {
  for (final field in _dnsMatchFields) field.key: field,
};

Map<String, dynamic> _dnsFieldValues(DnsRule rule) => {
      'domain': rule.domains,
      'domain_suffix': rule.domainSuffixes,
      'domain_keyword': rule.domainKeywords,
      'domain_regex': rule.domainRegexes,
      'query_type': rule.queryTypes,
      'ip_version': rule.ipVersion,
      'network': rule.networks,
      'protocol': rule.protocols,
      'source_ip_cidr': rule.sourceIpCidrs,
      'ip_cidr': rule.ipCidrs,
      'source_ip_is_private': rule.sourceIpIsPrivate,
      'ip_is_private': rule.ipIsPrivate,
      'ip_accept_any': rule.ipAcceptAny,
      'source_port': rule.sourcePorts,
      'port': rule.ports,
      'source_port_range': rule.sourcePortRanges,
      'port_range': rule.portRanges,
      'inbound': rule.inboundTags,
      'process_name': rule.processName,
      'process_path': rule.processPath,
      'process_path_regex': rule.processPathRegex,
      'package_name': rule.packageName,
      'auth_user': rule.authUser,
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

/// 规则卡片摘要：匹配条件 → 官方英文动作。
String formatDnsRuleSummary(DnsRule rule) {
  final parts = <String>[];
  void addList(String label, List<String> values) {
    if (values.isNotEmpty) parts.add('$label ${values.join(", ")}');
  }

  addList('domain', rule.domains);
  addList('domain_suffix', rule.domainSuffixes);
  addList('domain_keyword', rule.domainKeywords);
  addList('domain_regex', rule.domainRegexes);
  addList('query_type', rule.queryTypes);
  if (rule.ipVersion != null) parts.add('ip_version ${rule.ipVersion}');
  addList('network', rule.networks);
  addList('protocol', rule.protocols);
  addList('source_ip_cidr', rule.sourceIpCidrs);
  addList('ip_cidr', rule.ipCidrs);
  if (rule.sourceIpIsPrivate) parts.add('source_ip_is_private');
  if (rule.ipIsPrivate) parts.add('ip_is_private');
  if (rule.ipAcceptAny) parts.add('ip_accept_any');
  addList('source_port', rule.sourcePorts.map((e) => '$e').toList());
  addList('port', rule.ports.map((e) => '$e').toList());
  addList('source_port_range', rule.sourcePortRanges);
  addList('port_range', rule.portRanges);
  addList('inbound', rule.inboundTags);
  if (rule.processName != null) parts.add('process_name ${rule.processName}');
  if (rule.processPath != null) parts.add('process_path ${rule.processPath}');
  if (rule.processPathRegex != null) {
    parts.add('process_path_regex ${rule.processPathRegex}');
  }
  if (rule.packageName != null) parts.add('package_name ${rule.packageName}');
  if (rule.authUser != null) parts.add('auth_user ${rule.authUser}');
  addList('network_type', rule.networkTypes);
  if (rule.networkIsExpensive) parts.add('network_is_expensive');
  if (rule.networkIsConstrained) parts.add('network_is_constrained');
  if (rule.wifiSsid != null) parts.add('wifi_ssid ${rule.wifiSsid}');
  if (rule.wifiBssid != null) parts.add('wifi_bssid ${rule.wifiBssid}');
  if (rule.clashMode != null) parts.add('clash_mode ${rule.clashMode}');
  addList('rule_set', rule.ruleSets);
  if (rule.invert) parts.add('invert');

  final criteria = parts.isEmpty ? '匹配全部' : parts.join(' · ');
  final action = switch (rule.action) {
    DnsRuleAction.route =>
      rule.server.isEmpty ? 'route' : 'route (${rule.server})',
    DnsRuleAction.routeOptions => 'route-options',
    DnsRuleAction.reject => rule.rejectMethod == null
        ? 'reject'
        : 'reject (${rule.rejectMethod})',
    DnsRuleAction.predefined => rule.predefinedRcode == null
        ? 'predefined'
        : 'predefined (${rule.predefinedRcode})',
    DnsRuleAction.evaluate =>
      rule.server.isEmpty ? 'evaluate' : 'evaluate (${rule.server})',
    DnsRuleAction.respond => 'respond',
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
    return AlertDialog(
      title: Text(
        '添加匹配条件',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: mc.inkPrimary,
        ),
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.of(context).size.height * 0.6,
        ),
        child: SingleChildScrollView(
          child: Column(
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
        ),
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
