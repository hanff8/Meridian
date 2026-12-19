import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/config/config_document.dart';
import '../../core/config/route_editor.dart';
import '../screens/template_deploy/template_deploy_chrome.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';
import 'meridian_dialog.dart';
import 'rule_set_picker.dart';

/// 路由编辑面板（草稿精编工作台）：编辑一份 sing-box 配置中的策略组、默认兜底、
/// 路由规则与 DNS 规则。
///
/// 配置文本由调用方通过 [controller] 提供，通常是
/// `AppController.templateConfig.controller`——即「模板与部署」生成的同一份
/// 配置草稿，因此在这里的修改会直接反映到部署页。
class RouteConfigEditor extends StatefulWidget {
  const RouteConfigEditor({
    super.key,
    required this.controller,
    this.onImportConfig,
    this.onOpenDeploy,
    this.draftName,
    this.isManualDraft = false,
  });

  final TextEditingController controller;

  /// 「导入为当前配置」快捷入口；为空时不显示按钮。
  final VoidCallback? onImportConfig;

  /// 「前往 OpenWrt 部署」快捷入口；为空时不显示按钮。
  final VoidCallback? onOpenDeploy;

  /// 当前草稿来源方案名，用于顶栏来源标签。
  final String? draftName;

  /// 草稿是否被手动编辑过。
  final bool isManualDraft;

  @override
  State<RouteConfigEditor> createState() => _RouteConfigEditorState();
}

enum _RuleKind { route, dns }

/// 双栏布局的最小宽度；低于它时用分段开关切换「策略组」与「规则」。
const double _kTwoPaneBreakpoint = 960;

/// 策略组超过该数量才显示搜索框。
const int _kGroupSearchThreshold = 6;

class _RouteConfigEditorState extends State<RouteConfigEditor> {
  Map<String, dynamic>? _config;
  String? _parseError;
  Timer? _parseDebounce;

