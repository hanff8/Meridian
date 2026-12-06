import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/config/config_synthesizer.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/profile_entry.dart';
import '../../core/models/telemetry_snapshot.dart';
import '../../core/parser/subscription_fetcher.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/json_code_viewer.dart';
import '../widgets/meridian_components.dart';

/// 剪贴板内容类型：决定「从剪贴板识别并填充」落到哪个导入入口。
enum _ClipboardImportKind { none, subscriptionUrl, shareUri }

const _shareUriPrefixes = <String>[
  'vless://',
  'vmess://',
  'trojan://',
  'ss://',
  'hy2://',
  'hysteria2://',
  'tuic://',
];

_ClipboardImportKind _classifyClipboardText(String? text) {
  final trimmed = text?.trim() ?? '';
  if (trimmed.isEmpty) return _ClipboardImportKind.none;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return _ClipboardImportKind.subscriptionUrl;
  }
  for (final prefix in _shareUriPrefixes) {
    if (lower.startsWith(prefix)) return _ClipboardImportKind.shareUri;
  }
  return _ClipboardImportKind.none;
}

class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({
    super.key,
    required this.controller,
    this.onScanQrRequested,
  });

  final AppController controller;

  /// 移动端「扫描二维码导入」的外挂入口。
  ///
  /// 当前版本不引入原生相机插件，默认弹出剪贴板识别引导；宿主以后接入
  /// 扫码能力时可通过该回调替换，不需要改这个页面。
  final VoidCallback? onScanQrRequested;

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

  Future<String?> _readClipboardText() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim();
      return (text == null || text.isEmpty) ? null : text;
    } catch (_) {
      // 部分桌面/测试环境没有剪贴板通道：静默跳过，不影响手动输入。
      return null;
    }
  }

  /// 原始配置视图：原生 JSON 直接展示；纯分享链接订阅则给出节点摘要，
  /// 避免「原始配置」页签在链接型订阅上是空白。
  String _profileRawJson(ProfileEntry entry) {
    if (entry.hasRawJson) return entry.rawSingBoxJson!;
    return const JsonEncoder.withIndent('  ').convert({
      'profile': {
        'id': entry.id,
        'name': entry.name,
        'kind': entry.kind.id,
        'subscriptionUrl': entry.subscriptionUrl,
        'updatedAt': entry.updatedAt.toIso8601String(),
      },
      'nodes': entry.nodes.map((node) => node.toJson()).toList(),
    });
  }

  Future<void> _showAddSubscriptionDialog({String? prefillUrl}) async {
    final urlCtrl = TextEditingController(text: prefillUrl ?? '');
    final nameCtrl = TextEditingController();
    var submitting = false;
    String? errText;

    final clipboardText = prefillUrl == null ? await _readClipboardText() : null;
    final clipboardKind = _classifyClipboardText(clipboardText);
    var clipboardHandled = false;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          final showClipboardHint =
              !clipboardHandled &&
              clipboardText != null &&
              clipboardKind != _ClipboardImportKind.none;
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
                  if (showClipboardHint) ...[
                    const SizedBox(height: 12),
                    _ClipboardHintBanner(
                      kind: clipboardKind,
                      preview: clipboardText,
                      onTap: () {
                        if (clipboardKind ==
                            _ClipboardImportKind.subscriptionUrl) {
                          urlCtrl.text = clipboardText;
                          setModalState(() => clipboardHandled = true);
                        } else {
                          // 分享链接不是 HTTP 订阅：转到「导入链接 / JSON」，
                          // 在那里可以直接解析成节点。
                          Navigator.of(ctx).pop();
                          _showImportContentDialog(initialContent: clipboardText);
                        }
                      },
                    ),
                  ],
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
                    autofocus: prefillUrl == null,
                    decoration: InputDecoration(
                      labelText: '订阅 URL',
                      hintText: 'https://example.com/api/v1/client/subscribe?token=...',
                      suffixIcon: IconButton(
                        tooltip: '粘贴剪贴板',
                        icon: const Icon(Icons.content_paste_rounded, size: 17),
                        onPressed: () async {
                          final text = await _readClipboardText();
                          if (text != null) {
                            urlCtrl.text = text;
                          }
                        },
                      ),
                    ),
                  ),
                  if (AppSettings.isMobileHost) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          final external = widget.onScanQrRequested;
                          if (external != null) {
                            external();
                          } else {
                            _showQrImportGuide();
                          }
                        },
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                        label: const Text('扫描二维码导入'),
                      ),
                    ),
                  ],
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

  /// 移动端扫码导入引导。
  ///
  /// 项目约束不允许引入相机插件，因此这里只负责把「扫出来的链接」通过
  /// 剪贴板接回现有导入流程；宿主接入原生扫码后可直接替换回调。
  Future<void> _showQrImportGuide() async {
    final clipboardText = await _readClipboardText();
    final kind = _classifyClipboardText(clipboardText);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final mc = ctx.mc;
        return AlertDialog(
          title: const Text('扫描二维码导入', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '当前版本不内置相机扫码插件。请用系统相机扫码得到订阅链接或分享链接，'
                  '复制后回到这里即可一键识别。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: mc.inkSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                if (kind != _ClipboardImportKind.none)
                  _ClipboardHintBanner(
                    kind: kind,
                    preview: clipboardText!,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      if (kind == _ClipboardImportKind.subscriptionUrl) {
                        _showAddSubscriptionDialog(prefillUrl: clipboardText);
                      } else {
                        _showImportContentDialog(initialContent: clipboardText);
                      }
                    },
                  )
                else
                  Text(
                    '剪贴板中暂未识别到 http(s) 订阅链接或分享链接。',
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showImportContentDialog({String? initialContent}) async {
    final nameCtrl = TextEditingController();
    final contentCtrl = TextEditingController(text: initialContent ?? '');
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

  Future<void> _showAutoUpdateDialog(ProfileEntry entry) async {
    var enabled = entry.autoUpdateEnabled;
    var hours = const [12, 24, 72].contains(entry.autoUpdateHours)
        ? entry.autoUpdateHours
        : 24;
    var onStartup = entry.updateOnStartup;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          return AlertDialog(
            title: Text(
              '自动更新 · ${entry.name}',
              style: const TextStyle(fontSize: 16),
            ),
            content: SizedBox(
              width: 430,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '到期后应用会静默刷新订阅节点与流量配额，不打断当前连接。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: mc.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('自动更新', style: TextStyle(fontSize: 13)),
                    subtitle: Text(
                      '按固定间隔检查远程订阅',
                      style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                    ),
                    value: enabled,
                    onChanged: (value) => setModalState(() => enabled = value),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '更新间隔',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mc.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final option in const [12, 24, 72])
                        ChoiceChip(
                          label: Text(
                            '$option 小时',
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: hours == option,
                          selectedColor: mc.accentSoft,
                          side: BorderSide(
                            color: hours == option
                                ? mc.accent.withValues(alpha: 0.45)
                                : mc.border,
                          ),
                          onSelected: enabled
                              ? (_) => setModalState(() => hours = option)
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      '应用启动时静默刷新',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      '每次启动后台拉取一次，失败不提示',
                      style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                    ),
                    value: onStartup,
                    onChanged: (value) =>
                        setModalState(() => onStartup = value),
                  ),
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
                  await widget.controller.updateProfileAutoUpdate(
                    entry.id,
                    autoUpdateEnabled: enabled,
                    autoUpdateHours: hours,
                    updateOnStartup: onStartup,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showConfigInspector({ProfileEntry? editableEntry}) async {
    // 原始视图：原生 JSON 原样展示；链接型订阅退化为节点摘要。
    final rawJson = editableEntry != null
        ? _profileRawJson(editableEntry)
        : widget.controller.buildActiveConfigJson();
    // 运行时视图：必须走唯一合成入口，包含客户端注入的 Clash API / DNS /
    // 路由覆写，才是内核真正会加载的内容。
    final compiledJson = editableEntry != null
        ? ConfigSynthesizer.synthesize(
            profile: editableEntry,
            settings: widget.controller.effectiveSettings,
          )
        : rawJson;
    final editorCtrl = JsonSyntaxEditingController(text: rawJson);
    // 只读检视默认进入折叠预览；可编辑的原生 JSON 默认仍是编辑模式。
    var showCompiled = false;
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
                    Clipboard.setData(
                      ClipboardData(
                        text: showCompiled ? compiledJson : editorCtrl.text,
                      ),
                    );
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
                          label: '原始订阅配置',
                          icon: Icons.description_outlined,
                          selected: !showCompiled,
                          onTap: () =>
                              setModalState(() => showCompiled = false),
                        ),
                        _InspectorModeButton(
                          label: '运行时最终生效配置',
                          icon: Icons.bolt_rounded,
                          selected: showCompiled,
                          onTap: () => setModalState(() {
                            showCompiled = true;
                            checkStatus = null;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (!showCompiled)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _InspectorModeButton(
                            label: '折叠预览',
                            icon: Icons.unfold_more_rounded,
                            selected: foldPreview,
                            onTap: () =>
                                setModalState(() => foldPreview = true),
                          ),
                          _InspectorModeButton(
                            label: '编辑模式',
                            icon: Icons.edit_note_rounded,
                            selected: !foldPreview,
                            onTap: () =>
                                setModalState(() => foldPreview = false),
                          ),
                        ],
                      ),
                    const SizedBox(height: 10),
                  ],
                  if (showCompiled)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '由当前设置合成，已注入 Clash API、DNS 与路由覆写；只读。',
                          style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                        ),
                        const SizedBox(height: 6),
                        JsonCodeViewer(
                          json: compiledJson,
                          maxHeight: 420,
                          showCopy: true,
                        ),
                      ],
                    )
                  else if (foldPreview)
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
                      showCompiled ? compiledJson : editorCtrl.text,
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
              if (editableEntry != null && !showCompiled)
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
                  onAutoUpdate: () => _showAutoUpdateDialog(entry),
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
    required this.onAutoUpdate,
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
  final VoidCallback onAutoUpdate;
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
              if (entry.kind == ProfileKind.subscription &&
                  entry.subscriptionUrl.isNotEmpty)
                _AutoUpdateChip(entry: entry, onTap: onAutoUpdate),
              if (entry.subscriptionUrl.isNotEmpty)
                Text(
                  entry.subscriptionUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
                ),
            ],
          ),
          if (quota != null && (quota.hasTotal || quota.expireDate != null)) ...[
            const SizedBox(height: 10),
            if (quota.hasTotal) ...[
              _QuotaBar(quota: quota),
              const SizedBox(height: 7),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (quota.hasTotal)
                  Text(
                    '已用 ${formatBytes(quota.usedBytes)} / 总计 '
                    '${formatBytes(quota.totalBytes)} · 剩余 '
                    '${formatBytes(quota.remainingBytes)}',
                    style: MeridianTheme.mono(
                      size: 11.5,
                      color: mc.inkSecondary,
                    ),
                  ),
                if (quota.hasTotal)
                  MeridianPill(
                    text: '${(quota.usageRatio * 100).toStringAsFixed(0)}%',
                    fg: quota.usageRatio > 0.85 ? mc.warning : mc.accent,
                    bg: quota.usageRatio > 0.85
                        ? mc.warningSoft
                        : mc.accentSoft,
                    borderColor: (quota.usageRatio > 0.85
                            ? mc.warning
                            : mc.accent)
                        .withValues(alpha: 0.3),
                  ),
                if (quota.expireDate != null)
                  _QuotaExpiryLabel(quota: quota),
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

/// 到期状态标签：7 天内即将到期用警示色，已过期用危险色。
class _QuotaExpiryLabel extends StatelessWidget {
  const _QuotaExpiryLabel({required this.quota});

  final SubscriptionQuota quota;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final expired = quota.isExpired;
    final soon = quota.isExpiringSoon;
    final color = expired
        ? mc.danger
        : soon
        ? mc.warning
        : mc.inkMuted;
    final label = expired
        ? '已过期'
        : soon
        ? '即将到期'
        : '到期';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          expired ? Icons.event_busy_rounded : Icons.event_rounded,
          size: 13,
          color: color,
        ),
        const SizedBox(width: 4),
        Text(
          '$label ${DateFormat('yyyy-MM-dd').format(quota.expireDate!)}',
          style: MeridianTheme.mono(
            size: 11.5,
            color: color,
            weight: (expired || soon) ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// 卡片上的自动更新摘要：点击打开策略配置。
class _AutoUpdateChip extends StatefulWidget {
  const _AutoUpdateChip({required this.entry, required this.onTap});

  final ProfileEntry entry;
  final VoidCallback onTap;

  @override
  State<_AutoUpdateChip> createState() => _AutoUpdateChipState();
}

class _AutoUpdateChipState extends State<_AutoUpdateChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.entry.autoUpdateEnabled;
    final startup = widget.entry.updateOnStartup;
    final label = startup
        ? '启动时刷新'
        : enabled
        ? '每 ${widget.entry.autoUpdateHours} 小时'
        : '自动更新关闭';
    final tint = (enabled || startup) ? mc.accent : mc.inkMuted;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: _hovered ? mc.surfaceHover : mc.surfaceRecessed,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _hovered ? mc.borderStrong : mc.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.update_rounded, size: 13, color: tint),
              const SizedBox(width: 4),
              Text(
                '自动更新 · $label',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: tint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 剪贴板识别提示条：一键把检测到的订阅 URL / 分享链接带入导入流程。
class _ClipboardHintBanner extends StatelessWidget {
  const _ClipboardHintBanner({
    required this.kind,
    required this.preview,
    required this.onTap,
  });

  final _ClipboardImportKind kind;
  final String preview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isShare = kind == _ClipboardImportKind.shareUri;
    final compactPreview = preview.replaceAll('\n', ' ').trim();
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: mc.accentSoft,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: mc.accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Icon(
                isShare
                    ? Icons.link_rounded
                    : Icons.content_paste_go_rounded,
                size: 18,
                color: mc.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isShare
                          ? '从剪贴板识别到分享链接 · 一键导入'
                          : '从剪贴板识别并填充',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: mc.accent,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      compactPreview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeridianTheme.mono(
                        size: 11,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward_rounded, size: 16, color: mc.accent),
            ],
          ),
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
