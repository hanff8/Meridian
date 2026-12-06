import 'package:flutter/material.dart';

import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../shell/meridian_shell.dart' show MeridianTab;
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import 'dns_query_screen.dart';
import 'logs_screen.dart';
import 'routing_screen.dart';
import 'settings_screen.dart';
import 'template_deploy_screen.dart';

/// 移动端二级功能聚合页。
///
/// 底部导航只保留 5 个高频入口，其余页面统一从这里进入。每个入口都用
/// 带 AppBar 返回键的普通路由打开，因此不依赖壳层的选中索引，也不会越界。
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key, required this.controller, this.onOpenTab});

  final AppController controller;

  /// 壳层注入的跳转；为 null 时本页自行压栈（独立渲染与测试场景）。
  final void Function(MeridianTab tab)? onOpenTab;

  void _open(BuildContext context, MeridianTab tab) {
    final open = onOpenTab;
    if (open != null) {
      open(tab);
      return;
    }
    _pushStandalone(context, tab);
  }

  void _pushStandalone(BuildContext context, MeridianTab tab) {
    final mc = context.mc;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: mc.canvas,
          appBar: AppBar(
            backgroundColor: mc.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            title: Text(
              tab.label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: mc.inkPrimary,
              ),
            ),
          ),
          body: SafeArea(child: _standalonePage(tab)),
        ),
      ),
    );
  }

  Widget _standalonePage(MeridianTab tab) => switch (tab) {
        MeridianTab.logs => LogsScreen(controller: controller),
        MeridianTab.dnsQuery => DnsQueryScreen(controller: controller),
        MeridianTab.routing => RoutingScreen(controller: controller),
        MeridianTab.templateDeploy =>
          TemplateDeployScreen(controller: controller),
        MeridianTab.settings => SettingsScreen(
            controller: controller,
            onOpenRouting: onOpenTab == null
                ? null
                : () => onOpenTab!(MeridianTab.routing),
          ),
        _ => const SizedBox.shrink(),
      };

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianPageHeader(
            title: '工具',
            subtitle: '诊断、分流与核心能力都收纳在这里，不常用的入口不再挤占底部导航',
          ),
          const SizedBox(height: 16),
          _ToolGroup(
            title: '诊断与监控',
            icon: Icons.monitor_heart_outlined,
            children: [
              _ToolTile(
                icon: Icons.terminal_rounded,
                title: '内核日志',
                subtitle: '查看 sing-box 运行日志、过滤级别与实时追踪',
                onTap: () => _open(context, MeridianTab.logs),
              ),
              _ToolTile(
                icon: Icons.travel_explore_rounded,
                title: 'DNS 查询',
                subtitle: '对指定域名发起解析并查看命中的 DNS 服务器',
                onTap: () => _open(context, MeridianTab.dnsQuery),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ToolGroup(
            title: '分流与配置',
            icon: Icons.alt_route_rounded,
            children: [
              _ToolTile(
                icon: Icons.alt_route_rounded,
                title: '路由与 DNS',
                subtitle: '客户端全局覆写：DNS 服务器、规则与最终出口',
                onTap: () => _open(context, MeridianTab.routing),
              ),
              _ToolTile(
                icon: Icons.cloud_upload_outlined,
                title: '模板与部署',
                subtitle: '生成配置草稿、编辑路由并推送到 OpenWrt 设备',
                onTap: () => _open(context, MeridianTab.templateDeploy),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ToolGroup(
            title: '应用与核心',
            icon: Icons.memory_rounded,
            children: [
              _ToolTile(
                icon: Icons.settings_outlined,
                title: '核心设置',
                subtitle: '端口、TUN、测速与内核驱动参数',
                onTap: () => _open(context, MeridianTab.settings),
              ),
              if (AppSettings.isMobileHost)
                _ToolTile(
                  icon: Icons.info_outline_rounded,
                  title: '核心版本信息',
                  subtitle: '只读展示随应用打包的 sing-box 内核版本与架构',
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (_) => _KernelInfoDialog(controller: controller),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '桌面端可在「核心设置」内直接下载与替换内核版本。',
            style: TextStyle(fontSize: 11.5, height: 1.6, color: mc.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _ToolGroup extends StatelessWidget {
  const _ToolGroup({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: Row(
              children: [
                Icon(icon, size: 16, color: mc.accent),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: mc.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, color: mc.borderSubtle),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _ToolTile extends StatefulWidget {
  const _ToolTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_ToolTile> createState() => _ToolTileState();
}

class _ToolTileState extends State<_ToolTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      button: true,
      label: widget.title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: _hovered ? mc.surfaceHover : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: mc.accentSoft,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: Icon(widget.icon, size: 18, color: mc.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: mc.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: mc.inkMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Android 只读内核摘要：版本来自原生桥接，ABI 走 `getDeviceAbi`。
class _KernelInfoDialog extends StatelessWidget {
  const _KernelInfoDialog({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final status = controller.engineStatus;
    final version =
        status.coreVersion.isEmpty ? '随应用打包' : status.coreVersion;

    return AlertDialog(
      title: const Text('核心版本信息'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _infoRow(mc, '驱动', controller.mobileEngine.driverLabel),
          const SizedBox(height: 8),
          _infoRow(mc, 'sing-box', version),
          const SizedBox(height: 8),
          FutureBuilder<String>(
            future: controller.mobileEngine.getDeviceAbi(),
            builder: (context, snapshot) => _infoRow(
              mc,
              '设备 ABI',
              snapshot.data?.isNotEmpty == true ? snapshot.data! : '由原生端提供',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '移动端内核由 gomobile 随安装包一起分发，不支持在应用内下载或替换。',
            style: TextStyle(fontSize: 11.5, height: 1.5, color: mc.inkMuted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _infoRow(MeridianColors mc, String label, String value) {
    return Row(
      children: [
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: mc.inkSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: MeridianTheme.mono(size: 12.5, color: mc.inkPrimary),
          ),
        ),
      ],
    );
  }
}
