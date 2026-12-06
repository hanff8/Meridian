import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/engine/ffi_engine.dart';
import '../../core/engine/subprocess_engine.dart';
import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import 'routing_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _mixedPortCtrl;
  late TextEditingController _clashPortCtrl;
  late TextEditingController _tunMtuCtrl;
  late TextEditingController _remoteDnsCtrl;
  late TextEditingController _directDnsCtrl;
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
  late bool _bypassChina;
  late bool _allowLan;
  late String _logLevel;

  @override
  void initState() {
    super.initState();
    _focusNodes = <TextEditingController, FocusNode>{};
    _loadFromSettings(widget.controller.settings);
    widget.controller.addListener(_onControllerChanged);
  }

  void _loadFromSettings(AppSettings s) {
    _mixedPortCtrl = TextEditingController(text: '${s.mixedPort}');
    _clashPortCtrl = TextEditingController(text: '${s.clashApiPort}');
    _tunMtuCtrl = TextEditingController(text: '${s.tunMtu}');
    _remoteDnsCtrl = TextEditingController(text: s.remoteDns);
    _directDnsCtrl = TextEditingController(text: s.directDns);
    _testUrlCtrl = TextEditingController(text: s.latencyTestUrl);
    _latencyTimeoutCtrl = TextEditingController(text: '${s.latencyTimeoutMs}');
    _externalBinCtrl = TextEditingController(text: s.externalBinaryPath);
    _customLibCtrl = TextEditingController(text: s.customLibraryPath);
    _enginePref = s.enginePreference;
    _tunStack = s.tunStack;
    _tunStrictRoute = s.tunStrictRoute;
    _bypassChina = s.bypassLanAndChina;
    _allowLan = s.allowLan;
    _logLevel = s.logLevel;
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
    if (_syncField(_tunMtuCtrl, '${s.tunMtu}')) changed = true;
    if (_syncField(_remoteDnsCtrl, s.remoteDns)) changed = true;
    if (_syncField(_directDnsCtrl, s.directDns)) changed = true;
    if (_syncField(_testUrlCtrl, s.latencyTestUrl)) changed = true;
    if (_syncField(_latencyTimeoutCtrl, '${s.latencyTimeoutMs}')) changed = true;
    if (_syncField(_externalBinCtrl, s.externalBinaryPath)) changed = true;
    if (_syncField(_customLibCtrl, s.customLibraryPath)) changed = true;

    if (_enginePref != s.enginePreference ||
        _tunStack != s.tunStack ||
        _tunStrictRoute != s.tunStrictRoute ||
        _bypassChina != s.bypassLanAndChina ||
        _allowLan != s.allowLan ||
        _logLevel != s.logLevel) {
      _enginePref = s.enginePreference;
      _tunStack = s.tunStack;
      _tunStrictRoute = s.tunStrictRoute;
      _bypassChina = s.bypassLanAndChina;
      _allowLan = s.allowLan;
      _logLevel = s.logLevel;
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
    _tunMtuCtrl.dispose();
    _remoteDnsCtrl.dispose();
    _directDnsCtrl.dispose();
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
        int.tryParse(_latencyTimeoutCtrl.text.trim()) ?? current.latencyTimeoutMs;

    final updated = current.copyWith(
      mixedPort: mixedPort.clamp(1024, 65535),
      clashApiPort: clashPort.clamp(1024, 65535),
      tunMtu: mtu.clamp(1280, 65535),
      latencyTimeoutMs: latencyTimeout.clamp(1000, 30000),
      remoteDns: _remoteDnsCtrl.text.trim().isEmpty
          ? 'https://1.1.1.1/dns-query'
          : _remoteDnsCtrl.text.trim(),
      directDns: _directDnsCtrl.text.trim().isEmpty
          ? '223.5.5.5'
          : _directDnsCtrl.text.trim(),
      latencyTestUrl: _testUrlCtrl.text.trim().isEmpty
          ? 'https://www.gstatic.com/generate_204'
          : _testUrlCtrl.text.trim(),
      externalBinaryPath: _externalBinCtrl.text.trim(),
      customLibraryPath: _customLibCtrl.text.trim(),
      enginePreference: _enginePref,
      tunStack: _tunStack,
      tunStrictRoute: _tunStrictRoute,
      bypassLanAndChina: _bypassChina,
      allowLan: _allowLan,
      logLevel: _logLevel,
    );

    await widget.controller.updateSettings(updated, reloadCore: true);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('核心与网络参数已保存')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isMobile = AppSettings.isMobileHost;
    final detectedFfi = FfiSingBoxEngine.resolveLibraryPath(
      customPath: _customLibCtrl.text,
    );
    // 与运行时保持一致：只认显式路径与托管目录，不扫描 PATH。
    final detectedBin = SubprocessSingBoxEngine.resolveBinaryPath(
      customPath: _externalBinCtrl.text,
      managedDir: widget.controller.managedCoreDir,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: '核心参数与系统设置',
            subtitle: '调整 sing-box 运行驱动、入站监听、TUN 协议栈、防污染 DNS 与界面外观',
            actions: [
              FilledButton.icon(
                onPressed: _saveAll,
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('保存并应用'),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // DNS & 路由 快捷入口
          _SettingsSectionCard(
            title: 'DNS 与路由',
            icon: Icons.alt_route_rounded,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'DNS 设置 / DNS 规则 / 路由策略 / 路由规则',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: mc.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '在独立页面集中配置域名解析与出站路由规则',
                          style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            backgroundColor: mc.canvas,
                            appBar: AppBar(
                              backgroundColor: mc.surface,
                              surfaceTintColor: Colors.transparent,
                              elevation: 0,
                              title: Text(
                                'DNS 与路由',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ),
                            body: SafeArea(
                              child: RoutingScreen(
                                controller: widget.controller,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.alt_route_rounded, size: 17),
                    label: const Text('打开 DNS 与路由'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Appearance & Engine Section
          _SettingsSectionCard(
            title: '界面与核心驱动',
            icon: Icons.palette_outlined,
            children: [
              _SettingRow(
                title: '深海仪器盘暗色主题',
                subtitle: widget.controller.settings.darkMode
                    ? '当前：深海暗色高对比面板'
                    : '当前：冷调阳极铝浅色面板',
                trailing: Switch.adaptive(
                  value: widget.controller.settings.darkMode,
                  mouseCursor: SystemMouseCursors.click,
                  onChanged: (_) => widget.controller.toggleDarkMode(),
                ),
              ),
              if (!isMobile) ...[
                const SizedBox(height: 12),
                Divider(height: 1, color: mc.borderSubtle),
                const SizedBox(height: 12),
                Text(
                  '桌面端核心运行模式',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '运行中切换需断开重连后生效',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: mc.inkSecondary,
                  ),
                ),
                const SizedBox(height: 10),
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
                          style: const TextStyle(fontSize: 13),
                        ),
                        selected: _enginePref == pref,
                        onSelected: (_) => setState(() => _enginePref = pref),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                _DetectionStatusRow(
                  label: '内嵌动态库',
                  detected: detectedFfi != null,
                  detail: _displayPath(detectedFfi) ??
                      '未找到 (可通过 ./scripts/build_core.sh 构建)',
                ),
                const SizedBox(height: 10),
                _DetectionStatusRow(
                  label: '外部可执行文件',
                  detected: detectedBin != null,
                  detail: _displayPath(detectedBin) ??
                      '未找到核心，请到「核心管理」下载，或在此指定路径',
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customLibCtrl,
                        focusNode: _focusOf(_customLibCtrl),
                        decoration: const InputDecoration(
                          labelText: '自定义 libboxcore 动态库路径 (可选，重启后生效)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _externalBinCtrl,
                        focusNode: _focusOf(_externalBinCtrl),
                        decoration: const InputDecoration(
                          labelText: '自定义外部 sing-box 可执行路径 (可选)',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),

          // Inbound Ports & Control Plane
          _SettingsSectionCard(
            title: '入站端口与控制面',
            icon: Icons.settings_input_component_rounded,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _mixedPortCtrl,
                      focusNode: _focusOf(_mixedPortCtrl),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Mixed 混合代理端口 (HTTP + SOCKS5)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _clashPortCtrl,
                      focusNode: _focusOf(_clashPortCtrl),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Clash API 本地控制端口',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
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
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingRow(
                title: '允许局域网设备接入 (0.0.0.0)',
                subtitle: '开启后同一局域网下的手机或终端可共享当前设备代理端口',
                trailing: Switch.adaptive(
                  value: _allowLan,
                  mouseCursor: SystemMouseCursors.click,
                  onChanged: (v) => setState(() => _allowLan = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // TUN & Routing
          _SettingsSectionCard(
            title: 'TUN 虚拟网卡与路由策略',
            icon: Icons.vpn_lock_rounded,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<TunStack>(
                      isExpanded: true,
                      initialValue: _tunStack,
                      decoration:
                          const InputDecoration(labelText: 'TUN TCP/IP 协议栈'),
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
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _tunMtuCtrl,
                      focusNode: _focusOf(_tunMtuCtrl),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'TUN MTU'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _SettingRow(
                title: '绕过局域网与中国大陆地址 (CN Direct)',
                subtitle: '自动对私有网段、.cn 域名与常用国内服务启用本地直连与国内 DNS 解析',
                trailing: Switch.adaptive(
                  value: _bypassChina,
                  mouseCursor: SystemMouseCursors.click,
                  onChanged: (v) => setState(() => _bypassChina = v),
                ),
              ),
              const SizedBox(height: 10),
              _SettingRow(
                title: '严格路由防泄漏 (strict_route)',
                subtitle: '防止开启 TUN 时系统多网卡环境产生 DNS 或 UDP 旁路泄漏',
                trailing: Switch.adaptive(
                  value: _tunStrictRoute,
                  mouseCursor: SystemMouseCursors.click,
                  onChanged: (v) => setState(() => _tunStrictRoute = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // DNS & URL Test
          _SettingsSectionCard(
            title: 'DNS 解析与连通性探测',
            icon: Icons.dns_outlined,
            children: [
              // 两个 DNS 输入框并排时，窄屏下标签会被截断，「（仅影响生成
              // 配置）」这种关键说明恰好是被截掉的那半句，所以窄屏改为上下
              // 排列。协议前缀提示移到 helperText，避免和标签抢同一行。
              LayoutBuilder(
                builder: (context, constraints) {
                  final remote = TextField(
                    controller: _remoteDnsCtrl,
                    focusNode: _focusOf(_remoteDnsCtrl),
                    decoration: const InputDecoration(
                      labelText: '远程代理 DNS（仅影响生成配置）',
                      helperText: '支持 https://, tls://, udp',
                    ),
                  );
                  final direct = TextField(
                    controller: _directDnsCtrl,
                    focusNode: _focusOf(_directDnsCtrl),
                    decoration: const InputDecoration(
                      labelText: '国内直连 DNS（仅影响生成配置）',
                    ),
                  );
                  if (constraints.maxWidth < 620) {
                    return Column(
                      children: [
                        remote,
                        const SizedBox(height: 10),
                        direct,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: remote),
                      const SizedBox(width: 12),
                      Expanded(child: direct),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _testUrlCtrl,
                      focusNode: _focusOf(_testUrlCtrl),
                      decoration: const InputDecoration(
                        labelText: '延迟测速基准 URL (HTTP 204)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _latencyTimeoutCtrl,
                      focusNode: _focusOf(_latencyTimeoutCtrl),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '延迟测速超时 (ms)',
                        hintText: '1000 - 30000',
                      ),
                    ),
                  ),
                ],
              ),
            ],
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: mc.borderSubtle),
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
          const SizedBox(width: 10),
          Text(
            '$label:',
            style: TextStyle(
              fontSize: 11.5,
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
              style: MeridianTheme.mono(size: 11.5, color: mc.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({
    required this.title,
    required this.children,
    this.icon,
  });

  final String title;
  final List<Widget> children;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(title: title, icon: icon),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

/// 统一设置行：左侧标题与说明固定左对齐，右侧控件（开关）对齐到卡片右缘。
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget trailing;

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
        trailing,
      ],
    );
  }
}
