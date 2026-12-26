import 'package:flutter/material.dart';

import '../../core/compiler/singbox_compile_result.dart';
import '../../core/config/kernel_config_inspector_model.dart';
import '../../core/models/dns_route_options.dart';
import '../../core/models/kernel_config.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'categorized_outbound_picker.dart';
import 'json_code_viewer.dart';
import 'kernel_config_item_dialogs.dart';
import 'kernel_config_section_cards.dart';
import 'meridian_components.dart';
import 'meridian_dialog.dart';
import 'rule_set_picker.dart';

/// 卡片化内核配置检视与可视化编辑器弹窗。
///
/// - **托管配置**：基于无覆写基线计算最小 RFC 7396 Merge Patch，仅把差异写入 `managed.overrides`；
/// - **原生直通配置**：无损编辑并保存完整 sing-box JSON 原文。
///
/// 卡片视图与 JSON 源码视图双向同步，保存前执行核心校验（或跳过离线不可用内核）。
Future<void> showKernelConfigInspectorDialog(
  BuildContext context, {
  required AppController controller,
  required KernelConfig config,
  bool startInJsonView = false,
}) async {
  final SingBoxCompileResult result = controller.compileKernelConfig(config);
  Map<String, dynamic>? baselineMap;
  if (config.isManaged) {
    final baselineConfig = config.copyWith(
      managed: config.managed.copyWith(overrides: const <String, dynamic>{}),
    );
    baselineMap = controller.compileKernelConfig(baselineConfig).configMap;
  }

  if (!context.mounted) return;
  await showMeridianDialog<void>(
    context: context,
    builder: (_) => _KernelConfigInspectorDialog(
      controller: controller,
      config: config,
      compileResult: result,
      baselineMap: baselineMap,
      startInJsonView: startInJsonView,
    ),
  );
}

enum _InspectorViewMode { cards, json }

enum _JsonSubMode { preview, edit }

class _KernelConfigInspectorDialog extends StatefulWidget {
  const _KernelConfigInspectorDialog({
    required this.controller,
    required this.config,
    required this.compileResult,
    required this.baselineMap,
    this.startInJsonView = false,
  });

  final AppController controller;
  final KernelConfig config;
  final SingBoxCompileResult compileResult;
  final Map<String, dynamic>? baselineMap;
  final bool startInJsonView;

  @override
  State<_KernelConfigInspectorDialog> createState() =>
      _KernelConfigInspectorDialogState();
}