  _RuleKind _kind = _RuleKind.route;
  int _pane = 0;
  final TextEditingController _ruleSearch = TextEditingController();
  final TextEditingController _groupSearch = TextEditingController();
  final Set<String> _expandedGroups = <String>{};

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromController);
    // 首次进入必须立即解析，否则页面会先闪一下「暂无可编辑的配置」。
    _parseNow();
  }

  @override
  void didUpdateWidget(covariant RouteConfigEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncFromController);
      widget.controller.addListener(_syncFromController);
      _parseNow();
    }
  }

  @override
  void dispose() {
    _parseDebounce?.cancel();
    widget.controller.removeListener(_syncFromController);
    _ruleSearch.dispose();
    _groupSearch.dispose();
    super.dispose();
  }

  /// 编辑器每次按键都会改 TextEditingController；逐键 jsonDecode 大配置会
  /// 卡输入。100ms 内的连续输入合并成一次解析。
  void _syncFromController() {
    _parseDebounce?.cancel();
    _parseDebounce = Timer(const Duration(milliseconds: 100), _parseNow);
  }

  void _parseNow() {
    final text = widget.controller.text.trim();
    Map<String, dynamic>? parsed;
    String? error;
    if (text.isNotEmpty) {
      try {
        parsed = ConfigDocument.parse(text).root;
      } catch (_) {
        error = 'JSON 解析失败';
      }
    }
    if (mounted) {
      setState(() {
        _config = parsed;
        _parseError = error;
      });
    }
  }

  void _apply(
    Map<String, dynamic> Function(Map<String, dynamic> config) mutate, {
    String message = '路由已更新',
  }) {
    final config = _config;
    if (config == null) return;
    try {
      final next = mutate(config);
      widget.controller.text = encodeConfig(next);
      setState(() {
        _config = next;
        _parseError = null;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1400),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('操作失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final config = _config;
    if (config == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.alt_route_outlined, size: 40, color: mc.inkMuted),
              const SizedBox(height: 12),
              Text(
                _parseError ?? '暂无可编辑的配置',
                style: TextStyle(fontSize: 13, color: mc.inkSecondary),
              ),
              const SizedBox(height: 6),
              Text(
                _parseError == null
                    ? '请先在「模板与部署」页生成配置，再回到这里编辑策略组与路由规则'
                    : '请回到「模板与部署」页修正配置 JSON 后重试',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              ),
            ],
          ),
        ),
      );
    }

    final groups = readStrategyGroups(config);
    final routeRules = readRules(config);
    final dnsRules = readDnsRules(config);

    return Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WorkspaceBar(
            groupCount: groups.length,
            routeCount: routeRules.length,
            dnsCount: dnsRules.length,
            draftName: widget.draftName,
            isManualDraft: widget.isManualDraft,
            onImportConfig: widget.onImportConfig,
            onOpenDeploy: widget.onOpenDeploy,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= _kTwoPaneBreakpoint) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 38,
                        child: _buildLeftPane(config, groups),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 62,
                        child: _buildRightPane(config, routeRules, dnsRules),
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(value: 0, label: Text('策略组与兜底')),
                        ButtonSegment(value: 1, label: Text('规则精编')),
                      ],
                      selected: {_pane},
                      onSelectionChanged: (s) =>
                          setState(() => _pane = s.first),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: _pane == 0
                          ? _buildLeftPane(config, groups)
                          : _buildRightPane(config, routeRules, dnsRules),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _muted(String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 11.5, color: context.mc.inkMuted),
    );
  }

  // ---------------------------------------------------------------------
  // 左栏：默认兜底 + 策略组
  // ---------------------------------------------------------------------

  Widget _buildLeftPane(Map<String, dynamic> config, List<StrategyGroup> groups) {
    return ListView(
      primary: false,
      padding: EdgeInsets.zero,
      children: [
        _buildDefaultsCard(config),
        const SizedBox(height: 12),
        _buildGroupsCard(groups),
      ],
    );
  }

  Widget _buildDefaultsCard(Map<String, dynamic> config) {
    final tags = outboundTags(config);
    final dnsServers = readDnsServers(config);
    return _EditorCard(
      title: '默认兜底策略',
      description: '未命中任何规则的流量与 DNS 查询的最终去向。',
      children: [
        _LabeledSelect(
          label: '路由兜底 (route.final)',
          value: readRouteFinal(config),
          options: tags,
          onChanged: (value) => _apply(
            (c) => updateRouteFinal(c, value),
            message: '已更新路由兜底',
          ),
        ),
        if (dnsServers.isNotEmpty) ...[
          const SizedBox(height: 12),
          _LabeledSelect(
            label: 'DNS 兜底 (dns.final)',
            value: readDnsFinal(config),
            options: dnsServers,
            onChanged: (value) => _apply(
              (c) => updateDnsFinal(c, value),
              message: '已更新 DNS 兜底',
            ),
          ),
        ],
      ],
    );
  }

  bool _groupMatches(StrategyGroup group, String query) {
    if (group.tag.toLowerCase().contains(query)) return true;
    if (group.type.toLowerCase().contains(query)) return true;
    return group.members.any((m) => m.toLowerCase().contains(query));
  }

  Widget _buildGroupsCard(List<StrategyGroup> groups) {
    final mc = context.mc;
    final query = _groupSearch.text.trim().toLowerCase();
    final visible = [
      for (final group in groups)
        if (query.isEmpty || _groupMatches(group, query)) group,
    ];
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  '策略组',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MeridianPill(text: '${groups.length}', mono: true),
              const Spacer(),
              const SizedBox(width: 8),
              _SmallActionButton(
                label: '新增策略组',
                icon: Icons.add_circle_outline,
                onPressed: () => _showGroupDialog(context, null),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'selector / urltest 出站组；点击卡片展开成员，可编辑 tag、成员与类型。',
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
          if (groups.length > _kGroupSearchThreshold) ...[
            const SizedBox(height: 10),
            _SearchField(
              controller: _groupSearch,
              hintText: '搜索策略组 tag / 成员',
              onChanged: () => setState(() {}),
            ),
          ],
          const SizedBox(height: 12),
          if (groups.isEmpty)
            _muted('暂无策略组，点击上方按钮新增。')
          else if (visible.isEmpty)
            _muted('没有匹配的策略组。')
          else
            for (final group in visible) _buildGroupCard(context, group),
        ],
      ),
    );
  }

  Widget _buildGroupCard(BuildContext context, StrategyGroup group) {
    final mc = context.mc;
    final key = group.tag.isEmpty ? '#${group.index}' : group.tag;
    final expanded = _expandedGroups.contains(key);
    final preview = group.members.take(3).toList();
    final restCount = group.members.length - preview.length;
    return Padding(
      key: ValueKey('group-card-$key'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: mc.surfaceRecessed,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: mc.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() {
                if (!_expandedGroups.add(key)) _expandedGroups.remove(key);
              }),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          group.type == 'urltest'
                              ? Icons.speed_outlined
                              : Icons.call_split_outlined,
                          size: 15,
                          color: mc.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            group.tag.isEmpty ? '（无 tag）' : group.tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeridianTheme.mono(
                              size: 12.5,
                              weight: FontWeight.w600,
                              color: mc.inkPrimary,
                            ),
                          ),
                        ),
                        Icon(
                          expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: mc.inkMuted,
                        ),
                        _EditorIconButton(
                          icon: Icons.edit_outlined,
                          tooltip: '编辑策略组',
                          onPressed: () => _showGroupDialog(context, group),
                        ),
                        _EditorIconButton(
                          icon: Icons.delete_outline,
                          tooltip: '删除策略组',
                          onPressed: () => _apply(
                            (c) => removeStrategyGroup(c, group.index),
                            message: '已删除策略组',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        MeridianPill(
                          text: group.type,
                          fg: mc.accent,
                          bg: mc.accentSoft,
                          mono: true,
                        ),
                        MeridianPill(
                          text: '${group.members.length} 个成员',
                          mono: false,
                        ),
                        if (!expanded) ...[
                          for (final m in preview)
                            _EditorChip(label: m, tone: mc.inkSecondary),
                          if (restCount > 0)
                            Text(
                              '+$restCount',
                              style: TextStyle(
                                fontSize: 11,
                                color: mc.inkMuted,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            MeridianExpandable(
              expanded: expanded,
              unmountWhenCollapsed: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '成员',
                      style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                    ),
                    const SizedBox(height: 4),
                    group.members.isEmpty
                        ? _muted('（无成员）')
                        : Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final m in group.members)
                                _EditorChip(label: m, tone: mc.inkSecondary),
                            ],
                          ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // 右栏：规则精编（路由规则 / DNS 规则）
  // ---------------------------------------------------------------------

  Widget _buildRightPane(
    Map<String, dynamic> config,
    List<Map<String, dynamic>> routeRules,
    List<Map<String, dynamic>> dnsRules,
  ) {
    final mc = context.mc;
    final isDns = _kind == _RuleKind.dns;
    final rules = isDns ? dnsRules : routeRules;
    final query = _ruleSearch.text.trim().toLowerCase();
    final entries = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < rules.length; i++)
        if (query.isEmpty || jsonEncode(rules[i]).toLowerCase().contains(query))
          MapEntry(i, rules[i]),
    ];

    Widget body;
    if (rules.isEmpty) {
      body = Align(
        alignment: Alignment.topLeft,
        child: _muted(
          isDns ? '暂无 DNS 规则，点击「新增规则」添加。' : '暂无路由规则，点击「新增规则」添加。',
        ),
      );
    } else if (entries.isEmpty) {
      body = Align(alignment: Alignment.topLeft, child: _muted('没有匹配的规则。'));
    } else if (query.isEmpty) {
      final keys = _stableKeys(rules);
      body = ReorderableListView.builder(
        primary: false,
        buildDefaultDragHandles: false,
        padding: EdgeInsets.zero,
        itemCount: rules.length,
        proxyDecorator: _proxyDecorator,
        onReorder: (oldIndex, newIndex) {
          if (newIndex > oldIndex) newIndex -= 1;
          if (newIndex == oldIndex) return;
          _apply(
            (c) => isDns
                ? reorderDnsRule(c, oldIndex, newIndex)
                : reorderRouteRule(c, oldIndex, newIndex),
            message: '已调整规则顺序',
          );
        },
        itemBuilder: (context, i) => _buildRuleCard(
          context,
          key: keys[i],
          rule: rules[i],
          index: i,
          total: rules.length,
          isDns: isDns,
          reorderable: true,
        ),
      );
    } else {
      body = ListView.builder(
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: entries.length,
        itemBuilder: (context, i) => _buildRuleCard(
          context,
          key: ValueKey('rule-filtered-${entries[i].key}'),
          rule: entries[i].value,
          index: entries[i].key,
          total: rules.length,
          isDns: isDns,
          reorderable: false,
        ),
      );
    }

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<_RuleKind>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  ButtonSegment(
                    value: _RuleKind.route,
                    label: Text('路由规则 (${routeRules.length})'),
                  ),
                  ButtonSegment(
                    value: _RuleKind.dns,
                    label: Text('DNS 规则 (${dnsRules.length})'),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() {
                  _kind = s.first;
                  _ruleSearch.clear();
                }),
              ),
              _SmallActionButton(
                label: '新增规则',
                icon: Icons.add_circle_outline,
                onPressed: () => isDns
                    ? _showDnsRuleDialog(context, null, -1)
                    : _showRuleDialog(context, null, -1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _SearchField(
            controller: _ruleSearch,
            hintText: isDns ? '搜索 DNS 条件 / 服务器' : '搜索匹配条件 / 目标出站',
            onChanged: () => setState(() {}),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: query.isNotEmpty
                ? const MeridianPill(
                    text: '筛选中（清除筛选后可拖拽排序）',
                    mono: false,
                    icon: Icons.filter_alt_outlined,
                  )
                : Text(
                    '按顺序匹配；越靠前越优先，拖拽手柄或使用上下箭头调整顺序。',
                    style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                  ),
          ),
          const SizedBox(height: 10),
          Expanded(child: body),
        ],
      ),
    );
  }

  /// 给每条规则生成稳定且唯一的 key（内容 + 重复序号），避免拖拽动画错位。
  List<Key> _stableKeys(List<Map<String, dynamic>> rules) {
    final seen = <String, int>{};
    return [
      for (final rule in rules)
        () {
          final base = '${_kind.name}-${jsonEncode(rule)}';
          final n = seen[base] = (seen[base] ?? 0) + 1;
          return ValueKey('$base#$n');
        }(),
    ];
  }

  Widget _proxyDecorator(Widget child, int index, Animation<double> animation) {
    final mc = context.mc;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(animation.value);
        return Transform.scale(
          scale: 1 + 0.02 * t,
          child: Material(
            elevation: 6 * t,
            color: mc.surfaceRecessed,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(9),
            child: child,
          ),
        );
      },
      child: child,
    );
  }

  static const Set<String> _dnsActionKeys = <String>{
    'action',
    'server',
    'method',
    'no_drop',
    'rcode',
    'answer',
    'ns',
    'extra',
    'strategy',
    'disable_cache',
    'rewrite_ttl',
    'client_subnet',
  };

  Widget _buildRuleCard(
    BuildContext context, {
    required Key key,
    required Map<String, dynamic> rule,
    required int index,
    required int total,
    required bool isDns,
    required bool reorderable,
  }) {
    final mc = context.mc;
    final Map<String, dynamic> conditions;
    final String target;
    final bool isAction;
    if (isDns) {
      conditions = <String, dynamic>{
        for (final e in rule.entries)
          if (!_dnsActionKeys.contains(e.key)) e.key: e.value,
      };
      final server = rule['server'];
      final action = rule['action'];
      if (server is String) {
        target = '服务器：$server';
        isAction = false;
      } else if (action != null) {
        target = '动作：$action';
        isAction = true;
      } else {
        target = '服务器：（未设置）';
        isAction = false;
      }
    } else {
      conditions = ruleMatchConditions(rule);
      final outbound = ruleOutbound(rule);
      isAction = rule['action'] != null && outbound == null;
      target = isAction
          ? '动作：${rule['action']}'
          : '目标：${outbound ?? '（未设置）'}';
    }
    final handle = reorderable
        ? ReorderableDragStartListener(
            index: index,
            child: Tooltip(
              message: '拖拽排序',
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: 20,
                    color: mc.inkMuted,
                  ),
                ),
              ),
            ),
          )
        : const SizedBox(width: 6);

    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 8, 6, 6),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              handle,
              SizedBox(
                width: 26,
                child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    (index + 1).toString(),
                    style: MeridianTheme.tabular(size: 12, color: mc.inkMuted),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: conditions.isEmpty
                      ? _muted(isDns ? '无匹配条件' : '动作步骤')
                      : Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final entry in conditions.entries)
                              _EditorChip(
                                label: _formatCondition(entry.key, entry.value),
                                tone: mc.inkSecondary,
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              SizedBox(width: reorderable ? 32 : 14),
              Icon(Icons.arrow_forward, size: 13, color: mc.inkMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  target,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(
                    size: 11.5,
                    color: isAction ? mc.inkMuted : mc.inkPrimary,
                  ),
                ),
              ),
              _EditorIconButton(
                icon: Icons.arrow_upward,
                tooltip: '上移',
                onPressed: index == 0
                    ? null
                    : () => _apply(
                        (c) => isDns
                            ? moveDnsRuleUp(c, index)
                            : moveRuleUp(c, index),
                      ),
              ),
              _EditorIconButton(
                icon: Icons.arrow_downward,
                tooltip: '下移',
                onPressed: index >= total - 1
                    ? null
                    : () => _apply(
                        (c) => isDns
                            ? moveDnsRuleDown(c, index)
                            : moveRuleDown(c, index),
                      ),
              ),
              _EditorIconButton(
                icon: Icons.copy_all_outlined,
                tooltip: '复制规则',
                onPressed: () => _apply(
                  (c) => isDns
                      ? duplicateDnsRule(c, index)
                      : duplicateRule(c, index),
                  message: '已复制规则',
                ),
              ),
              _EditorIconButton(
                icon: Icons.edit_outlined,
                tooltip: '编辑规则',
                onPressed: () => isDns
                    ? _showDnsRuleDialog(context, rule, index)
                    : _showRuleDialog(context, rule, index),
              ),
              _EditorIconButton(
                icon: Icons.delete_outline,
                tooltip: '删除规则',
                onPressed: () => _apply(
                  (c) => isDns ? removeDnsRule(c, index) : removeRule(c, index),
                  message: '已删除规则',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatCondition(String key, dynamic value) {
    final text = value is List ? value.join(', ') : value.toString();
    return '$key: $text';
  }

  // ---------------------------------------------------------------------
  // 对话框入口
  // ---------------------------------------------------------------------

  Future<void> _showGroupDialog(
    BuildContext context,
    StrategyGroup? group,
  ) async {
    final config = _config;
    if (config == null) return;
    final tags = outboundTags(config);
    final result = await showMeridianDialog<_GroupDraft>(
      context: context,
      builder: (_) => _GroupDialog(tags: tags, group: group),
    );
    if (result == null) return;
    if (group == null) {
      _apply(
        (c) => addStrategyGroup(
          c,
          tag: result.tag,
          type: result.type,
          members: result.members,
        ),
        message: '已新增策略组',
      );
    } else {
      _apply(
        (c) => updateStrategyGroup(
          c,
          group.index,
          tag: result.tag,
          type: result.type,
          members: result.members,
        ),
        message: '已更新策略组',
      );
    }
  }

  Future<void> _showRuleDialog(
    BuildContext context,
    Map<String, dynamic>? rule,
    int index,
  ) async {
    final config = _config;
    if (config == null) return;
    final tags = outboundTags(config);
    final ruleSetTags = _draftRuleSetTags(config);
    final complex =
        rule != null &&
        (rule['type'] == 'logical' ||
            rule.keys.where(addableMatchKeys.contains).length != 1 ||
            (rule.containsKey('action') &&
                !_RuleDialogState._actions.contains(rule['action'])) ||
            (rule.containsKey('outbound') &&
                !tags.contains(rule['outbound'])) ||
            rule.values.any(
              (value) =>
                  value is Map ||
                  value is String && value.contains(',') ||
                  value is List &&
                      value.any(
                        (item) => item is Map || item.toString().contains(','),
                      ),
            ) ||
            (rule['action'] == 'bypass' && !rule.containsKey('outbound')));
    final result = await showMeridianDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => complex
          ? _RawRuleDialog(rule: rule, title: '编辑完整路由规则')
          : _RuleDialog(tags: tags, ruleSetTags: ruleSetTags, rule: rule),
    );
    if (result == null) return;
    if (index < 0) {
      _apply((c) => addRule(c, result), message: '已新增规则');
    } else {
      _apply((c) => updateRule(c, index, result), message: '已更新规则');
    }
  }

  Future<void> _showDnsRuleDialog(
    BuildContext context,
    Map<String, dynamic>? rule,
    int index,
  ) async {
    final config = _config;
    if (config == null) return;
    final servers = readDnsServers(config);
    final ruleSetTags = _draftRuleSetTags(config);
    final complex = rule != null && _isComplexDnsRule(rule, servers);
    final result = await showMeridianDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => complex
          ? _RawRuleDialog(rule: rule, title: '编辑完整 DNS 规则')
          : _DnsRuleDialog(
              servers: servers,
              ruleSetTags: ruleSetTags,
              rule: rule,
            ),
    );
    if (result == null) return;
    if (index < 0) {
      _apply((c) => addDnsRule(c, result), message: '已新增 DNS 规则');
    } else {
      _apply((c) => updateDnsRule(c, index, result), message: '已更新 DNS 规则');
    }
  }

  /// 无法用「单个匹配条件 + 单一动作」表示的 DNS 规则走完整 JSON 编辑，避免丢字段。
  bool _isComplexDnsRule(Map<String, dynamic> rule, List<String> servers) {
    if (rule['type'] == 'logical') return true;
    final known = <String>{
      ..._DnsRuleDialogState.matchKeys,
      'action',
      'server',
    };
    if (rule.keys.any((k) => !known.contains(k))) return true;
    if (rule.keys.where(_DnsRuleDialogState.matchKeys.contains).length > 1) {
      return true;
    }
    final action = rule['action'];
    if (action != null && !_DnsRuleDialogState.actions.contains(action)) {
      return true;
    }
    final server = rule['server'];
    if (server != null && !servers.contains(server)) return true;
    return rule.values.any(
      (value) =>
          value is Map ||
          value is String && value.contains(',') ||
          value is List &&
              value.any((i) => i is Map || i.toString().contains(',')),
    );
  }

  List<String> _draftRuleSetTags(Map<String, dynamic> config) {
    final route = config['route'];
    if (route is! Map) return const [];
    final sets = route['rule_set'];
    if (sets is! List) return const [];
    final tags = <String>[];
    final seen = <String>{};
    for (final raw in sets.whereType<Map>()) {
      final tag = (raw['tag'] as String?)?.trim() ?? '';
      if (tag.isNotEmpty && seen.add(tag)) tags.add(tag);
    }
    return tags;
  }
}

