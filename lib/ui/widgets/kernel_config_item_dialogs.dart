import 'dart:convert';

import 'package:flutter/material.dart';

import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'categorized_outbound_picker.dart';
import 'meridian_dialog.dart';
import 'rule_set_picker.dart';

const JsonEncoder _prettyJsonEncoder = JsonEncoder.withIndent('  ');

const List<String> _inboundTypes = <String>[
  'mixed',
  'tun',
  'http',
  'socks',
  'tproxy',
  'redirect',
  'direct',
];

const List<String> _tunStacks = <String>['mixed', 'system', 'gvisor'];

const List<String> _dnsServerTypes = <String>[
  'udp',
  'tcp',
  'tls',
  'https',
  'quic',
  'h3',
  'local',
  'fakeip',
  'hosts',
  'dhcp',
  'rcode',
];

const List<String> _routeRuleActions = <String>[
  'route',
  'reject',
  'hijack-dns',
  'sniff',
  'resolve',
  'route-options',
  'bypass',
];

const List<String> _dnsRuleActions = <String>[
  'route',
  'reject',
  'predefined',
  'route-options',
];

const List<String> _ruleSetTypes = <String>['remote', 'local'];
const List<String> _ruleSetFormats = <String>['binary', 'source'];

const List<String> _outboundTypes = <String>[
  'selector',
  'urltest',
  'direct',
  'block',
  'dns',
  'vless',
  'vmess',
  'trojan',
  'shadowsocks',
  'hysteria2',
  'tuic',
  'wireguard',
  'socks',
  'http',
  'ssh',
  'anytls',
  'shadowtls',
  'tor',
];

const Set<String> _baseOutboundTypes = <String>{'direct', 'block', 'dns'};

const List<String> _topLevelPresets = <String>[
  'ntp',
  'endpoints',
  'certificate',
];

const Map<String, dynamic> _topLevelPresetTemplates = <String, dynamic>{
  'ntp': <String, dynamic>{
    'enabled': true,
    'server': 'time.apple.com',
    'server_port': 123,
    'interval': '30m',
  },
  'endpoints': <dynamic>[],
  'certificate': <String, dynamic>{},
};

/// 弹窗编辑单个 sing-box Inbound 对象。
Future<Map<String, dynamic>?> showInboundEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
}) {
  return showMeridianDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _InboundEditorDialog(initial: initial),
  );
}

/// 弹窗编辑单个 sing-box DNS 服务器对象。
Future<Map<String, dynamic>?> showDnsServerEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
  List<String> outboundTags = const <String>[],
  List<String> dnsTags = const <String>[],
}) {
  return showMeridianDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _DnsServerEditorDialog(
      initial: initial,
      outboundTags: outboundTags,
      dnsTags: dnsTags,
    ),
  );
}

/// 弹窗编辑单个 sing-box 路由规则或 DNS 规则对象。
Future<Map<String, dynamic>?> showSingBoxRuleEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
  required bool isDns,
  List<String> outboundTags = const <String>[],
  List<String>? strategyGroupTags,
  List<String>? nodeTags,
  List<String> dnsTags = const <String>[],
  List<String> ruleSetTags = const <String>[],
}) {
  return showMeridianDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _SingBoxRuleEditorDialog(
      initial: initial,
      isDns: isDns,
      outboundTags: outboundTags,
      strategyGroupTags: strategyGroupTags,
      nodeTags: nodeTags,
      dnsTags: dnsTags,
      ruleSetTags: ruleSetTags,
    ),
  );
}

/// 弹窗编辑单个 sing-box 规则集 (`rule_set`) 定义对象。
Future<Map<String, dynamic>?> showRuleSetItemEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
  List<String> outboundTags = const <String>[],
}) {
  return showMeridianDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) =>
        _RuleSetItemEditorDialog(initial: initial, outboundTags: outboundTags),
  );
}

/// 弹窗编辑单个 sing-box Outbound 对象（策略组、基础出站与代理节点）。
Future<Map<String, dynamic>?> showOutboundEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
  List<String> availableTags = const <String>[],
  List<String> dnsTags = const <String>[],
}) {
  return showMeridianDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _OutboundEditorDialog(
      initial: initial,
      availableTags: availableTags,
      dnsTags: dnsTags,
    ),
  );
}

/// 弹窗新增或编辑任意顶层配置字段（如 `ntp`、`endpoints`、`certificate` 或自定义键）。
Future<({String key, dynamic value})?> showTopLevelSectionEditorDialog(
  BuildContext context, {
  String? initialKey,
  dynamic initialValue,
  Set<String> existingKeys = const <String>{},
}) {
  return showMeridianDialog<({String key, dynamic value})>(
    context: context,
    builder: (_) => _TopLevelSectionEditorDialog(
      initialKey: initialKey,
      initialValue: initialValue,
      existingKeys: existingKeys,
    ),
  );
}

// =============================================================================
// Shared helpers
// =============================================================================

Map<String, dynamic> _deepCloneMap(Map<String, dynamic>? source) {
  if (source == null) return <String, dynamic>{};
  return source.map((k, v) => MapEntry(k, _deepCloneValue(v)));
}

dynamic _deepCloneValue(dynamic value) {
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), _deepCloneValue(v)));
  }
  if (value is List) {
    return value.map(_deepCloneValue).toList();
  }
  return value;
}

Map<String, dynamic> _extractExtras(
  Map<String, dynamic> source,
  Set<String> managedKeys,
) {
  final out = <String, dynamic>{};
  for (final entry in source.entries) {
    if (!managedKeys.contains(entry.key)) {
      out[entry.key] = _deepCloneValue(entry.value);
    }
  }
  return out;
}

String _encodeJsonObject(Map<String, dynamic> map) {
  if (map.isEmpty) return '{}';
  return _prettyJsonEncoder.convert(map);
}

({Map<String, dynamic>? map, String? error}) _parseJsonObject(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return (map: <String, dynamic>{}, error: null);
  }
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) {
      return (map: null, error: '请输入合法的 JSON 对象');
    }
    return (map: decoded.map((k, v) => MapEntry(k.toString(), v)), error: null);
  } on FormatException catch (e) {
    return (map: null, error: 'JSON 格式错误：${e.message}');
  }
}

List<String> _parseStringList(String raw) {
  return raw
      .split(RegExp(r'[,，\r\n]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

({List<int> values, String? error}) _parseIntList(String raw) {
  final parts = _parseStringList(raw);
  final values = <int>[];
  for (final part in parts) {
    final parsed = int.tryParse(part);
    if (parsed == null) {
      return (values: const <int>[], error: '无效整数：$part');
    }
    values.add(parsed);
  }
  return (values: values, error: null);
}

String _formatList(dynamic value) {
  if (value == null) return '';
  if (value is List) {
    return value.map((e) => e.toString()).join(', ');
  }
  return value.toString();
}

List<String> _dedupeOptions(List<String> options, {String? ensureValue}) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in options) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      result.add(trimmed);
    }
  }
  final ensure = ensureValue?.trim() ?? '';
  if (ensure.isNotEmpty && seen.add(ensure)) {
    result.add(ensure);
  }
  return result;
}

void _writeOptionalString(
  Map<String, dynamic> target,
  String key,
  String value,
) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    target.remove(key);
  } else {
    target[key] = trimmed;
  }
}

void _writeOptionalStringList(
  Map<String, dynamic> target,
  String key,
  List<String> values,
) {
  if (values.isEmpty) {
    target.remove(key);
  } else {
    target[key] = values;
  }
}

void _writeOptionalBoolFlag(
  Map<String, dynamic> target,
  String key,
  bool value, {
  required bool originallyPresent,
  required bool? originalValue,
}) {
  if (value) {
    target[key] = true;
  } else if (originallyPresent && originalValue == false) {
    target[key] = false;
  } else if (originallyPresent && originalValue != null) {
    target.remove(key);
  } else {
    target.remove(key);
  }
}

String _strVal(dynamic value) => value == null ? '' : value.toString();

bool _boolVal(dynamic value) => value == true;

// =============================================================================
// Shared UI building blocks
// =============================================================================

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: MeridianType.body,
          fontWeight: FontWeight.w600,
          color: context.mc.inkPrimary,
        ),
      ),
    );
  }
}

