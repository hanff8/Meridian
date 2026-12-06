import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/models/profile_entry.dart';
import '../../core/models/telemetry_snapshot.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/json_code_viewer.dart';
import '../widgets/meridian_components.dart';

class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  final Set<String> _refreshingIds = {};

  Future<void> _refreshOne(ProfileEntry entry) async {
    setState(() => _refreshingIds.add(entry.id));
    try {
      await widget.controller.refreshSubscription(entry.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('订阅「${entry.name}」已同步最新节点')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('更新失败: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _refreshingIds.remove(entry.id));
      }
    }
  }

  Future<void> _showAddSubscriptionDialog() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    var submitting = false;
    String? errText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          return AlertDialog(
            title: const Text('添加远程订阅', style: TextStyle(fontSize: 16)),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '支持 sing-box 原生 JSON 订阅、Base64 订阅及多协议节点列表 (VLESS / VMess / Trojan / SS / Hysteria2 / TUIC)',
                    style: TextStyle(fontSize: 12, color: mc.inkSecondary),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '备注名称 (可选，留空自动识别)',
                      hintText: '例如：主力亚太专线',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: '订阅 URL',
                      hintText: 'https://example.com/api/v1/client/subscribe?token=...',
                      suffixIcon: IconButton(
                        tooltip: '粘贴剪贴板',
                        icon: const Icon(Icons.content_paste_rounded, size: 17),
                        onPressed: () async {
                          final clip = await Clipboard.getData('text/plain');
                          if (clip?.text != null) {
                            urlCtrl.text = clip!.text!.trim();
                          }
                        },
                      ),
                    ),
                  ),
                  if (errText != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errText!,
                      style: TextStyle(fontSize: 12, color: mc.danger),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: submitting
                    ? null
                    : () async {
                        final url = urlCtrl.text.trim();
                        if (!url.startsWith('http://') &&
                            !url.startsWith('https://')) {
                          setModalState(() => errText = '请输入以 http:// 或 https:// 开头的订阅地址');
                          return;
                        }
                        setModalState(() {
                          submitting = true;
                          errText = null;
                        });
                        try {
                          await widget.controller.importSubscriptionUrl(
                            url: url,
                            customName: nameCtrl.text,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        } catch (e) {
                          setModalState(() {
                            submitting = false;
                            errText = '$e'.replaceFirst('Exception: ', '');
                          });
                        }
                      },
                child: submitting
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('拉取并导入'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showImportContentDialog() async {
    final nameCtrl = TextEditingController();
    final contentCtrl = TextEditingController();
    String? errText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          return AlertDialog(
            title: const Text('导入节点链接或 sing-box JSON', style: TextStyle(fontSize: 16)),
            content: SizedBox(
              width: 540,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                            labelText: '配置名称',
                            hintText: '例如：自建 Reality 节点组',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final clip = await Clipboard.getData('text/plain');
                          if (clip?.text != null) {
                            contentCtrl.text = clip!.text!;
                          }
                        },
                        icon: const Icon(Icons.content_paste_rounded, size: 16),
                        label: const Text('粘贴剪贴板'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: contentCtrl,
                    maxLines: 9,
                    style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
                    decoration: const InputDecoration(
                      alignLabelWithHint: true,
                      labelText: '每行一条分享链接 (vless://, hy2://, vmess://, ss://, trojan://) 或完整 JSON',
                    ),
                  ),
                  if (errText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errText!,
                      style: TextStyle(fontSize: 12, color: mc.danger),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () async {
                  try {
                    await widget.controller.importLocalContent(
                      name: nameCtrl.text,
                      content: contentCtrl.text,
                    );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  } catch (e) {
                    setModalState(() {
                      errText = '$e'.replaceFirst('FormatException: ', '');
                    });
                  }
                },
                child: const Text('解析并保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showConfigInspector({ProfileEntry? editableEntry}) async {
    final initialJson = editableEntry?.hasRawJson == true
        ? editableEntry!.rawSingBoxJson!
        : widget.controller.buildActiveConfigJson();
    final editorCtrl = JsonSyntaxEditingController(text: initialJson);
    // 只读检视默认进入折叠预览；可编辑的原生 JSON 默认仍是编辑模式。
    var foldPreview = editableEntry == null;
    String? checkStatus;
    bool checkOk = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          return AlertDialog(
            title: Row(
              children: [
                Text(
                  editableEntry != null
                      ? '配置 JSON 检视与编辑 · ${editableEntry.name}'
                      : '合成运行态 sing-box v1.14 配置',
                  style: const TextStyle(fontSize: 15.5),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '复制完整 JSON',
                  icon: const Icon(Icons.copy_rounded, size: 17),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: editorCtrl.text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制 JSON 到剪贴板')),
                    );
                  },
                ),
              ],
            ),
            content: SizedBox(
              width: 700,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (editableEntry != null) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _InspectorModeButton(
                          label: '折叠预览',
                          icon: Icons.unfold_more_rounded,
                          selected: foldPreview,
                          onTap: () => setModalState(() => foldPreview = true),
                        ),
                        _InspectorModeButton(
                          label: '编辑模式',
                          icon: Icons.edit_note_rounded,
                          selected: !foldPreview,
                          onTap: () => setModalState(() => foldPreview = false),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (foldPreview)
                    JsonCodeViewer(
                      json: editorCtrl.text,
                      maxHeight: 420,
                      showCopy: true,
                    )
                  else
                    TextField(
                      controller: editorCtrl,
                      maxLines: 16,
                      style: MeridianTheme.mono(
                        size: 11.8,
                        color: mc.inkPrimary,
                      ),
                    ),
                  if (checkStatus != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      checkStatus!,
                      style: TextStyle(
                        fontSize: 12,
                        color: checkOk ? mc.signalUp : mc.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              OutlinedButton.icon(
                onPressed: () async {
                  try {
                    final msg = await widget.controller.validateConfigJson(
                      editorCtrl.text,
                    );
                    setModalState(() {
                      checkOk = true;
                      checkStatus = msg;
                    });
                  } catch (e) {
                    setModalState(() {
                      checkOk = false;
                      checkStatus = '$e'.replaceFirst('Exception: ', '');
                    });
                  }
                },
                icon: const Icon(Icons.verified_outlined, size: 16),
                label: const Text('核心语法校验'),
              ),
              if (editableEntry != null)
                FilledButton(
                  onPressed: () async {
                    try {
                      await widget.controller.saveCustomRawJson(
                        editableEntry.id,
                        editorCtrl.text,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    } catch (e) {
                      setModalState(() {
                        checkOk = false;
                        checkStatus = '$e'.replaceFirst('Exception: ', '');
                      });
                    }
                  },
                  child: const Text('保存为原生 JSON'),
                ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final profiles = ctrl.profiles;
    final dateFmt = DateFormat('yyyy-MM-dd HH:mm');

    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: '订阅与配置文件管理',
            subtitle: '支持远程机场订阅、多协议分享链接自动合成与 sing-box v1.14 原生 JSON 托管',
            badge: MeridianPill(text: '${profiles.length} 个配置'),
            actions: [
              _HeaderActionButton(
                icon: Icons.code_rounded,
                label: '检视运行配置',
                onTap: () => _showConfigInspector(),
              ),
              _HeaderActionButton(
                icon: Icons.post_add_rounded,
                label: '导入链接 / JSON',
                onTap: _showImportContentDialog,
              ),
              _HeaderActionButton(
                icon: Icons.add_link_rounded,
                label: '添加远程订阅',
                primary: true,
                onTap: _showAddSubscriptionDialog,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.separated(
              itemCount: profiles.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final entry = profiles[index];
                return _ProfileCard(
                  entry: entry,
                  isActive: entry.id == ctrl.activeProfile?.id,
                  isRefreshing: _refreshingIds.contains(entry.id),
                  canDelete: profiles.length > 1,
                  updatedLabel: dateFmt.format(entry.updatedAt),
                  onActivate: () => ctrl.selectProfile(entry.id),
                  onRefresh: () => _refreshOne(entry),
                  onInspect: () =>
                      _showConfigInspector(editableEntry: entry),
                  onDelete: () => ctrl.deleteProfile(entry.id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 页头操作按钮
// -----------------------------------------------------------------------------

/// 页头操作按钮：与首页一致的圆角 9 描边/主色按钮，带 hover 强调。
class _HeaderActionButton extends StatefulWidget {
  const _HeaderActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  State<_HeaderActionButton> createState() => _HeaderActionButtonState();
}

class _HeaderActionButtonState extends State<_HeaderActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final primary = widget.primary;
    final fg = primary ? Colors.white : mc.inkPrimary;

    final Color bg;
    final Color border;
    if (primary) {
      bg = _hovered ? mc.accentEnd : mc.accent;
      border = Colors.transparent;
    } else {
      bg = _hovered ? mc.surfaceHover : mc.surface;
      border = _hovered ? mc.borderStrong : mc.border;
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: border),
            boxShadow: primary
                ? [
                    BoxShadow(
                      color: mc.accent.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 配置卡片
// -----------------------------------------------------------------------------

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.entry,
    required this.isActive,
    required this.isRefreshing,
    required this.canDelete,
    required this.updatedLabel,
    required this.onActivate,
    required this.onRefresh,
    required this.onInspect,
    required this.onDelete,
  });

  final ProfileEntry entry;
  final bool isActive;
  final bool isRefreshing;
  final bool canDelete;
  final String updatedLabel;
  final VoidCallback onActivate;
  final VoidCallback onRefresh;
  final VoidCallback onInspect;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final quota = entry.quota;

    return MeridianCard(
      highlighted: isActive,
      highlightColor: mc.accent,
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: isActive ? mc.accent : mc.borderStrong,
                  shape: BoxShape.circle,
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: mc.accent.withValues(alpha: 0.5),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: mc.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MeridianPill(
                text: isActive
                    ? '当前启用 · ${entry.kind.label}'
                    : entry.kind.label,
                fg: isActive ? mc.accent : mc.inkSecondary,
                bg: isActive ? mc.accentSoft : mc.surfaceRecessed,
                borderColor: isActive
                    ? mc.accent.withValues(alpha: 0.35)
                    : mc.borderSubtle,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MeridianPill(
                icon: Icons.hub_outlined,
                text: '节点 ${entry.nodes.length}',
              ),
              Text(
                '更新时间: $updatedLabel',
                style: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
              ),
              if (entry.subscriptionUrl.isNotEmpty)
                Text(
                  entry.subscriptionUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
                ),
            ],
          ),
          if (quota != null && quota.totalBytes > 0) ...[
            const SizedBox(height: 10),
            _QuotaBar(quota: quota),
            const SizedBox(height: 7),
            Row(
              children: [
                Flexible(
                  child: Text(
                    '已用 ${formatBytes(quota.usedBytes)} / 总计 ${formatBytes(quota.totalBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeridianTheme.mono(
                      size: 11.5,
                      color: mc.inkSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                MeridianPill(
                  text: '${(quota.usageRatio * 100).toStringAsFixed(0)}%',
                  fg: quota.usageRatio > 0.85 ? mc.warning : mc.accent,
                  bg: quota.usageRatio > 0.85 ? mc.warningSoft : mc.accentSoft,
                  borderColor: (quota.usageRatio > 0.85
                          ? mc.warning
                          : mc.accent)
                      .withValues(alpha: 0.3),
                ),
                const Spacer(),
                if (quota.expireDate != null) ...[
                  Icon(Icons.event_rounded, size: 13, color: mc.inkMuted),
                  const SizedBox(width: 4),
                  Text(
                    '到期 ${DateFormat('yyyy-MM-dd').format(quota.expireDate!)}',
                    style: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 10),
          Divider(height: 1, color: mc.borderSubtle),
          const SizedBox(height: 10),
          Row(
            children: [
              if (!isActive)
                _CardAction(
                  icon: Icons.radio_button_checked_rounded,
                  label: '设为活动配置',
                  onTap: onActivate,
                  tone: mc.accent,
                  filled: true,
                )
              else
                MeridianPill(
                  icon: Icons.check_circle_outline_rounded,
                  text: '已绑定到当前隧道',
                  fg: mc.signalUp,
                  bg: mc.signalUpSoft,
                  borderColor: mc.signalUp.withValues(alpha: 0.3),
                  mono: false,
                ),
              const Spacer(),
              if (entry.kind == ProfileKind.subscription &&
                  entry.subscriptionUrl.isNotEmpty)
                _CardAction(
                  icon: Icons.sync_rounded,
                  label: '同步订阅',
                  onTap: onRefresh,
                  busy: isRefreshing,
                ),
              _CardAction(
                icon: Icons.edit_note_rounded,
                label: 'JSON 编辑',
                onTap: onInspect,
              ),
              if (canDelete)
                _CardAction(
                  icon: Icons.delete_outline_rounded,
                  label: '删除',
                  tooltip: '删除配置',
                  iconOnly: true,
                  onTap: onDelete,
                  tone: mc.danger,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 配额进度条：圆角 7 细轨道，使用率超过 85% 转为警示色。
class _QuotaBar extends StatelessWidget {
  const _QuotaBar({required this.quota});

  final SubscriptionQuota quota;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final over = quota.usageRatio > 0.85;
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: LinearProgressIndicator(
        value: quota.usageRatio,
        minHeight: 6,
        backgroundColor: mc.surfaceRecessed,
        valueColor: AlwaysStoppedAnimation<Color>(
          over ? mc.warning : mc.accent,
        ),
      ),
    );
  }
}

/// 卡片底部文字操作：hover 时底色与描边一同提亮。
class _CardAction extends StatefulWidget {
  const _CardAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tone,
    this.filled = false,
    this.busy = false,
    this.iconOnly = false,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? tone;
  final bool filled;
  final bool busy;
  final bool iconOnly;
  final String? tooltip;

  @override
  State<_CardAction> createState() => _CardActionState();
}

class _CardActionState extends State<_CardAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tint = widget.tone ?? mc.inkSecondary;

    if (widget.busy) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                valueColor: AlwaysStoppedAnimation<Color>(mc.accent),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              widget.label,
              style: TextStyle(fontSize: 13, color: mc.inkMuted),
            ),
          ],
        ),
      );
    }

    final Color bg;
    final Color border;
    if (widget.filled) {
      bg = _hovered ? mc.accentEnd : mc.accent;
      border = Colors.transparent;
    } else {
      bg = _hovered ? mc.surfaceHover : Colors.transparent;
      border = _hovered ? mc.borderStrong : Colors.transparent;
    }

    final button = GestureDetector(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(
          horizontal: widget.iconOnly ? 7 : 9,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              widget.icon,
              size: 15,
              color: widget.filled ? Colors.white : tint,
            ),
            if (!widget.iconOnly) ...[
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: widget.filled ? Colors.white : tint,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.iconOnly
          ? Tooltip(
              message: widget.tooltip ?? widget.label,
              waitDuration: const Duration(milliseconds: 500),
              child: button,
            )
          : button,
    );
  }
}

/// 「折叠预览 / 编辑模式」切换按钮。
class _InspectorModeButton extends StatelessWidget {
  const _InspectorModeButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? mc.accentSoft : mc.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: selected
                  ? mc.accent.withValues(alpha: 0.45)
                  : mc.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: selected ? mc.accent : mc.inkSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? mc.accent : mc.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