// -----------------------------------------------------------------------
// 顶部工作台栏
// -----------------------------------------------------------------------

class _WorkspaceBar extends StatelessWidget {
  const _WorkspaceBar({
    required this.groupCount,
    required this.routeCount,
    required this.dnsCount,
    required this.draftName,
    required this.isManualDraft,
    required this.onImportConfig,
    required this.onOpenDeploy,
  });

  final int groupCount;
  final int routeCount;
  final int dnsCount;
  final String? draftName;
  final bool isManualDraft;
  final VoidCallback? onImportConfig;
  final VoidCallback? onOpenDeploy;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final name = draftName?.trim() ?? '';
    final sourceLabel = isManualDraft ? '手动草稿' : name;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '编辑当前配置草稿，不直接影响当前运行配置',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MeridianPill(text: '策略组 $groupCount', mono: false),
              MeridianPill(text: '路由 $routeCount', mono: false),
              MeridianPill(text: 'DNS $dnsCount', mono: false),
              if (sourceLabel.isNotEmpty)
                MeridianPill(
                  text: sourceLabel,
                  mono: false,
                  fg: isManualDraft ? mc.warning : mc.accent,
                  bg: isManualDraft ? mc.warningSoft : mc.accentSoft,
                  icon: isManualDraft
                      ? Icons.edit_note_rounded
                      : Icons.description_outlined,
                ),
              if (onImportConfig != null)
                TemplateDeployActionButton(
                  label: '导入为当前配置',
                  icon: Icons.download_done_outlined,
                  filled: true,
                  compact: true,
                  onPressed: onImportConfig,
                ),
              if (onOpenDeploy != null)
                TemplateDeployActionButton(
                  label: '前往 OpenWrt 部署',
                  icon: Icons.router_outlined,
                  compact: true,
                  onPressed: onOpenDeploy,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------
// 通用小组件
// -----------------------------------------------------------------------

/// 带标签的兜底下拉：空字符串表示「未设置」，当前值不在候选里时也会保留。
class _LabeledSelect extends StatelessWidget {
  const _LabeledSelect({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final candidates = <String>{...options};
    if (value.isNotEmpty) candidates.add(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TemplateMiniSelect<String>(
          value: value,
          items: [
            const DropdownMenuItem(value: '', child: Text('（未设置）')),
            for (final tag in candidates)
              DropdownMenuItem(
                value: tag,
                child: Text(tag, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null && v != value) onChanged(v);
          },
        ),
      ],
    );
  }
}

/// 即时过滤的搜索框（无防抖），带清除按钮。
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.hintText,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hintText;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return TextField(
      controller: controller,
      onChanged: (_) => onChanged(),
      style: TextStyle(fontSize: 13, color: mc.inkPrimary),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: TextStyle(fontSize: 12, color: mc.inkMuted),
        isDense: true,
        filled: true,
        fillColor: mc.surface,
        prefixIcon: Icon(Icons.search_rounded, size: 18, color: mc.inkMuted),
        prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 17, color: mc.inkMuted),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
              ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: mc.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: mc.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: mc.accent, width: 1.3),
        ),
      ),
    );
  }
}

