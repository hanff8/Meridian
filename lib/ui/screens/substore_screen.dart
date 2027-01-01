import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/models/app_settings.dart';
import '../../core/substore/substore_service.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/android_substore_webview.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/port_conflict_dialog.dart';

/// Sub-Store 内嵌控制台界面。
///
/// 采用「工作台 / 服务与日志」双视图分离布局：
/// - 「工作台」独占主画布渲染官方 Sub-Store 前端 UI，顶部仅保留单行紧凑控制栏；
/// - 「服务与日志」集中承载启停控制、端口与路径信息以及全高进程日志终端。
class SubStoreScreen extends StatefulWidget {
  const SubStoreScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SubStoreScreen> createState() => _SubStoreScreenState();
}

enum _SubStoreMenuAction { restart, stop, settings, viewLogs, remoteMode, openBrowser }

/// 官方 WebView2 Runtime 下载页。
const webView2DownloadUrl =
    'https://developer.microsoft.com/microsoft-edge/webview2/';

/// 判断 webview_windows 的异常是否因为系统缺少 WebView2 Runtime。
///
/// 插件在 Runtime 缺失时抛出的错误码/文案随版本变化（`WebView2 runtime not
/// found`、`0x80070002` 等），因此按关键字识别；普通渲染错误仍走重试路径。
bool isWebView2RuntimeMissingError(Object error) {
  final buffer = StringBuffer('$error');
  if (error is PlatformException) {
    buffer
      ..write(' ')
      ..write(error.code)
      ..write(' ')
      ..write(error.message ?? '');
  }
  final text = buffer.toString().toLowerCase();
  final mentionsWebView2 = text.contains('webview2') || text.contains('webview 2');
  if (!mentionsWebView2) return false;
  return text.contains('not installed') ||
      text.contains('not found') ||
      text.contains('missing') ||
      text.contains('unavailable') ||
      text.contains('runtime is not') ||
      text.contains('0x8007');
}

class _SubStoreScreenState extends State<SubStoreScreen> {
  SubStoreService get _service => widget.controller.substore;

  late SubStoreStatus _status;
  StreamSubscription<SubStoreStatus>? _statusSub;
  StreamSubscription<List<String>>? _logSub;
  List<String> _logs = const <String>[];

  bool _busy = false;
  int _activeTab = 0; // 0 = 工作台 (WebView), 1 = 服务与日志

  // WebView 状态：仅在 running 且 frontendUrl 可用时创建，避免白屏。
  WebviewController? _webview;
  bool _webviewInitialized = false;
  bool _webviewEnvironmentReady = false;
  bool _webviewMissingRuntime = false;
  String? _webviewError;
  String? _loadedUrl;

  // Android / 移动端远端 Sub-Store WebView 状态。
  final AndroidSubStoreWebViewController _androidWebView =
      AndroidSubStoreWebViewController();
  bool _androidCanGoBack = false;

