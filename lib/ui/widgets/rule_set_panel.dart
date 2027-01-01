import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/config/rule_set_catalog.dart';
import '../../core/config/rule_set_service.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/dns_route_options.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'meridian_dialog.dart';

/// 「规则集 · 已安装与缓存」面板。
///
/// 集中管理 sing-box v1.14 `route.rule_set` 的三件事：
///   * 当前生效配置 + 用户自定义规则集的本地缓存状态（下载 / 刷新 / 清缓存）；
///   * 规则集中心 URL 模板（`{kind}` / `{tag}` / `{ext}` 占位符）；
///   * 多源回退队列与规则集定义（常用 `.srs` 预设 + 自定义条目）。
///
/// 全部持久化都经 [AppController.updateSettings] / [AppController.saveRuleWithRuleSets]
/// 完成；下载动作由 [AppController] 的规则集服务负责，页面只消费状态。
class RuleSetPanel extends StatefulWidget {
  const RuleSetPanel({
    super.key,
    required this.controller,
    this.ruleSetService,
  });

  final AppController controller;
  final RuleSetService? ruleSetService;

  @override
  State<RuleSetPanel> createState() => _RuleSetPanelState();
}

class _RuleSetPanelState extends State<RuleSetPanel> {
  late final TextEditingController _hubCtrl;
  late final FocusNode _hubFocus;

  bool _refreshing = false;
  bool _downloadingAll = false;

  AppSettings get _settings => widget.controller.settings;

