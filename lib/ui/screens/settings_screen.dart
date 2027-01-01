import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/engine/ffi_engine.dart';
import '../../core/engine/subprocess_engine.dart';
import '../../core/models/app_settings.dart';
import '../../core/platform/windows_autostart.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_glass.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/per_app_proxy_dialog.dart';
import 'core_download_screen.dart';
import 'routing_screen.dart';
import 'theme_gallery_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    this.onOpenRouting,
  });

  final AppController controller;

  /// 桌面端由壳层切到「路由与 DNS」页签；为空时本页自行压栈。
  final VoidCallback? onOpenRouting;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _mixedPortCtrl;
  late TextEditingController _clashPortCtrl;
  late TextEditingController _clashSecretCtrl;
  late TextEditingController _tunMtuCtrl;
  late TextEditingController _testUrlCtrl;
  late TextEditingController _latencyTimeoutCtrl;
  late TextEditingController _externalBinCtrl;
  late TextEditingController _customLibCtrl;

  // TextEditingController 本身不持有焦点，只读状态得靠 FocusNode 判断。
  // 外部同步设置时跳过聚焦中的输入框，避免把用户打一半的内容覆盖掉。
  late final Map<TextEditingController, FocusNode> _focusNodes;

  FocusNode _focusOf(TextEditingController ctrl) =>
      _focusNodes.putIfAbsent(ctrl, FocusNode.new);

  late EngineDriverPreference _enginePref;
  late TunStack _tunStack;
  late bool _tunStrictRoute;
  late bool _tunEnabled;
  late bool _allowLan;
  late bool _launchAtStartup;
  late bool _minimizeToTrayOnClose;
  late bool _restoreSystemProxyOnExit;
  late String _logLevel;
  late String _androidNetworkSwitchBehavior;
  bool _coreManagerExpanded = false;
  bool _customPathsExpanded = false;
  bool _clashSecretVisible = false;
  int _sectionFilter = 0; // 0: 全部, 1: 本机内核运行, 2: 软件偏好

  bool _batteryIgnoring = false;
  bool _batteryLoaded = false;
  String? _dataDir;
  String? _cacheDir;
  bool _isPortableMode = false;

  @override
  void initState() {
    super.initState();
    _focusNodes = <TextEditingController, FocusNode>{};
    _loadFromSettings(widget.controller.settings);
    widget.controller.addListener(_onControllerChanged);
    unawaited(_loadStorageDirs());
    if (AppSettings.isMobileHost) {
      unawaited(_loadBatteryStatus());
    }
  }

  Future<void> _loadStorageDirs() async {
    final baseDir = await widget.controller.storage.getBaseDir();
    final cacheDir = await widget.controller.storage.getCacheDir();
    if (!mounted) return;
    setState(() {
      _dataDir = baseDir;
      _cacheDir = cacheDir;
      _isPortableMode = widget.controller.storage.isPortableMode;
    });
  }

  Future<void> _copyStoragePath(String label, String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制$label')),
    );
  }

  void _loadFromSettings(AppSettings s) {
    _mixedPortCtrl = TextEditingController(text: '${s.mixedPort}')
      ..addListener(_onTextFieldEdited);
    _clashPortCtrl = TextEditingController(text: '${s.clashApiPort}')
      ..addListener(_onTextFieldEdited);
    _clashSecretCtrl = TextEditingController(text: s.clashApiSecret)
      ..addListener(_onTextFieldEdited);
    _tunMtuCtrl = TextEditingController(text: '${s.tunMtu}')
      ..addListener(_onTextFieldEdited);
    _testUrlCtrl = TextEditingController(text: s.latencyTestUrl)
      ..addListener(_onTextFieldEdited);
    _latencyTimeoutCtrl = TextEditingController(text: '${s.latencyTimeoutMs}')
      ..addListener(_onTextFieldEdited);
    _externalBinCtrl = TextEditingController(text: s.externalBinaryPath)
      ..addListener(_onTextFieldEdited);
    _customLibCtrl = TextEditingController(text: s.customLibraryPath)
      ..addListener(_onTextFieldEdited);
    _customPathsExpanded =
        _customLibCtrl.text.trim().isNotEmpty ||
        _externalBinCtrl.text.trim().isNotEmpty;
    _enginePref = s.enginePreference;
    _tunStack = s.tunStack;
    _tunStrictRoute = s.tunStrictRoute;
    _tunEnabled = s.tunEnabled;
    _allowLan = s.allowLan;
    _launchAtStartup = s.launchAtStartup;
    _minimizeToTrayOnClose = s.minimizeToTrayOnClose;
    _restoreSystemProxyOnExit = s.restoreSystemProxyOnExit;
    _logLevel = s.logLevel;
    _androidNetworkSwitchBehavior = s.androidNetworkSwitchBehavior;
  }

  void _onTextFieldEdited() {
    if (mounted) setState(() {});
  }

  /// 判断当前表单是否存在尚未点击「保存并应用」的修改。
  bool get _hasUnsavedChanges {
    final s = widget.controller.settings;
    return _mixedPortCtrl.text.trim() != '${s.mixedPort}' ||
        _clashPortCtrl.text.trim() != '${s.clashApiPort}' ||
        _clashSecretCtrl.text.trim() != s.clashApiSecret ||
        _tunMtuCtrl.text.trim() != '${s.tunMtu}' ||
        _testUrlCtrl.text.trim() != s.latencyTestUrl ||
        _latencyTimeoutCtrl.text.trim() != '${s.latencyTimeoutMs}' ||
        _externalBinCtrl.text.trim() != s.externalBinaryPath ||
        _customLibCtrl.text.trim() != s.customLibraryPath ||
        _enginePref != s.enginePreference ||
        _tunStack != s.tunStack ||
        _tunStrictRoute != s.tunStrictRoute ||
        _tunEnabled != s.tunEnabled ||
        _allowLan != s.allowLan ||
        _launchAtStartup != s.launchAtStartup ||
        _minimizeToTrayOnClose != s.minimizeToTrayOnClose ||
        _restoreSystemProxyOnExit != s.restoreSystemProxyOnExit ||
        _logLevel != s.logLevel ||
        _androidNetworkSwitchBehavior != s.androidNetworkSwitchBehavior;
  }

  /// 设置被别处改写时（导入配置反向同步、切换配置、外部保存）刷新文本字段。
  ///
  /// 只同步「设置里真的变了」的字段，并且跳过正在聚焦的那个输入框：
  /// 否则用户打一半的端口号会被设置里的旧值覆盖回去。
  void _onControllerChanged() {
    if (!mounted) return;
    final s = widget.controller.settings;
    var changed = false;

    if (_syncField(_mixedPortCtrl, '${s.mixedPort}')) changed = true;
    if (_syncField(_clashPortCtrl, '${s.clashApiPort}')) changed = true;
    if (_syncField(_clashSecretCtrl, s.clashApiSecret)) changed = true;
    if (_syncField(_tunMtuCtrl, '${s.tunMtu}')) changed = true;
    if (_syncField(_testUrlCtrl, s.latencyTestUrl)) changed = true;
    if (_syncField(_latencyTimeoutCtrl, '${s.latencyTimeoutMs}')) {
      changed = true;
    }
    if (_syncField(_externalBinCtrl, s.externalBinaryPath)) changed = true;
    if (_syncField(_customLibCtrl, s.customLibraryPath)) changed = true;

    if (_enginePref != s.enginePreference ||
        _tunStack != s.tunStack ||
        _tunStrictRoute != s.tunStrictRoute ||
        _tunEnabled != s.tunEnabled ||
        _allowLan != s.allowLan ||
        _launchAtStartup != s.launchAtStartup ||
        _minimizeToTrayOnClose != s.minimizeToTrayOnClose ||
        _restoreSystemProxyOnExit != s.restoreSystemProxyOnExit ||
        _logLevel != s.logLevel ||
        _androidNetworkSwitchBehavior != s.androidNetworkSwitchBehavior) {
      _enginePref = s.enginePreference;
      _tunStack = s.tunStack;
      _tunStrictRoute = s.tunStrictRoute;
      _tunEnabled = s.tunEnabled;
      _allowLan = s.allowLan;
      _launchAtStartup = s.launchAtStartup;
      _minimizeToTrayOnClose = s.minimizeToTrayOnClose;
      _restoreSystemProxyOnExit = s.restoreSystemProxyOnExit;
      _logLevel = s.logLevel;
      _androidNetworkSwitchBehavior = s.androidNetworkSwitchBehavior;
      changed = true;
    }

    if (changed) setState(() {});
  }

  /// 探测结果的展示路径。
  ///
  /// 绝对路径常常长到被省略号截断，而真正有信息量的只有末尾几段；
  /// 位于工作目录内的（开发期 `native/windows/boxcore.dll` 之类）显示相对路径。
  String? _displayPath(String? path) {
    if (path == null) return null;
    final cwd = Directory.current.path;
    final normalized = path.replaceAll('\\', '/');
    final root = cwd.replaceAll('\\', '/');
    if (root.isNotEmpty && normalized.startsWith('$root/')) {
      return normalized.substring(root.length + 1);
    }
    return path;
  }

  /// 把 ctrl 同步成 value；正在聚焦的输入框不动。返回是否真的写了。
  bool _syncField(TextEditingController ctrl, String value) {
    if (ctrl.text == value) return false;
    if (_focusOf(ctrl).hasFocus) return false;
    ctrl.text = value;
    return true;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    _focusNodes.clear();
    _mixedPortCtrl.dispose();
    _clashPortCtrl.dispose();
    _clashSecretCtrl.dispose();
    _tunMtuCtrl.dispose();
    _testUrlCtrl.dispose();
    _latencyTimeoutCtrl.dispose();
    _externalBinCtrl.dispose();
    _customLibCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAll() async {
    final current = widget.controller.settings;
    final mixedPort =
        int.tryParse(_mixedPortCtrl.text.trim()) ?? current.mixedPort;
    final clashPort =
        int.tryParse(_clashPortCtrl.text.trim()) ?? current.clashApiPort;
    final mtu = int.tryParse(_tunMtuCtrl.text.trim()) ?? current.tunMtu;
    final latencyTimeout =
        int.tryParse(_latencyTimeoutCtrl.text.trim()) ??
        current.latencyTimeoutMs;

    final updated = current.copyWith(
      mixedPort: mixedPort.clamp(1024, 65535),
      clashApiPort: clashPort.clamp(1024, 65535),
      clashApiSecret: _clashSecretCtrl.text.trim(),
      tunMtu: mtu.clamp(1280, 65535),
      tunEnabled: _tunEnabled,
      latencyTimeoutMs: latencyTimeout.clamp(1000, 30000),
      latencyTestUrl: _testUrlCtrl.text.trim().isEmpty
          ? 'https://www.gstatic.com/generate_204'
          : _testUrlCtrl.text.trim(),
      externalBinaryPath: _externalBinCtrl.text.trim(),
      customLibraryPath: _customLibCtrl.text.trim(),
      enginePreference: _enginePref,
      tunStack: _tunStack,
      tunStrictRoute: _tunStrictRoute,
      allowLan: _allowLan,
      launchAtStartup: _launchAtStartup,
      minimizeToTrayOnClose: _minimizeToTrayOnClose,
      restoreSystemProxyOnExit: _restoreSystemProxyOnExit,
      logLevel: _logLevel,
      androidNetworkSwitchBehavior: _androidNetworkSwitchBehavior,
    );

    await widget.controller.updateSettings(updated, reloadCore: true);
    // 注册表项写失败不应阻止设置落盘；下次启动仍按 settings.json 展示。
    if (!AppSettings.isMobileHost && Platform.isWindows) {
      await WindowsAutostart().setEnabled(
        _launchAtStartup,
        executablePath: Platform.resolvedExecutable,
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('核心与网络参数已保存')));
    }
  }

  Future<void> _loadBatteryStatus() async {
    final ignoring = await widget.controller.mobileEngine
        .getBatteryOptimizationStatus();
    if (!mounted) return;
    setState(() {
      _batteryIgnoring = ignoring;
      _batteryLoaded = true;
    });
  }

  Future<void> _requestBatteryExemption() async {
    final ok = await widget.controller.mobileEngine
        .requestIgnoreBatteryOptimizations();
    await _loadBatteryStatus();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '已请求忽略电池优化授权' : '未能自动申请，请在系统设置中手动允许')),
    );
  }

  /// 统一优先走壳层回调；独立渲染兜底时保持与壳层一致的标题与玻璃背景。
  void _openRouting() {
    final jump = widget.onOpenRouting;
    if (jump != null) {
      jump();
      return;
    }
    final mc = context.mc;
    final isGlass = context.isLiquidGlass;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backdrop = context.glassBackdrop;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          final scaffold = Scaffold(
            backgroundColor: isGlass ? Colors.transparent : mc.canvas,
            appBar: AppBar(
              backgroundColor: isGlass ? Colors.transparent : mc.surface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              toolbarHeight: 52,
              title: Text(
                '路由与 DNS',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Divider(height: 1, color: mc.border),
              ),
            ),
            body: MeridianPushedRouteScope(
              child: SafeArea(
                child: RoutingScreen(controller: widget.controller),
              ),
            ),
          );
          if (isGlass) {
            return MeridianGlassBackground(
              backdrop: backdrop,
              dark: isDark,
              child: scaffold,
            );
          }
          return scaffold;
        },
      ),
    );
  }

  Future<void> _pickPerAppPackages() async {
    await showDialog<List<String>>(
      context: context,
      builder: (_) => PerAppProxyDialog(controller: widget.controller),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isMobile = AppSettings.isMobileHost;
    final isWindowsDesktop = !isMobile && Platform.isWindows;
    final detectedFfi = FfiSingBoxEngine.resolveLibraryPath(
      customPath: _customLibCtrl.text,
    );
    // 与运行时保持一致：只认显式路径与托管目录，不扫描 PATH。
    final detectedBin = SubprocessSingBoxEngine.resolveBinaryPath(
      customPath: _externalBinCtrl.text,
      managedDir: widget.controller.managedCoreDir,
    );

    return SingleChildScrollView(
      padding: MeridianTheme.pagePadding(context),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MeridianPageHeader(
                title: '设置',
                subtitle: '本机端口、TUN 与运行参数修改后点「保存并应用」生效；DNS 与分流规则请在「路由与 DNS」中管理',
                actions: [
                  FilledButton.icon(
                    onPressed: _saveAll,
                    icon: Icon(
                      _hasUnsavedChanges
                          ? Icons.save_rounded
                          : Icons.check_rounded,
                      size: 16,
                    ),
                    label: Text(_hasUnsavedChanges ? '保存并应用 · 未保存' : '保存并应用'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: const Text('全部设置'),
                    selected: _sectionFilter == 0,
                    onSelected: (_) => setState(() => _sectionFilter = 0),
                  ),
                  ChoiceChip(
                    label: const Text('本机内核运行'),
                    selected: _sectionFilter == 1,
                    onSelected: (_) => setState(() => _sectionFilter = 1),
                  ),
                  ChoiceChip(
                    label: const Text('软件偏好'),
                    selected: _sectionFilter == 2,
                    onSelected: (_) => setState(() => _sectionFilter = 2),
                  ),
                  const SizedBox(width: 4),
                  MeridianPill(
                    text: switch (_sectionFilter) {
                      1 =>
                        'Mixed :${_mixedPortCtrl.text.trim()} · API :${_clashPortCtrl.text.trim()} · TUN ${_tunEnabled ? '开' : '关'}',
                      2 => '外观 · 内核 · 常规',
                      _ => '显示全部 2 大分区',
                    },
                    fg: _sectionFilter == 0 ? mc.inkMuted : mc.accent,
                    bg: _sectionFilter == 0
                        ? mc.surfaceRecessed
                        : mc.accentSoft,
                    mono: _sectionFilter == 1,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (_sectionFilter != 2) ...[
                const MeridianSectionHeader(
                  title: '本机内核运行',
                  icon: Icons.router_rounded,
                ),
                const SizedBox(height: 12),

              // 1. 基础网络：日常代理参数与控制面/日志分区；移动端在底部保留路由页快捷入口。
              _SettingsSectionCard(
                title: '基础网络',
                icon: Icons.settings_input_component_rounded,
                children: [
                  _portField(
                    controller: _mixedPortCtrl,
                    label: 'Mixed 混合代理端口',
                  ),
                  const SizedBox(height: 12),
                  _SettingRow(
                    title: '允许局域网设备接入',
                    subtitle: '开启后同一局域网下的手机或终端可共享当前设备代理端口',
                    onTap: () => setState(() => _allowLan = !_allowLan),
                    trailing: Switch(
                      value: _allowLan,
                      mouseCursor: SystemMouseCursors.click,
                      onChanged: (v) => setState(() => _allowLan = v),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: mc.borderSubtle),
                  const SizedBox(height: 12),
                  Text(
                    '控制面与日志',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mc.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _responsiveFields(
                    isMobile: isMobile,
                    children: [
                      _portField(
                        controller: _clashPortCtrl,
                        label: 'Clash API 本地控制端口',
                      ),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _logLevel,
                        decoration: const InputDecoration(labelText: '内核日志级别'),
                        items: const [
                          DropdownMenuItem(value: 'debug', child: Text('Debug')),
                          DropdownMenuItem(value: 'info', child: Text('Info')),
                          DropdownMenuItem(value: 'warn', child: Text('Warn')),
                          DropdownMenuItem(value: 'error', child: Text('Error')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _logLevel = v);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _clashSecretCtrl,
                    focusNode: _focusOf(_clashSecretCtrl),
                    obscureText: !_clashSecretVisible,
                    decoration: InputDecoration(
                      labelText: 'Clash API 凭据',
                      hintText: '留空则下次启动自动生成',
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: _clashSecretVisible ? '隐藏凭据' : '显示凭据',
                            icon: Icon(
                              _clashSecretVisible
                                  ? Icons.visibility_off_rounded
                                  : Icons.visibility_rounded,
                              size: 18,
                            ),
                            onPressed: () => setState(
                              () =>
                                  _clashSecretVisible = !_clashSecretVisible,
                            ),
                          ),
                          IconButton(
                            tooltip: '复制凭据',
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            onPressed: () async {
                              final text = _clashSecretCtrl.text;
                              if (text.isEmpty) return;
                              await Clipboard.setData(
                                ClipboardData(text: text),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('已复制凭据')),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (isMobile) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    _SettingRow(
                      title: '远程 / 直连 DNS、绕过局域网与中国大陆',
                      subtitle: '统一在「路由与 DNS」中编辑当前激活托管内核配置的分流规则',
                      trailing: OutlinedButton.icon(
                        onPressed: _openRouting,
                        icon: const Icon(Icons.alt_route_rounded, size: 16),
                        label: const Text('前往路由与 DNS 设置'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // 2. TUN 模式（含移动端网络切换策略与分应用代理，均属 DeviceRuntimeSettings）
              _SettingsSectionCard(
                title: 'TUN 模式',
                icon: Icons.vpn_lock_rounded,
                children: [
                  _SettingRow(
                    title: '启用 TUN 虚拟网卡',
                    subtitle: '通过系统虚拟网卡接管全局流量；移动端为系统 VPN 隧道',
                    onTap: () => setState(() => _tunEnabled = !_tunEnabled),
                    trailing: Switch(
                      value: _tunEnabled,
                      mouseCursor: SystemMouseCursors.click,
                      onChanged: (v) => setState(() => _tunEnabled = v),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _responsiveFields(
                    isMobile: isMobile,
                    children: [
                      DropdownButtonFormField<TunStack>(
                        isExpanded: true,
                        initialValue: _tunStack,
                        decoration: const InputDecoration(
                          labelText: 'TUN TCP/IP 协议栈',
                        ),
                        items: TunStack.values
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(s.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _tunStack = v);
                        },
                      ),
                      _portField(controller: _tunMtuCtrl, label: 'TUN MTU'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SettingRow(
                    title: '严格路由防泄漏',
                    subtitle: '防止开启 TUN 时系统多网卡环境产生 DNS 或 UDP 旁路泄漏',
                    onTap: () =>
                        setState(() => _tunStrictRoute = !_tunStrictRoute),
                    trailing: Switch(
                      value: _tunStrictRoute,
                      mouseCursor: SystemMouseCursors.click,
                      onChanged: (v) => setState(() => _tunStrictRoute = v),
                    ),
                  ),
                  if (isMobile) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _androidNetworkSwitchBehavior,
                      decoration: const InputDecoration(
                        labelText: '网络切换（Wi-Fi / 移动数据）行为',
                      ),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('自动平滑切换')),
                        DropdownMenuItem(
                          value: 'reconnect',
                          child: Text('自动重连隧道'),
                        ),
                        DropdownMenuItem(value: 'keep', child: Text('保持当前连接')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _androidNetworkSwitchBehavior = v);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    _buildPerAppProxySection(widget.controller.settings),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              ],

              if (_sectionFilter != 1) ...[
                const MeridianSectionHeader(
                  title: '软件偏好',
                  icon: Icons.tune_rounded,
                ),
                const SizedBox(height: 12),

              // 外观与主题入口
              ListenableBuilder(
                listenable: widget.controller.visualStyleListenable,
                builder: (context, _) {
                  final style = widget.controller.visualStyle;
                  return _SettingsSectionCard(
                    title: '外观与主题',
                    icon: Icons.palette_rounded,
                    children: [
                      _SettingRow(
                        title: '界面视觉风格',
                        subtitle: style.summary,
                        trailing: MeridianPill(
                          text: '即时生效',
                          fg: mc.inkSecondary,
                          bg: mc.surfaceRecessed,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final item in AppVisualStyle.values)
                            ChoiceChip(
                              label: Text(item.label),
                              selected: style == item,
                              onSelected: (_) =>
                                  widget.controller.setVisualStyle(item),
                            ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => ThemeGalleryScreen(
                                    controller: widget.controller,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.auto_awesome_rounded,
                              size: 16,
                            ),
                            label: const Text('打开主题页'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Divider(height: 1, color: mc.borderSubtle),
                      const SizedBox(height: 12),
                      _SettingRow(
                        title: '深色模式',
                        onTap: () => widget.controller.toggleDarkMode(),
                        trailing: Switch(
                          value: widget.controller.settings.darkMode,
                          mouseCursor: SystemMouseCursors.click,
                          onChanged: (_) => widget.controller.toggleDarkMode(),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),

              // 3. 内核与驱动
              _SettingsSectionCard(
                title: '内核与驱动',
                icon: Icons.memory_rounded,
                children: [
                  if (!isMobile) ...[
                    Text(
                      '桌面端核心运行模式',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '运行中切换需断开重连后生效',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: mc.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final pref in const [
                          EngineDriverPreference.auto,
                          EngineDriverPreference.embeddedFfi,
                          EngineDriverPreference.externalProcess,
                        ])
                          ChoiceChip(
                            label: Text(
                              pref.label,
                              style: const TextStyle(fontSize: 14),
                            ),
                            selected: _enginePref == pref,
                            onSelected: (_) =>
                                setState(() => _enginePref = pref),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _DetectionStatusRow(
                      label: '内嵌动态库',
                      detected: detectedFfi != null,
                      detail:
                          _displayPath(detectedFfi) ??
                          '未找到 (可通过 ./scripts/build_core.sh 构建)',
                    ),
                    const SizedBox(height: 12),
                    _DetectionStatusRow(
                      label: '外部可执行文件',
                      detected: detectedBin != null,
                      detail:
                          _displayPath(detectedBin) ??
                          '未找到核心，请在下方「核心版本管理」下载，或在此指定路径',
                    ),
                    const SizedBox(height: 12),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(
                          () => _customPathsExpanded = !_customPathsExpanded,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 16,
                                color: mc.inkSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '高级：自定义核心路径',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: mc.inkSecondary,
                                  ),
                                ),
                              ),
                              AnimatedRotation(
                                turns: _customPathsExpanded ? 0.5 : 0.0,
                                duration: MeridianMotion.duration(
                                  context,
                                  MeridianMotion.medium1,
                                ),
                                curve: MeridianMotion.emphasizedDecelerate,
                                child: Icon(
                                  Icons.expand_more_rounded,
                                  size: 20,
                                  color: mc.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    MeridianExpandable(
                      expanded: _customPathsExpanded,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _responsiveFields(
                          isMobile: isMobile,
                          children: [
                            TextField(
                              controller: _customLibCtrl,
                              focusNode: _focusOf(_customLibCtrl),
                              decoration: const InputDecoration(
                                labelText: '自定义 libboxcore 动态库路径 (可选，重启后生效)',
                              ),
                            ),
                            TextField(
                              controller: _externalBinCtrl,
                              focusNode: _focusOf(_externalBinCtrl),
                              decoration: const InputDecoration(
                                labelText: '自定义外部 sing-box 可执行路径 (可选)',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    // 原侧边栏「核心管理」并入此处：桌面端直接下载 / 替换核心。
                    _SettingRow(
                      title: '核心版本管理',
                      subtitle:
                          '下载或替换托管目录中的 sing-box 核心，支持 Release / Alpha 双通道',
                      trailing: OutlinedButton.icon(
                        onPressed: () => setState(
                          () => _coreManagerExpanded = !_coreManagerExpanded,
                        ),
                        icon: Icon(
                          _coreManagerExpanded
                              ? Icons.expand_less_rounded
                              : Icons.memory_rounded,
                          size: 16,
                        ),
                        label: Text(_coreManagerExpanded ? '收起' : '管理内核版本'),
                      ),
                    ),
                    MeridianExpandable(
                      expanded: _coreManagerExpanded,
                      unmountWhenCollapsed: true,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: CoreDownloadScreen(
                          controller: widget.controller,
                          embedded: true,
                        ),
                      ),
                    ),
                  ] else
                    _MobileKernelInfoCard(controller: widget.controller),
                ],
              ),
              const SizedBox(height: 12),

              // 4. 测速与常规
              _SettingsSectionCard(
                title: '测速与常规',
                icon: Icons.tune_rounded,
                children: [
                  _responsiveFields(
                    isMobile: isMobile,
                    children: [
                      TextField(
                        controller: _testUrlCtrl,
                        focusNode: _focusOf(_testUrlCtrl),
                        decoration: const InputDecoration(
                          labelText: '延迟测速基准 URL (HTTP 204)',
                        ),
                      ),
                      _portField(
                        controller: _latencyTimeoutCtrl,
                        label: '延迟测速超时 (ms)',
                        hint: '1000 - 30000',
                      ),
                    ],
                  ),

                  if (isWindowsDesktop) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    _SettingRow(
                      title: '开机自启动',
                      subtitle: '写入当前用户注册表 Run 项，登录 Windows 后自动启动 Meridian',
                      onTap: () => setState(
                        () => _launchAtStartup = !_launchAtStartup,
                      ),
                      trailing: Switch(
                        value: _launchAtStartup,
                        mouseCursor: SystemMouseCursors.click,
                        onChanged: (v) => setState(() => _launchAtStartup = v),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _SettingRow(
                      title: '关闭窗口时最小化到系统托盘',
                      subtitle: '关闭主窗口不退出进程，代理与内核继续运行',
                      onTap: () => setState(
                        () => _minimizeToTrayOnClose = !_minimizeToTrayOnClose,
                      ),
                      trailing: Switch(
                        value: _minimizeToTrayOnClose,
                        mouseCursor: SystemMouseCursors.click,
                        onChanged: (v) =>
                            setState(() => _minimizeToTrayOnClose = v),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _SettingRow(
                      title: '退出程序时自动还原系统代理',
                      subtitle: '退出前恢复接管前的系统代理设置，避免断网',
                      onTap: () => setState(
                        () => _restoreSystemProxyOnExit =
                            !_restoreSystemProxyOnExit,
                      ),
                      trailing: Switch(
                        value: _restoreSystemProxyOnExit,
                        mouseCursor: SystemMouseCursors.click,
                        onChanged: (v) =>
                            setState(() => _restoreSystemProxyOnExit = v),
                      ),
                    ),
                  ],
                  if (isMobile) ...[
                    const SizedBox(height: 12),
                    Divider(height: 1, color: mc.borderSubtle),
                    const SizedBox(height: 12),
                    _SettingRow(
                      title: '忽略电池优化',
                      subtitle: _batteryLoaded
                          ? (_batteryIgnoring
                                ? '当前已允许后台运行（已忽略电池优化）'
                                : '当前未忽略电池优化，系统可能在后台终止 VPN 服务')
                          : '正在读取系统电池优化状态…',
                      trailing: OutlinedButton.icon(
                        onPressed: _batteryIgnoring
                            ? null
                            : _requestBatteryExemption,
                        icon: const Icon(
                          Icons.battery_saver_rounded,
                          size: 16,
                        ),
                        label: Text(_batteryIgnoring ? '已允许' : '前往设置'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // 5. 数据与存储
              _SettingsSectionCard(
                title: '数据与存储',
                icon: Icons.folder_rounded,
                children: [
                  if (isWindowsDesktop) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: MeridianPill(
                        text: _isPortableMode
                            ? '便携模式（portable.flag）'
                            : '标准目录（%APPDATA% / %LOCALAPPDATA%）',
                        icon: _isPortableMode
                            ? Icons.usb_rounded
                            : Icons.folder_special_rounded,
                        fg: mc.accent,
                        bg: mc.accentSoft,
                        mono: false,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  _StoragePathRow(
                    label: '数据目录',
                    subtitle: '保存订阅、内核配置、方案与软件偏好',
                    path: _dataDir,
                    onCopy: _dataDir == null
                        ? null
                        : () => _copyStoragePath('数据目录', _dataDir!),
                  ),
                  const SizedBox(height: 12),
                  _StoragePathRow(
                    label: '缓存目录',
                    subtitle: '保存临时运行数据与下载缓存',
                    path: _cacheDir,
                    onCopy: _cacheDir == null
                        ? null
                        : () => _copyStoragePath('缓存目录', _cacheDir!),
                  ),
                ],
              ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _portField({
    required TextEditingController controller,
    required String label,
    String? hint,
  }) {
    return TextField(
      controller: controller,
      focusNode: _focusOf(controller),
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }

  /// 窄屏纵向、宽屏横向排列两个输入控件，避免 360 宽时挤压溢出。
  Widget _responsiveFields({
    required bool isMobile,
    required List<Widget> children,
  }) {
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            children[i],
          ],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 12),
          Expanded(child: children[i]),
        ],
      ],
    );
  }

  /// Android 分应用代理（属于 DeviceRuntimeSettings，切换配置方案不影响它）。
  Widget _buildPerAppProxySection(AppSettings s) {
    final mc = context.mc;
    final selectedCount = s.perAppProxyPackages.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '分应用代理（Android）',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: mc.inkPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '控制哪些应用走系统 VPN。白名单 / 黑名单变化后立即重载内核生效。',
          style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkSecondary),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in PerAppProxyMode.values)
              ChoiceChip(
                label: Text(
                  switch (mode) {
                    PerAppProxyMode.all => '全部应用代理',
                    PerAppProxyMode.allowlist => '仅选中应用代理（白名单）',
                    PerAppProxyMode.disallowlist => '绕过选中应用（黑名单）',
                  },
                  style: const TextStyle(fontSize: 12),
                ),
                selected: s.perAppProxyMode == mode,
                onSelected: (_) async {
                  await widget.controller.updateSettings(
                    s.copyWith(perAppProxyMode: mode),
                    reloadCore: true,
                  );
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MeridianPill(
              icon: Icons.apps_rounded,
              text: '已选 $selectedCount 个应用',
              fg: mc.inkSecondary,
              mono: false,
            ),
            OutlinedButton.icon(
              onPressed: s.perAppProxyMode == PerAppProxyMode.all
                  ? null
                  : _pickPerAppPackages,
              icon: const Icon(Icons.playlist_add_check_rounded, size: 16),
              label: const Text('选择应用', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
            ),
          ],
        ),
        if (s.perAppProxyMode == PerAppProxyMode.allowlist &&
            selectedCount == 0) ...[
          const SizedBox(height: 8),
          Text(
            '白名单至少需要选择一个已安装应用，否则内核会拒绝启动。',
            style: TextStyle(fontSize: 12, color: mc.warning),
          ),
        ],
      ],
    );
  }
}

/// 移动端只读内核摘要。
///
/// 内核随 gomobile 打包进安装包，移动端没有可执行文件路径、也无法在应用内
/// 下载替换，因此这里只展示版本 / ABI / 编译特性，不出现任何下载按钮。
class _MobileKernelInfoCard extends StatelessWidget {
  const _MobileKernelInfoCard({required this.controller});

  final AppController controller;

  static const String compileFeatures =
      'with_clash_api · with_gvisor · with_quic · with_utls · with_wireguard';

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final status = controller.engineStatus;
    final version = status.coreVersion.isEmpty ? '随应用打包' : status.coreVersion;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.memory_rounded, size: 16, color: mc.accent),
              const SizedBox(width: 8),
              Text(
                '移动端内核（只读）',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _KernelInfoLine(
            label: '驱动',
            value: controller.mobileEngine.driverLabel,
          ),
          const SizedBox(height: 4),
          _KernelInfoLine(label: 'sing-box', value: version),
          const SizedBox(height: 4),
          FutureBuilder<String>(
            future: controller.mobileEngine.getDeviceAbi(),
            builder: (context, snapshot) => _KernelInfoLine(
              label: '设备 ABI',
              value: snapshot.data?.isNotEmpty == true
                  ? snapshot.data!
                  : '由原生端提供',
            ),
          ),
          const SizedBox(height: 4),
          const _KernelInfoLine(label: '编译特性', value: compileFeatures),
          const SizedBox(height: 8),
          Text(
            '移动端内核随安装包分发，不支持在应用内下载或替换。',
            style: TextStyle(fontSize: 12, height: 1.5, color: mc.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _KernelInfoLine extends StatelessWidget {
  const _KernelInfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: mc.inkSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
          ),
        ),
      ],
    );
  }
}

class _StoragePathRow extends StatelessWidget {
  const _StoragePathRow({
    required this.label,
    required this.subtitle,
    required this.path,
    required this.onCopy,
  });

  final String label;
  final String subtitle;
  final String? path;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: mc.inkMuted),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  path ?? '正在读取…',
                  style: MeridianTheme.mono(
                    size: 12,
                    color: path == null ? mc.inkMuted : mc.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '复制$label',
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _DetectionStatusRow extends StatelessWidget {
  const _DetectionStatusRow({
    required this.label,
    required this.detected,
    required this.detail,
  });

  final String label;
  final bool detected;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          MeridianPill(
            text: detected ? '已检测' : '未找到',
            dotColor: detected ? mc.signalUp : mc.inkMuted,
            fg: detected ? mc.signalUp : mc.inkMuted,
            bg: detected ? mc.signalUpSoft : mc.surface,
            mono: false,
          ),
          const SizedBox(width: 12),
          Text(
            '$label:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: mc.inkSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.mono(size: 12, color: mc.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// 可折叠设置分组；默认展开，折叠只影响显示，不影响已填写的值。
class _SettingsSectionCard extends StatefulWidget {
  const _SettingsSectionCard({
    required this.title,
    required this.children,
    this.icon,
  });

  final String title;
  final List<Widget> children;
  final IconData? icon;

  @override
  State<_SettingsSectionCard> createState() => _SettingsSectionCardState();
}

class _SettingsSectionCardState extends State<_SettingsSectionCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final motionDuration = MeridianMotion.duration(
      context,
      MeridianMotion.medium1,
    );
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      radius: 16,
      padding: EdgeInsets.all(MeridianTheme.isCompact(context) ? 16 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: MeridianSectionHeader(
                  title: widget.title,
                  icon: widget.icon,
                  iconColor: colorScheme.primary,
                  trailing: AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: motionDuration,
                    curve: MeridianMotion.emphasizedDecelerate,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
          MeridianExpandable(
            expanded: _expanded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 16),
                ...widget.children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 统一设置行：左侧标题与说明固定左对齐，右侧控件（开关）对齐到卡片右缘。
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.title,
    this.subtitle,
    required this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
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
                    color: colorScheme.onSurface,
                  ),
                ),
                if (subtitle case final sub? when sub.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    sub,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: mc.inkSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
    if (onTap == null) return row;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