class _KernelConfigInspectorDialogState
    extends State<_KernelConfigInspectorDialog> {
  late final KernelConfigDraft _draft;
  late final TextEditingController _jsonCtrl;
  late _InspectorViewMode _viewMode;
  _JsonSubMode _jsonSubMode = _JsonSubMode.preview;
  String? _selectedSectionFilter;
  late bool _takeoverLocalInbounds;
  bool _saving = false;
  bool _checking = false;
  String? _jsonError;
  String? _statusMessage;
  bool _statusIsError = false;

  bool get _isManaged => widget.config.isManaged;

  bool get _hasChanges =>
      _draft.isDirty ||
      (!_isManaged &&
          _takeoverLocalInbounds != widget.config.raw.takeoverLocalInbounds);

  @override
  void initState() {
    super.initState();
    _draft = KernelConfigDraft(
      configMap: widget.compileResult.configMap,
      baselineMap: widget.baselineMap,
    );
    _jsonCtrl = TextEditingController(text: _draft.formattedJson);
    _viewMode = widget.startInJsonView
        ? _InspectorViewMode.json
        : _InspectorViewMode.cards;
    _takeoverLocalInbounds = widget.config.raw.takeoverLocalInbounds;
  }

  @override
  void dispose() {
    _jsonCtrl.dispose();
    super.dispose();
  }

  void _syncJsonController() {
    final next = _draft.formattedJson;
    if (_jsonCtrl.text != next) {
      _jsonCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
    _jsonError = null;
  }

  bool _applyJsonEditorIfNeeded() {
    if (_viewMode != _InspectorViewMode.json ||
        _jsonSubMode != _JsonSubMode.edit) {
      return true;
    }
    try {
      _draft.replaceFromJson(_jsonCtrl.text);
      _jsonError = null;
      return true;
    } on FormatException catch (e) {
      setState(() {
        _jsonError = 'JSON 解析失败：${e.message}';
        _statusMessage = _jsonError;
        _statusIsError = true;
      });
      return false;
    }
  }

  void _mutate(VoidCallback action) {
    setState(() {
      action();
      _syncJsonController();
      _statusMessage = null;
      _statusIsError = false;
    });
  }

  void _switchViewMode(_InspectorViewMode next) {
    if (next == _viewMode) return;
    if (next == _InspectorViewMode.cards) {
      if (!_applyJsonEditorIfNeeded()) return;
    } else {
      _syncJsonController();
    }
    setState(() => _viewMode = next);
  }

  void _switchJsonSubMode(_JsonSubMode next) {
    if (next == _jsonSubMode) return;
    if (next == _JsonSubMode.preview) {
      if (!_applyJsonEditorIfNeeded()) return;
      _syncJsonController();
    } else {
      _syncJsonController();
    }
    setState(() => _jsonSubMode = next);
  }

  Future<void> _handleAddTopLevelSection() async {
    final currentMap = _draft.configMap;
    final added = await showTopLevelSectionEditorDialog(
      context,
      existingKeys: currentMap.keys.toSet(),
    );
    if (added == null || !mounted) return;
    _mutate(() {
      _draft.setTopLevelSection(added.key, added.value);
      _selectedSectionFilter = null;
    });
  }

  Future<void> _handleEditTopLevelSection(String key, dynamic value) async {
    final currentMap = _draft.configMap;
    final updated = await showTopLevelSectionEditorDialog(
      context,
      initialKey: key,
      initialValue: value,
      existingKeys: currentMap.keys.toSet(),
    );
    if (updated == null || !mounted) return;
    _mutate(() {
      if (updated.key != key) {
        _draft.removeTopLevelSection(key);
      }
      _draft.setTopLevelSection(updated.key, updated.value);
    });
  }

  Future<void> _handleValidateWithCore() async {
    if (!_applyJsonEditorIfNeeded()) return;
    setState(() {
      _checking = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final message = await widget.controller.validateConfigJson(
        _draft.formattedJson,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = message;
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = '$e'.replaceFirst('Exception: ', '');
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _handleSaveAsRaw() async {
    if (!_applyJsonEditorIfNeeded()) return;
    final nameCtrl = TextEditingController(
      text: '${widget.config.name}（原生副本）',
    );
    final confirmedName = await showMeridianDialog<String>(
      context: context,
      builder: (dialogContext) => MeridianDialog(
        title: '另存为原生直通配置',
        subtitle: '将当前编辑后的完整 sing-box JSON 另存为独立配置，不影响原托管方案',
        icon: Icons.file_copy_outlined,
        maxWidth: 420,
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新配置名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, nameCtrl.text.trim()),
            icon: const Icon(Icons.check_rounded, size: 16),
            label: const Text('另存'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (confirmedName == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.controller.importRawKernelConfig(
        name: confirmedName.isEmpty ? '${widget.config.name}（原生副本）' : confirmedName,
        rawJson: _draft.formattedJson,
        takeoverLocalInbounds: true,
        activate: false,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '已另存为原生直通配置';
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = '另存失败：$e';
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _handleSave() async {
    if (!_applyJsonEditorIfNeeded()) return;
    setState(() {
      _saving = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      if (_isManaged) {
        final patch = _draft.computeOverridesPatch();
        final updated = widget.config.copyWith(
          updatedAt: DateTime.now(),
          managed: widget.config.managed.copyWith(overrides: patch),
        );
        await widget.controller.saveKernelConfig(
          updated,
          activate: false,
          reloadCore: true,
        );
      } else {
        await widget.controller.updateRawKernelConfig(
          widget.config.id,
          rawJson: _draft.formattedJson,
          takeoverLocalInbounds: _takeoverLocalInbounds,
          checkWithCore: true,
        );
      }
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = '保存失败：${'$e'.replaceFirst('Exception: ', '')}';
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Map<String, dynamic>? _ruleSetEntryToSingBoxMap(RouteRuleSetEntry entry) {
    return buildRouteRuleSetEntry(
      entry,
      outboundTags: _draft.outboundTags.toSet(),
      requireExistingTags: true,
    );
  }

  List<Map<String, dynamic>> _extractMapList(dynamic raw) {
    if (raw is! List) return const <Map<String, dynamic>>[];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Widget _buildSectionCard(String key, Map<String, dynamic> map) {
    final value = map[key];
    final outboundPartitions = partitionOutboundsFromConfigList(
      _extractMapList(map['outbounds']),
    );
    final combinedRuleSetTags = <String>{
      ..._draft.ruleSetTags,
      ...widget.controller.availableRuleSetTags,
    }.toList(growable: false);
    switch (key) {
      case 'log':
        return KernelConfigLogCard(
          config: value is Map ? Map<String, dynamic>.from(value) : const {},
          onChanged: ({level, timestamp, disabled, output}) => _mutate(() {
            _draft.updateLog(
              level: level,
              timestamp: timestamp,
              disabled: disabled,
              output: output,
            );
          }),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('log')),
        );
      case 'inbounds':
        final inbounds = _extractMapList(value);
        return KernelConfigInboundsCard(
          inbounds: inbounds,
          takeoverNote: !_isManaged && _takeoverLocalInbounds
              ? '运行时接管 Mixed/TUN'
              : null,
          onAdd: () async {
            final added = await showInboundEditorDialog(context);
            if (added == null || !mounted) return;
            _mutate(() => _draft.upsertInbound(null, added));
          },
          onEdit: (index) async {
            final updated = await showInboundEditorDialog(
              context,
              initial: inbounds[index],
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertInbound(index, updated));
          },
          onDelete: (index) => _mutate(() => _draft.removeInbound(index)),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('inbounds')),
        );
      case 'dns':
        final dnsMap = value is Map
            ? Map<String, dynamic>.from(value)
            : const <String, dynamic>{};
        final servers = _extractMapList(dnsMap['servers']);
        final rules = _extractMapList(dnsMap['rules']);
        return KernelConfigDnsCard(
          config: dnsMap,
          dnsServerTags: _draft.dnsServerTags,
          summarizeRule: (rule) => summarizeSingBoxRule(rule, isDns: true),
          onGlobalChanged: ({
            finalServer,
            strategy,
            independentCache,
            disableCache,
            reverseMapping,
          }) => _mutate(() {
            _draft.updateDnsSettings(
              finalServer: finalServer,
              strategy: strategy,
              independentCache: independentCache,
              disableCache: disableCache,
              reverseMapping: reverseMapping,
            );
          }),
          onAddServer: () async {
            final added = await showDnsServerEditorDialog(
              context,
              outboundTags: _draft.outboundTags,
              dnsTags: _draft.dnsServerTags,
            );
            if (added == null || !mounted) return;
            _mutate(() => _draft.upsertDnsServer(null, added));
          },
          onEditServer: (index) async {
            final updated = await showDnsServerEditorDialog(
              context,
              initial: servers[index],
              outboundTags: _draft.outboundTags,
              dnsTags: _draft.dnsServerTags,
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertDnsServer(index, updated));
          },
          onDeleteServer: (index) =>
              _mutate(() => _draft.removeDnsServer(index)),
          onAddRule: () async {
            final added = await showSingBoxRuleEditorDialog(
              context,
              isDns: true,
              outboundTags: _draft.outboundTags,
              strategyGroupTags: outboundPartitions.strategyGroups,
              nodeTags: outboundPartitions.proxyNodes,
              dnsTags: _draft.dnsServerTags,
              ruleSetTags: combinedRuleSetTags,
            );
            if (added == null || !mounted) return;
            _mutate(() => _draft.upsertDnsRule(null, added));
          },
          onEditRule: (index) async {
            final updated = await showSingBoxRuleEditorDialog(
              context,
              initial: rules[index],
              isDns: true,
              outboundTags: _draft.outboundTags,
              strategyGroupTags: outboundPartitions.strategyGroups,
              nodeTags: outboundPartitions.proxyNodes,
              dnsTags: _draft.dnsServerTags,
              ruleSetTags: combinedRuleSetTags,
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertDnsRule(index, updated));
          },
          onDeleteRule: (index) => _mutate(() => _draft.removeDnsRule(index)),
          onReorderRule: (oldIndex, newIndex) =>
              _mutate(() => _draft.reorderDnsRule(oldIndex, newIndex)),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('dns')),
        );
      case 'outbounds':
        final outbounds = _extractMapList(value);
        return KernelConfigOutboundsCard(
          outbounds: outbounds,
          onAdd: () async {
            final added = await showOutboundEditorDialog(
              context,
              availableTags: _draft.outboundTags,
              dnsTags: _draft.dnsServerTags,
            );
            if (added == null || !mounted) return;
            _mutate(() => _draft.upsertOutbound(null, added));
          },
          onEdit: (index) async {
            final updated = await showOutboundEditorDialog(
              context,
              initial: outbounds[index],
              availableTags: _draft.outboundTags,
              dnsTags: _draft.dnsServerTags,
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertOutbound(index, updated));
          },
          onDelete: (index) => _mutate(() => _draft.removeOutbound(index)),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('outbounds')),
        );
      case 'route':
        final routeMap = value is Map
            ? Map<String, dynamic>.from(value)
            : const <String, dynamic>{};
        final ruleSets = _extractMapList(routeMap['rule_set']);
        final rules = _extractMapList(routeMap['rules']);
        return KernelConfigRouteCard(
          config: routeMap,
          outboundTags: _draft.outboundTags,
          dnsServerTags: _draft.dnsServerTags,
          summarizeRule: (rule) => summarizeSingBoxRule(rule, isDns: false),
          onGlobalChanged: ({
            finalOutbound,
            defaultDomainResolver,
            autoDetectInterface,
            findProcess,
            overrideAndroidVpn,
          }) => _mutate(() {
            _draft.updateRouteSettings(
              finalOutbound: finalOutbound,
              defaultDomainResolver: defaultDomainResolver,
              autoDetectInterface: autoDetectInterface,
              findProcess: findProcess,
              overrideAndroidVpn: overrideAndroidVpn,
            );
          }),
          onAddRuleSet: () async {
            final picked = await showRuleSetStorePickerDialog(
              context,
              storeEntries: widget.controller.settings.routeRuleSets,
              existingTags: _draft.ruleSetTags.toSet(),
            );
            if (picked == null || !mounted) return;
            final entryMap = _ruleSetEntryToSingBoxMap(picked);
            if (entryMap == null) {
              setState(() {
                _statusMessage = '规则集「${picked.tag}」缺少 URL 或本地路径，无法引用';
                _statusIsError = true;
              });
              return;
            }
            _mutate(() => _draft.upsertRuleSet(null, entryMap));
          },
          onEditRuleSet: (index) async {
            final updated = await showRuleSetItemEditorDialog(
              context,
              initial: ruleSets[index],
              outboundTags: _draft.outboundTags,
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertRuleSet(index, updated));
          },
          onDeleteRuleSet: (index) =>
              _mutate(() => _draft.removeRuleSet(index)),
          onAddRule: () async {
            final added = await showSingBoxRuleEditorDialog(
              context,
              isDns: false,
              outboundTags: _draft.outboundTags,
              strategyGroupTags: outboundPartitions.strategyGroups,
              nodeTags: outboundPartitions.proxyNodes,
              dnsTags: _draft.dnsServerTags,
              ruleSetTags: combinedRuleSetTags,
            );
            if (added == null || !mounted) return;
            _mutate(() => _draft.upsertRouteRule(null, added));
          },
          onEditRule: (index) async {
            final updated = await showSingBoxRuleEditorDialog(
              context,
              initial: rules[index],
              isDns: false,
              outboundTags: _draft.outboundTags,
              strategyGroupTags: outboundPartitions.strategyGroups,
              nodeTags: outboundPartitions.proxyNodes,
              dnsTags: _draft.dnsServerTags,
              ruleSetTags: combinedRuleSetTags,
            );
            if (updated == null || !mounted) return;
            _mutate(() => _draft.upsertRouteRule(index, updated));
          },
          onDeleteRule: (index) => _mutate(() => _draft.removeRouteRule(index)),
          onReorderRule: (oldIndex, newIndex) =>
              _mutate(() => _draft.reorderRouteRule(oldIndex, newIndex)),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('route')),
        );
      case 'experimental':
        return KernelConfigExperimentalCard(
          config: value is Map ? Map<String, dynamic>.from(value) : const {},
          onClashApiChanged: ({
            externalController,
            secret,
            defaultMode,
            externalUi,
          }) => _mutate(() {
            _draft.updateExperimental(
              clashApiListen: externalController,
              clashApiSecret: secret,
              clashApiDefaultMode: defaultMode,
              clashApiExternalUi: externalUi,
            );
          }),
          onCacheFileChanged: ({enabled, path, storeFakeip, storeRdrc}) =>
              _mutate(() {
                _draft.updateExperimental(
                  cacheEnabled: enabled,
                  cachePath: path,
                  cacheStoreFakeIp: storeFakeip,
                  cacheStoreRdrc: storeRdrc,
                );
              }),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('experimental')),
        );
      case 'ntp':
        return KernelConfigNtpCard(
          config: value is Map ? Map<String, dynamic>.from(value) : const {},
          outboundTags: _draft.outboundTags,
          dnsServerTags: _draft.dnsServerTags,
          onChanged: ({
            enabled,
            server,
            serverPort,
            interval,
            detour,
            domainResolver,
          }) => _mutate(() {
            _draft.updateNtp(
              enabled: enabled,
              server: server,
              serverPort: serverPort,
              interval: interval,
              detour: detour,
              domainResolver: domainResolver,
            );
          }),
          onDeleteSection: () =>
              _mutate(() => _draft.removeTopLevelSection('ntp')),
        );
      default:
        return KernelConfigGenericSectionCard(
          jsonKey: key,
          value: value,
          onEdit: () => _handleEditTopLevelSection(key, value),
          onDelete: () => _mutate(() => _draft.removeTopLevelSection(key)),
        );
    }
  }

  Widget _buildModeSwitcher() {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ViewModeButton(
            key: const ValueKey('config-inspector-mode-cards'),
            icon: Icons.dashboard_outlined,
            label: '卡片视图',
            selected: _viewMode == _InspectorViewMode.cards,
            onTap: () => _switchViewMode(_InspectorViewMode.cards),
          ),
          _ViewModeButton(
            key: const ValueKey('config-inspector-mode-json'),
            icon: Icons.data_object_rounded,
            label: 'JSON 源码',
            selected: _viewMode == _InspectorViewMode.json,
            onTap: () => _switchViewMode(_InspectorViewMode.json),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusStrip(List<String> issues) {
    final mc = context.mc;
    final overrideDiff = _isManaged ? _draft.diffSummaryFromBaseline() : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mc.borderSubtle),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          MeridianPill(
            text: _isManaged ? '托管模式 · Merge Patch 覆写' : '原生直通模式',
            fg: _isManaged ? mc.accent : mc.warning,
            bg: _isManaged ? mc.accentSoft : mc.warningSoft,
          ),
          if (issues.isEmpty)
            MeridianPill(
              text: '引用检查通过',
              dotColor: mc.signalUp,
              fg: mc.signalUp,
              bg: mc.signalUpSoft,
            )
          else
            Tooltip(
              message: issues.join('\n'),
              child: MeridianPill(
                text: '${issues.length} 项结构提示',
                dotColor: mc.danger,
                fg: mc.danger,
                bg: mc.dangerSoft,
              ),
            ),
          if (_isManaged && overrideDiff != null && overrideDiff.isNotEmpty) ...[
            MeridianPill(
              text: '已覆写 ${overrideDiff.length} 处',
              fg: mc.warning,
              bg: mc.warningSoft,
            ),
            TextButton.icon(
              key: const ValueKey('config-inspector-reset-overrides'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              onPressed: () => _mutate(() => _draft.resetToBaseline()),
              icon: const Icon(Icons.restore_rounded, size: 15),
              label: const Text('清除覆写', style: TextStyle(fontSize: 12)),
            ),
          ],
          if (!_isManaged)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(
                  value: _takeoverLocalInbounds,
                  onChanged: (v) => setState(() => _takeoverLocalInbounds = v),
                ),
                const SizedBox(width: 4),
                Text(
                  '本机接管 Mixed/TUN 入站',
                  style: TextStyle(fontSize: 12, color: mc.inkSecondary),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCardView(Map<String, dynamic> map) {
    final keys = orderedTopLevelSectionKeys(map);
    final activeFilter =
        _selectedSectionFilter != null && keys.contains(_selectedSectionFilter)
        ? _selectedSectionFilter
        : null;
    final visibleKeys = activeFilter == null ? keys : <String>[activeFilter];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text('全部 (${keys.length})'),
                  selected: activeFilter == null,
                  onSelected: (_) =>
                      setState(() => _selectedSectionFilter = null),
                ),
              ),
              for (final key in keys)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('config-inspector-filter-$key'),
                    label: Text(
                      classifyTopLevelSection(key) ==
                              KernelConfigSectionKind.other
                          ? key
                          : classifyTopLevelSection(key).title,
                    ),
                    selected: activeFilter == key,
                    onSelected: (_) =>
                        setState(() => _selectedSectionFilter = key),
                  ),
                ),
              ActionChip(
                key: const ValueKey('config-inspector-add-section'),
                avatar: const Icon(Icons.add_rounded, size: 16),
                label: const Text('添加字段'),
                onPressed: _handleAddTopLevelSection,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pairCompactCards =
                  constraints.maxWidth >= 760 &&
                  activeFilter == null &&
                  visibleKeys.contains('log') &&
                  visibleKeys.contains('experimental');
              final children = <Widget>[];
              if (widget.compileResult.warnings.isNotEmpty) {
                children.add(
                  Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: context.mc.warningSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      widget.compileResult.warnings.join('\n'),
                      style: TextStyle(fontSize: 12, color: context.mc.warning),
                    ),
                  ),
                );
              }
              if (pairCompactCards) {
                children.add(
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _buildSectionCard('log', map)),
                      const SizedBox(width: 12),
                      Expanded(child: _buildSectionCard('experimental', map)),
                    ],
                  ),
                );
                children.add(const SizedBox(height: 12));
              }
              for (final key in visibleKeys) {
                if (pairCompactCards && (key == 'log' || key == 'experimental')) {
                  continue;
                }
                children.add(_buildSectionCard(key, map));
                children.add(const SizedBox(height: 12));
              }
              if (visibleKeys.isEmpty) {
                children.add(
                  const MeridianEmptyState(
                    icon: Icons.layers_clear_outlined,
                    title: '当前配置没有顶层字段',
                    subtitle: '点击上方「添加字段」或切换至「JSON 源码」开始编写。',
                  ),
                );
              }
              return ListView(
                padding: const EdgeInsets.only(bottom: 6),
                children: children,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildJsonView() {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              key: const ValueKey('config-inspector-json-preview'),
              label: const Text('高亮折叠预览'),
              selected: _jsonSubMode == _JsonSubMode.preview,
              onSelected: (_) => _switchJsonSubMode(_JsonSubMode.preview),
            ),
            ChoiceChip(
              key: const ValueKey('config-inspector-json-edit'),
              label: const Text('源码编辑'),
              selected: _jsonSubMode == _JsonSubMode.edit,
              onSelected: (_) => _switchJsonSubMode(_JsonSubMode.edit),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_jsonError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              _jsonError!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ),
        Expanded(
          child: _jsonSubMode == _JsonSubMode.preview
              ? LayoutBuilder(
                  builder: (context, constraints) => JsonCodeViewer(
                    json: _draft.formattedJson,
                    maxHeight: constraints.maxHeight > 120
                        ? constraints.maxHeight - 40
                        : 220,
                    showCopy: true,
                    isPreformatted: true,
                  ),
                )
              : TextField(
                  key: const ValueKey('config-inspector-json-field'),
                  controller: _jsonCtrl,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  textAlignVertical: TextAlignVertical.top,
                  style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
                  decoration: const InputDecoration(
                    alignLabelWithHint: true,
                    hintText: '输入完整 sing-box JSON 配置',
                  ),
                  onChanged: (_) {
                    if (_jsonError != null) {
                      setState(() => _jsonError = null);
                    }
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final map = _draft.configMap;
    final issues = _draft.validate();
    final mc = context.mc;

    return MeridianDialog(
      title: '内核配置检视 · ${widget.config.name}',
      subtitle:
          '编译器: sing-box v${widget.compileResult.targetVersion.normalized} · '
          '${widget.compileResult.nodeCount} 节点 · '
          '${widget.compileResult.groupTags.length} 策略组',
      icon: Icons.dashboard_customize_outlined,
      titleTrailing: _buildModeSwitcher(),
      maxWidth: 960,
      maxHeightFactor: 0.88,
      scrollable: false,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildStatusStrip(issues),
          const SizedBox(height: 10),
          Expanded(
            child: _viewMode == _InspectorViewMode.cards
                ? _buildCardView(map)
                : _buildJsonView(),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              style: TextStyle(
                fontSize: 12,
                color: _statusIsError ? mc.danger : mc.signalUp,
              ),
            ),
          ],
        ],
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: (_checking || _saving) ? null : _handleValidateWithCore,
          icon: _checking
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.verified_outlined, size: 16),
          label: const Text('核心校验'),
        ),
        if (_isManaged)
          OutlinedButton.icon(
            onPressed: _saving ? null : _handleSaveAsRaw,
            icon: const Icon(Icons.file_copy_outlined, size: 16),
            label: const Text('另存为原生配置'),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        FilledButton.icon(
          key: const ValueKey('config-inspector-save'),
          onPressed: (_saving || !_hasChanges) ? null : _handleSave,
          icon: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_rounded, size: 17),
          label: const Text('保存修改'),
        ),
      ],
    );
  }
}

class _ViewModeButton extends StatelessWidget {
  const _ViewModeButton({
    super.key,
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
    final mc = context.mc;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? mc.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? mc.accent : mc.inkSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? mc.inkPrimary : mc.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
