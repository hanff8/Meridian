import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/subscription.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/view_mode_toggle.dart';

/// 订阅管理页（纯节点来源）。
///
/// 只管理节点来源（远程订阅 URL、本地节点组、流量配额、自动更新与启用开关），
/// 与 sing-box 内核配置方案完全解耦。
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({
    super.key,
    required this.controller,
    this.embedded = false,
  });

  final AppController controller;

  /// 嵌入移动端「配置」双页签容器时隐藏外部重复大标题。
  final bool embedded;

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  final Set<String> _refreshingIds = <String>{};
  bool _refreshingAll = false;
  bool get _gridMode => widget.controller.isGridView('subscriptions');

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
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _openAddRemoteDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    var submitting = false;
    String? errorText;

    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => MeridianDialog(
          title: '添加远程订阅',
          subtitle: '仅提取代理节点，忽略机场自带的旧版路由与 DNS 配置',
          icon: Icons.rss_feed_rounded,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: '订阅名称',
                  hintText: '留空自动识别',
                ),
              ),
              const SizedBox(height: MeridianSpace.sm),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: '订阅链接',
                  hintText: 'https://example.com/subscribe/...',
                ),
              ),
              if (errorText != null) ...[
                const SizedBox(height: MeridianSpace.xs),
                Text(
                  errorText!,
                  style: TextStyle(fontSize: MeridianType.label, color: context.mc.danger),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton.icon(
              onPressed: submitting
                  ? null
                  : () async {
                      final url = urlCtrl.text.trim();
                      if (url.isEmpty) {
                        setDialogState(() => errorText = '请输入订阅链接');
                        return;
                      }
                      setDialogState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        final added = await widget.controller
                            .addSubscriptionUrl(
                              url: url,
                              customName: nameCtrl.text.trim(),
                            );
                        if (!dialogContext.mounted) return;
                        Navigator.pop(dialogContext);
                        _showSnack(
                          '已添加订阅「${added.name}」(${added.nodes.length} 个节点)',
                        );
                      } catch (e) {
                        setDialogState(() {
                          submitting = false;
                          errorText = '$e'.replaceFirst('Exception: ', '');
                        });
                      }
                    },
              icon: submitting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
              label: Text(submitting ? '拉取中...' : '添加订阅'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<void> _openImportLocalNodesDialog() async {
    final nameCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    String? errorText;

    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => MeridianDialog(
          title: '导入节点组',
          subtitle: '支持分享链接、Base64 或从 sing-box JSON 中仅提取代理节点',
          icon: Icons.playlist_add_rounded,
          maxWidth: 560,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: '节点组名称'),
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
                        contentCtrl.text = text;
                        setDialogState(() => errorText = null);
                      }
                    },
                    icon: const Icon(
                      Icons.content_paste_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('粘贴'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      contentCtrl.clear();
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
                controller: contentCtrl,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: '节点内容',
                  hintText: 'vless://... / trojan://... / Base64 / sing-box JSON',
                  alignLabelWithHint: true,
                ),
              ),
              if (errorText != null) ...[
                const SizedBox(height: MeridianSpace.xs),
                Text(
                  errorText!,
                  style: TextStyle(fontSize: MeridianType.label, color: context.mc.danger),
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
                final text = contentCtrl.text.trim();
                if (text.isEmpty) {
                  setDialogState(() => errorText = '请粘贴节点内容');
                  return;
                }
                try {
                  final added = await widget.controller
                      .addLocalNodeSubscription(
                        name: nameCtrl.text.trim(),
                        content: text,
                      );
                  if (!dialogContext.mounted) return;
                  Navigator.pop(dialogContext);
                  _showSnack(
                    '已导入节点组「${added.name}」(${added.nodes.length} 个节点)',
                  );
                } catch (e) {
                  setDialogState(
                    () => errorText = '$e'.replaceFirst('FormatException: ', ''),
                  );
                }
              },
              icon: const Icon(Icons.check_rounded, size: MeridianIconSize.sm),
              label: const Text('提取节点'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    contentCtrl.dispose();
  }

  Future<void> _refreshOne(Subscription sub) async {
    if (_refreshingIds.contains(sub.id)) return;
    setState(() => _refreshingIds.add(sub.id));
    try {
      await widget.controller.refreshSubscriptionById(sub.id);
      _showSnack('订阅「${sub.name}」已刷新');
    } catch (e) {
      _showSnack('刷新失败: ${'$e'.replaceFirst('Exception: ', '')}');
    } finally {
      if (mounted) {
        setState(() => _refreshingIds.remove(sub.id));
      }
    }
  }

  Future<void> _refreshAll() async {
    if (_refreshingAll) return;
    final remotes = widget.controller.subscriptions
        .where((s) => s.isRemote)
        .toList();
    if (remotes.isEmpty) {
      _showSnack('当前没有可刷新的远程订阅');
      return;
    }
    setState(() => _refreshingAll = true);
    var ok = 0;
    var fail = 0;
    for (final sub in remotes) {
      try {
        await widget.controller.refreshSubscriptionById(sub.id);
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (mounted) {
      setState(() => _refreshingAll = false);
      _showSnack('订阅批量刷新完成：成功 $ok 个${fail > 0 ? '，失败 $fail 个' : ''}');
    }
  }

  Future<void> _openAutoUpdateDialog(Subscription sub) async {
    var enabled = sub.autoUpdateEnabled;
    var hours = sub.autoUpdateHours;
    var onStartup = sub.updateOnStartup;

    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => MeridianDialog(
          title: '自动更新 · ${sub.name}',
          icon: Icons.schedule_rounded,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('定时自动更新', style: TextStyle(fontSize: MeridianType.body)),
                subtitle: Text(
                  '每 $hours 小时静默拉取最新节点',
                  style: const TextStyle(fontSize: MeridianType.caption),
                ),
                value: enabled,
                onChanged: (v) => setDialogState(() => enabled = v),
              ),
              if (enabled) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final h in const [6, 12, 24, 48, 72])
                      ChoiceChip(
                        label: Text('$h 小时'),
                        selected: hours == h,
                        onSelected: (_) => setDialogState(() => hours = h),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启动时静默刷新', style: TextStyle(fontSize: MeridianType.body)),
                value: onStartup,
                onChanged: (v) => setDialogState(() => onStartup = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                await widget.controller.updateSubscriptionAutoUpdate(
                  sub.id,
                  autoUpdateEnabled: enabled,
                  autoUpdateHours: hours,
                  updateOnStartup: onStartup,
                );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openNodesPreviewDialog(Subscription sub) async {
    final searchCtrl = TextEditingController();
    var nodeQuery = '';
    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => ListenableBuilder(
          listenable: Listenable.merge([
            widget.controller,
            widget.controller.nodeLatency,
          ]),
          builder: (context, _) {
            final mc = context.mc;
            final current = widget.controller.subscriptions.firstWhere(
              (item) => item.id == sub.id,
              orElse: () => sub,
            );
            final testingAll = widget.controller.isTestingSubscription(
              current.id,
            );
            final q = nodeQuery.trim().toLowerCase();
            final visibleNodes = q.isEmpty
                ? current.nodes
                : current.nodes
                      .where(
                        (n) =>
                            n.tag.toLowerCase().contains(q) ||
                            n.displayProtocol.toLowerCase().contains(q) ||
                            n.endpointLabel.toLowerCase().contains(q),
                      )
                      .toList(growable: false);
            final showSearch = current.nodes.length > 10;
            final listHeight = (visibleNodes.length * 58.0).clamp(
              120.0,
              showSearch ? 360.0 : 420.0,
            );

            return MeridianDialog(
              title: '${current.name} · 节点列表',
              subtitle: '共 ${current.nodes.length} 个代理节点',
              icon: Icons.dns_rounded,
              maxWidth: 600,
              content: current.nodes.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: MeridianSpace.lg),
                      child: Text('该订阅暂无可用节点'),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showSearch) ...[
                          TextField(
                            controller: searchCtrl,
                            onChanged: (v) =>
                                setDialogState(() => nodeQuery = v),
                            decoration: InputDecoration(
                              hintText: '搜索节点名称、协议或地址',
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: MeridianIconSize.md,
                              ),
                              suffixIcon: nodeQuery.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清空',
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: MeridianIconSize.sm,
                                      ),
                                      onPressed: () {
                                        searchCtrl.clear();
                                        setDialogState(() => nodeQuery = '');
                                      },
                                    ),
                            ),
                          ),
                          const SizedBox(height: MeridianSpace.sm),
                        ],
                        SizedBox(
                          height: listHeight,
                          child: visibleNodes.isEmpty
                              ? Center(
                                  child: Text(
                                    '没有匹配的节点',
                                    style: TextStyle(
                                      fontSize: MeridianType.body,
                                      color: mc.inkMuted,
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: visibleNodes.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: mc.borderSubtle,
                                  ),
                                  itemBuilder: (context, index) {
                                    final node = visibleNodes[index];
                                    final delay =
                                        widget.controller.latencyForTag(
                                          node.tag,
                                        ) ??
                                        node.latencyMs;
                                    final testing = widget.controller
                                        .isTestingTag(node.tag);
                                    final hasDelay =
                                        delay != null && delay > 0;
                                    return ListTile(
                                      dense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: MeridianSpace.xxs,
                                            vertical: MeridianSpace.xxs,
                                          ),
                                      title: Text(
                                        node.tag,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: MeridianType.body,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${node.displayProtocol} · ${node.endpointLabel}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: MeridianType.caption,
                                          color: mc.inkSecondary,
                                        ),
                                      ),
                                      trailing: InkWell(
                                        key: ValueKey(
                                          'sub-node-test-${current.id}-$index',
                                        ),
                                        borderRadius: MeridianRadius.rSm,
                                        onTap: testing
                                            ? null
                                            : () => widget.controller
                                                  .testSubscriptionNodeLatency(
                                                    current.id,
                                                    node,
                                                  ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: MeridianSpace.xs,
                                            vertical: MeridianSpace.xxs,
                                          ),
                                          decoration: BoxDecoration(
                                            color: mc.latencyBg(
                                              hasDelay ? delay : null,
                                            ),
                                            borderRadius: MeridianRadius.rSm,
                                            border: Border.all(
                                              color: hasDelay
                                                  ? mc
                                                        .latencyColor(delay)
                                                        .withValues(alpha: 0.35)
                                                  : mc.borderSubtle,
                                            ),
                                          ),
                                          child: testing
                                              ? SizedBox(
                                                  width: 12,
                                                  height: 12,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 1.6,
                                                    valueColor:
                                                        AlwaysStoppedAnimation<
                                                          Color
                                                        >(mc.accent),
                                                  ),
                                                )
                                              : Text(
                                                  hasDelay
                                                      ? '$delay ms'
                                                      : '测速',
                                                  style: MeridianTheme.tabular(
                                                    size: MeridianType.label,
                                                    weight: FontWeight.w600,
                                                    color: mc.latencyColor(
                                                      hasDelay ? delay : null,
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
              actions: [
                if (current.nodes.isNotEmpty)
                  FilledButton.icon(
                    key: ValueKey('sub-dialog-test-all-${current.id}'),
                    onPressed: testingAll
                        ? null
                        : () => widget.controller.testSubscriptionLatency(
                            current.id,
                          ),
                    icon: testingAll
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.speed_rounded, size: 16),
                    label: Text(testingAll ? '测速中...' : '全部测速'),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        ),
      ),
    );
    searchCtrl.dispose();
  }

  Future<void> _openRenameDialog(Subscription sub) async {
    final ctrl = TextEditingController(text: sub.name);
    await showMeridianDialog<void>(
      context: context,
      builder: (dialogContext) => MeridianDialog(
        title: '重命名订阅',
        icon: Icons.drive_file_rename_outline_rounded,
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '订阅名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              await widget.controller.renameSubscription(sub.id, ctrl.text);
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  void _setGridMode(bool value) {
    widget.controller.setGridView('subscriptions', value);
  }

  Widget _buildSubscriptionCard(Subscription sub) {
    return ListenableBuilder(
      listenable: widget.controller.nodeLatency,
      builder: (context, _) => _SubscriptionCard(
        subscription: sub,
        refreshing: _refreshingIds.contains(sub.id),
        testingLatency: widget.controller.isTestingSubscription(sub.id),
        onToggleEnabled: (enabled) =>
            widget.controller.toggleSubscriptionEnabled(sub.id, enabled),
        onRefresh: sub.isRemote ? () => _refreshOne(sub) : null,
        onTestLatency: sub.nodes.isEmpty
            ? null
            : () => widget.controller.testSubscriptionLatency(sub.id),
        onConfigureAutoUpdate:
            sub.isRemote ? () => _openAutoUpdateDialog(sub) : null,
        onPreviewNodes: () => _openNodesPreviewDialog(sub),
        onRename: () => _openRenameDialog(sub),
        onDelete: () => widget.controller.deleteSubscription(sub.id),
      ),
    );
  }

  Widget _buildSubscriptionCollection(List<Subscription> subs) {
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
              for (var i = 0; i < subs.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _buildSubscriptionCard(subs[i]),
              ],
            ],
          );
        }

        final rows = <Widget>[];
        for (var i = 0; i < subs.length; i += cols) {
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(
                    child: i + c < subs.length
                        ? _buildSubscriptionCard(subs[i + c])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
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
    final subs = widget.controller.subscriptions;
    final enabledCount = subs.where((s) => s.enabled).length;
    final totalNodes = subs
        .where((s) => s.enabled)
        .fold<int>(0, (sum, s) => sum + s.nodes.length);

    final actionButtons = <Widget>[
      MeridianViewModeToggle(
        key: const ValueKey('subscriptions-layout-toggle'),
        isGrid: _gridMode,
        onChanged: _setGridMode,
      ),
      OutlinedButton.icon(
        onPressed: _refreshingAll ? null : _refreshAll,
        icon: _refreshingAll
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh_rounded, size: MeridianIconSize.sm),
        label: const Text('全部刷新'),
      ),
      OutlinedButton.icon(
        onPressed: _openImportLocalNodesDialog,
        icon: const Icon(Icons.playlist_add_rounded, size: MeridianIconSize.sm),
        label: const Text('导入节点'),
      ),
      FilledButton.icon(
        onPressed: _openAddRemoteDialog,
        icon: const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
        label: const Text('添加订阅'),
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
                  title: '订阅',
                  subtitle:
                      '已启用 $enabledCount / ${subs.length} 个订阅 · $totalNodes 个节点',
                  actions: actionButtons,
                ),
                const SizedBox(height: MeridianSpace.md),
              ] else ...[
                Wrap(
                  spacing: MeridianSpace.xs,
                  runSpacing: MeridianSpace.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '已启用 $enabledCount/${subs.length} 个 · $totalNodes 节点',
                      style: TextStyle(fontSize: MeridianType.label, color: mc.inkSecondary),
                    ),
                    Wrap(spacing: MeridianSpace.xs, runSpacing: MeridianSpace.xs, children: actionButtons),
                  ],
                ),
                const SizedBox(height: MeridianSpace.sm),
              ],
              if (subs.isEmpty)
                MeridianEmptyState(
                  icon: Icons.rss_feed_rounded,
                  title: '还没有订阅源',
                  subtitle: '添加远程订阅或导入节点链接，内核配置将自动把已启用的订阅节点编排成最终运行配置。',
                  action: FilledButton.icon(
                    onPressed: _openAddRemoteDialog,
                    icon: const Icon(Icons.add_rounded, size: MeridianIconSize.sm),
                    label: const Text('添加第一个订阅'),
                  ),
                )
              else
                _buildSubscriptionCollection(subs),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({
    required this.subscription,
    required this.refreshing,
    required this.testingLatency,
    required this.onToggleEnabled,
    required this.onPreviewNodes,
    required this.onRename,
    required this.onDelete,
    this.onRefresh,
    this.onTestLatency,
    this.onConfigureAutoUpdate,
  });

  final Subscription subscription;
  final bool refreshing;
  final bool testingLatency;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback? onRefresh;
  final VoidCallback? onTestLatency;
  final VoidCallback? onConfigureAutoUpdate;
  final VoidCallback onPreviewNodes;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var val = bytes.toDouble();
    var idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(val >= 100 ? 0 : 1)} ${units[idx]}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final quota = subscription.quota;
    final updatedLabel = DateFormat('MM-dd HH:mm').format(subscription.updatedAt);
    final cardBg = subscription.enabled
        ? Color.alphaBlend(
            colorScheme.primaryContainer.withValues(alpha: 0.24),
            colorScheme.surfaceContainerLow,
          )
        : colorScheme.surfaceContainerLow;

    return RepaintBoundary(
      child: MeridianCard(
        surface: MeridianCardSurface.solid,
        highlighted: subscription.enabled,
        highlightColor: colorScheme.primary,
        backgroundColor: cardBg,
        padding: const EdgeInsets.symmetric(
          horizontal: MeridianSpace.md,
          vertical: MeridianSpace.sm,
        ),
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
                        subscription.name,
                        style: TextStyle(
                          fontSize: MeridianType.title,
                          fontWeight: FontWeight.w700,
                          color: subscription.enabled
                              ? colorScheme.onSurface
                              : mc.inkMuted,
                        ),
                      ),
                      MeridianPill(
                        text: subscription.kind.label,
                        fg: mc.inkSecondary,
                        bg: mc.surfaceRecessed,
                      ),
                      MeridianPill(
                        text: '${subscription.nodes.length} 节点',
                        fg: subscription.enabled
                            ? colorScheme.primary
                            : mc.inkMuted,
                        bg: subscription.enabled
                            ? colorScheme.primaryContainer
                            : mc.surfaceRecessed,
                      ),
                      if (!subscription.enabled)
                        MeridianPill(
                          text: '已停用',
                          fg: mc.inkMuted,
                          bg: mc.surfaceRecessed,
                        ),
                    ],
                  ),
                ),
                Switch(
                  value: subscription.enabled,
                  onChanged: onToggleEnabled,
                ),
              ],
            ),
            const SizedBox(height: MeridianSpace.xs),
            Wrap(
              spacing: MeridianSpace.sm,
              runSpacing: MeridianSpace.xxs,
              children: [
                Text(
                  '更新于 $updatedLabel',
                  style: TextStyle(fontSize: MeridianType.caption, color: mc.inkSecondary),
                ),
                if (subscription.subscriptionUrl.isNotEmpty)
                  Text(
                    subscription.subscriptionUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: MeridianType.caption, color: mc.inkMuted),
                  ),
              ],
            ),
            if (quota != null && quota.totalBytes > 0) ...[
              const SizedBox(height: MeridianSpace.sm),
              TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: 0,
                  end: quota.usageRatio.clamp(0.0, 1.0),
                ),
                duration: MeridianMotion.duration(
                  context,
                  MeridianMotion.medium2,
                ),
                curve: MeridianMotion.emphasizedDecelerate,
                builder: (context, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 8,
                  borderRadius: MeridianRadius.rFull,
                  backgroundColor: colorScheme.secondaryContainer,
                  color: quota.usageRatio > 0.85
                      ? mc.warning
                      : colorScheme.primary,
                ),
              ),
              const SizedBox(height: MeridianSpace.xxs),
              Wrap(
                spacing: MeridianSpace.sm,
                runSpacing: MeridianSpace.xxs,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    '已用 ${_formatBytes(quota.usedBytes)} / ${_formatBytes(quota.totalBytes)}',
                    style: TextStyle(fontSize: MeridianType.caption, color: mc.inkSecondary),
                  ),
                  if (quota.expireDate != null)
                    Text(
                      '到期 ${DateFormat('yyyy-MM-dd').format(quota.expireDate!)}',
                      style: TextStyle(fontSize: MeridianType.caption, color: mc.inkSecondary),
                    ),
                ],
              ),
            ],
            const SizedBox(height: MeridianSpace.xs),
            LayoutBuilder(
              builder: (context, constraints) {
                final primaryBtns = <Widget>[
                  if (onRefresh != null)
                    FilledButton.tonalIcon(
                      onPressed: refreshing ? null : onRefresh,
                      icon: refreshing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 16),
                      label: Text(refreshing ? '刷新中' : '刷新'),
                    ),
                  OutlinedButton.icon(
                    key: ValueKey('sub-preview-${subscription.id}'),
                    onPressed: onPreviewNodes,
                    icon: const Icon(Icons.list_alt_rounded, size: 16),
                    label: const Text('查看节点'),
                  ),
                  if (onTestLatency != null)
                    OutlinedButton.icon(
                      key: ValueKey('sub-test-${subscription.id}'),
                      onPressed: testingLatency ? null : onTestLatency,
                      icon: testingLatency
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.speed_rounded, size: 16),
                      label: Text(testingLatency ? '测速中' : '节点测速'),
                    ),
                  if (onConfigureAutoUpdate != null)
                    OutlinedButton.icon(
                      onPressed: onConfigureAutoUpdate,
                      icon: const Icon(Icons.schedule_rounded, size: 16),
                      label: Text(
                        subscription.autoUpdateEnabled
                            ? '每 ${subscription.autoUpdateHours}h 更新'
                            : '自动更新',
                      ),
                    ),
                ];
                final secondaryBtns = <Widget>[
                  TextButton.icon(
                    onPressed: onRename,
                    icon: const Icon(
                      Icons.edit_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('重命名'),
                  ),
                  TextButton.icon(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(foregroundColor: mc.danger),
                    icon: const Icon(
                      Icons.delete_rounded,
                      size: MeridianIconSize.sm,
                    ),
                    label: const Text('删除'),
                  ),
                ];
                if (constraints.maxWidth >= 560) {
                  return Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: MeridianSpace.xs,
                          runSpacing: MeridianSpace.xs,
                          children: primaryBtns,
                        ),
                      ),
                      const SizedBox(width: MeridianSpace.xs),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: secondaryBtns,
                      ),
                    ],
                  );
                }
                return Wrap(
                  spacing: MeridianSpace.xs,
                  runSpacing: MeridianSpace.xs,
                  children: [...primaryBtns, ...secondaryBtns],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
