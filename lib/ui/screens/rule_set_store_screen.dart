import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/config/rule_set_catalog.dart';
import '../../core/config/rule_set_service.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/dns_route_options.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/rule_set_panel.dart';

/// 一级「规则集」页面（规则集商店）。
///
/// 提供两个顶部切换页签：
///   * `商店浏览`：全量可搜索、分类筛选、一键同步官方完整库与增删的虚拟化卡片网格；
///   * `已安装与缓存`：复用 [RuleSetPanel] 管理本地缓存、下载源模板与规则集定义。
class RuleSetStoreScreen extends StatefulWidget {
  const RuleSetStoreScreen({
    super.key,
    required this.controller,
    this.ruleSetService,
  });

  final AppController controller;
  final RuleSetService? ruleSetService;

  @override
  State<RuleSetStoreScreen> createState() => _RuleSetStoreScreenState();
}

enum _RuleSetStoreTab { browse, installed }

class _RuleSetStoreScreenState extends State<RuleSetStoreScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _pendingTags = <String>{};

  _RuleSetStoreTab _selectedTab = _RuleSetStoreTab.browse;
  List<RuleSetCatalogItem> _remoteCatalog = const <RuleSetCatalogItem>[];
  late RuleSetSearchIndex _searchIndex;
  List<RuleSetCatalogItem> _visibleItems = const <RuleSetCatalogItem>[];
  String? _selectedCategory;
  String _lastIndexSignature = '';
  bool _syncing = false;
  ({String message, bool isError})? _syncFeedback;

  AppSettings get _settings => widget.controller.settings;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_onSearchChanged);
    widget.controller.addListener(_onControllerChanged);
    _rebuildIndex(force: true);
    unawaited(widget.controller.refreshRuleSetStatuses());
    unawaited(_loadCachedRemoteCatalog());
  }

  @override
  void didUpdateWidget(covariant RuleSetStoreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _rebuildIndex(force: true);
      unawaited(widget.controller.refreshRuleSetStatuses());
    }
    if (oldWidget.ruleSetService != widget.ruleSetService) {
      unawaited(_loadCachedRemoteCatalog());
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _rebuildIndex();
    setState(() {});
  }

  void _onSearchChanged() {
    if (!mounted) return;
    setState(() {
      _visibleItems = _searchIndex.search(
        _searchCtrl.text,
        category: _selectedCategory,
      );
    });
  }

  String _computeIndexSignature() {
    final added = <String>[
      for (final entry in _settings.routeRuleSets)
        if (entry.enabled && entry.tag.trim().isNotEmpty) entry.tag.trim(),
    ]..sort();
    final cached = <String>[
      for (final status in widget.controller.ruleSetStatuses)
        if (status.localPath.trim().isNotEmpty && status.tag.trim().isNotEmpty)
          status.tag.trim(),
    ]..sort();
    final allTags = <String>[
      for (final entry in _settings.routeRuleSets)
        if (entry.tag.trim().isNotEmpty) entry.tag.trim(),
    ]..sort();
    return '${_remoteCatalog.length}|${added.join(',')}|'
        '${cached.join(',')}|${allTags.join(',')}';
  }

  bool _rebuildIndex({bool force = false}) {
    final signature = _computeIndexSignature();
    if (!force && signature == _lastIndexSignature) return false;
    _lastIndexSignature = signature;

    final addedTags = <String>{
      for (final entry in _settings.routeRuleSets)
        if (entry.enabled && entry.tag.trim().isNotEmpty) entry.tag.trim(),
    };
    final cachedTags = <String>{
      for (final status in widget.controller.ruleSetStatuses)
        if (status.localPath.trim().isNotEmpty && status.tag.trim().isNotEmpty)
          status.tag.trim(),
    };
    final extraItems = <RuleSetCatalogItem>[
      ..._remoteCatalog,
      for (final entry in _settings.routeRuleSets)
        if (entry.tag.trim().isNotEmpty)
          RuleSetCatalogItem(
            tag: entry.tag.trim(),
            label: entry.tag.trim(),
            category: '自定义',
            description: entry.type == RouteRuleSetType.local
                ? (entry.path.trim().isEmpty ? '本地规则集文件' : entry.path.trim())
                : (entry.url.trim().isEmpty ? '自定义远程规则集' : entry.url.trim()),
            url: entry.url.trim(),
            format: entry.format,
            isCached: cachedTags.contains(entry.tag.trim()),
            isAdded: entry.enabled,
          ),
      for (final status in widget.controller.ruleSetStatuses)
        if (status.localPath.trim().isNotEmpty && status.tag.trim().isNotEmpty)
          RuleSetCatalogItem(
            tag: status.tag.trim(),
            label: status.tag.trim(),
            category: '本地缓存',
            description: status.sourceUrl.trim().isEmpty
                ? '本地已缓存规则集'
                : status.sourceUrl.trim(),
            url: status.sourceUrl.trim(),
            format: status.format,
            isCached: true,
            isAdded: addedTags.contains(status.tag.trim()),
          ),
    ];

    _searchIndex = RuleSetSearchIndex(
      extraItems: extraItems,
      cachedTags: cachedTags,
      addedTags: addedTags,
    );
    if (_selectedCategory != null &&
        !_searchIndex.categories.contains(_selectedCategory)) {
      _selectedCategory = null;
    }
    _visibleItems = _searchIndex.search(
      _searchCtrl.text,
      category: _selectedCategory,
    );
    return true;
  }

  Future<RuleSetService?> _resolveRuleSetService() async {
    final injected = widget.ruleSetService;
    if (injected != null) return injected;
    try {
      final dir = await widget.controller.storage.getRuleSetsDir();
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
    setState(() {
      _remoteCatalog = cached;
      _rebuildIndex(force: true);
    });
  }

  Future<void> _syncRemoteCatalog() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncFeedback = null;
    });
    try {
      final service = await _resolveRuleSetService();
      if (service == null) {
        if (!mounted) return;
        setState(() {
          _syncFeedback = (message: '无法访问规则集缓存目录', isError: true);
        });
        return;
      }
      final items = await service.syncRemoteCatalog(
        viaProxy: _settings.ruleSetDownloadViaProxy &&
            widget.controller.isConnected,
        mixedPort: widget.controller.effectiveMixedPort,
      );
      if (!mounted) return;
      setState(() {
        _remoteCatalog = items;
        _rebuildIndex(force: true);
        _syncFeedback = (
          message: '已同步 ${_formatCount(items.length)} 项官方规则集',
          isError: false,
        );
      });
    } catch (error) {
      if (!mounted) return;
      final detail = error.toString().replaceFirst(
            RegExp(r'^(Bad state|Exception):\s*'),
            '',
          );
      setState(() {
        _syncFeedback = (message: '同步失败：$detail', isError: true);
      });
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  Future<void> _addItem(RuleSetCatalogItem item) async {
    final tag = item.tag.trim();
    if (tag.isEmpty || _pendingTags.contains(tag)) return;
    setState(() => _pendingTags.add(tag));
    try {
      final entries = List<RouteRuleSetEntry>.from(_settings.routeRuleSets);
      final existingIndex = entries.indexWhere((e) => e.tag.trim() == tag);
      if (existingIndex >= 0) {
        entries[existingIndex] = entries[existingIndex].copyWith(enabled: true);
      } else {
        final rendered = renderRuleSetUrlTemplate(
          _settings.ruleSetHubTemplate,
          tag: tag,
          format: item.format,
        );
        entries.add(
          RouteRuleSetEntry(
            id: 'rule-set-$tag-${DateTime.now().millisecondsSinceEpoch}',
            tag: tag,
            type: RouteRuleSetType.remote,
            format: item.format,
            url: rendered.isEmpty ? item.url : rendered,
            updateInterval: '1d',
            enabled: true,
          ),
        );
      }
      final result = await widget.controller.saveRuleWithRuleSets(
        updated: _settings.copyWith(routeRuleSets: entries),
        referencedRuleSetTags: [tag],
      );
      if (!mounted) return;
      if (result.ok) {
        _snack('已添加规则集 $tag');
      } else {
        _snack('已添加规则集 $tag，预下载失败：${result.error ?? '请稍后重试'}');
      }
    } finally {
      if (mounted) {
        setState(() {
          _pendingTags.remove(tag);
          _rebuildIndex(force: true);
        });
      }
    }
  }

  Future<void> _removeItem(RuleSetCatalogItem item) async {
    final tag = item.tag.trim();
    if (tag.isEmpty || _pendingTags.contains(tag)) return;
    setState(() => _pendingTags.add(tag));
    try {
      final entries = _settings.routeRuleSets
          .where((entry) => entry.tag.trim() != tag)
          .toList(growable: false);
      await widget.controller.updateSettings(
        _settings.copyWith(routeRuleSets: entries),
        reloadCore: true,
      );
      if (!mounted) return;
      _snack('已移除规则集 $tag');
    } finally {
      if (mounted) {
        setState(() {
          _pendingTags.remove(tag);
          _rebuildIndex(force: true);
        });
      }
    }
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
  Widget build(BuildContext context) {
    final hPad = MeridianTheme.isCompact(context)
        ? MeridianSpace.md
        : MeridianSpace.lg;
    final installedTags = {
      for (final entry in _settings.routeRuleSets) entry.tag,
    };
    final installedCount =
        _settings.routeRuleSets.where((e) => e.enabled).length;
    final statuses = widget.controller.ruleSetStatuses;
    final cachedCount = statuses
        .where((s) => s.localPath.trim().isNotEmpty)
        .length;
    final presetCachedCount = statuses
        .where(
          (s) =>
              s.localPath.trim().isNotEmpty && !installedTags.contains(s.tag),
        )
        .length;
    final mc = context.mc;

    final badgeText = presetCachedCount > 0
        ? '已添加 $installedCount · 预设缓存 $presetCachedCount · 共 $cachedCount'
        : '已添加 $installedCount · 已缓存 $cachedCount';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, hPad, hPad, 0),
          child: MeridianPageHeader(
            title: '规则集',
            badge: MeridianPill(
              icon: Icons.rule_folder_rounded,
              text: badgeText,
              fg: mc.inkSecondary,
            ),
            subtitle: '浏览、检索并同步 sing-box 官方规则集，或管理本地缓存与下载源',
          ),
        ),
        const SizedBox(height: MeridianSpace.md),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: _StoreSegmentedTabs(
            selectedTab: _selectedTab,
            catalogCount: _searchIndex.totalCount,
            installedCount: installedCount + presetCachedCount,
            onSelect: (tab) {
              if (_selectedTab != tab) {
                setState(() => _selectedTab = tab);
              }
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _selectedTab == _RuleSetStoreTab.browse
              ? _buildBrowseTab(context, hPad)
              : RuleSetPanel(
                  controller: widget.controller,
                  ruleSetService: widget.ruleSetService,
                ),
        ),
      ],
    );
  }

  Widget _buildBrowseTab(BuildContext context, double hPad) {
    final mc = context.mc;
    final categories = _searchIndex.categories;
    final items = _visibleItems;
    final hasFilter =
        _searchCtrl.text.trim().isNotEmpty || _selectedCategory != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 560;
                  final searchField = TextField(
                    key: const ValueKey('ruleset-store-search'),
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: '搜索规则集 tag / 名称 / 描述，如 geosite-openai / 广告 / AI',
                      prefixIcon: const Icon(Icons.search_rounded, size: MeridianIconSize.md),
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              icon: const Icon(Icons.close_rounded, size: MeridianIconSize.sm),
                              onPressed: () {
                                _searchCtrl.clear();
                              },
                            ),
                      isDense: true,
                    ),
                  );
                  final syncButton = FilledButton.tonalIcon(
                    key: const ValueKey('ruleset-store-sync'),
                    onPressed: _syncing ? null : _syncRemoteCatalog,
                    icon: _syncing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cloud_sync_rounded, size: MeridianIconSize.sm),
                    label: Text(_syncing ? '同步中...' : '同步官方完整库'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                  );
                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        searchField,
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            syncButton,
                            MeridianPill(
                              text: '匹配 ${_formatCount(items.length)} 项',
                              fg: mc.inkSecondary,
                            ),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: searchField),
                      const SizedBox(width: MeridianSpace.sm),
                      syncButton,
                    ],
                  );
                },
              ),
              if (_syncFeedback != null) ...[
                const SizedBox(height: MeridianSpace.xs),
                Container(
                  key: const ValueKey('ruleset-store-sync-feedback'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: MeridianSpace.sm,
                    vertical: MeridianSpace.xs,
                  ),
                  decoration: BoxDecoration(
                    color: _syncFeedback!.isError
                        ? mc.dangerSoft
                        : mc.signalUpSoft,
                    borderRadius: MeridianRadius.rSm,
                    border: Border.all(
                      color: (_syncFeedback!.isError ? mc.danger : mc.signalUp)
                          .withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _syncFeedback!.isError
                            ? Icons.error_rounded
                            : Icons.check_circle_rounded,
                        size: MeridianIconSize.sm,
                        color:
                            _syncFeedback!.isError ? mc.danger : mc.signalUp,
                      ),
                      const SizedBox(width: MeridianSpace.xs),
                      Expanded(
                        child: Text(
                          _syncFeedback!.message,
                          style: TextStyle(
                            fontSize: MeridianType.label,
                            color: _syncFeedback!.isError
                                ? mc.danger
                                : mc.signalUp,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: MeridianSpace.sm),
              Row(
                children: [
                  Expanded(
                    child: ShaderMask(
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
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(right: MeridianSpace.lg),
                        child: Row(
                          children: [
                            _CategoryChip(
                              key: const ValueKey('ruleset-store-cat-all'),
                              label: '全部',
                              selected: _selectedCategory == null,
                              onSelected: () {
                                if (_selectedCategory == null) return;
                                setState(() {
                                  _selectedCategory = null;
                                  _visibleItems = _searchIndex.search(
                                    _searchCtrl.text,
                                    category: null,
                                  );
                                });
                              },
                            ),
                            for (final category in categories) ...[
                              const SizedBox(width: MeridianSpace.xs),
                              _CategoryChip(
                                key: ValueKey('ruleset-store-cat-$category'),
                                label: category,
                                selected: _selectedCategory == category,
                                onSelected: () {
                                  final next =
                                      _selectedCategory == category
                                          ? null
                                          : category;
                                  setState(() {
                                    _selectedCategory = next;
                                    _visibleItems = _searchIndex.search(
                                      _searchCtrl.text,
                                      category: next,
                                    );
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (!MeridianTheme.isCompact(context)) ...[
                    const SizedBox(width: MeridianSpace.sm),
                    MeridianPill(
                      text: '匹配 ${_formatCount(items.length)} 项',
                      fg: mc.inkSecondary,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(hPad),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.search_off_rounded,
                          size: 40,
                          color: mc.inkMuted,
                        ),
                        const SizedBox(height: MeridianSpace.sm),
                        Text(
                          '未找到匹配的规则集',
                          style: TextStyle(
                            fontSize: MeridianType.body,
                            fontWeight: FontWeight.w600,
                            color: mc.inkSecondary,
                          ),
                        ),
                        if (hasFilter) ...[
                          const SizedBox(height: MeridianSpace.sm),
                          OutlinedButton.icon(
                            onPressed: () {
                              _selectedCategory = null;
                              _searchCtrl.clear();
                              setState(() {
                                _visibleItems = _searchIndex.search('');
                              });
                            },
                            icon: const Icon(Icons.clear_all_rounded, size: 16),
                            label: const Text('清除筛选条件'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final crossAxisCount = constraints.maxWidth >= 1100
                        ? 3
                        : constraints.maxWidth >= 700
                            ? 2
                            : 1;
                    final textScale = MediaQuery.textScalerOf(context).scale(1);
                    final extent = 176.0 * (textScale > 1 ? textScale : 1);
                    return GridView.builder(
                      key: const ValueKey('ruleset-store-grid'),
                      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        crossAxisSpacing: MeridianSpace.sm,
                        mainAxisSpacing: MeridianSpace.sm,
                        mainAxisExtent: extent,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return _RuleSetStoreCard(
                          key: ValueKey('ruleset-store-card-${item.tag}'),
                          item: item,
                          busy: _pendingTags.contains(item.tag),
                          onAdd: () => _addItem(item),
                          onRemove: () => _removeItem(item),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _StoreSegmentedTabs extends StatelessWidget {
  const _StoreSegmentedTabs({
    required this.selectedTab,
    required this.catalogCount,
    required this.installedCount,
    required this.onSelect,
  });

  final _RuleSetStoreTab selectedTab;
  final int catalogCount;
  final int installedCount;
  final ValueChanged<_RuleSetStoreTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final radius = BorderRadius.circular(MeridianTheme.radiusControl);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: radius,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            Expanded(
              child: _SegmentButton(
                key: const ValueKey('ruleset-store-tab-browse'),
                icon: Icons.storefront_rounded,
                label: '商店浏览',
                count: catalogCount,
                selected: selectedTab == _RuleSetStoreTab.browse,
                onTap: () => onSelect(_RuleSetStoreTab.browse),
              ),
            ),
            const SizedBox(width: MeridianSpace.xxs),
            Expanded(
              child: _SegmentButton(
                key: const ValueKey('ruleset-store-tab-installed'),
                icon: Icons.inventory_2_rounded,
                label: '已安装与缓存',
                count: installedCount,
                selected: selectedTab == _RuleSetStoreTab.installed,
                onTap: () => onSelect(_RuleSetStoreTab.installed),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mc = context.mc;
    final fg = selected ? cs.onSecondaryContainer : mc.inkSecondary;
    return Material(
      color: selected ? cs.secondaryContainer : Colors.transparent,
      borderRadius: MeridianRadius.rSm,
      child: InkWell(
        onTap: onTap,
        borderRadius: MeridianRadius.rSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MeridianSpace.sm,
            vertical: MeridianSpace.xs,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: MeridianIconSize.sm, color: fg),
              const SizedBox(width: MeridianSpace.xs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.body,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: MeridianSpace.xs),
              Text(
                '$count',
                style: MeridianTheme.mono(size: MeridianType.label, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: MeridianType.label)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onSelected(),
    );
  }
}

class _RuleSetStoreCard extends StatelessWidget {
  const _RuleSetStoreCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onAdd,
    required this.onRemove,
  });

  final RuleSetCatalogItem item;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasCustomLabel =
        item.label.trim().isNotEmpty && item.label.trim() != item.tag.trim();
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: MeridianRadius.lg,
      padding: MeridianSpace.cardPadding,
      highlighted: item.isAdded,
      highlightColor: mc.signalUp,
      child: Column(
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
                    size: MeridianType.label,
                    weight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              if (item.isCached) ...[
                const SizedBox(width: MeridianSpace.xs),
                MeridianPill(
                  text: '已缓存',
                  fg: mc.signalUp,
                  bg: mc.signalUpSoft,
                ),
              ],
            ],
          ),
          const SizedBox(height: MeridianSpace.xxs),
          Row(
            children: [
              Expanded(
                child: Text(
                  hasCustomLabel ? item.label : item.category,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MeridianType.subtitle,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              if (hasCustomLabel && item.category.trim().isNotEmpty) ...[
                const SizedBox(width: MeridianSpace.xs),
                Flexible(
                  flex: 0,
                  child: MeridianPill(
                    text: item.category,
                    fg: mc.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: MeridianSpace.xxs),
          Expanded(
            child: Text(
              item.description.trim().isEmpty
                  ? 'sing-box 规则集'
                  : item.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: MeridianType.caption,
                height: 1.4,
                color: mc.inkSecondary,
              ),
            ),
          ),
          const SizedBox(height: MeridianSpace.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (item.isAdded) ...[
                MeridianPill(
                  icon: Icons.check_circle_rounded,
                  text: '已添加',
                  fg: mc.signalUp,
                  bg: mc.signalUpSoft,
                ),
                const SizedBox(width: MeridianSpace.xs),
                OutlinedButton(
                  key: ValueKey('ruleset-store-remove-${item.tag}'),
                  onPressed: busy ? null : onRemove,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                    foregroundColor: mc.danger,
                    side: BorderSide(color: mc.danger.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: MeridianSpace.sm,
                    ),
                  ),
                  child: busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : const Text(
                          '移除',
                          style: TextStyle(fontSize: MeridianType.label),
                        ),
                ),
              ] else
                FilledButton.icon(
                  key: ValueKey('ruleset-store-add-${item.tag}'),
                  onPressed: busy ? null : onAdd,
                  icon: busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
                  label: Text(
                    busy ? '添加中' : '添加',
                    style: const TextStyle(fontSize: MeridianType.label),
                  ),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: MeridianSpace.sm,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