class _EditorCard extends StatelessWidget {
  const _EditorCard({
    required this.title,
    required this.description,
    required this.children,
  });

  final String title;
  final String description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: mc.inkPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _SmallActionButton extends StatelessWidget {
  const _SmallActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    );
  }
}

class _EditorChip extends StatelessWidget {
  const _EditorChip({required this.label, required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: mc.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: mc.border),
        ),
        child: Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: MeridianTheme.mono(size: 11, color: tone),
        ),
      ),
    );
  }
}

class _EditorIconButton extends StatefulWidget {
  const _EditorIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  State<_EditorIconButton> createState() => _EditorIconButtonState();
}

class _EditorIconButtonState extends State<_EditorIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    final color = enabled
        ? (_hovered ? mc.inkPrimary : mc.inkSecondary)
        : mc.inkMuted.withValues(alpha: 0.4);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: enabled && _hovered
                  ? mc.inkSecondary.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 18, color: color),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------
// 对话框
// -----------------------------------------------------------------------

class _GroupDraft {
  const _GroupDraft({
    required this.tag,
    required this.type,
    required this.members,
  });

  final String tag;
  final String type;
  final List<String> members;
}

/// 策略组新增/编辑对话框。
class _GroupDialog extends StatefulWidget {
  const _GroupDialog({required this.tags, this.group});

