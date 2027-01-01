import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/compiler/singbox_target_version.dart';
import '../../core/config/app_grouper.dart';
import '../../core/models/kernel_config.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/kernel_config_inspector_dialog.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/view_mode_toggle.dart';

/// 内核配置管理页（多套可切换的 Meridian 抽象内核配置 + 原生直通配置）。
///
/// 最终运行配置 = 绑定订阅节点 + 当前内核配置 + 本机运行参数 -> SingBoxCompiler。
class KernelConfigsScreen extends StatefulWidget {
  const KernelConfigsScreen({
    super.key,
    required this.controller,
    this.embedded = false,
    this.onOpenRouting,
    this.onOpenDeploy,
  });

  final AppController controller;
  final bool embedded;
  final VoidCallback? onOpenRouting;
  final VoidCallback? onOpenDeploy;

  @override
  State<KernelConfigsScreen> createState() => _KernelConfigsScreenState();
}

class _KernelConfigsScreenState extends State<KernelConfigsScreen> {
  bool get _gridMode => widget.controller.isGridView('kernel_configs');

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _openCompiledPreview(KernelConfig config) async {
    try {
      await showKernelConfigInspectorDialog(
        context,
        controller: widget.controller,
        config: config,
      );
    } catch (e) {
      _showSnack('打开配置检视失败: $e');
    }
  }

