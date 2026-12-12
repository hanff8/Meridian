import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/config/rule_set_catalog.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/dns_route_options.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';

/// 「路由与 DNS · 规则集」页签。
///
/// 集中管理 sing-box v1.14 `route.rule_set` 的三件事：
///   * 当前生效配置 + 用户自定义规则集的本地缓存状态（下载 / 刷新 / 清缓存）；
///   * 规则集中心 URL 模板（`{kind}` / `{tag}` / `{ext}` 占位符）；
///   * 多源回退队列与规则集定义（常用 `.srs` 预设 + 自定义条目）。
///
/// 全部持久化都经 [AppController.updateSettings] / [AppController.saveRuleWithRuleSets]
/// 完成；下载动作由 [AppController] 的规则集服务负责，页面只消费状态。
class RuleSetPanel extends StatefulWidget {
  const RuleSetPanel({super.key, required this.controller});

  final AppController controller;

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
          style: TextStyle(fontSize: 10.5, height: 1.5, color: mc.inkMuted),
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
                      fontSize: 11,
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
            MeridianPill(
              icon: Icons.rule_folder_outlined,
              text: '共 ${statuses.length} 个 · 已缓存 '
                  '${statuses.where((item) => item.localPath.trim().isNotEmpty).length}',
              fg: mc.inkSecondary,
              mono: false,
            ),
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
                    style: const TextStyle(fontSize: 12.5),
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
                      : const Icon(Icons.cloud_download_outlined, size: 15),
                  label: Text(
                    _downloadingAll ? '下载中' : '全部下载 / 更新',
                    style: const TextStyle(fontSize: 12.5),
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
        const SizedBox(height: 12),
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
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          )
        else
          for (var i = 0; i < statuses.length; i++) ...[
            _RuleSetStatusCard(
              status: statuses[i],
              downloading: downloading.contains(statuses[i].tag),
              onDownload: () => _downloadOne(statuses[i]),
              onClear: () => _clearOne(statuses[i]),
            ),
            if (i != statuses.length - 1) const SizedBox(height: 8),
          ],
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
          '{ext} 为 srs / json。主源不可用时按下方自定义源顺序回退。',
          style: TextStyle(fontSize: 10.5, height: 1.5, color: mc.inkMuted),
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
                  style: const TextStyle(fontSize: 11.5),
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
          style: TextStyle(fontSize: 10.5, height: 1.5, color: mc.inkMuted),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.dns_outlined,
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
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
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
          style: TextStyle(fontSize: 10.5, height: 1.5, color: mc.inkMuted),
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
                    style: const TextStyle(fontSize: 11.5),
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
              icon: Icons.rule_folder_outlined,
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
        const SizedBox(height: 12),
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
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          )
        else
          for (var i = 0; i < entries.length; i++) ...[
            _RuleSetEntryCard(
              entry: entries[i],
              onToggle: (v) => _toggleRuleSet(entries[i], v),
              onEdit: () => _editRuleSet(entries[i]),
              onDelete: () => _deleteRuleSet(entries[i]),
            ),
            if (i != entries.length - 1) const SizedBox(height: 8),
          ],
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
        resolveHubUrl: _renderHubUrl,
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
    return AlertDialog(
      title: Text(
        widget.initial == null ? '新增规则集源' : '编辑规则集源',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: mc.inkPrimary,
        ),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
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
                style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(fontSize: 11.5, color: mc.danger),
                ),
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
    required this.resolveHubUrl,
  });

  final RouteRuleSetEntry? initial;
  final List<String> usedTags;
  final String Function(String tag, RouteRuleSetFormat format) resolveHubUrl;

  @override
  State<_RuleSetDialog> createState() => _RuleSetDialogState();
}

