import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import 'kernel_configs_screen.dart';
import 'subscriptions_screen.dart';

/// 移动端底部 4 Tab 中的「配置」入口：顶部双子页签清晰拆分「订阅」与「内核配置」。
class MobileConfigHubScreen extends StatefulWidget {
  const MobileConfigHubScreen({
    super.key,
    required this.controller,
    this.initialIndex = 0,
    this.onOpenRouting,
    this.onOpenDeploy,
  });

  final AppController controller;
  final int initialIndex;
  final VoidCallback? onOpenRouting;
  final VoidCallback? onOpenDeploy;

  @override
  State<MobileConfigHubScreen> createState() => _MobileConfigHubScreenState();
}

class _MobileConfigHubScreenState extends State<MobileConfigHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialIndex.clamp(0, 1),
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      children: [
        Material(
          color: mc.surface,
          child: Column(
            children: [
              TabBar(
                controller: _tabController,
                labelColor: mc.accent,
                unselectedLabelColor: mc.inkSecondary,
                indicatorColor: mc.accent,
                indicatorWeight: 2.5,
                tabs: const [
                  Tab(text: '订阅'),
                  Tab(text: '内核配置'),
                ],
              ),
              Divider(height: 1, color: mc.border),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              SubscriptionsScreen(
                controller: widget.controller,
                embedded: true,
              ),
              KernelConfigsScreen(
                controller: widget.controller,
                embedded: true,
                onOpenRouting: widget.onOpenRouting,
                onOpenDeploy: widget.onOpenDeploy,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