  Future<void> _openManagedEditor({KernelConfig? editing}) async {
    final isNew = editing == null;
    final base =
        editing ??
        KernelConfig(
          id: 'managed-${DateTime.now().millisecondsSinceEpoch}',
          name: '自定义托管配置',
          description: '由订阅节点与 Meridian 抽象规则实时编译生成。',
          isBuiltIn: false,
          mode: KernelConfigMode.managed,
          scenario: KernelConfigScenario.custom,
          updatedAt: DateTime.now(),
        );
    final spec = base.managed;
    final nameCtrl = TextEditingController(text: base.name);
    final descCtrl = TextEditingController(text: base.description);
    final overridesCtrl = TextEditingController(
      text: spec.overrides.isEmpty
          ? ''
          : const JsonEncoder.withIndent('  ').convert(spec.overrides),
    );
    var bindingMode = spec.nodeSource.bindingMode;
    final selectedSubIds = Set<String>.from(spec.nodeSource.subscriptionIds);
    var deduplicate = spec.nodeSource.deduplicateNodes;
    var prefixSub = spec.nodeSource.prefixWithSubscriptionName;
    var enableRegion = spec.strategyGroups.enableRegionGroups;
    var enableAuto = spec.strategyGroups.enableAutoGroup;
    final enabledAppIds = Set<String>.from(
      spec.strategyGroups.enabledAppGroupIds,
    );
    var finalPolicy = spec.strategyGroups.finalPolicy;
    var enableDns = spec.dns.enabled;
    var enableFakeIp = spec.dns.enableFakeIp;
    var ruleSource = spec.route.ruleSource;
    var bypassCn = spec.route.bypassLanAndChina;
    var blockAds = spec.route.blockAds;
    var overrideInbound = spec.inboundOverride.enabled;
    String? errorText;

    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final subs = widget.controller.subscriptions;
          return MeridianDialog(
            title: isNew ? '新建托管内核配置' : '编辑托管配置 · ${base.name}',
            subtitle: '版本无关抽象层：由编译器自动输出当前 sing-box 内核格式',
            icon: Icons.tune_rounded,
            maxWidth: 640,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: '配置名称'),
                ),
                const SizedBox(height: MeridianSpace.sm),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: '配置说明',
                    hintText: '可选',
                  ),
                ),
                const SizedBox(height: MeridianSpace.md),
                Text(
                  '1. 订阅源绑定',
                  style: TextStyle(
                    fontSize: MeridianType.subtitle,
                    fontWeight: FontWeight.w700,
                    color: context.mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mode in SubscriptionBindingMode.values)
                      ChoiceChip(
                        label: Text(mode.label),
                        selected: bindingMode == mode,
                        onSelected: (_) =>
                            setDialogState(() => bindingMode = mode),
                      ),
                  ],
                ),
                if (bindingMode == SubscriptionBindingMode.selected) ...[
                  const SizedBox(height: 8),
                  if (subs.isEmpty)
                    Text(
                      '暂无订阅源，请先在「订阅」页添加。',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.mc.inkSecondary,
                      ),
                    )
                  else
                    Wrap(
                      spacing: MeridianSpace.xs,
                      runSpacing: MeridianSpace.xs,
                      children: [
                        for (final sub in subs)
                          FilterChip(
                            label: Text('${sub.name} (${sub.nodes.length})'),
                            selected: selectedSubIds.contains(sub.id),
                            onSelected: (checked) => setDialogState(() {
                              if (checked) {
                                selectedSubIds.add(sub.id);
                              } else {
                                selectedSubIds.remove(sub.id);
                              }
                            }),
                          ),
                      ],
                    ),
                ],
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('按出站参数自动去重'),
                  value: deduplicate,
                  onChanged: (v) => setDialogState(() => deduplicate = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('节点名前缀订阅名'),
                  value: prefixSub,
                  onChanged: (v) => setDialogState(() => prefixSub = v),
                ),
                const Divider(height: MeridianSpace.lg),
                Text(
                  '2. 策略组与分流意图',
                  style: TextStyle(
                    fontSize: MeridianType.subtitle,
                    fontWeight: FontWeight.w700,
                    color: context.mc.inkPrimary,
                  ),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动测速组'),
                  value: enableAuto,
                  onChanged: (v) => setDialogState(() => enableAuto = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('按地区自动分组'),
                  value: enableRegion,
                  onChanged: (v) => setDialogState(() => enableRegion = v),
                ),
                const SizedBox(height: MeridianSpace.xs),
                LayoutBuilder(
                  builder: (context, constraints) {
                    const chipGap = MeridianSpace.xs;
                    final chipCols = constraints.maxWidth >= 420 ? 4 : 2;
                    final chipWidth =
                        (constraints.maxWidth - chipGap * (chipCols - 1)) /
                        chipCols;
                    return Wrap(
                      spacing: chipGap,
                      runSpacing: chipGap,
                      children: [
                        for (final app in appCatalog)
                          SizedBox(
                            width: chipWidth,
                            child: FilterChip(
                              label: Center(
                                child: Text(
                                  app.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              selected: enabledAppIds.contains(app.id),
                              onSelected: (v) => setDialogState(() {
                                if (v) {
                                  enabledAppIds.add(app.id);
                                } else {
                                  enabledAppIds.remove(app.id);
                                }
                              }),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: MeridianSpace.sm),
                DropdownButtonFormField<KernelFinalPolicy>(
                  initialValue: finalPolicy,
                  decoration: const InputDecoration(labelText: '兜底出口策略'),
                  items: [
                    for (final p in KernelFinalPolicy.values)
                      DropdownMenuItem(value: p, child: Text(p.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => finalPolicy = v);
                  },
                ),
                const SizedBox(height: MeridianSpace.sm),
                DropdownButtonFormField<KernelRuleSource>(
                  initialValue: ruleSource,
                  decoration: const InputDecoration(labelText: '分流规则源'),
                  items: [
                    for (final s in KernelRuleSource.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => ruleSource = v);
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用 DNS 接管'),
                  value: enableDns,
                  onChanged: (v) => setDialogState(() => enableDns = v),
                ),
                if (enableDns)
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用 FakeIP'),
                    value: enableFakeIp,
                    onChanged: (v) => setDialogState(() => enableFakeIp = v),
                  ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('绕过局域网与中国大陆'),
                  value: bypassCn,
                  onChanged: (v) => setDialogState(() => bypassCn = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('广告域名拦截 (reject)'),
                  value: blockAds,
                  onChanged: (v) => setDialogState(() => blockAds = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('使用方案独立入站覆写（如 OpenWrt 旁路由）'),
                  subtitle: const Text('关闭时自动继承本机「设置 → 本机内核运行」参数'),
                  value: overrideInbound,
                  onChanged: (v) => setDialogState(() => overrideInbound = v),
                ),
                const SizedBox(height: MeridianSpace.sm),
                TextField(
                  controller: overridesCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '高级 JSON Merge Patch 覆盖（可选，留空不覆盖）',
                    hintText: '{"log": {"level": "debug"}}',
                    alignLabelWithHint: true,
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorText!,
                    style: TextStyle(fontSize: 12, color: context.mc.danger),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  Map<String, dynamic> parsedOverrides = const {};
                  final rawPatch = overridesCtrl.text.trim();
                  if (rawPatch.isNotEmpty) {
                    try {
                      final decoded = jsonDecode(rawPatch);
                      if (decoded is! Map) {
                        setDialogState(() => errorText = '高级覆盖必须是 JSON 对象');
                        return;
                      }
                      parsedOverrides = Map<String, dynamic>.from(decoded);
                    } catch (e) {
                      setDialogState(() => errorText = '高级覆盖 JSON 解析失败: $e');
                      return;
                    }
                  }

                  final updated = base.copyWith(
                    name: nameCtrl.text.trim().isEmpty
                        ? base.name
                        : nameCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                    managed: spec.copyWith(
                      nodeSource: spec.nodeSource.copyWith(
                        bindingMode: bindingMode,
                        subscriptionIds: selectedSubIds.toList(),
                        deduplicateNodes: deduplicate,
                        prefixWithSubscriptionName: prefixSub,
                      ),
                      strategyGroups: spec.strategyGroups.copyWith(
                        enableAutoGroup: enableAuto,
                        enableRegionGroups: enableRegion,
                        enabledAppGroupIds: enabledAppIds.toList(),
                        finalPolicy: finalPolicy,
                      ),
                      dns: spec.dns.copyWith(
                        enabled: enableDns,
                        enableFakeIp: enableFakeIp,
                      ),
                      route: spec.route.copyWith(
                        ruleSource: ruleSource,
                        bypassLanAndChina: bypassCn,
                        blockAds: blockAds,
                      ),
                      inboundOverride: spec.inboundOverride.copyWith(
                        enabled: overrideInbound,
                      ),
                      overrides: parsedOverrides,
                    ),
                  );
                  try {
                    await widget.controller.saveKernelConfig(
                      updated,
                      activate: isNew,
                      reloadCore: true,
                    );
                    if (!dialogContext.mounted) return;
                    Navigator.pop(dialogContext);
                    _showSnack('内核配置「${updated.name}」已保存');
                  } catch (e) {
                    setDialogState(() => errorText = '保存失败: $e');
                  }
                },
                icon: const Icon(Icons.check_rounded, size: MeridianIconSize.sm),
                label: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
    overridesCtrl.dispose();
  }

  Future<void> _openRawEditor({KernelConfig? editing}) async {
    if (editing != null) {
      await _openCompiledPreview(editing);
      return;
    }
    final isNew = true;
    final nameCtrl = TextEditingController();
    final jsonCtrl = TextEditingController();
    var takeover = true;
    String? errorText;

    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => MeridianDialog(
          title: '导入原生 sing-box JSON 配置',
          subtitle: '直通模式不做反向同步或 DNS/路由混合叠加，仅衔接 Clash API 控制面',
          icon: Icons.data_object_rounded,
          maxWidth: 680,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: '配置名称'),
              ),
              const SizedBox(height: MeridianSpace.sm),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('由本机运行参数接管 Mixed / TUN 入站'),
                subtitle: const Text('保持系统代理与本机端口开关正常工作；关闭则完全按原文入站运行'),
                value: takeover,
                onChanged: (v) => setDialogState(() => takeover = v),
              ),
              const SizedBox(height: MeridianSpace.sm),
              Wrap(
                spacing: MeridianSpace.xs,
                runSpacing: MeridianSpace.xs,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData(
                        Clipboard.kTextPlain,
                      );
                      final text = data?.text;
                      if (text != null && text.isNotEmpty) {
                        jsonCtrl.text = text;
                        setDialogState(() => errorText = null);
                      }
                    },
                    icon: const Icon(
                      Icons.content_paste_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('粘贴'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      final raw = jsonCtrl.text.trim();
                      if (raw.isEmpty) return;
                      try {
                        final decoded = jsonDecode(raw);
                        jsonCtrl.text = const JsonEncoder.withIndent(
                          '  ',
                        ).convert(decoded);
                        setDialogState(() => errorText = null);
                      } catch (e) {
                        setDialogState(() => errorText = 'JSON 格式化失败: $e');
                      }
                    },
                    icon: const Icon(
                      Icons.auto_fix_high_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('格式化'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      jsonCtrl.clear();
                      setDialogState(() => errorText = null);
                    },
                    icon: const Icon(
                      Icons.clear_all_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('清空'),
                  ),
                ],
              ),
              const SizedBox(height: MeridianSpace.xs),
              TextField(
                controller: jsonCtrl,
                maxLines: 12,
                style: MeridianTheme.mono(size: MeridianType.label),
                decoration: const InputDecoration(
                  labelText: '完整 sing-box JSON 配置原文',
                  alignLabelWithHint: true,
                ),
              ),
              if (errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  errorText!,
                  style: TextStyle(fontSize: 12, color: context.mc.danger),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              onPressed: () async {
                final rawText = jsonCtrl.text.trim();
                if (rawText.isEmpty) {
                  setDialogState(() => errorText = '请输入 sing-box JSON 内容');
                  return;
                }
                try {
                  if (isNew) {
                    await widget.controller.importRawKernelConfig(
                      name: nameCtrl.text.trim(),
                      rawJson: rawText,
                      takeoverLocalInbounds: takeover,
                      activate: true,
                    );
                  }
                  if (!dialogContext.mounted) return;
                  Navigator.pop(dialogContext);
                  _showSnack('原生直通配置已保存');
                } catch (e) {
                  setDialogState(() => errorText = '$e');
                }
              },
              icon: const Icon(Icons.check_rounded, size: MeridianIconSize.sm),
              label: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    jsonCtrl.dispose();
  }

  void _setGridMode(bool value) {
    widget.controller.setGridView('kernel_configs', value);
  }

  Widget _buildConfigCard(
    KernelConfig config,
    String activeId,
    List<KernelConfig> configs, {
    bool equalizeHeight = false,
  }) {
    return _KernelConfigCard(
      config: config,
      isActive: config.id == activeId,
      enabledSubscriptionCount: widget.controller.enabledSubscriptions.length,
      equalizeHeight: equalizeHeight,
      onActivate: () => widget.controller.selectKernelConfig(config.id),
      onEdit: () => config.isManaged
          ? _openManagedEditor(editing: config)
          : _openRawEditor(editing: config),
      onPreview: () => _openCompiledPreview(config),
      onOpenRouting: config.isManaged && config.id == activeId
          ? widget.onOpenRouting
          : null,
      onOpenDeploy: widget.onOpenDeploy,
      onRefreshRaw: config.isRawPassthrough && config.raw.hasSourceUrl
          ? () async {
              try {
                await widget.controller.refreshRawKernelConfig(config.id);
              } catch (e) {
                _showSnack('刷新失败: $e');
              }
            }
          : null,
      onDelete: (!config.isBuiltIn && configs.length > 1)
          ? () => widget.controller.deleteKernelConfig(config.id)
          : null,
    );
  }

  Widget _buildConfigCollection(List<KernelConfig> configs, String activeId) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = !_gridMode
            ? 1
            : (constraints.maxWidth >= 1180
                  ? 3
                  : (constraints.maxWidth >= 720 ? 2 : 1));
        if (cols <= 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < configs.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _buildConfigCard(configs[i], activeId, configs),
              ],
            ],
          );
        }

        final rows = <Widget>[];
        for (var i = 0; i < configs.length; i += cols) {
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < cols; c++) ...[
                    if (c > 0) const SizedBox(width: 12),
                    Expanded(
                      child: i + c < configs.length
                          ? _buildConfigCard(
                              configs[i + c],
                              activeId,
                              configs,
                              equalizeHeight: true,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final configs = widget.controller.kernelConfigs;
    final activeId = widget.controller.activeKernelConfigId;
    final active = widget.controller.activeKernelConfig;
    final targetVer = SingBoxTargetVersion.parseOrBundled(
      widget.controller.engineStatus.coreVersion,
    );

    final actionButtons = <Widget>[
      MeridianViewModeToggle(
        key: const ValueKey('kernel-configs-layout-toggle'),
        isGrid: _gridMode,
        onChanged: _setGridMode,
      ),
      if (active != null)
        OutlinedButton.icon(
          onPressed: () => _openCompiledPreview(active),
          icon: const Icon(Icons.code_rounded, size: MeridianIconSize.sm),
          label: const Text('检视运行配置'),
        ),
      OutlinedButton.icon(
        onPressed: () => _openRawEditor(),
        icon: const Icon(Icons.data_object_rounded, size: MeridianIconSize.sm),
        label: const Text('导入原生 JSON'),
      ),
      FilledButton.icon(
        onPressed: () => _openManagedEditor(),
        icon: const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
        label: const Text('新建托管配置'),
      ),
    ];

    return SingleChildScrollView(
      padding: MeridianTheme.pagePadding(context),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: _gridMode ? 1440 : 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.embedded) ...[
                MeridianPageHeader(
                  title: '内核配置',
                  subtitle:
                      '订阅节点 + 内核配置 + 本机运行参数 → sing-box v${targetVer.normalized} 编译器',
                  actions: actionButtons,
                ),
                const SizedBox(height: 16),
              ] else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'sing-box v${targetVer.normalized} · ${configs.length} 套配置',
                      style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                    ),
                    Wrap(spacing: 8, runSpacing: 8, children: actionButtons),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              _buildConfigCollection(configs, activeId),
            ],
          ),
        ),
      ),
    );
  }
}

class _KernelConfigCard extends StatelessWidget {
  const _KernelConfigCard({
    required this.config,
    required this.isActive,
    required this.enabledSubscriptionCount,
    required this.onActivate,
    required this.onEdit,
    required this.onPreview,
    this.equalizeHeight = false,
    this.onOpenRouting,
    this.onOpenDeploy,
    this.onRefreshRaw,
    this.onDelete,
  });

  final KernelConfig config;
  final bool isActive;
  final int enabledSubscriptionCount;
  final bool equalizeHeight;
  final VoidCallback onActivate;
  final VoidCallback onEdit;
  final VoidCallback onPreview;
  final VoidCallback? onOpenRouting;
  final VoidCallback? onOpenDeploy;
  final VoidCallback? onRefreshRaw;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final managed = config.managed;

    final bindingLabel = managed.nodeSource.bindingMode ==
            SubscriptionBindingMode.allEnabled
        ? '绑定：全部已启用订阅 ($enabledSubscriptionCount)'
        : '绑定：指定 ${managed.nodeSource.subscriptionIds.length} 个订阅';
    final cardBg = isActive
        ? Color.alphaBlend(
            colorScheme.primaryContainer.withValues(alpha: 0.34),
            colorScheme.surfaceContainerLow,
          )
        : colorScheme.surfaceContainerLow;

    return RepaintBoundary(
      child: MeridianCard(
        surface: MeridianCardSurface.solid,
        highlighted: isActive,
        highlightColor: colorScheme.primary,
        backgroundColor: cardBg,
        padding: MeridianSpace.cardPadding,
        radius: MeridianRadius.lg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: MeridianSpace.xs,
                    runSpacing: MeridianSpace.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        config.name,
                        style: TextStyle(
                          fontSize: MeridianType.title,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      if (isActive)
                        MeridianPill(
                          text: '当前生效',
                          dotColor: mc.signalUp,
                          fg: mc.signalUp,
                          bg: mc.signalUpSoft,
                        ),
                      MeridianPill(
                        text: config.mode.label,
                        fg: config.isManaged ? colorScheme.primary : mc.warning,
                        bg: config.isManaged
                            ? colorScheme.primaryContainer
                            : mc.warningSoft,
                      ),
                      MeridianPill(
                        text: config.scenario.label,
                        fg: mc.inkSecondary,
                        bg: mc.surfaceRecessed,
                      ),
                    ],
                  ),
                ),
                if (!isActive)
                  FilledButton.tonal(
                    onPressed: onActivate,
                    child: const Text('启用'),
                  ),
              ],
            ),
            if (config.description.isNotEmpty) ...[
              const SizedBox(height: MeridianSpace.xxs),
              Text(
                config.description,
                style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
              ),
            ],
            const SizedBox(height: MeridianSpace.sm),
            if (config.isManaged)
              Wrap(
                spacing: MeridianSpace.sm,
                runSpacing: MeridianSpace.xxs,
                children: [
                  Text(
                    bindingLabel,
                    style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                  ),
                  Text(
                    managed.inboundOverride.enabled
                        ? '入站：方案独立覆写'
                        : '入站：继承本机运行参数',
                    style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                  ),
                  Text(
                    '分流：${managed.route.ruleSource.label}',
                    style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                  ),
                  if (managed.dns.enableFakeIp)
                    Text(
                      'DNS：FakeIP',
                      style: TextStyle(fontSize: MeridianType.label, color: colorScheme.primary),
                    ),
                ],
              )
            else
              Wrap(
                spacing: MeridianSpace.sm,
                runSpacing: MeridianSpace.xxs,
                children: [
                  Text(
                    config.raw.takeoverLocalInbounds
                        ? '入站：接管本机 Mixed / TUN'
                        : '入站：按原文运行',
                    style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                  ),
                  if (config.raw.hasSourceUrl)
                    Text(
                      '来源：${config.raw.sourceUrl}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: MeridianType.label, color: mc.inkMuted),
                    ),
                ],
              ),
            if (equalizeHeight)
              const Spacer()
            else
              const SizedBox(height: MeridianSpace.sm),
            Wrap(
              spacing: MeridianSpace.xs,
              runSpacing: MeridianSpace.xs,
              children: [
                if (onOpenRouting != null)
                  FilledButton.tonalIcon(
                    onPressed: onOpenRouting,
                    icon: const Icon(Icons.alt_route_rounded, size: MeridianIconSize.sm),
                    label: const Text('编辑路由与 DNS'),
                  ),
                OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_rounded, size: MeridianIconSize.sm),
                  label: Text(config.isManaged ? '编辑方案' : '编辑原文'),
                ),
                OutlinedButton.icon(
                  onPressed: onPreview,
                  icon: const Icon(Icons.dashboard_customize_rounded, size: MeridianIconSize.sm),
                  label: const Text('查看配置'),
                ),
                if (onRefreshRaw != null)
                  OutlinedButton.icon(
                    onPressed: onRefreshRaw,
                    icon: const Icon(Icons.sync_rounded, size: MeridianIconSize.sm),
                    label: const Text('拉取更新'),
                  ),
                if (onOpenDeploy != null &&
                    config.scenario == KernelConfigScenario.openwrtRouter)
                  OutlinedButton.icon(
                    onPressed: onOpenDeploy,
                    icon: const Icon(Icons.cloud_upload_rounded, size: MeridianIconSize.sm),
                    label: const Text('部署到 OpenWrt'),
                  ),
                if (onDelete != null)
                  TextButton.icon(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(foregroundColor: mc.danger),
                    icon: const Icon(Icons.delete_rounded, size: MeridianIconSize.sm),
                    label: const Text('删除'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