  @override
  void initState() {
    super.initState();
    _hubCtrl = TextEditingController(text: _settings.ruleSetHubTemplate);
    _hubFocus = FocusNode()..addListener(_onHubFocusChanged);
    _hubCtrl.addListener(_onHubTextChanged);
    widget.controller.addListener(_onControllerChanged);
    // 首次进入页签时刷新缓存状态；不阻塞 UI，结果回来时 controller 会通知。
    unawaited(widget.controller.refreshRuleSetStatuses());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _hubCtrl.removeListener(_onHubTextChanged);
    _hubCtrl.dispose();
    _hubFocus.removeListener(_onHubFocusChanged);
    _hubFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!_hubFocus.hasFocus &&
        _hubCtrl.text != _settings.ruleSetHubTemplate) {
      _hubCtrl.text = _settings.ruleSetHubTemplate;
    }
    if (mounted) setState(() {});
  }

  /// 模板输入过程中的实时预览刷新（不落盘）。
  void _onHubTextChanged() {
    if (mounted) setState(() {});
  }

  void _onHubFocusChanged() {
    if (!_hubFocus.hasFocus) _commitHubTemplate();
  }

  Future<void> _persist(AppSettings updated) async {
    await widget.controller.updateSettings(updated, reloadCore: true);
    if (mounted) setState(() {});
  }

  Future<void> _saveRuleSets(
    AppSettings updated,
    Iterable<String> referenced,
  ) async {
    final result = await widget.controller.saveRuleWithRuleSets(
      updated: updated,
      referencedRuleSetTags: referenced,
    );
    if (!mounted) return;
    if (!result.ok) {
      _snack(result.error ?? '规则集保存失败');
      return;
    }
    setState(() {});
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return ListView(
      padding: MeridianTheme.pagePadding(context),
      children: [
        _buildStatusCard(),
        const SizedBox(height: 12),
        _buildHubTemplateCard(s),
        const SizedBox(height: 12),
        _buildSourcesCard(s),
        const SizedBox(height: 12),
        _buildDefinitionsCard(s),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 区块 1：当前生效配置 + 用户自定义规则集的缓存状态
  // ---------------------------------------------------------------------------

  Widget _buildStatusCard() {
    final mc = context.mc;
    final statuses = widget.controller.ruleSetStatuses;
    final downloading = widget.controller.downloadingRuleSetTags;
    final writeError = widget.controller.storage.lastWriteError;
    return _SectionCard(
      title: '规则集状态',
      children: [
        Text(
          '汇总当前生效配置自带的 route.rule_set 与用户自定义规则集。'
          '已缓存的文件会以 local 规则集注入运行配置，启动与热重载不再联网下载。',
          style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkMuted),
        ),
        if (writeError != null) ...[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('rule-set-write-warning'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: mc.warningSoft,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.warning.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, size: 15, color: mc.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '本地写入失败：$writeError。规则集缓存可能无法保存，'
                    '请检查数据目录权限或安全软件拦截。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: mc.warning,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            () {
              final cachedCount = statuses
                  .where((item) => item.localPath.trim().isNotEmpty)
                  .length;
              final presetCachedCount = statuses
                  .where(
                    (item) =>
                        item.origin == RuleSetOrigin.preset &&
                        item.localPath.trim().isNotEmpty,
                  )
                  .length;
              final addedCount = statuses
                  .where((item) => item.origin != RuleSetOrigin.preset)
                  .length;
              return MeridianPill(
                icon: Icons.rule_folder_rounded,
                text: presetCachedCount > 0
                    ? '已添加 $addedCount · 预设缓存 $presetCachedCount · 共 ${statuses.length}'
                    : '共 ${statuses.length} 个 · 已缓存 $cachedCount',
                fg: mc.inkSecondary,
                mono: false,
              );
            }(),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _refreshing ? null : _refreshStatuses,
                  icon: _refreshing
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(
                    _refreshing ? '刷新中' : '刷新状态',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                  ),
                ),
                FilledButton.icon(
                  onPressed: (_downloadingAll || downloading.isNotEmpty)
                      ? null
                      : _downloadAll,
                  icon: _downloadingAll
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : const Icon(Icons.cloud_download_rounded, size: 15),
                  label: Text(
                    _downloadingAll ? '下载中' : '全部下载 / 更新',
                    style: const TextStyle(fontSize: 12),
                  ),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (statuses.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Text(
              '当前配置与自定义设置中都没有规则集。可在下方添加常用 .srs 预设。',
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            ),
          )
        else
          _ResponsiveCardGrid(
            itemCount: statuses.length,
            itemBuilder: (i) => _RuleSetStatusCard(
              key: ValueKey('rule-set-status-card-${statuses[i].tag}'),
              status: statuses[i],
              downloading: downloading.contains(statuses[i].tag),
              onDownload: () => _downloadOne(statuses[i]),
              onClear: () => _clearOne(statuses[i]),
            ),
          ),
      ],
    );
  }

  Future<void> _refreshStatuses() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.controller.refreshRuleSetStatuses();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _downloadOne(RuleSetCacheStatus status) async {
    final error = await widget.controller.downloadRuleSet(status.tag);
    if (!mounted) return;
    if (error != null) {
      _snack('规则集 ${status.tag} 下载失败：$error');
    } else {
      _snack('规则集 ${status.tag} 已就绪');
    }
  }

  Future<void> _downloadAll() async {
    setState(() => _downloadingAll = true);
    try {
      final result = await widget.controller.downloadAllRuleSets();
      if (!mounted) return;
      final detail = result.errors.isEmpty
          ? ''
          : '；${result.errors.first}'
              '${result.errors.length > 1 ? ' 等 ${result.errors.length} 项失败' : ''}';
      _snack('规则集下载完成：成功 ${result.succeeded} 个，失败 ${result.failed} 个$detail');
    } finally {
      if (mounted) setState(() => _downloadingAll = false);
    }
  }

  Future<void> _clearOne(RuleSetCacheStatus status) async {
    await widget.controller.clearRuleSetCache(status.tag);
    if (!mounted) return;
    _snack('已清除规则集 ${status.tag} 的本地缓存');
  }

  // ---------------------------------------------------------------------------
  // 区块 2：规则集中心 URL 模板
  // ---------------------------------------------------------------------------

  Widget _buildHubTemplateCard(AppSettings s) {
    final mc = context.mc;
    final template = _hubCtrl.text.trim();
    final geositePreview = template.isEmpty
        ? ''
        : renderRuleSetUrlTemplate(
            template,
            tag: 'geosite-cn',
            format: RouteRuleSetFormat.binary,
          );
    final geoipPreview = template.isEmpty
        ? ''
        : renderRuleSetUrlTemplate(
            template,
            tag: 'geoip-cn',
            format: RouteRuleSetFormat.binary,
          );
    return _SectionCard(
      title: '规则集中心 URL 模板',
      children: [
        Text(
          '占位符：{kind} 自动推导 geoip / geosite，{tag} 为规则集 tag，'
          '{ext} 为 srs / json。主源不可用时按下方自定义源顺序回退；'
          '下载源与代理偏好属于全局软件设置，切换原生直通配置不影响下载。',
          style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _hubCtrl,
          focusNode: _hubFocus,
          onSubmitted: (_) => _commitHubTemplate(),
          decoration: InputDecoration(
            labelText: 'URL 模板',
            hintText: 'https://.../sing-{kind}/rule-set/{tag}.{ext}',
            suffixIcon: IconButton(
              tooltip: '保存模板',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.check_rounded, size: 18),
              onPressed: _commitHubTemplate,
            ),
          ),
        ),
        const SizedBox(height: 10),
        _PreviewLine(label: 'geosite-cn', url: geositePreview),
        const SizedBox(height: 4),
        _PreviewLine(label: 'geoip-cn', url: geoipPreview),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kRuleSetHubTemplates)
              ActionChip(
                label: Text(
                  preset.name,
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _applyHubTemplate(preset.template),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _ToggleRow(
          title: '通过本机代理下载规则集',
          subtitle: '开启后在隧道连接期间优先经本机 Mixed 入站代理下载 .srs，'
              '避免直连 GitHub 超时',
          value: s.ruleSetDownloadViaProxy,
          onChanged: (v) =>
              _persist(s.copyWith(ruleSetDownloadViaProxy: v)),
        ),
      ],
    );
  }

  void _applyHubTemplate(String template) {
    _hubCtrl.text = template;
    _hubCtrl.selection = TextSelection.collapsed(offset: template.length);
    _commitHubTemplate();
  }

  void _commitHubTemplate() {
    final value = _hubCtrl.text.trim();
    if (value == _settings.ruleSetHubTemplate) return;
    if (value.isNotEmpty && !_looksLikeHttpUrl(value)) {
      _snack('URL 模板必须以 http:// 或 https:// 开头');
      return;
    }
    unawaited(_persist(_settings.copyWith(ruleSetHubTemplate: value)));
  }

  // ---------------------------------------------------------------------------
  // 区块 3：自定义规则集源（多源回退）
  // ---------------------------------------------------------------------------

  Widget _buildSourcesCard(AppSettings s) {
    final mc = context.mc;
    final sources = s.ruleSetSources;
    return _SectionCard(
      title: '自定义规则集源',
      children: [
        Text(
          '主源（URL 模板）失败时按列表顺序回退到下一个启用源；'
          '停用的源不参与下载。',
          style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.dns_rounded,
              text: '共 ${sources.length} 个源',
              fg: mc.inkSecondary,
              mono: false,
            ),
            FilledButton.icon(
              onPressed: _addSource,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('新增规则集源', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (sources.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Text(
              '尚无自定义规则集源，仅使用规则集中心模板下载',
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            ),
          )
        else
          for (var i = 0; i < sources.length; i++) ...[
            _SourceCard(
              source: sources[i],
              onToggle: (v) => _toggleSource(sources[i], v),
              onEdit: () => _editSource(sources[i]),
              onDelete: () => _deleteSource(sources[i]),
              onMoveUp: i == 0 ? null : () => _moveSource(i, i - 1),
              onMoveDown: i == sources.length - 1
                  ? null
                  : () => _moveSource(i, i + 1),
            ),
            if (i != sources.length - 1) const SizedBox(height: 8),
          ],
      ],
    );
  }

  Future<void> _addSource() async {
    final source = await _showSourceDialog();
    if (source == null) return;
    final sources = List<RuleSetSource>.from(_settings.ruleSetSources)
      ..add(source);
    await _persist(_settings.copyWith(ruleSetSources: sources));
  }

  Future<void> _editSource(RuleSetSource source) async {
    final updated = await _showSourceDialog(initial: source);
    if (updated == null) return;
    final sources = [
      for (final item in _settings.ruleSetSources)
        item.id == source.id ? updated : item,
    ];
    await _persist(_settings.copyWith(ruleSetSources: sources));
  }

  Future<void> _toggleSource(RuleSetSource source, bool enabled) async {
    final sources = [
      for (final item in _settings.ruleSetSources)
        item.id == source.id ? item.copyWith(enabled: enabled) : item,
    ];
    await _persist(_settings.copyWith(ruleSetSources: sources));
  }

  Future<void> _deleteSource(RuleSetSource source) async {
    final sources = _settings.ruleSetSources
        .where((item) => item.id != source.id)
        .toList(growable: false);
    await _persist(_settings.copyWith(ruleSetSources: sources));
  }

  Future<void> _moveSource(int from, int to) async {
    final sources = List<RuleSetSource>.from(_settings.ruleSetSources);
    if (to < 0 || to >= sources.length) return;
    final item = sources.removeAt(from);
    sources.insert(to, item);
    await _persist(_settings.copyWith(ruleSetSources: sources));
  }

  Future<RuleSetSource?> _showSourceDialog({RuleSetSource? initial}) {
    return showDialog<RuleSetSource>(
      context: context,
      builder: (_) => _SourceDialog(initial: initial),
    );
  }

  // ---------------------------------------------------------------------------
  // 区块 4：规则集定义（预设 + 自定义条目）
  // ---------------------------------------------------------------------------

  Widget _buildDefinitionsCard(AppSettings s) {
    final mc = context.mc;
    final entries = s.routeRuleSets;
    return _SectionCard(
      title: '规则集定义 (route.rule_set)',
      children: [
        Text(
          '为路由 / DNS 规则提供可引用的规则集。常用预设点击即添加并预下载；'
          '自定义条目可选择跟随规则集中心模板或指定固定地址 / 本地文件。',
          style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kSingBoxRuleSetPresets)
              Tooltip(
                message: preset.description,
                child: FilterChip(
                  label: Text(
                    preset.label,
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: entries.any(
                    (entry) => entry.tag == preset.tag && entry.enabled,
                  ),
                  onSelected: (selected) => _togglePreset(preset, selected),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.rule_folder_rounded,
              text: '共 ${entries.length} 个',
              fg: mc.inkSecondary,
              mono: false,
            ),
            FilledButton.icon(
              onPressed: _addRuleSet,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('新增规则集', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (entries.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Text(
              '尚无规则集定义',
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            ),
          )
        else
          _ResponsiveCardGrid(
            itemCount: entries.length,
            itemBuilder: (i) => _RuleSetEntryCard(
              key: ValueKey('rule-set-entry-card-${entries[i].tag}'),
              entry: entries[i],
              onToggle: (v) => _toggleRuleSet(entries[i], v),
              onEdit: () => _editRuleSet(entries[i]),
              onDelete: () => _deleteRuleSet(entries[i]),
            ),
          ),
      ],
    );
  }

  Future<void> _togglePreset(
    SingBoxRuleSetPreset preset,
    bool selected,
  ) async {
    final entries = List<RouteRuleSetEntry>.from(_settings.routeRuleSets);
    final index = entries.indexWhere((entry) => entry.tag == preset.tag);
    if (index >= 0) {
      entries[index] = entries[index].copyWith(enabled: selected);
      await _persist(_settings.copyWith(routeRuleSets: entries));
    } else if (selected) {
      final rendered = _renderHubUrl(
        preset.tag,
        RouteRuleSetFormat.binary,
      );
      entries.add(
        RouteRuleSetEntry(
          id: 'rule-set-${preset.tag}-${DateTime.now().millisecondsSinceEpoch}',
          tag: preset.tag,
          type: RouteRuleSetType.remote,
          format: RouteRuleSetFormat.binary,
          url: rendered.isEmpty ? preset.url : rendered,
          updateInterval: '1d',
          enabled: true,
        ),
      );
      await _saveRuleSets(
        _settings.copyWith(routeRuleSets: entries),
        [preset.tag],
      );
    }
  }

  Future<void> _addRuleSet() async {
    final entry = await _showRuleSetDialog();
    if (entry == null) return;
    final entries = List<RouteRuleSetEntry>.from(_settings.routeRuleSets)
      ..add(entry);
    await _saveRuleSets(
      _settings.copyWith(routeRuleSets: entries),
      [entry.tag],
    );
  }

  Future<void> _editRuleSet(RouteRuleSetEntry entry) async {
    final updated = await _showRuleSetDialog(initial: entry);
    if (updated == null) return;
    final entries = [
      for (final item in _settings.routeRuleSets)
        item.id == entry.id ? updated : item,
    ];
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<void> _toggleRuleSet(
    RouteRuleSetEntry entry,
    bool enabled,
  ) async {
    final entries = [
      for (final item in _settings.routeRuleSets)
        item.id == entry.id ? item.copyWith(enabled: enabled) : item,
    ];
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<void> _deleteRuleSet(RouteRuleSetEntry entry) async {
    final entries = _settings.routeRuleSets
        .where((item) => item.id != entry.id)
        .toList(growable: false);
    await _persist(_settings.copyWith(routeRuleSets: entries));
  }

  Future<RouteRuleSetEntry?> _showRuleSetDialog({
    RouteRuleSetEntry? initial,
  }) {
    final usedTags = [
      for (final item in _settings.routeRuleSets)
        if (item.id != initial?.id) item.tag.trim(),
    ];
    return showDialog<RouteRuleSetEntry>(
      context: context,
      builder: (_) => _RuleSetDialog(
        initial: initial,
        usedTags: usedTags,
        ruleSetStatuses: widget.controller.ruleSetStatuses,
        resolveHubUrl: _renderHubUrl,
        ruleSetService: widget.ruleSetService,
        resolveRulesetsDir: () => widget.controller.storage.getRuleSetsDir(),
        viaProxy:
            _settings.ruleSetDownloadViaProxy && widget.controller.isConnected,
        mixedPort: widget.controller.effectiveMixedPort,
      ),
    );
  }

  /// 按当前规则集中心模板展开某个 tag 的下载地址。
  ///
  /// `category-ads-all` → `geosite-category-ads-all` 的归一化由
  /// `renderRuleSetUrlTemplate` 统一处理，这里不再维护第二份特判。
  String _renderHubUrl(String tag, RouteRuleSetFormat format) {
    final template = _settings.ruleSetHubTemplate.trim();
    if (template.isEmpty) return '';
    return renderRuleSetUrlTemplate(
      template,
      tag: tag,
      format: format,
    );
  }

  static bool _looksLikeHttpUrl(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.startsWith('http://') || normalized.startsWith('https://');
  }
}

// -----------------------------------------------------------------------------
// 规则集源编辑对话框
// -----------------------------------------------------------------------------
//
// 用独立 StatefulWidget 而不是 StatefulBuilder：对话框退场动画期间仍会重建，
// 在 `showDialog(...).whenComplete` 里 dispose 控制器会触发
// “TextEditingController was used after being disposed”。

class _SourceDialog extends StatefulWidget {
  const _SourceDialog({this.initial});

  final RuleSetSource? initial;

  @override
  State<_SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<_SourceDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name ?? '');
    _urlCtrl = TextEditingController(
      text: widget.initial?.urlTemplate ?? '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    final template = _urlCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写名称');
      return;
    }
    if (!_RuleSetPanelState._looksLikeHttpUrl(template)) {
      setState(() => _error = 'URL 模板必须以 http:// 或 https:// 开头');
      return;
    }
    Navigator.of(context).pop(
      RuleSetSource(
        id: widget.initial?.id ??
            'source-${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        urlTemplate: template,
        enabled: widget.initial?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.initial == null ? '新增规则集源' : '编辑规则集源',
      icon: Icons.dns_rounded,
      maxWidth: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: '名称',
              hintText: 'jsDelivr CDN',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _urlCtrl,
            decoration: const InputDecoration(
              labelText: 'URL 模板',
              hintText: 'https://cdn.example.com/rules/{tag}.{ext}',
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '支持 {kind} / {tag} / {ext} 占位符；必须为 http:// 或 https:// 地址。',
            style: TextStyle(fontSize: 12, color: mc.inkMuted),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 规则集定义编辑对话框
// -----------------------------------------------------------------------------

class _RuleSetDialog extends StatefulWidget {
  const _RuleSetDialog({
    required this.initial,
    required this.usedTags,
    required this.ruleSetStatuses,
    required this.resolveHubUrl,
    this.ruleSetService,
    required this.resolveRulesetsDir,
    this.viaProxy = false,
    this.mixedPort = 7890,
  });

  final RouteRuleSetEntry? initial;
  final List<String> usedTags;
  final List<RuleSetCacheStatus> ruleSetStatuses;
  final String Function(String tag, RouteRuleSetFormat format) resolveHubUrl;
  final RuleSetService? ruleSetService;
  final Future<String> Function() resolveRulesetsDir;
  final bool viaProxy;
  final int mixedPort;

  @override
  State<_RuleSetDialog> createState() => _RuleSetDialogState();
}

class _RuleSetDialogState extends State<_RuleSetDialog> {
  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _intervalCtrl;
  late final ScrollController _suggestionsScrollCtrl;
  late final Set<String> _usedTagSet;
  late final Set<String> _cachedTags;
  late final List<RuleSetCatalogItem> _statusExtraItems;
  List<RuleSetCatalogItem> _remoteCatalogItems = const <RuleSetCatalogItem>[];
  late RuleSetSearchIndex _searchIndex;
  late final ValueNotifier<String?> _selectedCategory;
  late final ValueNotifier<List<String>> _categories;
  late final ValueNotifier<List<RuleSetCatalogItem>> _suggestions;
  late final ValueNotifier<bool> _syncingCatalog;
  late final ValueNotifier<({String message, bool isError})?> _syncFeedback;
  late RouteRuleSetFormat _format;
  late _RuleSetLocation _mode;
  String? _error;

  bool get _isCreate => widget.initial == null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _tagCtrl = TextEditingController(text: initial?.tag ?? '');
    _urlCtrl = TextEditingController(text: initial?.url ?? '');
    _pathCtrl = TextEditingController(text: initial?.path ?? '');
    _intervalCtrl = TextEditingController(text: initial?.updateInterval ?? '');
    _suggestionsScrollCtrl = ScrollController();
    _format = initial?.format ?? RouteRuleSetFormat.binary;
    _mode = initial == null
        ? _RuleSetLocation.hub
        : switch (initial.type) {
            RouteRuleSetType.local => _RuleSetLocation.local,
            RouteRuleSetType.remote => initial.url.trim().isEmpty
                ? _RuleSetLocation.hub
                : _RuleSetLocation.url,
          };

    _usedTagSet = <String>{
      for (final tag in widget.usedTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    };
    _cachedTags = <String>{};
    _statusExtraItems = <RuleSetCatalogItem>[];
    for (final status in widget.ruleSetStatuses) {
      final tag = status.tag.trim();
      if (tag.isEmpty) continue;
      final isCached = status.state == RuleSetDownloadState.cached;
      if (isCached) _cachedTags.add(tag);
      _statusExtraItems.add(
        RuleSetCatalogItem(
          tag: tag,
          label: tag,
          category: _originLabel(status.origin),
          description: status.inActiveConfig
              ? '当前生效配置已包含'
              : (isCached ? '本地已缓存规则集' : '已配置规则集'),
          url: status.sourceUrl,
          format: status.format,
          isCached: isCached,
          isAdded: _usedTagSet.contains(tag),
        ),
      );
    }
    _selectedCategory = ValueNotifier<String?>(null);
    _syncingCatalog = ValueNotifier<bool>(false);
    _syncFeedback = ValueNotifier<({String message, bool isError})?>(null);
    _searchIndex = _buildSearchIndex();
    _categories = ValueNotifier<List<String>>(_searchIndex.categories);
    _suggestions = ValueNotifier<List<RuleSetCatalogItem>>(
      _isCreate
          ? _searchIndex.search(
              _tagCtrl.text,
              category: _selectedCategory.value,
            )
          : const <RuleSetCatalogItem>[],
    );
    if (_isCreate) {
      _tagCtrl.addListener(_refreshSuggestions);
      _selectedCategory.addListener(_refreshSuggestions);
      unawaited(_loadCachedRemoteCatalog());
    }
  }

  RuleSetSearchIndex _buildSearchIndex() {
    return RuleSetSearchIndex(
      extraItems: <RuleSetCatalogItem>[
        ..._statusExtraItems,
        ..._remoteCatalogItems,
      ],
      cachedTags: _cachedTags,
      addedTags: _usedTagSet,
    );
  }

  void _rebuildIndex(List<RuleSetCatalogItem> remoteItems) {
    _remoteCatalogItems = remoteItems;
    _searchIndex = _buildSearchIndex();
    final nextCategories = _searchIndex.categories;
    _categories.value = nextCategories;
    final selected = _selectedCategory.value;
    if (selected != null && !nextCategories.contains(selected)) {
      _selectedCategory.value = null;
    } else {
      _refreshSuggestions();
    }
  }

  Future<RuleSetService?> _resolveRuleSetService() async {
    final injected = widget.ruleSetService;
    if (injected != null) return injected;
    try {
      final dir = await widget.resolveRulesetsDir();
      if (dir.trim().isEmpty) return null;
      return RuleSetService(cacheDir: Directory(dir));
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadCachedRemoteCatalog() async {
    final service = await _resolveRuleSetService();
    if (service == null || !mounted) return;
    final cached = await service.loadCachedRemoteCatalog();
    if (!mounted || cached.isEmpty) return;
    _rebuildIndex(cached);
  }

  Future<void> _syncRemoteCatalog() async {
    if (_syncingCatalog.value) return;
    _syncingCatalog.value = true;
    _syncFeedback.value = null;
    try {
      final service = await _resolveRuleSetService();
      if (service == null) {
        if (!mounted) return;
        _syncFeedback.value = (
          message: '无法访问规则集缓存目录',
          isError: true,
        );
        return;
      }
      final items = await service.syncRemoteCatalog(
        viaProxy: widget.viaProxy,
        mixedPort: widget.mixedPort,
      );
      if (!mounted) return;
      _rebuildIndex(items);
      _syncFeedback.value = (
        message: '已同步 ${_formatCount(items.length)} 项官方规则集',
        isError: false,
      );
    } catch (error) {
      if (!mounted) return;
      final detail = error.toString().replaceFirst(
            RegExp(r'^(Bad state|Exception):\s*'),
            '',
          );
      _syncFeedback.value = (
        message: '同步失败：$detail',
        isError: true,
      );
    } finally {
      if (mounted) {
        _syncingCatalog.value = false;
      }
    }
  }

  static String _formatCount(int value) {
    final raw = value.toString();
    if (raw.length <= 3) return raw;
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final remain = raw.length - i;
      if (i > 0 && remain % 3 == 0) buf.write(',');
      buf.write(raw[i]);
    }
    return buf.toString();
  }

  @override
  void dispose() {
    if (_isCreate) {
      _tagCtrl.removeListener(_refreshSuggestions);
      _selectedCategory.removeListener(_refreshSuggestions);
    }
    _syncFeedback.dispose();
    _syncingCatalog.dispose();
    _suggestions.dispose();
    _categories.dispose();
    _selectedCategory.dispose();
    _suggestionsScrollCtrl.dispose();
    _tagCtrl.dispose();
    _urlCtrl.dispose();
    _pathCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
  }

  void _refreshSuggestions() {
    _suggestions.value = _searchIndex.search(
      _tagCtrl.text,
      category: _selectedCategory.value,
    );
  }

  void _selectSuggestion(RuleSetCatalogItem item) {
    if (item.isAdded) return;
    _tagCtrl.value = TextEditingValue(
      text: item.tag,
      selection: TextSelection.collapsed(offset: item.tag.length),
    );
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  void _submit() {
    final initial = widget.initial;
    final tag = _tagCtrl.text.trim();
    if (tag.isEmpty) {
      setState(() => _error = '请填写 tag');
      return;
    }
    if (widget.usedTags.contains(tag)) {
      setState(() => _error = 'tag 已存在');
      return;
    }
    String url = '';
    if (_mode == _RuleSetLocation.url) {
      url = _urlCtrl.text.trim();
      if (url.isEmpty) {
        setState(() => _error = '请填写下载地址');
        return;
      }
      if (!_RuleSetPanelState._looksLikeHttpUrl(url)) {
        setState(() => _error = '下载地址必须以 http:// 或 https:// 开头');
        return;
      }
    } else if (_mode == _RuleSetLocation.hub) {
      url = widget.resolveHubUrl(tag, _format);
      if (url.isEmpty) {
        setState(() => _error = '请先在「规则集中心 URL 模板」填写有效模板');
        return;
      }
    }
    final path = _pathCtrl.text.trim();
    if (_mode == _RuleSetLocation.local && path.isEmpty) {
      setState(() => _error = '请填写本地文件路径');
      return;
    }
    Navigator.of(context).pop(
      RouteRuleSetEntry(
        id: initial?.id ??
            'rule-set-${DateTime.now().millisecondsSinceEpoch}',
        tag: tag,
        type: _mode == _RuleSetLocation.local
            ? RouteRuleSetType.local
            : RouteRuleSetType.remote,
        format: _format,
        url: url,
        path: path,
        updateInterval:
            _mode == _RuleSetLocation.url ? _intervalCtrl.text.trim() : '',
        enabled: initial?.enabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.initial == null ? '新增规则集' : '编辑规则集',
      icon: Icons.rule_folder_rounded,
      maxWidth: 540,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<_RuleSetLocation>(
            isExpanded: true,
            initialValue: _mode,
            decoration: const InputDecoration(labelText: '来源方式'),
            items: const [
              DropdownMenuItem(
                value: _RuleSetLocation.hub,
                child: Text('跟随规则集中心模板'),
              ),
              DropdownMenuItem(
                value: _RuleSetLocation.url,
                child: Text('指定固定下载地址'),
              ),
              DropdownMenuItem(
                value: _RuleSetLocation.local,
                child: Text('本地文件'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _mode = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tagCtrl,
            decoration: const InputDecoration(
              labelText: 'tag',
              hintText: '搜索或输入 geosite-cn / geoip-cn / 广告 / AI',
            ),
          ),
          if (_mode == _RuleSetLocation.hub) ...[
            const SizedBox(height: 6),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _tagCtrl,
              builder: (context, value, _) {
                final tag = value.text.trim();
                final preview =
                    tag.isEmpty ? '' : widget.resolveHubUrl(tag, _format);
                final text = tag.isEmpty
                    ? '输入或选择 tag 后预览模板下载地址'
                    : (preview.isEmpty
                        ? '当前模板为空或无效，保存前请先设置 URL 模板'
                        : preview);
                return Tooltip(
                  message: preview.isEmpty ? text : preview,
                  child: Text(
                    text,
                    key: const ValueKey('rule-set-hub-preview'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 12,
                      color: preview.isEmpty ? mc.inkMuted : mc.inkSecondary,
                    ),
                  ),
                );
              },
            ),
          ],
          if (_isCreate) ...[
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: mc.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 8, 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: ValueListenableBuilder<List<RuleSetCatalogItem>>(
                            valueListenable: _suggestions,
                            builder: (context, items, _) {
                              final filtered = _tagCtrl.text.trim().isNotEmpty ||
                                  _selectedCategory.value != null;
                              final total = _searchIndex.totalCount;
                              final text = items.isEmpty
                                  ? '未找到匹配规则集，可继续自定义输入 tag'
                                  : (filtered
                                      ? '可选规则集 · 匹配 ${items.length} / $total 项'
                                      : '可选规则集 · 共 ${items.length} / $total 项');
                              return Text(
                                text,
                                key: const ValueKey('rule-set-suggestions-count'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: mc.inkMuted,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        ValueListenableBuilder<bool>(
                          valueListenable: _syncingCatalog,
                          builder: (context, syncing, _) {
                            return InkWell(
                              key: const ValueKey('rule-set-sync-catalog'),
                              borderRadius: BorderRadius.circular(6),
                              onTap: syncing ? null : _syncRemoteCatalog,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (syncing)
                                      const SizedBox(
                                        width: 11,
                                        height: 11,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.6,
                                        ),
                                      )
                                    else
                                      Icon(
                                        Icons.cloud_sync_rounded,
                                        size: 13,
                                        color: mc.accent,
                                      ),
                                    const SizedBox(width: 4),
                                    Text(
                                      syncing ? '同步中' : '同步官方完整库',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: syncing
                                            ? mc.inkMuted
                                            : mc.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<({String message, bool isError})?>(
                    valueListenable: _syncFeedback,
                    builder: (context, feedback, _) {
                      if (feedback == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(10, 0, 10, 5),
                        child: Text(
                          feedback.message,
                          key: const ValueKey('rule-set-sync-feedback'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: feedback.isError ? mc.danger : mc.signalUp,
                          ),
                        ),
                      );
                    },
                  ),
                  ValueListenableBuilder<List<String>>(
                    valueListenable: _categories,
                    builder: (context, cats, _) {
                      if (cats.isEmpty) return const SizedBox.shrink();
                      return ValueListenableBuilder<String?>(
                        valueListenable: _selectedCategory,
                        builder: (context, selected, _) {
                          return ShaderMask(
                            blendMode: BlendMode.dstIn,
                            shaderCallback: (bounds) => const LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                Colors.white,
                                Colors.white,
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.90, 1.0],
                            ).createShader(bounds),
                            child: SingleChildScrollView(
                              key: const ValueKey('rule-set-category-bar'),
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(
                                MeridianSpace.xs,
                                0,
                                MeridianSpace.lg,
                                MeridianSpace.xs,
                              ),
                              child: Row(
                                children: [
                                  _CategoryFilterChip(
                                    key: const ValueKey('rule-set-category-all'),
                                    label: '全部',
                                    selected: selected == null,
                                    onTap: () => _selectedCategory.value = null,
                                  ),
                                  for (final cat in cats) ...[
                                    const SizedBox(width: MeridianSpace.xxs),
                                    _CategoryFilterChip(
                                      key: ValueKey('rule-set-category-$cat'),
                                      label: cat,
                                      selected: selected == cat,
                                      onTap: () => _selectedCategory.value =
                                          selected == cat ? null : cat,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                  ValueListenableBuilder<List<RuleSetCatalogItem>>(
                    valueListenable: _suggestions,
                    builder: (context, items, _) {
                      if (items.isEmpty) return const SizedBox.shrink();
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: mc.borderSubtle,
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 248),
                            child: Scrollbar(
                              controller: _suggestionsScrollCtrl,
                              thumbVisibility: true,
                              child: ListView.builder(
                                key: const ValueKey('rule-set-suggestions-list'),
                                controller: _suggestionsScrollCtrl,
                                itemExtent: 52,
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                itemCount: items.length,
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  return _RuleSetSuggestionTile(
                                    key: ValueKey(
                                      'rule-set-suggestion-${item.tag}',
                                    ),
                                    item: item,
                                    onTap: item.isAdded
                                        ? null
                                        : () => _selectSuggestion(item),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          DropdownButtonFormField<RouteRuleSetFormat>(
            isExpanded: true,
            initialValue: _format,
            decoration: const InputDecoration(labelText: '格式'),
            items: RouteRuleSetFormat.values
                .map(
                  (f) => DropdownMenuItem(
                    value: f,
                    child: Text(f.label),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _format = v);
            },
          ),
          const SizedBox(height: 10),
          if (_mode == _RuleSetLocation.local) ...[
            TextField(
              controller: _pathCtrl,
              decoration: const InputDecoration(
                labelText: '本地文件路径',
                hintText: '/path/to/rules.srs',
              ),
            ),
          ] else if (_mode == _RuleSetLocation.url) ...[
            TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: '下载地址',
                hintText: 'https://example.com/geosite-cn.srs',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _intervalCtrl,
              decoration: const InputDecoration(
                labelText: '更新间隔（可选）',
                hintText: '1d',
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.only(bottom: MeridianSpace.xs),
              child: Text(
                '保存时按规则集中心模板展开真实下载地址，并先行下载缓存。',
                style: TextStyle(
                  fontSize: MeridianType.label,
                  height: 1.45,
                  color: mc.inkMuted,
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 自适应多列网格：桌面 3 列、中等屏 2 列、手机单列，提高规则集信息密度
// -----------------------------------------------------------------------------

class _ResponsiveCardGrid extends StatelessWidget {
  const _ResponsiveCardGrid({
    required this.itemCount,
    required this.itemBuilder,
  });

  final int itemCount;
  final Widget Function(int index) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cols = width >= 1260
            ? 4
            : (width >= 900 ? 3 : (width >= 560 ? 2 : 1));
        const gap = 8.0;
        final cardWidth =
            cols == 1 ? width : (width - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < itemCount; i++)
              SizedBox(width: cardWidth, child: itemBuilder(i)),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// 规则集状态卡片（紧凑多列）
// -----------------------------------------------------------------------------

class _RuleSetStatusCard extends StatelessWidget {
  const _RuleSetStatusCard({
    super.key,
    required this.status,
    required this.downloading,
    required this.onDownload,
    required this.onClear,
  });

  final RuleSetCacheStatus status;
  final bool downloading;
  final Future<void> Function() onDownload;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tone = _stateTone(mc);
    final source = status.sourceUrl.trim();
    final localPath = status.localPath.trim();
    final cached = localPath.isNotEmpty;
    final meta = _metaText();
    final fullDetailTooltip = [
      if (localPath.isNotEmpty) '本地：$localPath',
      if (source.isNotEmpty) '来源：$source',
      if (status.lastError.trim().isNotEmpty) '错误：${status.lastError.trim()}',
    ].join('\n');

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: status.state == RuleSetDownloadState.failed
              ? mc.danger.withValues(alpha: 0.4)
              : mc.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Tooltip(
                  message: fullDetailTooltip.isEmpty
                      ? status.tag
                      : fullDetailTooltip,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          status.tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: mc.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _formatExt(),
                        style: MeridianTheme.mono(
                          size: 12,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (downloading) ...[
                const SizedBox(width: 4),
                SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.7,
                    color: tone,
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Tooltip(
                message: downloading ? '正在下载' : status.lastError,
                child: Text(
                  downloading ? '下载中' : _stateLabel(),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tone,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              if (status.state != RuleSetDownloadState.localFile)
                _SmallIconButton(
                  tooltip: cached ? '更新' : '下载',
                  icon: cached ? Icons.refresh_rounded : Icons.download_rounded,
                  onPressed: downloading ? null : () => unawaited(onDownload()),
                ),
              if (cached)
                _SmallIconButton(
                  tooltip: '清除缓存',
                  icon: Icons.delete_outline_rounded,
                  onPressed: downloading ? null : () => unawaited(onClear()),
                  tone: mc.danger,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                _originLabel(status.origin),
                style: TextStyle(
                  fontSize: MeridianType.label,
                  color: mc.inkMuted,
                ),
              ),
              if (status.inActiveConfig) ...[
                Text(
                  ' · ',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    color: mc.inkMuted,
                  ),
                ),
                Text(
                  '生效配置',
                  style: TextStyle(
                    fontSize: MeridianType.label,
                    fontWeight: FontWeight.w600,
                    color: mc.accent,
                  ),
                ),
              ],
            ],
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              meta,
              key: ValueKey('rule-set-meta-${status.tag}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(
                size: MeridianType.label,
                color: mc.inkMuted,
              ),
            ),
          ],
          if (cached && source.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '来源 $source',
              key: ValueKey('rule-set-source-${status.tag}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(size: 12, color: mc.inkMuted),
            ),
          ] else if ((localPath.isNotEmpty ? localPath : source).isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              localPath.isNotEmpty ? localPath : source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(size: 12, color: mc.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Color _stateTone(MeridianColors mc) {
    if (downloading) return mc.accent;
    return switch (status.state) {
      RuleSetDownloadState.cached ||
      RuleSetDownloadState.localFile =>
        mc.signalUp,
      RuleSetDownloadState.failed => mc.danger,
      RuleSetDownloadState.notCached ||
      RuleSetDownloadState.downloading =>
        mc.inkMuted,
    };
  }

  String _stateLabel() {
    return switch (status.state) {
      RuleSetDownloadState.cached => '已缓存',
      RuleSetDownloadState.localFile => '本地文件',
      RuleSetDownloadState.failed => '下载失败',
      RuleSetDownloadState.notCached => '未下载',
      RuleSetDownloadState.downloading => '下载中',
    };
  }

  String _formatExt() =>
      status.format == RouteRuleSetFormat.binary ? '.srs' : '.json';

  String _metaText() {
    final parts = <String>[];
    if (status.sizeBytes > 0) parts.add(_formatBytes(status.sizeBytes));
    final updated = status.updatedAt;
    if (updated != null) parts.add('更新于 ${_formatTime(updated)}');
    final error = status.lastError.trim();
    if (error.isNotEmpty) parts.add('错误：$error');
    return parts.join(' · ');
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024.0;
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(1)} ${units[i]}';
  }

  static String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

String _originLabel(RuleSetOrigin origin) {
  return switch (origin) {
    RuleSetOrigin.activeConfig => '配置文件自带',
    RuleSetOrigin.userCustom => '用户自定义',
    RuleSetOrigin.preset => '预设',
  };
}

// -----------------------------------------------------------------------------
// 规则集源与定义卡片
// -----------------------------------------------------------------------------

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.source,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  final RuleSetSource source;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = source.enabled;
    return MeridianCard(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.dns_rounded,
            size: 16,
            color: active ? mc.accent : mc.inkMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source.name.isEmpty ? '(未命名源)' : source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: active ? mc.inkPrimary : mc.inkSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  source.urlTemplate.isEmpty ? '—' : source.urlTemplate,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 12,
                    color: active ? mc.inkSecondary : mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Switch(
            value: source.enabled,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: onToggle,
          ),
          _SmallIconButton(
            tooltip: '上移',
            icon: Icons.keyboard_arrow_up_rounded,
            onPressed: onMoveUp,
          ),
          _SmallIconButton(
            tooltip: '下移',
            icon: Icons.keyboard_arrow_down_rounded,
            onPressed: onMoveDown,
          ),
          _SmallIconButton(
            tooltip: '编辑',
            icon: Icons.edit_rounded,
            onPressed: onEdit,
          ),
          _SmallIconButton(
            tooltip: '删除',
            icon: Icons.delete_outline_rounded,
            onPressed: onDelete,
            tone: mc.danger,
          ),
        ],
      ),
    );
  }
}

class _RuleSetEntryCard extends StatelessWidget {
  const _RuleSetEntryCard({
    super.key,
    required this.entry,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final RouteRuleSetEntry entry;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final active = entry.enabled;
    final detail = entry.type == RouteRuleSetType.remote
        ? entry.url
        : entry.path;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? mc.border : mc.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: active ? mc.inkPrimary : mc.inkMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '${entry.type.id}·${entry.format.id}',
                      style: MeridianTheme.mono(
                        size: 12,
                        color: active ? mc.signalUp : mc.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 38,
                height: 24,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Switch(
                    value: entry.enabled,
                    activeTrackColor: mc.signalUp,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: onToggle,
                  ),
                ),
              ),
              _SmallIconButton(
                tooltip: '编辑',
                icon: Icons.edit_rounded,
                onPressed: onEdit,
              ),
              _SmallIconButton(
                tooltip: '删除',
                icon: Icons.delete_outline_rounded,
                onPressed: onDelete,
                tone: mc.danger,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Tooltip(
            message: detail,
            child: Text(
              detail.isEmpty ? '—' : detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(
                size: 12,
                color: active ? mc.inkSecondary : mc.inkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 共用小组件
// -----------------------------------------------------------------------------

enum _RuleSetLocation { hub, url, local }

class _CategoryFilterChip extends StatelessWidget {
  const _CategoryFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? mc.accentSoft : mc.surfaceHover,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? mc.accent : mc.borderSubtle,
              width: 0.8,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? mc.accent : mc.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _RuleSetSuggestionTile extends StatelessWidget {
  const _RuleSetSuggestionTile({
    super.key,
    required this.item,
    required this.onTap,
  });

  final RuleSetCatalogItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final disabled = item.isAdded;
    final badgeText = item.isCached
        ? '已缓存'
        : (item.category.trim().isEmpty ? '' : item.category.trim());
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: mc.borderSubtle, width: 0.6),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(
                        size: 12,
                        color: disabled ? mc.inkMuted : mc.inkPrimary,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (badgeText.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    _MiniBadge(
                      text: badgeText,
                      fg: item.isCached ? mc.signalUp : mc.inkSecondary,
                      bg: item.isCached ? mc.signalUpSoft : mc.surfaceHover,
                    ),
                  ],
                  if (item.isAdded) ...[
                    const SizedBox(width: 4),
                    _MiniBadge(
                      text: '已添加',
                      fg: mc.inkMuted,
                      bg: mc.surfaceHover,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                item.description.trim().isEmpty ? item.label : item.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: mc.inkMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    required this.text,
    required this.fg,
    required this.bg,
  });

  final String text;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _PreviewLine extends StatelessWidget {
  const _PreviewLine({required this.label, required this.url});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 82,
          child: Text(
            label,
            style: MeridianTheme.mono(size: 12, color: mc.inkMuted),
          ),
        ),
        Expanded(
          child: Text(
            url.isEmpty ? '模板为空，保留各规则集原有地址' : url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 12,
              color: url.isEmpty ? mc.inkMuted : mc.inkSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _SmallIconButton extends StatelessWidget {
  const _SmallIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.tone,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      iconSize: 16,
      onPressed: onPressed,
      icon: Icon(icon, color: tone ?? mc.inkSecondary),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(title: title),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Switch(
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