class _LabeledSwitch extends StatelessWidget {
  const _LabeledSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: MeridianType.body,
                  color: context.mc.inkPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _TagDropdownField extends StatelessWidget {
  const _TagDropdownField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.allowEmpty = true,
  });

  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;
  final bool allowEmpty;

  @override
  Widget build(BuildContext context) {
    final cleanedOptions = _dedupeOptions(options, ensureValue: value);
    final items = <DropdownMenuItem<String>>[
      if (allowEmpty)
        DropdownMenuItem<String>(
          value: '',
          child: Text(
            '不指定',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.mc.inkSecondary),
          ),
        ),
      for (final opt in cleanedOptions)
        DropdownMenuItem<String>(
          value: opt,
          child: Text(opt, overflow: TextOverflow.ellipsis),
        ),
    ];

    final effectiveValue = allowEmpty
        ? value.trim()
        : (cleanedOptions.contains(value.trim())
              ? value.trim()
              : (cleanedOptions.isNotEmpty ? cleanedOptions.first : ''));

    return DropdownButtonFormField<String>(
      key: ValueKey<String>('$label::$effectiveValue::${cleanedOptions.length}'),
      initialValue: items.any((i) => i.value == effectiveValue)
          ? effectiveValue
          : (items.isNotEmpty ? items.first.value : null),
      isExpanded: true,
      isDense: true,
      iconSize: MeridianIconSize.md,
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: MeridianSpace.sm,
          vertical: MeridianSpace.sm,
        ),
      ),
      items: items,
      onChanged: (next) => onChanged(next ?? ''),
    );
  }
}

class _ResponsivePair extends StatelessWidget {
  const _ResponsivePair({
    required this.first,
    required this.second,
    this.firstFlex = 1,
    this.secondFlex = 1,
  });

  final Widget first;
  final Widget second;
  final int firstFlex;
  final int secondFlex;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 360) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 12), second],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: firstFlex, child: first),
            const SizedBox(width: MeridianSpace.sm),
            Expanded(flex: secondFlex, child: second),
          ],
        );
      },
    );
  }
}

class _CollapsibleJsonEditor extends StatefulWidget {
  const _CollapsibleJsonEditor({
    super.key,
    required this.title,
    required this.controller,
    required this.initiallyExpanded,
    this.errorText,
    this.onChanged,
    this.onExpandChanged,
    this.onReset,
    this.showReset = false,
  });

  final String title;
  final TextEditingController controller;
  final bool initiallyExpanded;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<bool>? onExpandChanged;
  final VoidCallback? onReset;
  final bool showReset;

  @override
  State<_CollapsibleJsonEditor> createState() => _CollapsibleJsonEditorState();
}