  final List<String> tags;
  final StrategyGroup? group;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late final TextEditingController _tagController = TextEditingController(
    text: widget.group?.tag ?? '',
  );
  late String _type = widget.group?.type ?? 'selector';
  late final Set<String> _selectedMembers =
      (widget.group?.members ?? const <String>[]).toSet();

  @override
  void dispose() {
    _tagController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.group == null ? '新增策略组' : '编辑策略组',
      icon: Icons.call_split_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _EditorField(
            controller: _tagController,
            label: '策略组 tag',
            helperText: '例如 proxy / auto',
          ),
          const SizedBox(height: 12),
          Text(
            '类型',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'selector', label: Text('selector')),
              ButtonSegment(value: 'urltest', label: Text('urltest')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 14),
          Text(
            '成员（从现有 outbound tag 选择）',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in widget.tags)
                FilterChip(
                  label: Text(tag),
                  selected: _selectedMembers.contains(tag),
                  onSelected: (sel) {
                    setState(() {
                      if (sel) {
                        _selectedMembers.add(tag);
                      } else {
                        _selectedMembers.remove(tag);
                      }
                    });
                  },
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final tag = _tagController.text.trim();
            if (tag.isEmpty) return;
            Navigator.of(context).pop(
              _GroupDraft(
                tag: tag,
                type: _type,
                members: _selectedMembers.toList(),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 规则完整 JSON 编辑对话框。
/// 对无法用单个匹配条件表示的规则，保留整个对象和动作参数。
class _RawRuleDialog extends StatefulWidget {
  const _RawRuleDialog({required this.rule, required this.title});
  final Map<String, dynamic> rule;
  final String title;
  @override
  State<_RawRuleDialog> createState() => _RawRuleDialogState();
}

class _RawRuleDialogState extends State<_RawRuleDialog> {
  late String _value = ConfigDocument.encoder.convert(widget.rule);
  String? _error;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.title,
      icon: Icons.data_object_rounded,
      maxWidth: 560,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '该规则包含复合条件或额外字段，直接编辑完整 JSON 以保留全部内容。',
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
          const SizedBox(height: 10),
          TextFormField(
            initialValue: _value,
            onChanged: (value) => _value = value,
            minLines: 5,
            maxLines: 18,
            style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
            decoration: InputDecoration(errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            try {
              final rule = ConfigDocument.parse(_value).root;
              if (rule.isEmpty) throw const FormatException('规则不能为空');
              Navigator.pop(context, rule);
            } on FormatException catch (e) {
              setState(() => _error = e.message);
            }
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.tags,
    this.ruleSetTags = const [],
    this.rule,
  });

  final List<String> tags;
  final List<String> ruleSetTags;
  final Map<String, dynamic>? rule;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late String _matchKey;
  late final TextEditingController _valueController;
  List<String> _selectedRuleSets = [];
  String? _outbound;

  /// 官方英文动作；`route` 用 outbound 表达，其余写入 `action`。
  static const List<String> _actions = [
    'route',
    'route-options',
    'bypass',
    'reject',
    'hijack-dns',
    'sniff',
    'resolve',
  ];
  late String _action;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final conditions = rule == null
        ? <String, dynamic>{}
        : ruleMatchConditions(rule);
    final existingKey = conditions.keys
        .where(addableMatchKeys.contains)
        .firstOrNull;
    _matchKey = existingKey ?? addableMatchKeys.first;
    final existingValue = conditions[existingKey];
    if (_matchKey == 'rule_set') {
      _selectedRuleSets = existingValue is List
          ? existingValue
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : existingValue is String && existingValue.trim().isNotEmpty
          ? [existingValue.trim()]
          : [];
    }
    _valueController = TextEditingController(
      text: existingValue == null
          ? ''
          : (existingValue is List
                ? existingValue.join(', ')
                : existingValue.toString()),
    );
    final ob = rule == null ? null : ruleOutbound(rule);
    _outbound = ob ?? (widget.tags.isNotEmpty ? widget.tags.first : null);
    final rawAction = rule?['action'];
    _action = rawAction is String && _actions.contains(rawAction)
        ? rawAction
        : 'route';
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  List<String> _splitValues() {
    if (_matchKey == 'rule_set') return List<String>.from(_selectedRuleSets);
    return _valueController.text
        .split(RegExp(r'[,\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.rule == null ? '新增路由规则' : '编辑路由规则',
      icon: Icons.alt_route_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '动作 action',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _action,
            items: [
              for (final action in _actions)
                DropdownMenuItem(value: action, child: Text(action)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _action = v);
            },
          ),
          const SizedBox(height: 12),
          Text(
            '匹配类型',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _matchKey,
            items: [
              for (final key in addableMatchKeys)
                DropdownMenuItem(value: key, child: Text(key)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _matchKey = v);
            },
          ),
          const SizedBox(height: 12),
          if (_matchKey == 'rule_set') ...[
            Text(
              '规则集 (rule_set)',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: mc.inkSecondary,
              ),
            ),
            const SizedBox(height: 6),
            MultiRuleSetDropdown(
              availableTags: widget.ruleSetTags,
              selectedTags: _selectedRuleSets,
              emptyHint: '当前配置草稿暂无 route.rule_set 定义',
              onChanged: (next) => setState(() => _selectedRuleSets = next),
            ),
          ] else
            _EditorField(
              controller: _valueController,
              label: '匹配值（多个用逗号分隔）',
              helperText: '可留空表示仅指定目标',
            ),
          const SizedBox(height: 12),
          Text(
            '目标 outbound',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _outbound,
            items: [
              for (final tag in widget.tags)
                DropdownMenuItem(value: tag, child: Text(tag)),
            ],
            onChanged: (v) => setState(() => _outbound = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final rule = <String, dynamic>{...?widget.rule};
            final oldKey = rule.keys
                .where(addableMatchKeys.contains)
                .firstOrNull;
            final values = _splitValues();
            final previous = rule[oldKey];
            final original = previous is List
                ? previous.join(', ')
                : previous?.toString() ?? '';
            if (oldKey != _matchKey || original != values.join(', ')) {
              if (oldKey != null) rule.remove(oldKey);
              if (values.isNotEmpty) {
                final parsed = _matchKey == 'port'
                    ? values.map(int.tryParse).toList()
                    : values;
                if (parsed.contains(null)) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('请输入有效端口')));
                  return;
                }
                rule[_matchKey] = parsed.length == 1 && previous is! List
                    ? parsed.first
                    : parsed;
              }
            }
            rule.remove('action');
            rule.remove('outbound');
            // `route` 用 outbound 表达（sing-box 默认省略 action 字段）；
            // 其余动作写出官方英文 action，bypass 可附带 outbound。
            if (_action == 'route') {
              if (_outbound != null) rule['outbound'] = _outbound;
            } else {
              rule['action'] = _action;
              if (_action == 'bypass' && _outbound != null) {
                rule['outbound'] = _outbound;
              }
            }
            Navigator.of(context).pop(rule);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// DNS 规则新增/编辑对话框：单个匹配条件 + `route`（服务器）/ `reject` /
/// `predefined` 动作。更复杂的规则由完整 JSON 对话框处理。
class _DnsRuleDialog extends StatefulWidget {
  const _DnsRuleDialog({
    required this.servers,
    this.ruleSetTags = const [],
    this.rule,
  });

  final List<String> servers;
  final List<String> ruleSetTags;
  final Map<String, dynamic>? rule;

  @override
  State<_DnsRuleDialog> createState() => _DnsRuleDialogState();
}

class _DnsRuleDialogState extends State<_DnsRuleDialog> {
  /// DNS 规则可在表单里编辑的匹配键。
  static const List<String> matchKeys = [
    'domain',
    'domain_suffix',
    'domain_keyword',
    'rule_set',
    'clash_mode',
    'query_type',
    'outbound',
  ];

  /// DNS 规则表单支持的动作。
  static const List<String> actions = ['route', 'reject', 'predefined'];

  late String _matchKey;
  late final TextEditingController _valueController;
  List<String> _selectedRuleSets = [];
  String? _server;
  late String _action;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final existingKey = rule?.keys.where(matchKeys.contains).firstOrNull;
    _matchKey = existingKey ?? matchKeys.first;
    final existingValue = rule?[existingKey];
    if (_matchKey == 'rule_set') {
      _selectedRuleSets = existingValue is List
          ? existingValue
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : existingValue is String && existingValue.trim().isNotEmpty
          ? [existingValue.trim()]
          : [];
    }
    _valueController = TextEditingController(
      text: existingValue == null
          ? ''
          : (existingValue is List
                ? existingValue.join(', ')
                : existingValue.toString()),
    );
    final server = rule?['server'];
    _server = server is String && widget.servers.contains(server)
        ? server
        : (widget.servers.isNotEmpty ? widget.servers.first : null);
    final rawAction = rule?['action'];
    _action = rawAction is String && actions.contains(rawAction)
        ? rawAction
        : 'route';
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  List<String> _splitValues() {
    if (_matchKey == 'rule_set') return List<String>.from(_selectedRuleSets);
    return _valueController.text
        .split(RegExp(r'[,\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Widget _label(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        color: context.mc.inkSecondary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: widget.rule == null ? '新增 DNS 规则' : '编辑 DNS 规则',
      icon: Icons.dns_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('匹配类型'),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _matchKey,
            items: [
              for (final key in matchKeys)
                DropdownMenuItem(value: key, child: Text(key)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _matchKey = v);
            },
          ),
          const SizedBox(height: 12),
          if (_matchKey == 'rule_set') ...[
            _label('规则集 (rule_set)'),
            const SizedBox(height: 6),
            MultiRuleSetDropdown(
              availableTags: widget.ruleSetTags,
              selectedTags: _selectedRuleSets,
              emptyHint: '当前配置草稿暂无 route.rule_set 定义',
              onChanged: (next) => setState(() => _selectedRuleSets = next),
            ),
          ] else
            _EditorField(
              controller: _valueController,
              label: '匹配值（多个用逗号分隔）',
              helperText: _matchKey == 'query_type'
                  ? '例如 A, AAAA, HTTPS'
                  : '可留空表示仅指定动作',
            ),
          const SizedBox(height: 12),
          _label('动作 action'),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: _action,
            items: [
              for (final action in actions)
                DropdownMenuItem(value: action, child: Text(action)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _action = v);
            },
          ),
          if (_action == 'route') ...[
            const SizedBox(height: 12),
            _label('目标 DNS 服务器 (server)'),
            const SizedBox(height: 6),
            if (widget.servers.isEmpty)
              Text(
                '当前草稿没有 dns.servers，保存后规则不带 server。',
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _server,
                items: [
                  for (final tag in widget.servers)
                    DropdownMenuItem(value: tag, child: Text(tag)),
                ],
                onChanged: (v) => setState(() => _server = v),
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
          onPressed: () {
            final rule = <String, dynamic>{...?widget.rule};
            final oldKey = rule.keys.where(matchKeys.contains).firstOrNull;
            final values = _splitValues();
            final previous = rule[oldKey];
            final original = previous is List
                ? previous.join(', ')
                : previous?.toString() ?? '';
            if (oldKey != _matchKey || original != values.join(', ')) {
              if (oldKey != null) rule.remove(oldKey);
              if (values.isNotEmpty) {
                rule[_matchKey] = values.length == 1 && previous is! List
                    ? values.first
                    : values;
              }
            }
            rule.remove('action');
            rule.remove('server');
            // `route` 是 DNS 规则的默认动作，省略 action 只写 server；
            // 其余动作写出官方英文 action。
            if (_action == 'route') {
              if (_server != null) rule['server'] = _server;
            } else {
              rule['action'] = _action;
            }
            Navigator.of(context).pop(rule);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _EditorField extends StatelessWidget {
  const _EditorField({
    required this.controller,
    required this.label,
    this.helperText,
  });

  final TextEditingController controller;
  final String label;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          style: TextStyle(fontSize: 13, color: mc.inkPrimary),
          decoration: InputDecoration(
            hintText: helperText,
            helperText: helperText,
            helperMaxLines: helperText == null ? null : 2,
            filled: true,
            fillColor: mc.surface,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.accent, width: 1.3),
            ),
          ),
        ),
      ],
    );
  }
}