class _RuleSetDialogState extends State<_RuleSetDialog> {
  late final TextEditingController _tagCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _pathCtrl;
  late final TextEditingController _intervalCtrl;
  late RouteRuleSetFormat _format;
  late _RuleSetLocation _mode;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _tagCtrl = TextEditingController(text: initial?.tag ?? '');
    _urlCtrl = TextEditingController(text: initial?.url ?? '');
    _pathCtrl = TextEditingController(text: initial?.path ?? '');
    _intervalCtrl = TextEditingController(text: initial?.updateInterval ?? '');
    _format = initial?.format ?? RouteRuleSetFormat.binary;
    _mode = initial == null
        ? _RuleSetLocation.hub
        : switch (initial.type) {
            RouteRuleSetType.local => _RuleSetLocation.local,
            RouteRuleSetType.remote => initial.url.trim().isEmpty
                ? _RuleSetLocation.hub
                : _RuleSetLocation.url,
          };
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _urlCtrl.dispose();
    _pathCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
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
    return AlertDialog(
      title: Text(
        widget.initial == null ? '新增规则集' : '编辑规则集',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: mc.inkPrimary,
        ),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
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
                  labelText: 'Tag（唯一标识）',
                  hintText: 'geosite-cn / geoip-cn',
                ),
              ),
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
                Text(
                  '保存时按规则集中心模板展开真实下载地址，并先行下载缓存。',
                  style: TextStyle(fontSize: 10.5, color: mc.inkMuted),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(fontSize: 11.5, color: mc.danger),
                ),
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
        FilledButton(
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 规则集状态卡片
// -----------------------------------------------------------------------------

class _RuleSetStatusCard extends StatelessWidget {
  const _RuleSetStatusCard({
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
    final detail = status.localPath.trim().isNotEmpty
        ? status.localPath.trim()
        : source;
    final meta = _metaText();
    final cached = status.localPath.trim().isNotEmpty;
    return MeridianCard(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: cached ? mc.signalUpSoft : mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: cached
                        ? mc.signalUp.withValues(alpha: 0.26)
                        : mc.borderSubtle,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.rule_folder_outlined,
                  size: 15,
                  color: cached ? mc.signalUp : mc.inkMuted,
                ),
              ),
              const SizedBox(width: 10),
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
                          status.tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: mc.inkPrimary,
                          ),
                        ),
                        MeridianPill(
                          text: _originLabel(status.origin),
                          fg: mc.inkSecondary,
                          mono: false,
                        ),
                        MeridianPill(text: _formatExt()),
                        if (status.inActiveConfig)
                          MeridianPill(
                            text: '生效配置',
                            fg: mc.accent,
                            bg: mc.accentSoft,
                            borderColor: mc.accent.withValues(alpha: 0.3),
                            mono: false,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      detail.isEmpty ? '—' : detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(
                        size: 11,
                        color: mc.inkSecondary,
                      ),
                    ),
                    // 已缓存时上面显示的是本地路径，来源 URL 单独一行，
                    // 让用户能核对这份缓存到底来自哪个源。
                    if (cached && source.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '来源 $source',
                        key: ValueKey('rule-set-source-${status.tag}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.mono(
                          size: 10.5,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        key: ValueKey('rule-set-meta-${status.tag}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeridianTheme.mono(size: 10.5, color: mc.inkMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: downloading ? '正在下载' : status.lastError,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MeridianPill(
                      dotColor: tone,
                      text: downloading ? '下载中' : _stateLabel(),
                      fg: tone,
                      mono: false,
                    ),
                    if (downloading) ...[
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: tone,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (status.state != RuleSetDownloadState.localFile)
                OutlinedButton.icon(
                  onPressed: downloading ? null : onDownload,
                  icon: const Icon(Icons.download_rounded, size: 15),
                  label: Text(
                    cached ? '更新' : '下载',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 30),
                  ),
                ),
              if (status.localPath.trim().isNotEmpty)
                TextButton.icon(
                  onPressed: downloading ? null : onClear,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 15,
                    color: mc.danger,
                  ),
                  label: Text(
                    '清除缓存',
                    style: TextStyle(fontSize: 12.5, color: mc.danger),
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 30),
                  ),
                ),
            ],
          ),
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
            Icons.dns_outlined,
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
                    fontSize: 13,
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
                    size: 11,
                    color: active ? mc.inkSecondary : mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Switch.adaptive(
            value: source.enabled,
            activeTrackColor: mc.accent,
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
            icon: Icons.edit_outlined,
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
    return MeridianCard(
      radius: 10,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: active ? mc.signalUpSoft : mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: active
                    ? mc.signalUp.withValues(alpha: 0.26)
                    : mc.borderSubtle,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.rule_folder_outlined,
              size: 15,
              color: active ? mc.signalUp : mc.inkMuted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 窄屏时卡片右侧被开关与操作按钮占掉大部分宽度，tag 与格式
                // 徽章再并排会溢出；空间不足时改为上下两行。
                LayoutBuilder(
                  builder: (context, constraints) {
                    final tag = Text(
                      entry.tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: active ? mc.inkPrimary : mc.inkSecondary,
                      ),
                    );
                    final pill = MeridianPill(
                      text: '${entry.type.id} · ${entry.format.id}',
                      fg: active ? mc.signalUp : mc.inkMuted,
                      bg: active ? mc.signalUpSoft : mc.surfaceRecessed,
                      borderColor: active
                          ? mc.signalUp.withValues(alpha: 0.3)
                          : mc.borderSubtle,
                    );
                    if (constraints.maxWidth < 170) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          tag,
                          const SizedBox(height: 4),
                          pill,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Flexible(child: tag),
                        const SizedBox(width: 8),
                        pill,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 3),
                Text(
                  detail.isEmpty ? '—' : detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 11,
                    color: active ? mc.inkSecondary : mc.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Switch.adaptive(
            value: entry.enabled,
            activeTrackColor: mc.signalUp,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: onToggle,
          ),
          _SmallIconButton(
            tooltip: '编辑',
            icon: Icons.edit_outlined,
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

// -----------------------------------------------------------------------------
// 共用小组件
// -----------------------------------------------------------------------------

enum _RuleSetLocation { hub, url, local }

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
            style: MeridianTheme.mono(size: 11, color: mc.inkMuted),
          ),
        ),
        Expanded(
          child: Text(
            url.isEmpty ? '模板为空，保留各规则集原有地址' : url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MeridianTheme.mono(
              size: 11,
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
      iconSize: 18,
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
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Switch.adaptive(
          value: value,
          activeTrackColor: mc.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