  final ScrollController _logScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _status = _service.status;
    _logs = _service.logs;
    _statusSub = _service.statusStream.listen((s) {
      if (!mounted) return;
      setState(() => _status = s);
      _syncWebview();
    });
    _logSub = _service.logStream.listen((lines) {
      if (!mounted) return;
      setState(() => _logs = lines);
      if (_activeTab == 1) _scrollLogsToEnd();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncWebview();
      if (Platform.isAndroid && _status == SubStoreStatus.unavailable) {
        unawaited(_service.probeAvailability());
      }
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _logSub?.cancel();
    _logScroll.dispose();
    final wv = _webview;
    _webview = null;
    if (wv != null) {
      wv.dispose();
    }
    super.dispose();
  }

  void _scrollLogsToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScroll.hasClients) {
        _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
      }
    });
  }

  bool get _shouldShowWebview =>
      _status == SubStoreStatus.running && _loadedUrl != null;

  /// 根据当前状态创建或销毁 WebView，避免在未就绪时渲染白屏。
  Future<void> _syncWebview() async {
    if (!mounted || AppSettings.isMobileHost) return;
    final url = _service.frontendUrl;
    if (_status == SubStoreStatus.running) {
      if (_webview == null) {
        await _createWebview(url);
      } else if (_loadedUrl != url) {
        try {
          await _webview!.loadUrl(url);
          if (!mounted) return;
          setState(() => _loadedUrl = url);
        } catch (e) {
          if (!mounted) return;
          setState(() => _webviewError = '$e');
        }
      }
    } else {
      if (_webview != null) {
        final wv = _webview;
        _webview = null;
        setState(() {
          _webviewInitialized = false;
          _webviewMissingRuntime = false;
          _loadedUrl = null;
        });
        try {
          await wv!.dispose();
        } catch (_) {}
      }
    }
  }

  Future<void> _createWebview(String url) async {
    setState(() {
      _webviewError = null;
      _webviewMissingRuntime = false;
    });
    try {
      if (!Platform.isWindows) {
        if (!mounted) return;
        setState(() => _webviewError = '当前平台不支持内嵌 WebView（仅 Windows）');
        return;
      }
      if (!_webviewEnvironmentReady) {
        try {
          await WebviewController.initializeEnvironment();
        } on PlatformException catch (e) {
          // 环境已初始化时会抛异常，忽略即可；但 WebView2 Runtime 缺失必须
          // 走降级引导，不能吞掉。
          if (isWebView2RuntimeMissingError(e)) {
            if (!mounted) return;
            setState(() => _webviewMissingRuntime = true);
            return;
          }
        } catch (e) {
          if (isWebView2RuntimeMissingError(e)) {
            if (!mounted) return;
            setState(() => _webviewMissingRuntime = true);
            return;
          }
        }
        _webviewEnvironmentReady = true;
      }
      // getWebViewVersion 在 Runtime 未安装时返回 null；插件通道不可用时
      // 抛异常，同样视为不可用并给出降级引导。
      String? runtimeVersion;
      try {
        runtimeVersion = await WebviewController.getWebViewVersion();
      } catch (_) {}
      if (runtimeVersion == null) {
        if (!mounted) return;
        setState(() => _webviewMissingRuntime = true);
        return;
      }
      final wv = WebviewController();
      await wv.initialize();
      await wv.setBackgroundColor(Colors.transparent);
      await wv.loadUrl(url);
      if (!mounted) {
        await wv.dispose();
        return;
      }
      setState(() {
        _webview = wv;
        _webviewInitialized = true;
        _loadedUrl = url;
      });
    } catch (e) {
      if (!mounted) return;
      if (isWebView2RuntimeMissingError(e)) {
        setState(() => _webviewMissingRuntime = true);
        return;
      }
      setState(() => _webviewError = '初始化内嵌浏览器失败：$e');
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 启动前探测目标端口；如被占用则弹窗交由用户决定是否终止占用进程。
  /// 返回 `true` 表示端口已就绪可继续启动，`false` 表示取消或失败。
  Future<bool> _ensurePortAvailableBeforeStart() async {
    final occupant = await _service.checkPortConflict();
    if (occupant == null) return true;
    if (!mounted) return false;

    final choice = await showPortConflictDialog(
      context,
      occupant: occupant,
      serviceName: 'Sub-Store',
      allowChangePort: true,
    );
    if (!mounted) return false;

    switch (choice) {
      case PortConflictChoice.cancel:
        return false;
      case PortConflictChoice.changePort:
        unawaited(_openSettings());
        return false;
      case PortConflictChoice.killAndStart:
        final freed = await _service.killPortOccupant(occupant);
        if (!freed && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('无法终止占用端口 ${occupant.port} 的进程（可能需要以管理员权限运行）'),
            ),
          );
        }
        return freed;
    }
  }

  Future<void> _start() => _run(() async {
    final ready = await _ensurePortAvailableBeforeStart();
    if (!ready) return;
    await widget.controller.startSubstore();
  });

  Future<void> _stop() => _run(widget.controller.stopSubstore);

  Future<void> _restart() => _run(() async {
    await widget.controller.stopSubstore();
    final ready = await _ensurePortAvailableBeforeStart();
    if (!ready) return;
    await widget.controller.startSubstore();
  });

  /// 把 Sub-Store 产出的订阅链接一键导入「订阅与配置」。
  ///
  /// 优先读取剪贴板里的 http(s) 链接并预填，用户确认名称后直接调用
  /// [AppController.importSubscriptionUrl]；导入会落盘并通知监听者，
  /// 侧边栏的配置计数徽章随 `profiles.length` 立即刷新。
  Future<void> _showImportToMeridianDialog() async {
    String? clipboardText;
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      clipboardText = clip?.text?.trim();
    } catch (_) {}
    String? clipboardUrl;
    if (clipboardText != null &&
        (clipboardText.startsWith('http://') ||
            clipboardText.startsWith('https://'))) {
      clipboardUrl = clipboardText;
    }

    final urlCtrl = TextEditingController(text: clipboardUrl ?? '');
    final nameCtrl = TextEditingController();
    var submitting = false;
    String? errText;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final mc = ctx.mc;
          return MeridianDialog(
            title: '导入当前订阅链接到 Meridian',
            icon: Icons.playlist_add_rounded,
            maxWidth: 480,
            showCloseButton: !submitting,
            onClose: submitting ? null : () => Navigator.of(ctx).pop(),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '把 Sub-Store 生成的订阅输出链接粘贴到这里，导入后会出现在'
                  '「订阅与配置」，并立即成为活动配置。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: mc.inkSecondary,
                  ),
                ),
                if (clipboardUrl != null) ...[
                  const SizedBox(height: 10),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () {
                        urlCtrl.text = clipboardUrl!;
                        setModalState(() {});
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: mc.accentSoft,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: mc.accent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.content_paste_go_rounded,
                              size: 17,
                              color: mc.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '使用剪贴板中的订阅链接',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: mc.accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '配置名称 (可选)',
                    hintText: '例如：Sub-Store 自动合并',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  autofocus: clipboardUrl == null,
                  decoration: const InputDecoration(
                    labelText: 'Sub-Store 订阅链接',
                    hintText: 'http://127.0.0.1:3001/download/...',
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
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                onPressed: submitting
                    ? null
                    : () async {
                        final url = urlCtrl.text.trim();
                        if (!url.startsWith('http://') &&
                            !url.startsWith('https://')) {
                          setModalState(() => errText = '请输入 http(s) 订阅链接');
                          return;
                        }
                        setModalState(() {
                          submitting = true;
                          errText = null;
                        });
                        try {
                          final entry = await widget.controller
                              .importSubscriptionUrl(
                                url: url,
                                customName: nameCtrl.text,
                              );
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                '已导入「${entry.name}」· 当前共 '
                                '${widget.controller.profiles.length} 个配置',
                              ),
                            ),
                          );
                        } catch (e) {
                          setModalState(() {
                            submitting = false;
                            errText = '$e'.replaceFirst('Exception: ', '');
                          });
                        }
                      },
                icon: submitting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.playlist_add_rounded, size: 17),
                label: const Text('导入到订阅与配置'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openInBrowser() async {
    final url = _service.frontendUrl;
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', <String>['/c', 'start', '', url]);
      } else if (Platform.isMacOS) {
        await Process.start('open', <String>[url]);
      } else {
        await Process.start('xdg-open', <String>[url]);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法打开浏览器：$e')));
    }
  }

  Future<void> _reloadWebview() async {
    final wv = _webview;
    if (wv == null) return;
    try {
      await wv.reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('刷新页面失败：$e')));
    }
  }

  Future<void> _copyLogs() async {
    if (_logs.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _logs.join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制 Sub-Store 进程日志')));
  }

  Future<void> _copyBaseUrl() async {
    await Clipboard.setData(ClipboardData(text: _service.baseUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制 ${_service.baseUrl}')));
  }

  Future<void> _openSettings() async {
    final s = widget.controller.settings;
    final result = await showDialog<_SubStoreSettingsResult>(
      context: context,
      builder: (_) => _SubStoreSettingsDialog(
        nodeBinary: s.substoreNodeBinary,
        port: s.substorePort,
        dataDir: s.substoreDataDir,
        autoStart: s.substoreAutoStart,
      ),
    );
    if (result == null) return;
    await _run(
      () => widget.controller.updateSubstoreSettings(
        nodeBinary: result.nodeBinary,
        port: result.port,
        dataDir: result.dataDir,
        autoStart: result.autoStart,
      ),
    );
  }

  void _switchTab(int index) {
    if (_activeTab == index) return;
    setState(() => _activeTab = index);
    if (index == 1) {
      if (Platform.isAndroid) {
        unawaited(_service.refreshAndroidLogs());
      }
      _scrollLogsToEnd();
    }
  }

  Future<void> _openMobileLocalSettingsDialog() async {
    final s = widget.controller.settings;
    final result = await showDialog<_MobileLocalSettingsResult>(
      context: context,
      builder: (_) => _MobileLocalSettingsDialog(
        port: s.substorePort,
        autoStart: s.substoreAutoStart,
      ),
    );
    if (result == null) return;
    await _run(
      () => widget.controller.updateSubstoreSettings(
        nodeBinary: s.substoreNodeBinary,
        port: result.port,
        dataDir: s.substoreDataDir,
        autoStart: result.autoStart,
      ),
    );
  }

  Future<void> _openRemoteSettingsDialog() async {
    final s = widget.controller.settings;
    final result = await showDialog<_RemoteSubStoreResult>(
      context: context,
      builder: (_) => _RemoteSubStoreSettingsDialog(
        initialUrl: s.substoreRemoteUrl,
        useOfficialUi: s.substoreRemoteUseOfficialUi,
      ),
    );
    if (result == null) return;
    await widget.controller.updateSubstoreRemoteSettings(
      remoteUrl: result.url,
      useOfficialUi: result.useOfficialUi,
    );
    if (mounted) setState(() {});
  }

  Future<void> _openRemoteInExternalBrowser(String url) async {
    if (url.trim().isEmpty) return;
    final ok = await widget.controller.mobileEngine.openExternalUrl(url);
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法拉起外部浏览器，已复制地址到剪贴板')),
      );
    }
  }

  String _remoteHostLabel(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  Widget _buildMobileView(MeridianColors mc) {
    final s = widget.controller.settings;
    final resolvedRemote = s.resolvedSubStoreRemoteUrl;
    if (resolvedRemote.isNotEmpty) {
      return _buildMobileRemoteView(mc, resolvedRemote);
    }
    return _buildMobileLocalView(mc);
  }

  Widget _buildMobileLocalView(MeridianColors mc) {
    final running = _status == SubStoreStatus.running;
    final starting = _status == SubStoreStatus.starting;
    final hasIssue =
        _status == SubStoreStatus.unhealthy ||
        _status == SubStoreStatus.unavailable;

    return Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: 'Sub-Store',
            badge: _StatusBadge(
              status: _status,
              port: running ? _service.port : null,
              onTap: () => _switchTab(1),
            ),
            actions: [
              _ViewTabSwitcher(
                selectedIndex: _activeTab,
                showLogAlertDot: hasIssue,
                onSelect: _switchTab,
              ),
              if (running && _activeTab == 0 && _androidCanGoBack)
                _CompactIconAction(
                  icon: Icons.arrow_back_rounded,
                  tooltip: '后退',
                  onPressed: () => _androidWebView.goBack(),
                ),
              if (running && _activeTab == 0)
                _CompactIconAction(
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新页面',
                  onPressed: () => _androidWebView.reload(),
                ),
              _CompactIconAction(
                icon: Icons.playlist_add_rounded,
                tooltip: '导入当前订阅链接到 Meridian',
                onPressed: _showImportToMeridianDialog,
              ),
              PopupMenuButton<_SubStoreMenuAction>(
                tooltip: '服务操作',
                onSelected: (action) {
                  switch (action) {
                    case _SubStoreMenuAction.restart:
                      _restart();
                    case _SubStoreMenuAction.stop:
                      _stop();
                    case _SubStoreMenuAction.settings:
                      _openMobileLocalSettingsDialog();
                    case _SubStoreMenuAction.viewLogs:
                      _switchTab(1);
                    case _SubStoreMenuAction.remoteMode:
                      _openRemoteSettingsDialog();
                    case _SubStoreMenuAction.openBrowser:
                      _openRemoteInExternalBrowser(_service.frontendUrl);
                  }
                },
                itemBuilder: (context) => [
                  if (running) ...[
                    PopupMenuItem(
                      value: _SubStoreMenuAction.restart,
                      enabled: !_busy,
                      child: const Row(
                        children: [
                          Icon(Icons.restart_alt_rounded, size: 16),
                          SizedBox(width: 8),
                          Text('重启本地后端', style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: _SubStoreMenuAction.stop,
                      enabled: !_busy,
                      child: Row(
                        children: [
                          Icon(
                            Icons.stop_circle_rounded,
                            size: 16,
                            color: mc.danger,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '停止本地后端',
                            style: TextStyle(fontSize: 13, color: mc.danger),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: _SubStoreMenuAction.openBrowser,
                      child: Row(
                        children: [
                          Icon(Icons.open_in_new_rounded, size: 16),
                          SizedBox(width: 8),
                          Text('外部浏览器打开', style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                  ],
                  const PopupMenuItem(
                    value: _SubStoreMenuAction.settings,
                    child: Row(
                      children: [
                        Icon(Icons.tune_rounded, size: 16),
                        SizedBox(width: 8),
                        Text('端口与启动设置', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: _SubStoreMenuAction.remoteMode,
                    child: Row(
                      children: [
                        Icon(Icons.cloud_rounded, size: 16),
                        SizedBox(width: 8),
                        Text('改连远端 Sub-Store', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: _SubStoreMenuAction.viewLogs,
                    child: Row(
                      children: [
                        Icon(Icons.terminal_rounded, size: 16),
                        SizedBox(width: 8),
                        Text('查看运行日志', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                ],
                child: const _MenuTriggerBox(icon: Icons.more_horiz_rounded),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _activeTab == 0
                ? (running
                      ? AndroidSubStoreWebView(
                          url: _service.frontendUrl,
                          controller: _androidWebView,
                          onCanGoBackChanged: (canGoBack) {
                            if (mounted && _androidCanGoBack != canGoBack) {
                              setState(() => _androidCanGoBack = canGoBack);
                            }
                          },
                        )
                      : _MobileLocalLaunchCard(
                          status: _status,
                          busy: _busy || starting,
                          port: _service.port,
                          lastError: _service.lastError,
                          onStart: _start,
                          onOpenLogs: () => _switchTab(1),
                          onSwitchRemote: _openRemoteSettingsDialog,
                        ))
                : _buildMobileServiceAndLogsView(mc),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileServiceAndLogsView(MeridianColors mc) {
    final running = _status == SubStoreStatus.running;
    final starting = _status == SubStoreStatus.starting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.dns_rounded, size: 18, color: mc.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '本地内置 Node.js 后端 · 127.0.0.1:${_service.port}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              if (_service.lastError.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _service.lastError,
                  style: TextStyle(fontSize: 12, color: mc.danger),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!running)
                    FilledButton.icon(
                      onPressed: (_busy || starting) ? null : _start,
                      icon: starting
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 16),
                      label: Text(starting ? '启动中...' : '启动服务'),
                    )
                  else ...[
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _restart,
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('重启'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _stop,
                      icon: Icon(
                        Icons.stop_circle_rounded,
                        size: 16,
                        color: mc.danger,
                      ),
                      label: Text('停止', style: TextStyle(color: mc.danger)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyBaseUrl,
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('复制地址'),
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: _openMobileLocalSettingsDialog,
                    icon: const Icon(Icons.tune_rounded, size: 15),
                    label: const Text('端口设置'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openRemoteSettingsDialog,
                    icon: const Icon(Icons.cloud_rounded, size: 15),
                    label: const Text('远端模式'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: MeridianCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '运行日志 (${_logs.length})',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '刷新日志',
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(_service.refreshAndroidLogs()),
                    ),
                    IconButton(
                      tooltip: '复制日志',
                      icon: const Icon(Icons.copy_all_rounded, size: 17),
                      visualDensity: VisualDensity.compact,
                      onPressed: _logs.isEmpty ? null : _copyLogs,
                    ),
                  ],
                ),
                const Divider(height: 12),
                Expanded(
                  child: _logs.isEmpty
                      ? Center(
                          child: Text(
                            '暂无运行日志，启动本地 Sub-Store 后将在此显示输出。',
                            style: TextStyle(fontSize: 12, color: mc.inkMuted),
                          ),
                        )
                      : ListView.builder(
                          controller: _logScroll,
                          itemCount: _logs.length,
                          itemBuilder: (_, i) => SelectableText(
                            _logs[i],
                            style: MeridianTheme.mono(
                              size: 11,
                              color: _logs[i].startsWith('[err]')
                                  ? mc.danger
                                  : mc.inkSecondary,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileRemoteView(MeridianColors mc, String resolvedUrl) {
    final s = widget.controller.settings;

    return Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: 'Sub-Store',
            badge: MeridianPill(
              text: '远端 · ${_remoteHostLabel(s.substoreRemoteUrl)}',
              fg: mc.signalUp,
              bg: mc.signalUpSoft,
              dotColor: mc.signalUp,
            ),
            actions: [
              if (_androidCanGoBack)
                _CompactIconAction(
                  icon: Icons.arrow_back_rounded,
                  tooltip: '后退',
                  onPressed: () => _androidWebView.goBack(),
                ),
              _CompactIconAction(
                icon: Icons.refresh_rounded,
                tooltip: '刷新页面',
                onPressed: () => _androidWebView.reload(),
              ),
              _CompactIconAction(
                icon: Icons.playlist_add_rounded,
                tooltip: '导入当前订阅链接到 Meridian',
                onPressed: _showImportToMeridianDialog,
              ),
              _CompactIconAction(
                icon: Icons.open_in_new_rounded,
                tooltip: '外部浏览器打开',
                onPressed: () => _openRemoteInExternalBrowser(resolvedUrl),
              ),
              _CompactIconAction(
                icon: Icons.tune_rounded,
                tooltip: '远端地址 / 切回本地后端',
                onPressed: _openRemoteSettingsDialog,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: AndroidSubStoreWebView(
              url: resolvedUrl,
              controller: _androidWebView,
              onCanGoBackChanged: (canGoBack) {
                if (mounted && _androidCanGoBack != canGoBack) {
                  setState(() => _androidCanGoBack = canGoBack);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    if (AppSettings.isMobileHost) {
      return _buildMobileView(mc);
    }
    return Padding(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTopBar(mc),
          const SizedBox(height: 12),
          Expanded(
            child: _activeTab == 0
                ? _buildMainPanel(mc)
                : _buildServiceAndLogsView(mc),
          ),
        ],
      ),
    );
  }

  /// 单行紧凑工具条：页面标题 + 运行状态胶囊 + 视图切换 + 服务控制按钮。
  Widget _buildTopBar(MeridianColors mc) {
    final running = _status == SubStoreStatus.running;
    final starting = _status == SubStoreStatus.starting;
    final hasIssue =
        _status == SubStoreStatus.unhealthy ||
        _status == SubStoreStatus.unavailable;

    return MeridianPageHeader(
      title: 'Sub-Store',
      badge: _StatusBadge(
        status: _status,
        port: running ? _service.port : null,
        onTap: () => _switchTab(1),
      ),
      actions: <Widget>[
        _ViewTabSwitcher(
          selectedIndex: _activeTab,
          showLogAlertDot: hasIssue,
          onSelect: _switchTab,
        ),
        _CompactIconAction(
          icon: Icons.playlist_add_rounded,
          tooltip: '导入当前订阅链接到 Meridian',
          onPressed: _showImportToMeridianDialog,
        ),
        if (running) ...[
          if (_activeTab == 0)
            _CompactIconAction(
              icon: Icons.refresh_rounded,
              tooltip: '刷新页面',
              onPressed: (_shouldShowWebview && _webview != null)
                  ? _reloadWebview
                  : null,
            ),
          if (Platform.isWindows)
            _CompactIconAction(
              icon: Icons.open_in_new_rounded,
              tooltip: '在浏览器打开',
              onPressed: _openInBrowser,
            )
          else if (!AppSettings.isMobileHost)
            // 非 Windows 桌面没有内嵌面板，外部浏览器就是主操作。
            _ToolButton(
              label: '在外部浏览器打开',
              icon: Icons.open_in_new_rounded,
              filled: true,
              onPressed: _openInBrowser,
            ),
          PopupMenuButton<_SubStoreMenuAction>(
            tooltip: '服务操作',
            onSelected: (action) {
              switch (action) {
                case _SubStoreMenuAction.restart:
                  _restart();
                case _SubStoreMenuAction.stop:
                  _stop();
                case _SubStoreMenuAction.settings:
                  _openSettings();
                case _SubStoreMenuAction.viewLogs:
                  _switchTab(1);
                case _SubStoreMenuAction.remoteMode:
                case _SubStoreMenuAction.openBrowser:
                  break;
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _SubStoreMenuAction.restart,
                enabled: !_busy,
                child: const Row(
                  children: [
                    Icon(Icons.restart_alt_rounded, size: 16),
                    SizedBox(width: 8),
                    Text('重启服务', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _SubStoreMenuAction.stop,
                enabled: !_busy,
                child: Row(
                  children: [
                    Icon(
                      Icons.stop_circle_rounded,
                      size: 16,
                      color: mc.danger,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '停止服务',
                      style: TextStyle(fontSize: 13, color: mc.danger),
                    ),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: _SubStoreMenuAction.settings,
                child: Row(
                  children: [
                    Icon(Icons.settings_rounded, size: 16),
                    SizedBox(width: 8),
                    Text('服务设置', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: _SubStoreMenuAction.viewLogs,
                child: Row(
                  children: [
                    Icon(Icons.terminal_rounded, size: 16),
                    SizedBox(width: 8),
                    Text('查看运行日志', style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ],
            child: const _MenuTriggerBox(icon: Icons.more_horiz_rounded),
          ),
        ] else if (_activeTab != 0) ...[
          _ToolButton(
            label: starting ? '启动中...' : '启动服务',
            icon: Icons.play_arrow_rounded,
            filled: true,
            onPressed: (_busy || starting) ? null : _start,
          ),
          _CompactIconAction(
            icon: Icons.settings_rounded,
            tooltip: '服务设置',
            onPressed: _openSettings,
          ),
        ],
      ],
    );
  }

  /// Tab 0：全画布 Sub-Store 前端界面。
  Widget _buildMainPanel(MeridianColors mc) {
    if (_status == SubStoreStatus.unavailable ||
        _status == SubStoreStatus.stopped) {
      return _buildEmptyState(mc);
    }
    if (_status == SubStoreStatus.starting) {
      return MeridianCard(
        radius: 12,
        padding: EdgeInsets.zero,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(height: 14),
              Text(
                '正在启动 Sub-Store 服务…',
                style: TextStyle(fontSize: 13, color: mc.inkSecondary),
              ),
            ],
          ),
        ),
      );
    }
    if (_status == SubStoreStatus.unhealthy) {
      return MeridianCard(
        radius: 12,
        padding: EdgeInsets.zero,
        child: MeridianEmptyState(
          icon: Icons.warning_amber_rounded,
          tone: mc.warning,
          title: '服务已启动但健康检查失败',
          subtitle: '可切换到「服务与日志」排查进程输出，或尝试重启服务',
          action: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _ToolButton(
                label: '重启服务',
                icon: Icons.refresh_rounded,
                filled: true,
                onPressed: _busy ? null : _restart,
              ),
              _ToolButton(
                label: '查看日志',
                icon: Icons.terminal_rounded,
                onPressed: () => _switchTab(1),
              ),
            ],
          ),
        ),
      );
    }
    // 内嵌 WebView 只有 Windows 支持。macOS / Linux 把「在外部浏览器打开」
    // 作为主操作；移动端没有可用的外部浏览器，保持不展示入口。
    if (!Platform.isWindows) {
      if (AppSettings.isMobileHost) {
        return MeridianCard(
          radius: 12,
          padding: EdgeInsets.zero,
          child: MeridianEmptyState(
            icon: Icons.desktop_windows_rounded,
            title: 'Sub-Store 面板需要桌面浏览器',
            subtitle:
                '移动端不提供内嵌 WebView。请在同一局域网的电脑上访问 '
                '${_service.frontendUrl} 管理订阅。',
          ),
        );
      }
      final url = _service.frontendUrl;
      return MeridianCard(
        radius: 12,
        padding: EdgeInsets.zero,
        child: MeridianEmptyState(
          icon: Icons.open_in_new_rounded,
          tone: mc.accent,
          title: 'Sub-Store 已在本地运行',
          subtitle:
              '当前桌面平台不提供内嵌 WebView。点击下方按钮，'
              '用系统默认浏览器打开管理面板。\n$url',
          action: _ToolButton(
            label: '在外部浏览器打开',
            icon: Icons.open_in_new_rounded,
            filled: true,
            onPressed: _openInBrowser,
          ),
        ),
      );
    }
    return _buildWebviewPanel(mc);
  }

  Widget _buildWebviewPanel(MeridianColors mc) {
    Widget child;
    if (_webviewMissingRuntime) {
      child = WebView2FallbackCard(
        workspaceUrl: _service.frontendUrl,
        onOpenInBrowser: _openInBrowser,
        onRetry: () {
          setState(() {
            _webviewMissingRuntime = false;
            _webviewError = null;
            _webview = null;
            _webviewInitialized = false;
            _loadedUrl = null;
          });
          _syncWebview();
        },
      );
    } else if (_webviewError != null) {
      child = MeridianEmptyState(
        icon: Icons.error_outline_rounded,
        tone: mc.danger,
        title: '无法加载内嵌页面',
        subtitle: _webviewError!,
        action: Wrap(
          spacing: 10,
          children: [
            _ToolButton(
              label: '重试',
              icon: Icons.refresh_rounded,
              filled: true,
              onPressed: () {
                setState(() {
                  _webview = null;
                  _webviewInitialized = false;
                  _loadedUrl = null;
                });
                _syncWebview();
              },
            ),
            _ToolButton(
              label: '在浏览器打开',
              icon: Icons.open_in_new_rounded,
              onPressed: _openInBrowser,
            ),
          ],
        ),
      );
    } else if (_webview != null && _webviewInitialized && _shouldShowWebview) {
      child = Webview(_webview!);
    } else {
      child = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
            const SizedBox(height: 12),
            Text(
              '正在加载 Sub-Store 界面…',
              style: TextStyle(fontSize: 13, color: mc.inkSecondary),
            ),
          ],
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.border),
        boxShadow: MeridianTheme.cardShadowFor(mc),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(11), child: child),
    );
  }

  Widget _buildEmptyState(MeridianColors mc) {
    final unavailable = _status == SubStoreStatus.unavailable;
    final tone = unavailable ? mc.danger : mc.accent;
    final icon = unavailable
        ? Icons.report_gmailerrorred_rounded
        : Icons.dns_rounded;
    final title = unavailable ? 'Sub-Store 运行时不可用' : 'Sub-Store 尚未运行';
    final subtitle = unavailable
        ? '未找到 Node 运行时或脚本。请打开「设置」指定 Node 可执行文件路径，或检查随包 substore 目录。'
        : '启动本地 Sub-Store 服务后，将在此全屏加载官方订阅管理面板。';
    return MeridianCard(
      radius: 12,
      padding: EdgeInsets.zero,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tone.withValues(alpha: 0.12),
                  ),
                  child: Icon(icon, size: 28, color: tone),
                ),
                const SizedBox(height: 12),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: mc.inkMuted,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    _ToolButton(
                      label: '启动服务',
                      icon: Icons.play_arrow_rounded,
                      filled: true,
                      onPressed: _busy ? null : _start,
                    ),
                    _ToolButton(
                      label: '服务设置',
                      icon: Icons.settings_rounded,
                      onPressed: _openSettings,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Tab 1：独立的服务控制与全高进程日志页。
  Widget _buildServiceAndLogsView(MeridianColors mc) {
    final running = _status == SubStoreStatus.running;
    final starting = _status == SubStoreStatus.starting;
    final s = widget.controller.settings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeridianCard(
          radius: 12,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianSectionHeader(
                icon: Icons.dns_rounded,
                iconColor: running ? mc.signalUp : mc.accent,
                title: '本地托管服务',
                badge: _StatusBadge(status: _status),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _InfoPill(label: '端口', value: '${_service.port}', mc: mc),
                  _CopyableInfoPill(
                    label: '本地地址',
                    value: _service.baseUrl,
                    mono: true,
                    onTap: _copyBaseUrl,
                  ),
                  _InfoPill(
                    label: 'Node 运行时',
                    value: s.substoreNodeBinary.isEmpty
                        ? '自动探测（随包优先）'
                        : s.substoreNodeBinary,
                    mc: mc,
                  ),
                  _InfoPill(
                    label: '数据目录',
                    value: s.substoreDataDir.isEmpty
                        ? '默认应用数据目录'
                        : s.substoreDataDir,
                    mc: mc,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: mc.borderSubtle),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ToolButton(
                    label: '启动',
                    icon: Icons.play_arrow_rounded,
                    filled: !running && !starting,
                    onPressed: (_busy || running || starting) ? null : _start,
                  ),
                  _ToolButton(
                    label: '停止',
                    icon: Icons.stop_rounded,
                    onPressed: (_busy || !running) ? null : _stop,
                  ),
                  _ToolButton(
                    label: '重启',
                    icon: Icons.refresh_rounded,
                    onPressed: (_busy || starting) ? null : _restart,
                  ),
                  _ToolButton(
                    label: '在浏览器打开',
                    icon: Icons.open_in_new_rounded,
                    onPressed: running ? _openInBrowser : null,
                  ),
                  _ToolButton(
                    label: '参数设置',
                    icon: Icons.settings_rounded,
                    onPressed: _openSettings,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(child: _buildLogConsole(mc)),
      ],
    );
  }

  Widget _buildLogConsole(MeridianColors mc) {
    return MeridianCard(
      radius: 12,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
            child: Row(
              children: [
                Icon(Icons.terminal_rounded, size: 15, color: mc.inkSecondary),
                const SizedBox(width: 8),
                Text(
                  '进程日志',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                MeridianPill(text: '${_logs.length} 行'),
                const Spacer(),
                TextButton.icon(
                  onPressed: _logs.isEmpty ? null : _copyLogs,
                  icon: const Icon(Icons.copy_rounded, size: 14),
                  label: const Text('复制日志', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: _logs.isEmpty ? null : _scrollLogsToEnd,
                  icon: const Icon(
                    Icons.vertical_align_bottom_rounded,
                    size: 15,
                  ),
                  label: const Text('底部', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: mc.border),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(11),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: _logs.isEmpty
                  ? const MeridianEmptyState(
                      icon: Icons.terminal_rounded,
                      title: '暂无进程日志输出',
                      subtitle: '启动 Sub-Store 后将实时记录 stdout / stderr 输出',
                    )
                  : ListView.builder(
                      controller: _logScroll,
                      itemCount: _logs.length,
                      padding: EdgeInsets.zero,
                      itemBuilder: (context, index) {
                        final line = _logs[index];
                        final isErr = line.startsWith('[err]');
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: index.isOdd
                                ? mc.surface.withValues(alpha: 0.35)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: SelectableText(
                            line,
                            style: MeridianTheme.mono(
                              size: 11.5,
                              color: isErr ? mc.danger : mc.inkSecondary,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewTabSwitcher extends StatelessWidget {
  const _ViewTabSwitcher({
    required this.selectedIndex,
    required this.showLogAlertDot,
    required this.onSelect,
  });

  final int selectedIndex;
  final bool showLogAlertDot;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _TabPill(
            icon: Icons.web_rounded,
            label: '工作台',
            selected: selectedIndex == 0,
            onTap: () => onSelect(0),
          ),
          const SizedBox(width: 3),
          _TabPill(
            icon: Icons.terminal_rounded,
            label: '服务与日志',
            selected: selectedIndex == 1,
            alertDot: showLogAlertDot,
            onTap: () => onSelect(1),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatefulWidget {
  const _TabPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.alertDot = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool alertDot;
  final VoidCallback onTap;

  @override
  State<_TabPill> createState() => _TabPillState();
}

class _TabPillState extends State<_TabPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? mc.surface
                : (_hovered ? mc.surfaceHover : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected ? mc.border : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 14,
                color: selected ? mc.accent : mc.inkSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? mc.inkPrimary : mc.inkSecondary,
                ),
              ),
              if (widget.alertDot) ...[
                const SizedBox(width: 5),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: mc.warning,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// WebView2 Runtime 缺失时的降级引导卡片。
///
/// 公开类型便于在 widget 测试里直接渲染，验证下载指引、复制按钮与
/// 「使用系统默认浏览器打开工作台」入口。
class WebView2FallbackCard extends StatelessWidget {
  const WebView2FallbackCard({
    super.key,
    required this.workspaceUrl,
    this.onOpenInBrowser,
    this.onRetry,
  });

  final String workspaceUrl;
  final VoidCallback? onOpenInBrowser;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: EdgeInsets.zero,
      child: MeridianEmptyState(
        icon: Icons.web_asset_off_rounded,
        tone: mc.warning,
        title: '缺少 Microsoft Edge WebView2 Runtime',
        subtitle:
            '内嵌工作台依赖 Microsoft Edge WebView2 Runtime。系统未安装或初始化'
            '失败时，内嵌面板无法显示。\n当前本地工作台地址：$workspaceUrl',
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: mc.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: SelectableText(
                      webView2DownloadUrl,
                      maxLines: 1,
                      style: MeridianTheme.mono(
                        size: 11.5,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '复制 WebView2 下载地址',
                    visualDensity: VisualDensity.compact,
                    iconSize: 15,
                    color: mc.accent,
                    onPressed: () {
                      Clipboard.setData(
                        const ClipboardData(text: webView2DownloadUrl),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制 WebView2 官方下载地址')),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _ToolButton(
                  label: '使用系统默认浏览器打开工作台',
                  icon: Icons.open_in_new_rounded,
                  filled: true,
                  onPressed: onOpenInBrowser,
                ),
                if (onRetry != null)
                  _ToolButton(
                    label: '重新检测',
                    icon: Icons.refresh_rounded,
                    onPressed: onRetry,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactIconAction extends StatefulWidget {
  const _CompactIconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  State<_CompactIconAction> createState() => _CompactIconActionState();
}

class _CompactIconActionState extends State<_CompactIconAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.onPressed != null;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _hovered && enabled ? mc.surfaceHover : mc.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _hovered && enabled ? mc.borderStrong : mc.border,
                ),
              ),
              child: Icon(
                widget.icon,
                size: 16,
                color: enabled
                    ? (_hovered ? mc.inkPrimary : mc.inkSecondary)
                    : mc.inkMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatefulWidget {
  const _StatusBadge({required this.status, this.port, this.onTap});

  final SubStoreStatus status;
  final int? port;
  final VoidCallback? onTap;

  @override
  State<_StatusBadge> createState() => _StatusBadgeState();
}

class _StatusBadgeState extends State<_StatusBadge> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final (Color fg, Color bg, String label) = switch (widget.status) {
      SubStoreStatus.running => (mc.signalUp, mc.signalUpSoft, '运行中'),
      SubStoreStatus.starting => (mc.warning, mc.warningSoft, '启动中'),
      SubStoreStatus.unhealthy => (mc.warning, mc.warningSoft, '异常'),
      SubStoreStatus.stopped => (mc.inkMuted, mc.surfaceRecessed, '已停止'),
      SubStoreStatus.unavailable => (mc.danger, mc.dangerSoft, '不可用'),
    };
    final interactive = widget.onTap != null;
    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: fg.withValues(alpha: _hovered && interactive ? 0.6 : 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            widget.port != null ? '$label · :${widget.port}' : label,
            style: MeridianTheme.mono(
              size: 11,
              weight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
    if (!interactive) return content;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(onTap: widget.onTap, child: content),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({
    required this.label,
    required this.value,
    required this.mc,
    this.mono = false,
    this.trailingIcon,
    this.hovered = false,
  });

  final String label;
  final String value;
  final MeridianColors mc;
  final bool mono;
  final IconData? trailingIcon;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: hovered ? mc.surfaceHover : mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: hovered ? mc.borderStrong : mc.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: mc.inkMuted)),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mono
                  ? MeridianTheme.mono(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: mc.inkPrimary,
                    )
                  : MeridianTheme.tabular(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: mc.inkPrimary,
                    ),
            ),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: 6),
            Icon(
              trailingIcon,
              size: 12.5,
              color: hovered ? mc.accent : mc.inkMuted,
            ),
          ],
        ],
      ),
    );
  }
}

/// 可点击的信息胶囊：保持与 [_InfoPill] 一致的外观并补齐 hover 反馈。
class _CopyableInfoPill extends StatefulWidget {
  const _CopyableInfoPill({
    required this.label,
    required this.value,
    required this.onTap,
    this.mono = false,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final bool mono;

  @override
  State<_CopyableInfoPill> createState() => _CopyableInfoPillState();
}

class _CopyableInfoPillState extends State<_CopyableInfoPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '复制本地地址',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: _InfoPill(
            label: widget.label,
            value: widget.value,
            mc: context.mc,
            mono: widget.mono,
            trailingIcon: Icons.copy_rounded,
            hovered: _hovered,
          ),
        ),
      ),
    );
  }
}

/// 「更多操作」触发按钮外观：与 [_CompactIconAction] 保持一致的 30×30 方盒。
class _MenuTriggerBox extends StatefulWidget {
  const _MenuTriggerBox({required this.icon});

  final IconData icon;

  @override
  State<_MenuTriggerBox> createState() => _MenuTriggerBoxState();
}

class _MenuTriggerBoxState extends State<_MenuTriggerBox> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _hovered ? mc.surfaceHover : mc.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _hovered ? mc.borderStrong : mc.border),
        ),
        child: Icon(
          widget.icon,
          size: 17,
          color: _hovered ? mc.inkPrimary : mc.inkSecondary,
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final style = ButtonStyle(
      animationDuration: const Duration(milliseconds: 150),
      mouseCursor: WidgetStateProperty.resolveWith<MouseCursor>((states) {
        if (states.contains(WidgetState.disabled)) {
          return SystemMouseCursors.basic;
        }
        return SystemMouseCursors.click;
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: mc.accent, width: 1.4);
        }
        if (states.contains(WidgetState.disabled)) {
          return BorderSide(color: mc.border);
        }
        return BorderSide(
          color: filled ? mc.accent.withValues(alpha: 0) : mc.border,
          width: 1,
        );
      }),
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return mc.surfaceRecessed;
        if (states.contains(WidgetState.hovered) && !filled) {
          return mc.surfaceHover;
        }
        return filled ? mc.accent : mc.surface;
      }),
      foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return mc.inkMuted;
        if (filled) return onPrimary;
        return mc.inkPrimary;
      }),
      overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return mc.accentSoft;
        }
        return null;
      }),
      textStyle: WidgetStateProperty.all<TextStyle?>(
        const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
        const EdgeInsets.symmetric(horizontal: 13),
      ),
      minimumSize: WidgetStateProperty.all<Size>(const Size(0, 30)),
      shape: WidgetStateProperty.all<OutlinedBorder>(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      elevation: WidgetStateProperty.all<double>(0),
    );
    final iconWidget = Icon(
      icon,
      size: 15,
      color: onPressed == null
          ? mc.inkMuted
          : (filled ? onPrimary : mc.inkSecondary),
    );
    return filled
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: Text(label),
            style: style,
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: Text(label),
            style: style,
          );
  }
}

/// 设置对话框里的开关行：标题 + 说明在左，开关贴右缘。
class _SettingToggleRow extends StatelessWidget {
  const _SettingToggleRow({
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
                  fontSize: 12,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Switch(
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 设置对话框返回的结果。
class _SubStoreSettingsResult {
  const _SubStoreSettingsResult({
    required this.nodeBinary,
    required this.port,
    required this.dataDir,
    required this.autoStart,
  });

  final String nodeBinary;
  final int port;
  final String dataDir;
  final bool autoStart;
}

/// Sub-Store 设置对话框：指定 Node 运行时路径、服务端口与数据目录。
class _SubStoreSettingsDialog extends StatefulWidget {
  const _SubStoreSettingsDialog({
    required this.nodeBinary,
    required this.port,
    required this.dataDir,
    required this.autoStart,
  });

  final String nodeBinary;
  final int port;
  final String dataDir;
  final bool autoStart;

  @override
  State<_SubStoreSettingsDialog> createState() =>
      _SubStoreSettingsDialogState();
}

class _SubStoreSettingsDialogState extends State<_SubStoreSettingsDialog> {
  late final TextEditingController _nodeCtrl = TextEditingController(
    text: widget.nodeBinary,
  );
  late final TextEditingController _portCtrl = TextEditingController(
    text: widget.port.toString(),
  );
  late final TextEditingController _dataCtrl = TextEditingController(
    text: widget.dataDir,
  );
  late bool _autoStart = widget.autoStart;
  String? _error;

  @override
  void dispose() {
    _nodeCtrl.dispose();
    _portCtrl.dispose();
    _dataCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final portText = _portCtrl.text.trim();
    final port = int.tryParse(portText);
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = '端口必须是 1-65535 之间的整数');
      return;
    }
    Navigator.of(context).pop(
      _SubStoreSettingsResult(
        nodeBinary: _nodeCtrl.text.trim(),
        port: port,
        dataDir: _dataCtrl.text.trim(),
        autoStart: _autoStart,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: 'Sub-Store 设置',
      icon: Icons.tune_rounded,
      maxWidth: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '留空则自动在包内 substore 目录与系统 PATH 中探测。',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Node 可执行文件路径',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nodeCtrl,
            style: MeridianTheme.mono(size: 12),
            decoration: const InputDecoration(
              hintText: '例如 C:/Program Files/nodejs/node.exe',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '服务端口',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _portCtrl,
            keyboardType: TextInputType.number,
            style: MeridianTheme.mono(size: 12),
            decoration: const InputDecoration(
              hintText: '3001',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '数据目录',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _dataCtrl,
            style: MeridianTheme.mono(size: 12),
            decoration: const InputDecoration(
              hintText: '留空使用默认，例如 D:/Meridian/substore-data',
            ),
          ),
          const SizedBox(height: 12),
          _SettingToggleRow(
            title: '开机自动启动',
            subtitle: '启动 Meridian 时自动拉起 Sub-Store 服务',
            value: _autoStart,
            onChanged: (v) => setState(() => _autoStart = v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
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
          child: const Text('保存并应用'),
        ),
      ],
    );
  }
}

class _MobileLocalSettingsResult {
  const _MobileLocalSettingsResult({
    required this.port,
    required this.autoStart,
  });

  final int port;
  final bool autoStart;
}

class _MobileLocalSettingsDialog extends StatefulWidget {
  const _MobileLocalSettingsDialog({
    required this.port,
    required this.autoStart,
  });

  final int port;
  final bool autoStart;

  @override
  State<_MobileLocalSettingsDialog> createState() =>
      _MobileLocalSettingsDialogState();
}

class _MobileLocalSettingsDialogState extends State<_MobileLocalSettingsDialog> {
  late final TextEditingController _portCtrl = TextEditingController(
    text: widget.port.toString(),
  );
  late bool _autoStart = widget.autoStart;
  String? _error;

  @override
  void dispose() {
    _portCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final port = int.tryParse(_portCtrl.text.trim());
    if (port == null || port < 1024 || port > 65535) {
      setState(() => _error = '端口必须是 1024-65535 之间的整数');
      return;
    }
    Navigator.of(context).pop(
      _MobileLocalSettingsResult(port: port, autoStart: _autoStart),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: '本地 Sub-Store 设置',
      icon: Icons.tune_rounded,
      maxWidth: 440,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _portCtrl,
            keyboardType: TextInputType.number,
            style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
            decoration: const InputDecoration(
              labelText: '本地监听端口 (127.0.0.1)',
              hintText: '3001',
            ),
          ),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            value: _autoStart,
            onChanged: (v) => setState(() => _autoStart = v),
            contentPadding: EdgeInsets.zero,
            dense: true,
            activeTrackColor: mc.accent,
            title: Text(
              '启动应用时自动拉起 Sub-Store',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
            subtitle: Text(
              '关闭则仅在进入本页点击启动时才占用内存',
              style: TextStyle(fontSize: 11, color: mc.inkMuted),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(fontSize: 12, color: mc.danger)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}

class _MobileLocalLaunchCard extends StatelessWidget {
  const _MobileLocalLaunchCard({
    required this.status,
    required this.busy,
    required this.port,
    required this.lastError,
    required this.onStart,
    required this.onOpenLogs,
    required this.onSwitchRemote,
  });

  final SubStoreStatus status;
  final bool busy;
  final int port;
  final String lastError;
  final VoidCallback onStart;
  final VoidCallback onOpenLogs;
  final VoidCallback onSwitchRemote;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final starting = status == SubStoreStatus.starting || busy;
    return SingleChildScrollView(
      child: MeridianCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.storefront_rounded, size: 22, color: mc.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '内置完整 Sub-Store 后端',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '127.0.0.1:$port · 独立进程按需启动',
                        style: MeridianTheme.mono(
                          size: 11.5,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '无需外部服务器或 Termux：启动后在本机运行官方 Node.js Sub-Store 后端与前端，可直接编辑订阅、节点脚本并一键导入到 Meridian。停止后自动回收内存。',
              style: TextStyle(
                fontSize: 12,
                height: 1.55,
                color: mc.inkSecondary,
              ),
            ),
            if (lastError.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: mc.danger.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: mc.danger.withValues(alpha: 0.3)),
                ),
                child: Text(
                  lastError,
                  style: TextStyle(fontSize: 12, color: mc.danger),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: starting ? null : onStart,
              icon: starting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(starting ? '正在启动本地 Sub-Store...' : '启动本地 Sub-Store'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenLogs,
                    icon: const Icon(Icons.terminal_rounded, size: 15),
                    label: const Text('查看日志'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onSwitchRemote,
                    icon: const Icon(Icons.cloud_rounded, size: 15),
                    label: const Text('改连远端'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RemoteSubStoreResult {
  const _RemoteSubStoreResult({
    required this.url,
    required this.useOfficialUi,
  });

  final String url;
  final bool useOfficialUi;
}

class _RemoteSubStoreSettingsDialog extends StatefulWidget {
  const _RemoteSubStoreSettingsDialog({
    required this.initialUrl,
    required this.useOfficialUi,
  });

  final String initialUrl;
  final bool useOfficialUi;

  @override
  State<_RemoteSubStoreSettingsDialog> createState() =>
      _RemoteSubStoreSettingsDialogState();
}

class _RemoteSubStoreSettingsDialogState
    extends State<_RemoteSubStoreSettingsDialog> {
  late final TextEditingController _urlCtrl = TextEditingController(
    text: widget.initialUrl,
  );
  late bool _useOfficialUi = widget.useOfficialUi;
  String? _error;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _urlCtrl.text.trim();
    if (url.isNotEmpty &&
        !url.startsWith('http://') &&
        !url.startsWith('https://')) {
      setState(() => _error = '地址必须以 http:// 或 https:// 开头，或留空以切回本地后端');
      return;
    }
    Navigator.of(context).pop(
      _RemoteSubStoreResult(url: url, useOfficialUi: _useOfficialUi),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasRemote = widget.initialUrl.trim().isNotEmpty;
    return MeridianDialog(
      title: '远端 Sub-Store 地址',
      icon: Icons.cloud_rounded,
      maxWidth: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '填写远端/局域网地址将改连外部 Sub-Store；留空保存则使用本机内置完整后端。',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
            decoration: const InputDecoration(
              labelText: '远端 Sub-Store 地址（留空切回本地）',
              hintText: 'http://192.168.1.10:3001 或 https://sub.example.com',
            ),
          ),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            value: _useOfficialUi,
            onChanged: (v) => setState(() => _useOfficialUi = v),
            contentPadding: EdgeInsets.zero,
            dense: true,
            activeTrackColor: mc.accent,
            title: Text(
              '通过 Sub-Store 官方前端打开',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
            subtitle: Text(
              '仅填纯后端 API 时开启，合服地址请保持关闭',
              style: TextStyle(fontSize: 11, color: mc.inkMuted),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ],
        ],
      ),
      actions: [
        if (hasRemote)
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              const _RemoteSubStoreResult(url: '', useOfficialUi: false),
            ),
            child: const Text('切回本地后端'),
          ),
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