class _CollapsibleJsonEditorState extends State<_CollapsibleJsonEditor> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  void didUpdateWidget(covariant _CollapsibleJsonEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.errorText != null &&
        widget.errorText != oldWidget.errorText &&
        !_expanded) {
      _expanded = true;
    }
  }

  void _toggle() {
    final next = !_expanded;
    setState(() => _expanded = next);
    widget.onExpandChanged?.call(next);
  }

  void _formatJson() {
    final trimmed = widget.controller.text.trim();
    if (trimmed.isEmpty) return;
    try {
      final decoded = jsonDecode(trimmed);
      widget.controller.text = _prettyJsonEncoder.convert(decoded);
      widget.onChanged?.call(widget.controller.text);
    } on FormatException {
      // Keep raw input intact so validation displays the exact error on submit.
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.errorText != null ? mc.danger : mc.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 20,
                    color: mc.inkSecondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        fontSize: MeridianType.body,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ),
                  if (_expanded) ...[
                    if (widget.showReset && widget.onReset != null)
                      TextButton(
                        onPressed: widget.onReset,
                        child: const Text('重置'),
                      ),
                    TextButton(
                      onPressed: _formatJson,
                      child: const Text('格式化'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          MeridianExpandable(
            expanded: _expanded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: TextField(
                controller: widget.controller,
                minLines: 4,
                maxLines: 10,
                style: MeridianTheme.mono(
                  size: MeridianType.label,
                  color: mc.inkPrimary,
                ),
                decoration: InputDecoration(
                  hintText: '{}',
                  errorText: widget.errorText,
                ),
                onChanged: widget.onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagMultiSelector extends StatefulWidget {
  const _TagMultiSelector({
    required this.label,
    required this.availableTags,
    required this.selectedTags,
    required this.onChanged,
    this.customHint = '添加自定义标签',
  });

  final String label;
  final List<String> availableTags;
  final List<String> selectedTags;
  final ValueChanged<List<String>> onChanged;
  final String customHint;

  @override
  State<_TagMultiSelector> createState() => _TagMultiSelectorState();
}

class _TagMultiSelectorState extends State<_TagMultiSelector> {
  final TextEditingController _customCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _gridScrollCtrl = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _customCtrl.dispose();
    _searchCtrl.dispose();
    _gridScrollCtrl.dispose();
    super.dispose();
  }

  void _addCustom() {
    final additions = _parseStringList(_customCtrl.text);
    if (additions.isEmpty) return;
    final next = List<String>.from(widget.selectedTags);
    for (final tag in additions) {
      if (!next.contains(tag)) next.add(tag);
    }
    _customCtrl.clear();
    widget.onChanged(next);
  }

  void _toggle(String tag, bool selected) {
    final next = List<String>.from(widget.selectedTags);
    if (selected) {
      if (!next.contains(tag)) next.add(tag);
    } else {
      next.remove(tag);
    }
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final allTags = _dedupeOptions(<String>[
      ...widget.availableTags,
      ...widget.selectedTags,
    ]);
    final lowerQuery = _query.trim().toLowerCase();
    final filteredTags = lowerQuery.isEmpty
        ? allTags
        : allTags
            .where((tag) => tag.toLowerCase().contains(lowerQuery))
            .toList(growable: false);
    final showSearch = allTags.length > 8;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _SectionTitle(widget.label)),
            Text(
              '已选 ${widget.selectedTags.length}',
              style: MeridianTheme.mono(
                size: MeridianType.label,
                color: mc.inkMuted,
              ),
            ),
          ],
        ),
        if (allTags.isNotEmpty) ...[
          if (showSearch) ...[
            const SizedBox(height: MeridianSpace.xs),
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              style: TextStyle(
                fontSize: MeridianType.label,
                color: mc.inkPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: '筛选标签...',
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: MeridianIconSize.sm,
                  color: mc.inkMuted,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空筛选',
                        visualDensity: VisualDensity.compact,
                        iconSize: MeridianIconSize.sm,
                        icon: Icon(Icons.close_rounded, color: mc.inkMuted),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: MeridianSpace.sm,
                  vertical: MeridianSpace.xs,
                ),
              ),
            ),
          ],
          const SizedBox(height: MeridianSpace.xs),
          Container(
            constraints: const BoxConstraints(maxHeight: 200),
            padding: const EdgeInsets.all(MeridianSpace.xs),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: MeridianRadius.rSm,
              border: Border.all(color: mc.border),
            ),
            child: filteredTags.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: MeridianSpace.sm,
                    ),
                    child: Center(
                      child: Text(
                        '未找到匹配标签',
                        style: TextStyle(
                          fontSize: MeridianType.label,
                          color: mc.inkMuted,
                        ),
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = MeridianSpace.xs;
                      final twoCol = constraints.maxWidth >= 300;
                      final colWidth = twoCol
                          ? (constraints.maxWidth - gap - 8) / 2
                          : (constraints.maxWidth - 8)
                              .clamp(80.0, double.infinity);
                      return Scrollbar(
                        controller: _gridScrollCtrl,
                        thumbVisibility: filteredTags.length > 6,
                        child: SingleChildScrollView(
                          controller: _gridScrollCtrl,
                          padding: const EdgeInsets.only(right: MeridianSpace.xs),
                          child: Wrap(
                            spacing: gap,
                            runSpacing: gap,
                            children: [
                              for (final tag in filteredTags)
                                SizedBox(
                                  width: colWidth,
                                  child: FilterChip(
                                    label: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        tag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: MeridianType.label,
                                        ),
                                      ),
                                    ),
                                    selected: widget.selectedTags.contains(tag),
                                    onSelected: (selected) =>
                                        _toggle(tag, selected),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
        const SizedBox(height: MeridianSpace.xs),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _customCtrl,
                decoration: InputDecoration(hintText: widget.customHint),
                onSubmitted: (_) => _addCustom(),
              ),
            ),
            const SizedBox(width: MeridianSpace.xs),
            OutlinedButton(
              onPressed: _addCustom,
              child: const Text('添加'),
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 1. Inbound Editor Dialog
// =============================================================================

class _InboundEditorDialog extends StatefulWidget {
  const _InboundEditorDialog({this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<_InboundEditorDialog> createState() => _InboundEditorDialogState();
}

class _InboundEditorDialogState extends State<_InboundEditorDialog> {
  static const Set<String> _managedKeys = <String>{
    'tag',
    'type',
    'listen',
    'listen_port',
    'interface_name',
    'address',
    'inet4_address',
    'mtu',
    'stack',
    'auto_route',
    'strict_route',
    'sniff',
  };

  late final TextEditingController _tagCtrl;
  late final TextEditingController _listenCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _ifaceCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _mtuCtrl;
  late final TextEditingController _extraJsonCtrl;

  late String _type;
  late String _stack;
  late bool _autoRoute;
  late bool _strictRoute;
  late bool _sniff;
  late final bool _sniffOriginallyPresent;
  late final bool? _sniffOriginalValue;
  bool _sniffDirty = false;
  late final Map<String, dynamic> _initialExtras;
  late final bool _hadLegacyInet4Address;
  late final bool _hadAddress;
  late final bool _hadListen;
  late final bool _hadListenPort;
  late final bool _hadTunFields;

  String? _portError;
  String? _mtuError;
  String? _extraError;

  @override
  void initState() {
    super.initState();
    final init = _deepCloneMap(widget.initial);
    final rawType = _strVal(init['type']).trim();
    _type = rawType.isEmpty ? 'mixed' : rawType;

    _tagCtrl = TextEditingController(text: _strVal(init['tag']));
    _listenCtrl = TextEditingController(text: _strVal(init['listen']));
    _portCtrl = TextEditingController(text: _strVal(init['listen_port']));
    _ifaceCtrl = TextEditingController(text: _strVal(init['interface_name']));

    _hadAddress = init.containsKey('address');
    _hadLegacyInet4Address = init.containsKey('inet4_address');
    final addrSource = _hadAddress ? init['address'] : init['inet4_address'];
    _addressCtrl = TextEditingController(text: _formatList(addrSource));

    _mtuCtrl = TextEditingController(text: _strVal(init['mtu']));
    _stack = _strVal(init['stack']).trim();
    _autoRoute = _boolVal(init['auto_route']);
    _strictRoute = _boolVal(init['strict_route']);

    _sniffOriginallyPresent = init.containsKey('sniff');
    _sniffOriginalValue = init['sniff'] is bool ? init['sniff'] as bool : null;
    _sniff = _sniffOriginalValue ?? false;

    _hadListen = init.containsKey('listen');
    _hadListenPort = init.containsKey('listen_port');
    _hadTunFields =
        init.containsKey('interface_name') ||
        _hadAddress ||
        _hadLegacyInet4Address ||
        init.containsKey('mtu') ||
        init.containsKey('stack') ||
        init.containsKey('auto_route') ||
        init.containsKey('strict_route');

    _initialExtras = _extractExtras(init, _managedKeys);
    _extraJsonCtrl = TextEditingController(
      text: _encodeJsonObject(_initialExtras),
    );
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _listenCtrl.dispose();
    _portCtrl.dispose();
    _ifaceCtrl.dispose();
    _addressCtrl.dispose();
    _mtuCtrl.dispose();
    _extraJsonCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    String? portError;
    int? parsedPort;
    final portText = _portCtrl.text.trim();
    if (_type != 'tun' && portText.isNotEmpty) {
      parsedPort = int.tryParse(portText);
      if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
        portError = '端口须为 1-65535';
      }
    }

    String? mtuError;
    int? parsedMtu;
    final mtuText = _mtuCtrl.text.trim();
    if (_type == 'tun' && mtuText.isNotEmpty) {
      parsedMtu = int.tryParse(mtuText);
      if (parsedMtu == null || parsedMtu < 1) {
        mtuError = 'MTU 须为正整数';
      }
    }

    final extraResult = _parseJsonObject(_extraJsonCtrl.text);
    if (portError != null || mtuError != null || extraResult.error != null) {
      setState(() {
        _portError = portError;
        _mtuError = mtuError;
        _extraError = extraResult.error;
      });
      return;
    }

    final result = _deepCloneMap(extraResult.map);
    result['type'] = _type;
    _writeOptionalString(result, 'tag', _tagCtrl.text);

    if (_type == 'tun') {
      if (_hadListen && _listenCtrl.text.trim().isNotEmpty) {
        result['listen'] = _listenCtrl.text.trim();
      }
      if (_hadListenPort && _portCtrl.text.trim().isNotEmpty) {
        final p = int.tryParse(_portCtrl.text.trim());
        if (p != null) result['listen_port'] = p;
      }
      _writeOptionalString(result, 'interface_name', _ifaceCtrl.text);
      final addrs = _parseStringList(_addressCtrl.text);
      _writeOptionalStringList(result, 'address', addrs);
      _writeOptionalString(result, 'stack', _stack);
      if (parsedMtu != null) {
        result['mtu'] = parsedMtu;
      }
      if (_autoRoute || widget.initial?.containsKey('auto_route') == true) {
        result['auto_route'] = _autoRoute;
      }
      if (_strictRoute || widget.initial?.containsKey('strict_route') == true) {
        result['strict_route'] = _strictRoute;
      }
    } else {
      _writeOptionalString(result, 'listen', _listenCtrl.text);
      if (parsedPort != null) {
        result['listen_port'] = parsedPort;
      }
      if (_hadTunFields && widget.initial?['type'] == _type) {
        if (_ifaceCtrl.text.trim().isNotEmpty) {
          result['interface_name'] = _ifaceCtrl.text.trim();
        }
        final addrs = _parseStringList(_addressCtrl.text);
        if (_hadAddress && addrs.isNotEmpty) {
          result['address'] = addrs;
        } else if (_hadLegacyInet4Address && addrs.isNotEmpty) {
          result['inet4_address'] = addrs;
        }
        final m = int.tryParse(_mtuCtrl.text.trim());
        if (m != null) result['mtu'] = m;
        if (_stack.isNotEmpty) result['stack'] = _stack;
      }
    }

    if (_sniffDirty) {
      result['sniff'] = _sniff;
    } else if (_sniffOriginallyPresent) {
      result['sniff'] = widget.initial?['sniff'];
    }

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initial == null;
    final typeOptions = _dedupeOptions(_inboundTypes, ensureValue: _type);
    return MeridianDialog(
      title: isNew ? '添加入站' : '编辑入站',
      icon: Icons.login_rounded,
      maxWidth: 520,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('inbound-tag-field'),
              controller: _tagCtrl,
              decoration: const InputDecoration(labelText: '标签 (tag)'),
            ),
            second: _TagDropdownField(
              key: const ValueKey('inbound-type-dropdown'),
              label: '类型 (type)',
              value: _type,
              options: typeOptions,
              allowEmpty: false,
              onChanged: (v) => setState(() {
                _type = v;
                _portError = null;
                _mtuError = null;
              }),
            ),
          ),
          const SizedBox(height: 12),
          if (_type != 'tun') ...[
            _ResponsivePair(
              first: TextField(
                key: const ValueKey('inbound-listen-field'),
                controller: _listenCtrl,
                decoration: const InputDecoration(
                  labelText: '监听地址 (listen)',
                  hintText: '127.0.0.1',
                ),
              ),
              second: TextField(
                key: const ValueKey('inbound-port-field'),
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '端口 (listen_port)',
                  hintText: '7890',
                  errorText: _portError,
                ),
                onChanged: (_) {
                  if (_portError != null) setState(() => _portError = null);
                },
              ),
            ),
          ] else ...[
            _ResponsivePair(
              first: TextField(
                key: const ValueKey('inbound-interface-field'),
                controller: _ifaceCtrl,
                decoration: const InputDecoration(
                  labelText: '网卡名称 (interface_name)',
                ),
              ),
              second: TextField(
                key: const ValueKey('inbound-mtu-field'),
                controller: _mtuCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'MTU',
                  hintText: '9000',
                  errorText: _mtuError,
                ),
                onChanged: (_) {
                  if (_mtuError != null) setState(() => _mtuError = null);
                },
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('inbound-address-field'),
              controller: _addressCtrl,
              decoration: const InputDecoration(
                labelText: '地址 CIDR (address)',
                hintText: '172.19.0.1/30, fdfe:dcba:9876::1/126',
              ),
            ),
            const SizedBox(height: 12),
            _TagDropdownField(
              key: const ValueKey('inbound-stack-dropdown'),
              label: '协议栈 (stack)',
              value: _stack,
              options: _tunStacks,
              onChanged: (v) => setState(() => _stack = v),
            ),
            const SizedBox(height: 8),
            _LabeledSwitch(
              key: const ValueKey('inbound-auto-route-switch'),
              title: '自动路由 (auto_route)',
              value: _autoRoute,
              onChanged: (v) => setState(() => _autoRoute = v),
            ),
            _LabeledSwitch(
              key: const ValueKey('inbound-strict-route-switch'),
              title: '严格路由 (strict_route)',
              value: _strictRoute,
              onChanged: (v) => setState(() => _strictRoute = v),
            ),
          ],
          const SizedBox(height: 4),
          _LabeledSwitch(
            key: const ValueKey('inbound-sniff-switch'),
            title: '流量探测 (sniff)',
            value: _sniff,
            onChanged: (v) => setState(() {
              _sniff = v;
              _sniffDirty = true;
            }),
          ),
          const SizedBox(height: 12),
          _CollapsibleJsonEditor(
            key: const ValueKey('inbound-extra-json'),
            title: '扩展字段 JSON',
            controller: _extraJsonCtrl,
            initiallyExpanded: _initialExtras.isNotEmpty,
            errorText: _extraError,
            onChanged: (_) {
              if (_extraError != null) setState(() => _extraError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('inbound-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}

// =============================================================================
// 2. DNS Server Editor Dialog
// =============================================================================

class _DnsServerEditorDialog extends StatefulWidget {
  const _DnsServerEditorDialog({
    this.initial,
    required this.outboundTags,
    required this.dnsTags,
  });

  final Map<String, dynamic>? initial;
  final List<String> outboundTags;
  final List<String> dnsTags;

  @override
  State<_DnsServerEditorDialog> createState() => _DnsServerEditorDialogState();
}

class _DnsServerEditorDialogState extends State<_DnsServerEditorDialog> {
  static const Set<String> _managedKeys = <String>{
    'tag',
    'type',
    'server',
    'address',
    'server_port',
    'path',
    'detour',
    'domain_resolver',
    'inet4_range',
    'inet6_range',
  };

  late final TextEditingController _tagCtrl;
  late final TextEditingController _serverCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _inet4RangeCtrl;
  late final TextEditingController _inet6RangeCtrl;
  late final TextEditingController _extraJsonCtrl;

  late String _type;
  late String _detour;
  late String _domainResolver;
  late final bool _hadServer;
  late final bool _hadAddress;
  late final Map<String, dynamic> _initialExtras;

  String? _portError;
  String? _extraError;

  @override
  void initState() {
    super.initState();
    final init = _deepCloneMap(widget.initial);
    final rawType = _strVal(init['type']).trim();
    _type = rawType.isEmpty ? 'https' : rawType;

    _tagCtrl = TextEditingController(text: _strVal(init['tag']));
    _hadServer = init.containsKey('server');
    _hadAddress = init.containsKey('address');
    final serverValue = _hadServer
        ? _strVal(init['server'])
        : _strVal(init['address']);
    _serverCtrl = TextEditingController(text: serverValue);
    _portCtrl = TextEditingController(text: _strVal(init['server_port']));
    _pathCtrl = TextEditingController(text: _strVal(init['path']));
    _detour = _strVal(init['detour']).trim();
    _domainResolver = _strVal(init['domain_resolver']).trim();
    _inet4RangeCtrl = TextEditingController(text: _strVal(init['inet4_range']));
    _inet6RangeCtrl = TextEditingController(text: _strVal(init['inet6_range']));

    _initialExtras = _extractExtras(init, _managedKeys);
    _extraJsonCtrl = TextEditingController(
      text: _encodeJsonObject(_initialExtras),
    );
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _serverCtrl.dispose();
    _portCtrl.dispose();
    _pathCtrl.dispose();
    _inet4RangeCtrl.dispose();
    _inet6RangeCtrl.dispose();
    _extraJsonCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    String? portError;
    int? parsedPort;
    final portText = _portCtrl.text.trim();
    if (_type != 'fakeip' && portText.isNotEmpty) {
      parsedPort = int.tryParse(portText);
      if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
        portError = '端口须为 1-65535';
      }
    }

    final extraResult = _parseJsonObject(_extraJsonCtrl.text);
    if (portError != null || extraResult.error != null) {
      setState(() {
        _portError = portError;
        _extraError = extraResult.error;
      });
      return;
    }

    final result = _deepCloneMap(extraResult.map);
    result['type'] = _type;
    _writeOptionalString(result, 'tag', _tagCtrl.text);

    if (_type == 'fakeip') {
      _writeOptionalString(result, 'inet4_range', _inet4RangeCtrl.text);
      _writeOptionalString(result, 'inet6_range', _inet6RangeCtrl.text);
      if (_hadServer && _serverCtrl.text.trim().isNotEmpty) {
        result['server'] = _serverCtrl.text.trim();
      } else if (_hadAddress && _serverCtrl.text.trim().isNotEmpty) {
        result['address'] = _serverCtrl.text.trim();
      }
    } else {
      final serverText = _serverCtrl.text.trim();
      if (serverText.isNotEmpty) {
        if (!_hadServer &&
            _hadAddress &&
            serverText == _strVal(widget.initial?['address']).trim()) {
          result['address'] = serverText;
        } else {
          result['server'] = serverText;
        }
      }
      if (parsedPort != null) {
        result['server_port'] = parsedPort;
      }
      if (_type == 'https' || _type == 'h3') {
        _writeOptionalString(result, 'path', _pathCtrl.text);
      } else if (widget.initial?.containsKey('path') == true &&
          _pathCtrl.text.trim().isNotEmpty) {
        result['path'] = _pathCtrl.text.trim();
      }
    }

    _writeOptionalString(result, 'detour', _detour);
    _writeOptionalString(result, 'domain_resolver', _domainResolver);

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initial == null;
    final currentTag = _tagCtrl.text.trim();
    final filteredDnsTags = widget.dnsTags
        .where((t) => t.trim() != currentTag)
        .toList();

    return MeridianDialog(
      title: isNew ? '添加 DNS 服务器' : '编辑 DNS 服务器',
      icon: Icons.dns_rounded,
      maxWidth: 520,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('dns-server-tag-field'),
              controller: _tagCtrl,
              decoration: const InputDecoration(labelText: '标签 (tag)'),
              onChanged: (_) => setState(() {}),
            ),
            second: _TagDropdownField(
              key: const ValueKey('dns-server-type-dropdown'),
              label: '类型 (type)',
              value: _type,
              options: _dnsServerTypes,
              allowEmpty: false,
              onChanged: (v) => setState(() {
                _type = v;
                _portError = null;
              }),
            ),
          ),
          const SizedBox(height: 12),
          if (_type == 'fakeip') ...[
            _ResponsivePair(
              first: TextField(
                key: const ValueKey('dns-server-inet4-range-field'),
                controller: _inet4RangeCtrl,
                decoration: const InputDecoration(
                  labelText: 'IPv4 地址段 (inet4_range)',
                  hintText: '198.18.0.0/15',
                ),
              ),
              second: TextField(
                key: const ValueKey('dns-server-inet6-range-field'),
                controller: _inet6RangeCtrl,
                decoration: const InputDecoration(
                  labelText: 'IPv6 地址段 (inet6_range)',
                  hintText: 'fc00::/18',
                ),
              ),
            ),
          ] else ...[
            _ResponsivePair(
              firstFlex: 3,
              secondFlex: 2,
              first: TextField(
                key: const ValueKey('dns-server-host-field'),
                controller: _serverCtrl,
                decoration: const InputDecoration(
                  labelText: '服务器',
                  hintText: '223.5.5.5',
                ),
              ),
              second: TextField(
                key: const ValueKey('dns-server-port-field'),
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '端口',
                  hintText: '53 / 443',
                  errorText: _portError,
                ),
                onChanged: (_) {
                  if (_portError != null) setState(() => _portError = null);
                },
              ),
            ),
            if (_type == 'https' || _type == 'h3') ...[
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('dns-server-path-field'),
                controller: _pathCtrl,
                decoration: const InputDecoration(
                  labelText: '路径 (path)',
                  hintText: '/dns-query',
                ),
              ),
            ],
          ],
          const SizedBox(height: 12),
          _ResponsivePair(
            first: _TagDropdownField(
              key: const ValueKey('dns-server-detour-dropdown'),
              label: '出站代理 (detour)',
              value: _detour,
              options: widget.outboundTags,
              onChanged: (v) => setState(() => _detour = v),
            ),
            second: _TagDropdownField(
              key: const ValueKey('dns-server-resolver-dropdown'),
              label: '域名解析器 (domain_resolver)',
              value: _domainResolver,
              options: filteredDnsTags,
              onChanged: (v) => setState(() => _domainResolver = v),
            ),
          ),
          const SizedBox(height: 12),
          _CollapsibleJsonEditor(
            key: const ValueKey('dns-server-extra-json'),
            title: '扩展字段 JSON',
            controller: _extraJsonCtrl,
            initiallyExpanded: _initialExtras.isNotEmpty,
            errorText: _extraError,
            onChanged: (_) {
              if (_extraError != null) setState(() => _extraError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('dns-server-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}

// =============================================================================
// 3. Sing-box Rule Editor Dialog (Route & DNS)
// =============================================================================

class _SingBoxRuleEditorDialog extends StatefulWidget {
  const _SingBoxRuleEditorDialog({
    this.initial,
    required this.isDns,
    required this.outboundTags,
    this.strategyGroupTags,
    this.nodeTags,
    required this.dnsTags,
    required this.ruleSetTags,
  });

  final Map<String, dynamic>? initial;
  final bool isDns;
  final List<String> outboundTags;
  final List<String>? strategyGroupTags;
  final List<String>? nodeTags;
  final List<String> dnsTags;
  final List<String> ruleSetTags;

  @override
  State<_SingBoxRuleEditorDialog> createState() =>
      _SingBoxRuleEditorDialogState();
}

class _SingBoxRuleEditorDialogState extends State<_SingBoxRuleEditorDialog> {
  static const Set<String> _managedKeys = <String>{
    'action',
    'outbound',
    'server',
    'rule_set',
    'domain',
    'domain_suffix',
    'domain_keyword',
    'ip_cidr',
    'port',
    'protocol',
    'clash_mode',
    'process_name',
    'ip_is_private',
    'invert',
    'disable_cache',
  };

  late final TextEditingController _domainCtrl;
  late final TextEditingController _domainSuffixCtrl;
  late final TextEditingController _domainKeywordCtrl;
  late final TextEditingController _ipCidrCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _protocolCtrl;
  late final TextEditingController _clashModeCtrl;
  late final TextEditingController _processNameCtrl;
  late final TextEditingController _rawJsonCtrl;

  late String _action;
  late String _outbound;
  late String _server;
  late List<String> _ruleSets;
  late bool _ipIsPrivate;
  late bool _invert;
  late bool _disableCache;
  late final Map<String, dynamic> _initialExtras;
  late final bool _isExoticRule;

  bool _rawEdited = false;
  String? _portError;
  String? _rawJsonError;

  @override
  void initState() {
    super.initState();
    final init = _deepCloneMap(widget.initial);
    final rawAction = _strVal(init['action']).trim();
    _action = rawAction.isEmpty ? 'route' : rawAction;
    _outbound = _strVal(init['outbound']).trim();
    _server = _strVal(init['server']).trim();

    final rawRuleSet = init['rule_set'];
    if (rawRuleSet is List) {
      _ruleSets = rawRuleSet
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else if (rawRuleSet is String && rawRuleSet.trim().isNotEmpty) {
      _ruleSets = <String>[rawRuleSet.trim()];
    } else {
      _ruleSets = <String>[];
    }

    _domainCtrl = TextEditingController(text: _formatList(init['domain']));
    _domainSuffixCtrl = TextEditingController(
      text: _formatList(init['domain_suffix']),
    );
    _domainKeywordCtrl = TextEditingController(
      text: _formatList(init['domain_keyword']),
    );
    _ipCidrCtrl = TextEditingController(text: _formatList(init['ip_cidr']));
    _portCtrl = TextEditingController(text: _formatList(init['port']));
    _protocolCtrl = TextEditingController(text: _formatList(init['protocol']));
    _clashModeCtrl = TextEditingController(text: _strVal(init['clash_mode']));
    _processNameCtrl = TextEditingController(
      text: _formatList(init['process_name']),
    );

    _ipIsPrivate = _boolVal(init['ip_is_private']);
    _invert = _boolVal(init['invert']);
    _disableCache = _boolVal(init['disable_cache']);

    _initialExtras = _extractExtras(init, _managedKeys);
    _isExoticRule = init['type'] == 'logical' || init['rules'] is List;
    _rawJsonCtrl = TextEditingController(
      text: _encodeJsonObject(init.isEmpty ? _buildMapFromForm() : init),
    );
  }

  @override
  void dispose() {
    _domainCtrl.dispose();
    _domainSuffixCtrl.dispose();
    _domainKeywordCtrl.dispose();
    _ipCidrCtrl.dispose();
    _portCtrl.dispose();
    _protocolCtrl.dispose();
    _clashModeCtrl.dispose();
    _processNameCtrl.dispose();
    _rawJsonCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildMapFromForm({List<int>? parsedPorts}) {
    final result = _deepCloneMap(_initialExtras);
    final init = widget.initial;
    result['action'] = _action;

    if (!widget.isDns && _action == 'route') {
      _writeOptionalString(result, 'outbound', _outbound);
    } else if (_outbound.isNotEmpty && init?.containsKey('outbound') == true) {
      result['outbound'] = _outbound;
    }

    if ((widget.isDns && _action == 'route') ||
        (!widget.isDns && _action == 'resolve')) {
      _writeOptionalString(result, 'server', _server);
    } else if (_server.isNotEmpty && init?.containsKey('server') == true) {
      result['server'] = _server;
    }

    _writeOptionalStringList(result, 'rule_set', _ruleSets);
    _writeOptionalStringList(result, 'domain', _parseStringList(_domainCtrl.text));
    _writeOptionalStringList(
      result,
      'domain_suffix',
      _parseStringList(_domainSuffixCtrl.text),
    );
    _writeOptionalStringList(
      result,
      'domain_keyword',
      _parseStringList(_domainKeywordCtrl.text),
    );
    _writeOptionalStringList(
      result,
      'ip_cidr',
      _parseStringList(_ipCidrCtrl.text),
    );

    final ports = parsedPorts ?? _parseIntList(_portCtrl.text).values;
    if (ports.isEmpty) {
      result.remove('port');
    } else {
      result['port'] = ports;
    }

    _writeOptionalStringList(
      result,
      'protocol',
      _parseStringList(_protocolCtrl.text),
    );
    _writeOptionalString(result, 'clash_mode', _clashModeCtrl.text);
    _writeOptionalStringList(
      result,
      'process_name',
      _parseStringList(_processNameCtrl.text),
    );

    _writeOptionalBoolFlag(
      result,
      'ip_is_private',
      _ipIsPrivate,
      originallyPresent: init?.containsKey('ip_is_private') ?? false,
      originalValue: init?['ip_is_private'] is bool
          ? init!['ip_is_private'] as bool
          : null,
    );
    _writeOptionalBoolFlag(
      result,
      'invert',
      _invert,
      originallyPresent: init?.containsKey('invert') ?? false,
      originalValue: init?['invert'] is bool ? init!['invert'] as bool : null,
    );
    if (widget.isDns) {
      _writeOptionalBoolFlag(
        result,
        'disable_cache',
        _disableCache,
        originallyPresent: init?.containsKey('disable_cache') ?? false,
        originalValue: init?['disable_cache'] is bool
            ? init!['disable_cache'] as bool
            : null,
      );
    }

    return result;
  }

  void _syncRawFromForm() {
    if (_rawEdited) return;
    _rawJsonCtrl.text = _encodeJsonObject(_buildMapFromForm());
  }

  void _submit() {
    if (_rawEdited) {
      final parsed = _parseJsonObject(_rawJsonCtrl.text);
      if (parsed.error != null) {
        setState(() => _rawJsonError = parsed.error);
        return;
      }
      Navigator.of(context).pop(parsed.map);
      return;
    }

    final portResult = _parseIntList(_portCtrl.text);
    if (portResult.error != null) {
      setState(() => _portError = portResult.error);
      return;
    }

    Navigator.of(context).pop(_buildMapFromForm(parsedPorts: portResult.values));
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initial == null;
    final actionOptions = widget.isDns ? _dnsRuleActions : _routeRuleActions;
    final showOutboundTarget = !widget.isDns && _action == 'route';
    final showServerTarget =
        (widget.isDns && _action == 'route') ||
        (!widget.isDns && _action == 'resolve');

    final strategyGroups = widget.strategyGroupTags ?? widget.outboundTags;
    final proxyNodes = widget.nodeTags ?? const <String>[];

    return MeridianDialog(
      title: widget.isDns
          ? (isNew ? '添加 DNS 规则' : '编辑 DNS 规则')
          : (isNew ? '添加路由规则' : '编辑路由规则'),
      icon: widget.isDns ? Icons.travel_explore_rounded : Icons.alt_route_rounded,
      maxWidth: 560,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showServerTarget)
            _ResponsivePair(
              first: _TagDropdownField(
                key: const ValueKey('rule-action-dropdown'),
                label: '动作 (action)',
                value: _action,
                options: actionOptions,
                allowEmpty: false,
                onChanged: (v) => setState(() {
                  _action = v;
                  _syncRawFromForm();
                }),
              ),
              second: _TagDropdownField(
                key: const ValueKey('rule-server-dropdown'),
                label: '目标 DNS (server)',
                value: _server,
                options: widget.dnsTags,
                onChanged: (v) => setState(() {
                  _server = v;
                  _syncRawFromForm();
                }),
              ),
            )
          else
            _TagDropdownField(
              key: const ValueKey('rule-action-dropdown'),
              label: '动作 (action)',
              value: _action,
              options: actionOptions,
              allowEmpty: false,
              onChanged: (v) => setState(() {
                _action = v;
                _syncRawFromForm();
              }),
            ),
          if (showOutboundTarget) ...[
            const SizedBox(height: 12),
            CategorizedOutboundPicker(
              key: const ValueKey('rule-outbound-picker'),
              label: '目标出站 (outbound)',
              value: _outbound.isEmpty ? null : _outbound,
              strategyGroups: strategyGroups,
              proxyNodes: proxyNodes,
              allowEmpty: true,
              onChanged: (v) => setState(() {
                _outbound = v ?? '';
                _syncRawFromForm();
              }),
            ),
          ],
          const SizedBox(height: 12),
          const _SectionTitle('规则集 (rule_set)'),
          const SizedBox(height: 6),
          MultiRuleSetDropdown(
            key: const ValueKey('rule-ruleset-dropdown'),
            availableTags: widget.ruleSetTags,
            selectedTags: _ruleSets,
            onChanged: (next) => setState(() {
              _ruleSets = next;
              _syncRawFromForm();
            }),
          ),
          const SizedBox(height: 12),
          const _SectionTitle('匹配条件'),
          const SizedBox(height: 8),
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('rule-domain-suffix-field'),
              controller: _domainSuffixCtrl,
              decoration: const InputDecoration(
                labelText: '域名后缀 (domain_suffix)',
                hintText: 'google.com, github.com',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
            second: TextField(
              key: const ValueKey('rule-domain-field'),
              controller: _domainCtrl,
              decoration: const InputDecoration(
                labelText: '精确域名 (domain)',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
          ),
          const SizedBox(height: 12),
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('rule-domain-keyword-field'),
              controller: _domainKeywordCtrl,
              decoration: const InputDecoration(
                labelText: '域名关键词 (domain_keyword)',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
            second: TextField(
              key: const ValueKey('rule-ip-cidr-field'),
              controller: _ipCidrCtrl,
              decoration: const InputDecoration(
                labelText: 'IP 网段 (ip_cidr)',
                hintText: '10.0.0.0/8',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
          ),
          const SizedBox(height: 12),
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('rule-port-field'),
              controller: _portCtrl,
              decoration: InputDecoration(
                labelText: '端口 (port)',
                hintText: '80, 443',
                errorText: _portError,
              ),
              onChanged: (_) {
                if (_portError != null) setState(() => _portError = null);
                _syncRawFromForm();
              },
            ),
            second: TextField(
              key: const ValueKey('rule-protocol-field'),
              controller: _protocolCtrl,
              decoration: const InputDecoration(
                labelText: '协议 (protocol)',
                hintText: 'tls, quic, dns',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
          ),
          const SizedBox(height: 12),
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('rule-clash-mode-field'),
              controller: _clashModeCtrl,
              decoration: const InputDecoration(
                labelText: '模式 (clash_mode)',
                hintText: 'global / direct',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
            second: TextField(
              key: const ValueKey('rule-process-name-field'),
              controller: _processNameCtrl,
              decoration: const InputDecoration(
                labelText: '进程名 (process_name)',
              ),
              onChanged: (_) => _syncRawFromForm(),
            ),
          ),
          const SizedBox(height: 8),
          _LabeledSwitch(
            key: const ValueKey('rule-ip-private-switch'),
            title: '私有 IP (ip_is_private)',
            value: _ipIsPrivate,
            onChanged: (v) => setState(() {
              _ipIsPrivate = v;
              _syncRawFromForm();
            }),
          ),
          _LabeledSwitch(
            key: const ValueKey('rule-invert-switch'),
            title: '反转匹配 (invert)',
            value: _invert,
            onChanged: (v) => setState(() {
              _invert = v;
              _syncRawFromForm();
            }),
          ),
          if (widget.isDns)
            _LabeledSwitch(
              key: const ValueKey('rule-disable-cache-switch'),
              title: '禁用缓存 (disable_cache)',
              value: _disableCache,
              onChanged: (v) => setState(() {
                _disableCache = v;
                _syncRawFromForm();
              }),
            ),
          const SizedBox(height: 12),
          _CollapsibleJsonEditor(
            key: const ValueKey('rule-raw-json'),
            title: '高级规则 JSON',
            controller: _rawJsonCtrl,
            initiallyExpanded: _isExoticRule,
            errorText: _rawJsonError,
            showReset: _rawEdited,
            onExpandChanged: (expanded) {
              if (expanded && !_rawEdited) {
                _rawJsonCtrl.text = _encodeJsonObject(_buildMapFromForm());
              }
            },
            onReset: () => setState(() {
              _rawEdited = false;
              _rawJsonError = null;
              _rawJsonCtrl.text = _encodeJsonObject(_buildMapFromForm());
            }),
            onChanged: (_) {
              setState(() {
                _rawEdited = true;
                _rawJsonError = null;
              });
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('rule-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}

// =============================================================================
// 4. Rule Set Item Editor Dialog
// =============================================================================

class _RuleSetItemEditorDialog extends StatefulWidget {
  const _RuleSetItemEditorDialog({this.initial, required this.outboundTags});

  final Map<String, dynamic>? initial;
  final List<String> outboundTags;

  @override
  State<_RuleSetItemEditorDialog> createState() =>
      _RuleSetItemEditorDialogState();
}

class _RuleSetItemEditorDialogState extends State<_RuleSetItemEditorDialog> {
  static const Set<String> _managedKeys = <String>{
    'tag',
    'type',
    'format',
    'url',
    'path',
    'download_detour',
    'update_interval',
  };

  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _extraJsonCtrl;

  late String _type;
  late String _format;
  late String _downloadDetour;
  late final Map<String, dynamic> _initialExtras;
  String? _extraError;

  @override
  void initState() {
    super.initState();
    final init = _deepCloneMap(widget.initial);
    _tagCtrl = TextEditingController(text: _strVal(init['tag']));
    final rawType = _strVal(init['type']).trim();
    _type = rawType.isEmpty ? 'remote' : rawType;
    final rawFormat = _strVal(init['format']).trim();
    _format = rawFormat.isEmpty ? 'binary' : rawFormat;
    _urlCtrl = TextEditingController(text: _strVal(init['url']));
    _pathCtrl = TextEditingController(text: _strVal(init['path']));
    _downloadDetour = _strVal(init['download_detour']).trim();
    _intervalCtrl = TextEditingController(text: _strVal(init['update_interval']));

    _initialExtras = _extractExtras(init, _managedKeys);
    _extraJsonCtrl = TextEditingController(
      text: _encodeJsonObject(_initialExtras),
    );
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _urlCtrl.dispose();
    _pathCtrl.dispose();
    _intervalCtrl.dispose();
    _extraJsonCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final extraResult = _parseJsonObject(_extraJsonCtrl.text);
    if (extraResult.error != null) {
      setState(() => _extraError = extraResult.error);
      return;
    }

    final result = _deepCloneMap(extraResult.map);
    result['type'] = _type;
    result['format'] = _format;
    _writeOptionalString(result, 'tag', _tagCtrl.text);

    if (_type == 'remote') {
      _writeOptionalString(result, 'url', _urlCtrl.text);
      _writeOptionalString(result, 'download_detour', _downloadDetour);
      _writeOptionalString(result, 'update_interval', _intervalCtrl.text);
    } else {
      _writeOptionalString(result, 'path', _pathCtrl.text);
    }

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initial == null;
    return MeridianDialog(
      title: isNew ? '添加规则集' : '编辑规则集',
      icon: Icons.layers_rounded,
      maxWidth: 520,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('ruleset-tag-field'),
            controller: _tagCtrl,
            decoration: const InputDecoration(labelText: '标签 (tag)'),
          ),
          const SizedBox(height: 12),
          _ResponsivePair(
            first: _TagDropdownField(
              key: const ValueKey('ruleset-type-dropdown'),
              label: '类型 (type)',
              value: _type,
              options: _ruleSetTypes,
              allowEmpty: false,
              onChanged: (v) => setState(() => _type = v),
            ),
            second: _TagDropdownField(
              key: const ValueKey('ruleset-format-dropdown'),
              label: '格式 (format)',
              value: _format,
              options: _ruleSetFormats,
              allowEmpty: false,
              onChanged: (v) => setState(() => _format = v),
            ),
          ),
          const SizedBox(height: 12),
          if (_type == 'remote') ...[
            TextField(
              key: const ValueKey('ruleset-url-field'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: '远程地址 (url)',
                hintText: 'https://.../geoip-cn.srs',
              ),
            ),
            const SizedBox(height: 12),
            _ResponsivePair(
              first: _TagDropdownField(
                key: const ValueKey('ruleset-detour-dropdown'),
                label: '下载出站 (download_detour)',
                value: _downloadDetour,
                options: widget.outboundTags,
                onChanged: (v) => setState(() => _downloadDetour = v),
              ),
              second: TextField(
                key: const ValueKey('ruleset-interval-field'),
                controller: _intervalCtrl,
                decoration: const InputDecoration(
                  labelText: '更新周期 (update_interval)',
                  hintText: '1d',
                ),
              ),
            ),
          ] else ...[
            TextField(
              key: const ValueKey('ruleset-path-field'),
              controller: _pathCtrl,
              decoration: const InputDecoration(
                labelText: '本地路径 (path)',
                hintText: './rules/custom.srs',
              ),
            ),
          ],
          const SizedBox(height: 12),
          _CollapsibleJsonEditor(
            key: const ValueKey('ruleset-extra-json'),
            title: '扩展字段 JSON',
            controller: _extraJsonCtrl,
            initiallyExpanded: _initialExtras.isNotEmpty,
            errorText: _extraError,
            onChanged: (_) {
              if (_extraError != null) setState(() => _extraError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('ruleset-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}

// =============================================================================
// 5. Outbound Editor Dialog
// =============================================================================

class _OutboundEditorDialog extends StatefulWidget {
  const _OutboundEditorDialog({
    this.initial,
    required this.availableTags,
    required this.dnsTags,
  });

  final Map<String, dynamic>? initial;
  final List<String> availableTags;
  final List<String> dnsTags;

  @override
  State<_OutboundEditorDialog> createState() => _OutboundEditorDialogState();
}

class _OutboundEditorDialogState extends State<_OutboundEditorDialog> {
  static const Set<String> _managedKeys = <String>{
    'tag',
    'type',
    'outbounds',
    'default',
    'interrupt_exist_connections',
    'url',
    'interval',
    'tolerance',
    'server',
    'server_port',
    'detour',
    'domain_resolver',
  };

  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _intervalCtrl;
  late final TextEditingController _toleranceCtrl;
  late final TextEditingController _serverCtrl;
  late final TextEditingController _serverPortCtrl;
  late final TextEditingController _extraJsonCtrl;

  late String _type;
  late List<String> _members;
  late String _defaultMember;
  late bool _interruptExist;
  late String _detour;
  late String _domainResolver;
  late final Map<String, dynamic> _initialExtras;

  String? _toleranceError;
  String? _portError;
  String? _extraError;

  @override
  void initState() {
    super.initState();
    final init = _deepCloneMap(widget.initial);
    final rawType = _strVal(init['type']).trim();
    _type = rawType.isEmpty ? 'selector' : rawType;

    _tagCtrl = TextEditingController(text: _strVal(init['tag']));
    final rawMembers = init['outbounds'];
    _members = rawMembers is List
        ? rawMembers
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
        : <String>[];
    _defaultMember = _strVal(init['default']).trim();
    _interruptExist = _boolVal(init['interrupt_exist_connections']);

    _urlCtrl = TextEditingController(text: _strVal(init['url']));
    _intervalCtrl = TextEditingController(text: _strVal(init['interval']));
    _toleranceCtrl = TextEditingController(text: _strVal(init['tolerance']));

    _serverCtrl = TextEditingController(text: _strVal(init['server']));
    _serverPortCtrl = TextEditingController(text: _strVal(init['server_port']));
    _detour = _strVal(init['detour']).trim();
    _domainResolver = _strVal(init['domain_resolver']).trim();

    _initialExtras = _extractExtras(init, _managedKeys);
    _extraJsonCtrl = TextEditingController(
      text: _encodeJsonObject(_initialExtras),
    );
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _urlCtrl.dispose();
    _intervalCtrl.dispose();
    _toleranceCtrl.dispose();
    _serverCtrl.dispose();
    _serverPortCtrl.dispose();
    _extraJsonCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    String? toleranceError;
    int? parsedTolerance;
    if (_type == 'urltest' && _toleranceCtrl.text.trim().isNotEmpty) {
      parsedTolerance = int.tryParse(_toleranceCtrl.text.trim());
      if (parsedTolerance == null || parsedTolerance < 0) {
        toleranceError = '容差须为非负整数';
      }
    }

    String? portError;
    int? parsedPort;
    final isProtocol =
        _type != 'selector' &&
        _type != 'urltest' &&
        !_baseOutboundTypes.contains(_type);
    if (isProtocol && _serverPortCtrl.text.trim().isNotEmpty) {
      parsedPort = int.tryParse(_serverPortCtrl.text.trim());
      if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
        portError = '端口须为 1-65535';
      }
    }

    final extraResult = _parseJsonObject(_extraJsonCtrl.text);
    if (toleranceError != null ||
        portError != null ||
        extraResult.error != null) {
      setState(() {
        _toleranceError = toleranceError;
        _portError = portError;
        _extraError = extraResult.error;
      });
      return;
    }

    final result = _deepCloneMap(extraResult.map);
    result['type'] = _type;
    _writeOptionalString(result, 'tag', _tagCtrl.text);

    if (_type == 'selector') {
      result['outbounds'] = List<String>.from(_members);
      if (_defaultMember.isNotEmpty && _members.contains(_defaultMember)) {
        result['default'] = _defaultMember;
      } else {
        result.remove('default');
      }
      if (_interruptExist ||
          widget.initial?.containsKey('interrupt_exist_connections') == true) {
        result['interrupt_exist_connections'] = _interruptExist;
      }
    } else if (_type == 'urltest') {
      result['outbounds'] = List<String>.from(_members);
      _writeOptionalString(result, 'url', _urlCtrl.text);
      _writeOptionalString(result, 'interval', _intervalCtrl.text);
      if (parsedTolerance != null) {
        result['tolerance'] = parsedTolerance;
      }
    } else if (_baseOutboundTypes.contains(_type)) {
      _writeOptionalString(result, 'detour', _detour);
      _writeOptionalString(result, 'domain_resolver', _domainResolver);
      if (widget.initial?.containsKey('server') == true &&
          _serverCtrl.text.trim().isNotEmpty) {
        result['server'] = _serverCtrl.text.trim();
      }
      if (widget.initial?.containsKey('server_port') == true &&
          _serverPortCtrl.text.trim().isNotEmpty) {
        final p = int.tryParse(_serverPortCtrl.text.trim());
        if (p != null) result['server_port'] = p;
      }
    } else {
      _writeOptionalString(result, 'server', _serverCtrl.text);
      if (parsedPort != null) {
        result['server_port'] = parsedPort;
      }
      _writeOptionalString(result, 'detour', _detour);
      _writeOptionalString(result, 'domain_resolver', _domainResolver);
    }

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initial == null;
    final currentTag = _tagCtrl.text.trim();
    final selectableTags = widget.availableTags
        .where((t) => t.trim() != currentTag)
        .toList();
    final isGroup = _type == 'selector' || _type == 'urltest';
    final isBase = _baseOutboundTypes.contains(_type);

    return MeridianDialog(
      title: isNew ? '添加出站' : '编辑出站',
      icon: isGroup ? Icons.hub_rounded : Icons.public_rounded,
      maxWidth: 560,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResponsivePair(
            first: TextField(
              key: const ValueKey('outbound-tag-field'),
              controller: _tagCtrl,
              decoration: const InputDecoration(labelText: '标签 (tag)'),
              onChanged: (_) => setState(() {}),
            ),
            second: _TagDropdownField(
              key: const ValueKey('outbound-type-dropdown'),
              label: '类型 (type)',
              value: _type,
              options: _outboundTypes,
              allowEmpty: false,
              onChanged: (v) => setState(() {
                _type = v;
                _portError = null;
                _toleranceError = null;
              }),
            ),
          ),
          const SizedBox(height: 12),
          if (_type == 'selector') ...[
            _TagMultiSelector(
              label: '成员出站 (outbounds)',
              availableTags: selectableTags,
              selectedTags: _members,
              customHint: '输入出站标签后添加',
              onChanged: (next) => setState(() {
                _members = next;
                if (_defaultMember.isNotEmpty &&
                    !_members.contains(_defaultMember)) {
                  _defaultMember = '';
                }
              }),
            ),
            const SizedBox(height: 12),
            _TagDropdownField(
              key: const ValueKey('outbound-default-dropdown'),
              label: '默认成员 (default)',
              value: _defaultMember,
              options: _members,
              onChanged: (v) => setState(() => _defaultMember = v),
            ),
            const SizedBox(height: 8),
            _LabeledSwitch(
              key: const ValueKey('outbound-interrupt-switch'),
              title: '切换时中断已有连接 (interrupt_exist_connections)',
              value: _interruptExist,
              onChanged: (v) => setState(() => _interruptExist = v),
            ),
          ] else if (_type == 'urltest') ...[
            _TagMultiSelector(
              label: '成员出站 (outbounds)',
              availableTags: selectableTags,
              selectedTags: _members,
              customHint: '输入出站标签后添加',
              onChanged: (next) => setState(() => _members = next),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('outbound-url-field'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: '测速地址 (url)',
                hintText: 'https://www.gstatic.com/generate_204',
              ),
            ),
            const SizedBox(height: 12),
            _ResponsivePair(
              first: TextField(
                key: const ValueKey('outbound-interval-field'),
                controller: _intervalCtrl,
                decoration: const InputDecoration(
                  labelText: '检测间隔 (interval)',
                  hintText: '3m',
                ),
              ),
              second: TextField(
                key: const ValueKey('outbound-tolerance-field'),
                controller: _toleranceCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '容差 ms (tolerance)',
                  hintText: '50',
                  errorText: _toleranceError,
                ),
                onChanged: (_) {
                  if (_toleranceError != null) {
                    setState(() => _toleranceError = null);
                  }
                },
              ),
            ),
          ] else ...[
            if (!isBase) ...[
              _ResponsivePair(
                firstFlex: 2,
                secondFlex: 1,
                first: TextField(
                  key: const ValueKey('outbound-server-field'),
                  controller: _serverCtrl,
                  decoration: const InputDecoration(
                    labelText: '服务器 (server)',
                  ),
                ),
                second: TextField(
                  key: const ValueKey('outbound-server-port-field'),
                  controller: _serverPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '端口 (server_port)',
                    hintText: '443',
                    errorText: _portError,
                  ),
                  onChanged: (_) {
                    if (_portError != null) setState(() => _portError = null);
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            _ResponsivePair(
              first: _TagDropdownField(
                key: const ValueKey('outbound-detour-dropdown'),
                label: '前置代理 (detour)',
                value: _detour,
                options: selectableTags,
                onChanged: (v) => setState(() => _detour = v),
              ),
              second: _TagDropdownField(
                key: const ValueKey('outbound-resolver-dropdown'),
                label: '域名解析器 (domain_resolver)',
                value: _domainResolver,
                options: widget.dnsTags,
                onChanged: (v) => setState(() => _domainResolver = v),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _CollapsibleJsonEditor(
            key: const ValueKey('outbound-extra-json'),
            title: isGroup ? '扩展字段 JSON' : '高级协议参数 JSON',
            controller: _extraJsonCtrl,
            initiallyExpanded: _initialExtras.isNotEmpty && !isGroup,
            errorText: _extraError,
            onChanged: (_) {
              if (_extraError != null) setState(() => _extraError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('outbound-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}

// =============================================================================
// 6. Top-Level Section Editor Dialog
// =============================================================================

class _TopLevelSectionEditorDialog extends StatefulWidget {
  const _TopLevelSectionEditorDialog({
    this.initialKey,
    this.initialValue,
    required this.existingKeys,
  });

  final String? initialKey;
  final dynamic initialValue;
  final Set<String> existingKeys;

  @override
  State<_TopLevelSectionEditorDialog> createState() =>
      _TopLevelSectionEditorDialogState();
}

class _TopLevelSectionEditorDialogState
    extends State<_TopLevelSectionEditorDialog> {
  late final TextEditingController _keyCtrl;
  late final TextEditingController _valueCtrl;

  String? _keyError;
  String? _valueError;
  bool _valueEdited = false;

  @override
  void initState() {
    super.initState();
    _keyCtrl = TextEditingController(text: widget.initialKey ?? '');
    final initialText = widget.initialValue == null && widget.initialKey == null
        ? '{}'
        : _prettyJsonEncoder.convert(widget.initialValue);
    _valueCtrl = TextEditingController(text: initialText);
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valueCtrl.dispose();
    super.dispose();
  }

  void _selectPreset(String preset) {
    setState(() {
      _keyCtrl.text = preset;
      _keyError = null;
      if (!_valueEdited) {
        final template = _topLevelPresetTemplates[preset];
        _valueCtrl.text = _prettyJsonEncoder.convert(template);
        _valueError = null;
      }
    });
  }

  void _formatValue() {
    final trimmed = _valueCtrl.text.trim();
    if (trimmed.isEmpty) return;
    try {
      final decoded = jsonDecode(trimmed);
      setState(() {
        _valueCtrl.text = _prettyJsonEncoder.convert(decoded);
        _valueError = null;
      });
    } on FormatException catch (e) {
      setState(() => _valueError = 'JSON 格式错误：${e.message}');
    }
  }

  void _submit() {
    final key = _keyCtrl.text.trim();
    String? keyError;
    if (key.isEmpty) {
      keyError = '请输入字段名';
    } else if (key != widget.initialKey && widget.existingKeys.contains(key)) {
      keyError = '字段已存在：$key';
    }

    dynamic decodedValue;
    String? valueError;
    final rawValue = _valueCtrl.text.trim();
    if (rawValue.isEmpty) {
      valueError = '请输入 JSON 内容';
    } else {
      try {
        decodedValue = jsonDecode(rawValue);
      } on FormatException catch (e) {
        valueError = 'JSON 格式错误：${e.message}';
      }
    }

    if (keyError != null || valueError != null) {
      setState(() {
        _keyError = keyError;
        _valueError = valueError;
      });
      return;
    }

    Navigator.of(context).pop((key: key, value: decodedValue));
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.initialKey == null;
    final mc = context.mc;
    return MeridianDialog(
      title: isNew ? '添加顶层字段' : '编辑顶层字段',
      icon: Icons.data_object_rounded,
      maxWidth: 540,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isNew) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in _topLevelPresets)
                  ChoiceChip(
                    key: ValueKey('toplevel-preset-$preset'),
                    label: Text(preset),
                    selected: _keyCtrl.text.trim() == preset,
                    onSelected: (_) => _selectPreset(preset),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const ValueKey('toplevel-key-field'),
            controller: _keyCtrl,
            style: MeridianTheme.mono(size: 13, color: mc.inkPrimary),
            decoration: InputDecoration(
              labelText: '字段名 (key)',
              hintText: 'ntp',
              errorText: _keyError,
            ),
            onChanged: (_) => setState(() => _keyError = null),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(child: _SectionTitle('JSON 内容')),
              TextButton(
                onPressed: _formatValue,
                child: const Text('格式化'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextField(
            key: const ValueKey('toplevel-value-field'),
            controller: _valueCtrl,
            minLines: 6,
            maxLines: 14,
            style: MeridianTheme.mono(size: MeridianType.label, color: mc.inkPrimary),
            decoration: InputDecoration(
              hintText: '{}',
              errorText: _valueError,
            ),
            onChanged: (_) {
              _valueEdited = true;
              if (_valueError != null) setState(() => _valueError = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('toplevel-save-button'),
          onPressed: _submit,
          child: Text(isNew ? '添加' : '保存'),
        ),
      ],
    );
  }
}
