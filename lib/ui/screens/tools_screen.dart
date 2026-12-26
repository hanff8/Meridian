import 'package:flutter/material.dart';

import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../shell/meridian_shell.dart' show MeridianTab;
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import 'connections_screen.dart';
import 'dns_query_screen.dart';
import 'logs_screen.dart';
import 'routing_screen.dart';
import 'rule_set_store_screen.dart';
import 'settings_screen.dart';
import 'substore_screen.dart';
import 'template_deploy_screen.dart';
import 'theme_gallery_screen.dart';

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
            toolbarHeight: 52,
            title: Text(
              tab.label,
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
            child: SafeArea(child: _standalonePage(tab)),
          ),
        ),
      ),
    );
  }

  Widget _standalonePage(MeridianTab tab) => switch (tab) {
        MeridianTab.connections => ConnectionsScreen(controller: controller),
        MeridianTab.logs => LogsScreen(controller: controller),
        MeridianTab.dnsQuery => DnsQueryScreen(controller: controller),
        MeridianTab.routing => RoutingScreen(
            controller: controller,
            onOpenRuleSets: onOpenTab == null
                ? null
                : () => onOpenTab!(MeridianTab.ruleSets),
          ),
        MeridianTab.ruleSets => RuleSetStoreScreen(controller: controller),
        MeridianTab.templateDeploy =>
          TemplateDeployScreen(controller: controller),
        MeridianTab.substore => SubStoreScreen(controller: controller),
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
    return SingleChildScrollView(
      padding: MeridianTheme.pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianPageHeader(title: '工具'),
          const SizedBox(height: 14),
          _ToolGroup(
            title: '诊断与监控',
            children: [
              _ToolTile(
                icon: Icons.swap_horiz_rounded,
                title: '请求',
                subtitle: '连接与 DNS 查询监控、历史记录与快速分流',
                onTap: () => _open(context, MeridianTab.connections),
              ),
              _ToolTile(
                icon: Icons.terminal_rounded,
                title: '内核日志',
                subtitle: '运行事件、级别过滤与日志导出',
                onTap: () => _open(context, MeridianTab.logs),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ToolGroup(
            title: '分流与配置',
            children: [
              _ToolTile(
                icon: Icons.alt_route_rounded,
                title: '路由与 DNS',
                subtitle: 'DNS 服务器与分流规则',
                onTap: () => _open(context, MeridianTab.routing),
              ),
              _ToolTile(
                icon: Icons.rule_folder_outlined,
                title: '规则集',
                subtitle: '规则集商店、官方库同步与本地缓存管理',
                onTap: () => _open(context, MeridianTab.ruleSets),
              ),
              _ToolTile(
                icon: Icons.cloud_upload_outlined,
                title: '模板与部署',
                subtitle: '配置草稿生成与 OpenWrt 推送',
                onTap: () => _open(context, MeridianTab.templateDeploy),
              ),
              _ToolTile(
                icon: Icons.storefront_outlined,
                title: 'Sub-Store',
                subtitle: '内置完整 Sub-Store 后端与订阅管理',
                onTap: () => _open(context, MeridianTab.substore),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ToolGroup(
            title: '应用与核心',
            children: [
              _ToolTile(
                icon: Icons.palette_outlined,
                title: '外观与主题',
                subtitle: 'Material 3 / Liquid Glass 风格与背景氛围预览',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ThemeGalleryScreen(controller: controller),
                  ),
                ),
              ),
              _ToolTile(
                icon: Icons.settings_outlined,
                title: '设置',
                subtitle: '软件偏好与本机内核运行（端口、TUN、引擎）',
                onTap: () => _open(context, MeridianTab.settings),
              ),
              if (AppSettings.isMobileHost)
                _ToolTile(
                  icon: Icons.info_outline_rounded,
                  title: '核心版本信息',
                  subtitle: '查看内置 sing-box 版本与设备架构',
                  onTap: () => showMeridianDialog<void>(
                    context: context,
                    builder: (_) => _KernelInfoDialog(controller: controller),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolGroup extends StatelessWidget {
  const _ToolGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        MeridianCard(
          radius: 16,
          padding: const EdgeInsets.symmetric(vertical: 4),
          backgroundColor: colorScheme.surfaceContainerLow,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 62,
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ToolTile extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    return Semantics(
      button: true,
      label: title,
      child: InkWell(
        onTap: onTap,
        hoverColor: mc.surfaceHover,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    icon,
                    size: 19,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: mc.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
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

    return MeridianDialog(
      title: '核心版本信息',
      icon: Icons.memory_rounded,
      maxWidth: 420,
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
