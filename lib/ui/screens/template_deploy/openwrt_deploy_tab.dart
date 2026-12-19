import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/route_editor.dart';
import '../../../core/deploy/openwrt_deployer.dart';
import '../../../core/models/deploy_settings.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

/// 一次 OpenWrt 操作的执行结果（已在记录前完成密码脱敏）。
class TemplateDeployOutcome {
  const TemplateDeployOutcome({
    required this.label,
    required this.success,
    this.exitCode,
    required this.stdout,
    required this.stderr,
    this.serviceState,
    this.remoteLogs = '',
  });

  final String label;
  final bool success;
  final int? exitCode;
  final String stdout;
  final String stderr;
  final OpenWrtServiceState? serviceState;
  final String remoteLogs;
}

/// 页签 3「OpenWrt 部署」：顶部设备预设条 + 响应式双栏部署台。
///
/// 宽屏左栏是「待推送配置摘要卡」与 SSH 连接表单，右栏是分组的部署 / 服务控制与
/// 终端风格执行结果台；窄屏退化为单列堆叠。
class OpenWrtDeployTab extends StatelessWidget {
  const OpenWrtDeployTab({
    super.key,
    required this.hostController,
    required this.portController,
    required this.userController,
    required this.passwordController,
    required this.pathController,
    required this.serviceController,
    required this.enabled,
    required this.deploying,
    required this.outcome,
    required this.presets,
    required this.activePresetId,
    required this.autoBackup,
    required this.onAutoBackupChanged,
    required this.onSelectPreset,
    required this.onSavePreset,
    required this.onDeletePreset,
    required this.onSaveSettings,
    required this.onTestConnection,
    required this.onPushAndStart,
    required this.onPushConfig,
    required this.onPreview,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
    required this.onStatus,
    this.draftJson = '',
    this.draftName = '',
    this.isManualDraft = false,
    this.transportHint = '',
    this.onClearOutcome,
    this.onJumpToGenerator,
  });

  final TextEditingController hostController;
  final TextEditingController portController;
  final TextEditingController userController;
  final TextEditingController passwordController;
  final TextEditingController pathController;
  final TextEditingController serviceController;
  final bool enabled;
  final bool deploying;
  final TemplateDeployOutcome? outcome;
  final List<OpenWrtDevicePreset> presets;
  final String activePresetId;
  final bool autoBackup;
  final ValueChanged<bool> onAutoBackupChanged;
  final ValueChanged<String> onSelectPreset;
  final VoidCallback onSavePreset;
  final ValueChanged<String> onDeletePreset;
  final VoidCallback onSaveSettings;
  final VoidCallback onTestConnection;
  final VoidCallback onPushAndStart;
  final VoidCallback onPushConfig;
  final VoidCallback onPreview;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onRestart;
  final VoidCallback onStatus;
  final String draftJson;
  final String draftName;
  final bool isManualDraft;
  final String transportHint;
  final VoidCallback? onClearOutcome;
  final VoidCallback? onJumpToGenerator;

  @override
  Widget build(BuildContext context) {
    final presetBar = _DevicePresetBar(
      presets: presets,
      activePresetId: activePresetId,
      enabled: enabled,
      onSelectPreset: onSelectPreset,
      onSavePreset: onSavePreset,
      onDeletePreset: onDeletePreset,
    );
    final summaryCard = _DraftDeploySummaryCard(
      draftJson: draftJson,
      draftName: draftName,
      isManualDraft: isManualDraft,
      enabled: enabled,
      onPreview: onPreview,
      onJumpToGenerator: onJumpToGenerator,
    );
    final connectionCard = _ConnectionCard(
      hostController: hostController,
      portController: portController,
      userController: userController,
      passwordController: passwordController,
      pathController: pathController,
      serviceController: serviceController,
      enabled: enabled,
      autoBackup: autoBackup,
      transportHint: transportHint,
      onAutoBackupChanged: onAutoBackupChanged,
      onSaveSettings: onSaveSettings,
      onTestConnection: onTestConnection,
    );
    final controlCard = _ControlCard(
      enabled: enabled,
      deploying: deploying,
      serviceState: outcome?.serviceState,
      onPushAndStart: onPushAndStart,
      onPushConfig: onPushConfig,
      onPreview: onPreview,
      onStart: onStart,
      onStop: onStop,
      onRestart: onRestart,
      onStatus: onStatus,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1020;
        final hPad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
        if (!wide) {
          return ListView(
            primary: false,
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              presetBar,
              const SizedBox(height: 12),
              summaryCard,
              const SizedBox(height: 12),
              connectionCard,
              const SizedBox(height: 12),
              controlCard,
              const SizedBox(height: 12),
              _ResultCard(
                outcome: outcome,
                fillHeight: false,
                onClearOutcome: onClearOutcome,
              ),
            ],
          );
        }
        final leftWidth = (constraints.maxWidth - hPad * 2 - 16) * 0.46;
        return Padding(
          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              presetBar,
              const SizedBox(height: 12),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: leftWidth,
                      child: ListView(
                        primary: false,
                        padding: EdgeInsets.zero,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        children: [
                          summaryCard,
                          const SizedBox(height: 12),
                          connectionCard,
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          controlCard,
                          const SizedBox(height: 12),
                          Expanded(
                            child: _ResultCard(
                              outcome: outcome,
                              fillHeight: true,
                              onClearOutcome: onClearOutcome,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 顶部设备预设条：对齐 Tab 1 方案预设栏的 M3 surface 风格。
class _DevicePresetBar extends StatelessWidget {
  const _DevicePresetBar({
    required this.presets,
    required this.activePresetId,
    required this.enabled,
    required this.onSelectPreset,
    required this.onSavePreset,
    required this.onDeletePreset,
  });

  final List<OpenWrtDevicePreset> presets;
  final String activePresetId;
  final bool enabled;
  final ValueChanged<String> onSelectPreset;
  final VoidCallback onSavePreset;
  final ValueChanged<String> onDeletePreset;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mc = context.mc;
    final titleGroup = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.router_outlined,
            size: 16,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '设备预设',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
        ),
      ],
    );

    final chips = presets.isEmpty
        ? Text(
            '尚无设备预设，填写下方连接信息后可保存。',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
          )
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < presets.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(
                      presets[i].name,
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                    selected: presets[i].id == activePresetId,
                    onSelected: enabled
                        ? (_) => onSelectPreset(presets[i].id)
                        : null,
                  ),
                ],
              ],
            ),
          );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        TemplateDeployActionButton(
          label: '保存为预设',
          icon: Icons.bookmark_add_outlined,
          compact: true,
          onPressed: enabled ? onSavePreset : null,
        ),
        if (activePresetId.isNotEmpty)
          TemplateDeployActionButton(
            label: '删除当前预设',
            icon: Icons.bookmark_remove_outlined,
            compact: true,
            tone: mc.danger,
            onPressed: enabled ? () => onDeletePreset(activePresetId) : null,
          ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 680) {
            return Row(
              children: [
                titleGroup,
                const SizedBox(width: 12),
                Expanded(child: chips),
                const SizedBox(width: 12),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  titleGroup,
                  const Spacer(),
                ],
              ),
              const SizedBox(height: 8),
              chips,
              const SizedBox(height: 8),
              actions,
            ],
          );
        },
      ),
    );
  }
}

/// 待推送配置摘要卡：在推送前展示草稿节点/策略组/规则/入站与网关兼容性。
class _DraftDeploySummaryCard extends StatelessWidget {
  const _DraftDeploySummaryCard({
    required this.draftJson,
    required this.draftName,
    required this.isManualDraft,
    required this.enabled,
    required this.onPreview,
    required this.onJumpToGenerator,
  });

  final String draftJson;
  final String draftName;
  final bool isManualDraft;
  final bool enabled;
  final VoidCallback onPreview;
  final VoidCallback? onJumpToGenerator;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final summary = summarizeDraftConfig(draftJson);
    final sourceLabel = isManualDraft ? '手动草稿' : draftName.trim();

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '待推送配置',
            icon: Icons.inventory_2_outlined,
            threshold: 420,
            badge: MeridianPill(
              text: summary.valid ? 'JSON 合法' : 'JSON 无效',
              fg: summary.valid ? mc.signalUp : mc.danger,
              bg: summary.valid ? mc.signalUpSoft : mc.dangerSoft,
              borderColor: (summary.valid ? mc.signalUp : mc.danger).withValues(
                alpha: 0.4,
              ),
              icon: summary.valid
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              mono: false,
            ),
            trailing: [
              if (onJumpToGenerator != null)
                TemplateDeployActionButton(
                  label: '返回编辑',
                  icon: Icons.edit_outlined,
                  compact: true,
                  onPressed: enabled ? onJumpToGenerator : null,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (sourceLabel.isNotEmpty)
                MeridianPill(
                  text: sourceLabel,
                  fg: isManualDraft ? mc.warning : mc.accent,
                  bg: isManualDraft ? mc.warningSoft : mc.accentSoft,
                  icon: isManualDraft
                      ? Icons.edit_note_rounded
                      : Icons.description_outlined,
                  mono: false,
                ),
              if (summary.valid) ...[
                MeridianPill(text: '节点 ${summary.nodeCount}', mono: false),
                MeridianPill(text: '策略组 ${summary.groupCount}', mono: false),
                MeridianPill(
                  text: '路由规则 ${summary.routeRuleCount}',
                  mono: false,
                ),
                if (summary.hasTun)
                  MeridianPill(
                    text: 'TUN',
                    fg: mc.signalUp,
                    bg: mc.signalUpSoft,
                    mono: true,
                  ),
                if (summary.hasTProxy)
                  MeridianPill(
                    text: 'TProxy',
                    fg: mc.signalUp,
                    bg: mc.signalUpSoft,
                    mono: true,
                  ),
                if (summary.hasMixed)
                  const MeridianPill(text: 'Mixed', mono: true),
              ] else if (summary.error != null)
                Text(
                  summary.error!,
                  style: TextStyle(fontSize: 12, color: mc.danger),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined, size: 15, color: mc.inkMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '推送前将自动剥离本机控制面凭据并保留远端路径配置',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.45,
                    color: mc.inkMuted,
                  ),
                ),
              ),
            ],
          ),
          if (summary.valid && !summary.routerFriendly) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: mc.warningSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: mc.warning.withValues(alpha: 0.45)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: mc.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      summary.routerHint,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatefulWidget {
  const _ConnectionCard({
    required this.hostController,
    required this.portController,
    required this.userController,
    required this.passwordController,
    required this.pathController,
    required this.serviceController,
    required this.enabled,
    required this.autoBackup,
    required this.transportHint,
    required this.onAutoBackupChanged,
    required this.onSaveSettings,
    required this.onTestConnection,
  });

  final TextEditingController hostController;
  final TextEditingController portController;
  final TextEditingController userController;
  final TextEditingController passwordController;
  final TextEditingController pathController;
  final TextEditingController serviceController;
  final bool enabled;
  final bool autoBackup;
  final String transportHint;
  final ValueChanged<bool> onAutoBackupChanged;
  final VoidCallback onSaveSettings;
  final VoidCallback onTestConnection;

  @override
  State<_ConnectionCard> createState() => _ConnectionCardState();
}

class _ConnectionCardState extends State<_ConnectionCard> {
  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final enabled = widget.enabled;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '连接设置',
            icon: Icons.terminal_rounded,
            trailing: [
              TemplateDeployActionButton(
                label: '保存设置',
                icon: Icons.save_outlined,
                compact: true,
                onPressed: enabled ? widget.onSaveSettings : null,
              ),
              TemplateDeployActionButton(
                label: '连通性测试',
                icon: Icons.link_outlined,
                compact: true,
                onPressed: enabled ? widget.onTestConnection : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '填写设备地址与认证信息，设置仅保存在本机。',
            style: TextStyle(fontSize: 11, height: 1.45, color: mc.inkMuted),
          ),
          if (widget.transportHint.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: mc.borderSubtle),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.vpn_key_outlined, size: 14, color: mc.inkMuted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.transportHint,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 460) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TemplateDeployField(
                      controller: widget.hostController,
                      label: '主机地址',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: widget.portController,
                      label: 'SSH 端口',
                      enabled: enabled,
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: widget.userController,
                      label: '用户名',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: widget.passwordController,
                      label: '密码',
                      enabled: enabled,
                      obscureText: true,
                      hintText: '留空则使用 SSH 密钥认证',
                      helperText: '仅保存在本机，请勿在公共设备保存',
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: widget.pathController,
                      label: '远端配置路径',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: widget.serviceController,
                      label: '服务名',
                      enabled: enabled,
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: TemplateDeployField(
                          controller: widget.hostController,
                          label: '主机地址',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 1,
                        child: TemplateDeployField(
                          controller: widget.portController,
                          label: 'SSH 端口',
                          enabled: enabled,
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TemplateDeployField(
                          controller: widget.userController,
                          label: '用户名',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TemplateDeployField(
                          controller: widget.passwordController,
                          label: '密码',
                          enabled: enabled,
                          obscureText: true,
                          hintText: '留空则使用 SSH 密钥认证',
                          helperText: '仅保存在本机，请勿在公共设备保存',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TemplateDeployField(
                          controller: widget.pathController,
                          label: '远端配置路径',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TemplateDeployField(
                          controller: widget.serviceController,
                          label: '服务名',
                          enabled: enabled,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          Divider(height: 20, thickness: 1, color: mc.borderSubtle),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: widget.autoBackup,
            onChanged: enabled
                ? (value) => widget.onAutoBackupChanged(value ?? true)
                : null,
            title: const Text(
              '推送前自动备份路由器原配置',
              style: TextStyle(fontSize: 12.5),
            ),
            subtitle: Text(
              '关闭后推送配置将直接覆盖远端文件，不保留备份',
              style: TextStyle(fontSize: 11, color: mc.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlCard extends StatelessWidget {
  const _ControlCard({
    required this.enabled,
    required this.deploying,
    required this.serviceState,
    required this.onPushAndStart,
    required this.onPushConfig,
    required this.onPreview,
    required this.onStart,
    required this.onStop,
    required this.onRestart,
    required this.onStatus,
  });

  final bool enabled;
  final bool deploying;
  final OpenWrtServiceState? serviceState;
  final VoidCallback onPushAndStart;
  final VoidCallback onPushConfig;
  final VoidCallback onPreview;
  final VoidCallback onStart;
  final VoidCallback onStop;
  final VoidCallback onRestart;
  final VoidCallback onStatus;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '部署与服务控制',
            icon: Icons.rocket_launch_outlined,
            trailing: [
              if (serviceState != null)
                _ServiceStatePill(state: serviceState!),
              if (deploying)
                MeridianPill(
                  text: '执行中…',
                  fg: mc.accent,
                  bg: mc.accentSoft,
                  borderColor: mc.accent.withValues(alpha: 0.4),
                  icon: Icons.sync_rounded,
                  mono: false,
                ),
            ],
          ),
          const SizedBox(height: 14),
          const _GroupLabel(text: '配置部署'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TemplateDeployActionButton(
                label: '推送并启动',
                icon: Icons.rocket_launch_outlined,
                filled: true,
                busy: deploying,
                onPressed: enabled ? onPushAndStart : null,
              ),
              TemplateDeployActionButton(
                label: '推送配置',
                icon: Icons.cloud_upload_outlined,
                onPressed: enabled ? onPushConfig : null,
              ),
              TemplateDeployActionButton(
                label: '预览配置',
                icon: Icons.visibility_outlined,
                onPressed: enabled ? onPreview : null,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 1, color: mc.borderSubtle),
          const SizedBox(height: 14),
          const _GroupLabel(text: '远端服务控制'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TemplateDeployActionButton(
                label: '启动',
                icon: Icons.play_arrow_outlined,
                onPressed: enabled ? onStart : null,
              ),
              TemplateDeployActionButton(
                label: '重启',
                icon: Icons.restart_alt_outlined,
                tone: mc.warning,
                onPressed: enabled ? onRestart : null,
              ),
              TemplateDeployActionButton(
                label: '停止',
                icon: Icons.stop_circle_outlined,
                tone: mc.danger,
                onPressed: enabled ? onStop : null,
              ),
              TemplateDeployActionButton(
                label: '查询状态',
                icon: Icons.monitor_heart_outlined,
                onPressed: enabled ? onStatus : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        color: mc.inkMuted,
      ),
    );
  }
}

enum _ConsoleFilter { all, stdout, stderr, logs }

class _ResultCard extends StatefulWidget {
  const _ResultCard({
    required this.outcome,
    required this.fillHeight,
    required this.onClearOutcome,
  });

  final TemplateDeployOutcome? outcome;
  final bool fillHeight;
  final VoidCallback? onClearOutcome;

  @override
  State<_ResultCard> createState() => _ResultCardState();
}

class _ResultCardState extends State<_ResultCard> {
  _ConsoleFilter _filter = _ConsoleFilter.all;

  String _formatForCopy(TemplateDeployOutcome result) {
    final buf = StringBuffer()
      ..writeln(
        '${result.label}：${result.success ? '成功' : '失败'}'
        '${result.exitCode == null ? '' : '（退出码 ${result.exitCode}）'}',
      )
      ..writeln('\n[标准输出]\n${result.stdout.isEmpty ? '（空）' : result.stdout}')
      ..writeln('\n[错误输出]\n${result.stderr.isEmpty ? '（空）' : result.stderr}');
    if (result.remoteLogs.trim().isNotEmpty) {
      buf.writeln('\n[路由器日志]\n${result.remoteLogs}');
    }
    return buf.toString().trim();
  }

  Future<void> _copyOutcome(TemplateDeployOutcome result) async {
    await Clipboard.setData(ClipboardData(text: _formatForCopy(result)));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('已复制执行输出'),
        duration: Duration(milliseconds: 1400),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final result = widget.outcome;
    final hasLogs = result != null && result.remoteLogs.trim().isNotEmpty;
    final effectiveFilter =
        (!hasLogs && _filter == _ConsoleFilter.logs) ? _ConsoleFilter.all : _filter;

    final trailing = <Widget>[
      if (result != null)
        MeridianPill(
          text: result.exitCode == null
              ? (result.success ? '成功' : '失败')
              : '${result.success ? '成功' : '失败'} · 退出码 ${result.exitCode}',
          fg: result.success ? mc.signalUp : mc.danger,
          bg: result.success ? mc.signalUpSoft : mc.dangerSoft,
          borderColor: (result.success ? mc.signalUp : mc.danger).withValues(
            alpha: 0.4,
          ),
          icon: result.success
              ? Icons.check_circle_outline
              : Icons.error_outline,
          mono: false,
        ),
      if (result != null)
        TemplateDeployActionButton(
          label: '复制输出',
          icon: Icons.copy_outlined,
          compact: true,
          onPressed: () => _copyOutcome(result),
        ),
      if (result != null && widget.onClearOutcome != null)
        TemplateDeployActionButton(
          label: '清空',
          icon: Icons.delete_sweep_outlined,
          compact: true,
          onPressed: widget.onClearOutcome,
        ),
    ];

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '执行结果',
            icon: Icons.receipt_long_outlined,
            trailing: trailing,
          ),
          if (result != null) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_ConsoleFilter>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  const ButtonSegment(
                    value: _ConsoleFilter.all,
                    label: Text('全部'),
                  ),
                  const ButtonSegment(
                    value: _ConsoleFilter.stdout,
                    label: Text('标准输出'),
                  ),
                  const ButtonSegment(
                    value: _ConsoleFilter.stderr,
                    label: Text('错误输出'),
                  ),
                  if (hasLogs)
                    const ButtonSegment(
                      value: _ConsoleFilter.logs,
                      label: Text('路由器日志'),
                    ),
                ],
                selected: {effectiveFilter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
            ),
          ],
        ],
      ),
    );

    const terminalBg = Color(0xFF10151C);
    const terminalBorder = Color(0xFF25303F);
    const terminalFg = Color(0xFFE2E8F0);
    const terminalMuted = Color(0xFF94A3B8);

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: result == null ? mc.surfaceRecessed : terminalBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: result == null ? mc.border : terminalBorder,
          ),
        ),
        child: result == null
            ? const _EmptyOutcome()
            : SelectionArea(
                child: SingleChildScrollView(
                  child: _OutcomeBody(
                    outcome: result,
                    filter: effectiveFilter,
                    fg: terminalFg,
                    muted: terminalMuted,
                    divider: terminalBorder,
                  ),
                ),
              ),
      ),
    );

    return MeridianCard(
      surface: MeridianCardSurface.solid,
      padding: EdgeInsets.zero,
      child: widget.fillHeight
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Expanded(child: body),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, body],
            ),
    );
  }
}

class _EmptyOutcome extends StatelessWidget {
  const _EmptyOutcome();

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 26,
            color: mc.inkMuted.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 8),
          Text('尚无操作记录。', style: TextStyle(fontSize: 12, color: mc.inkMuted)),
        ],
      ),
    );
  }
}

class _OutcomeBody extends StatelessWidget {
  const _OutcomeBody({
    required this.outcome,
    required this.filter,
    required this.fg,
    required this.muted,
    required this.divider,
  });

  final TemplateDeployOutcome outcome;
  final _ConsoleFilter filter;
  final Color fg;
  final Color muted;
  final Color divider;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final statusColor = outcome.success ? mc.signalUp : mc.danger;
    final showStdout =
        filter == _ConsoleFilter.all || filter == _ConsoleFilter.stdout;
    final showStderr =
        filter == _ConsoleFilter.all || filter == _ConsoleFilter.stderr;
    final showLogs =
        (filter == _ConsoleFilter.all || filter == _ConsoleFilter.logs) &&
        outcome.remoteLogs.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              outcome.success
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              size: 16,
              color: statusColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${outcome.label}：${outcome.success ? '成功' : '失败'}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: statusColor,
                ),
              ),
            ),
            if (outcome.exitCode != null) ...[
              Text('退出码', style: TextStyle(fontSize: 11.5, color: muted)),
              const SizedBox(width: 5),
              Text(
                outcome.exitCode.toString(),
                style: MeridianTheme.tabular(size: 12, color: fg),
              ),
            ],
          ],
        ),
        if (showStdout) ...[
          const SizedBox(height: 10),
          _LogBlock(
            title: '标准输出',
            text: outcome.stdout.isEmpty ? '（空）' : outcome.stdout,
            fg: fg,
            muted: muted,
          ),
        ],
        if (showStderr) ...[
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: divider),
          const SizedBox(height: 10),
          _LogBlock(
            title: '错误输出',
            text: outcome.stderr.isEmpty ? '（空）' : outcome.stderr,
            fg: outcome.stderr.isEmpty ? muted : const Color(0xFFFCA5A5),
            muted: muted,
          ),
        ],
        if (filter == _ConsoleFilter.all && outcome.serviceState != null) ...[
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: divider),
          const SizedBox(height: 10),
          _ServiceStateLine(state: outcome.serviceState!, muted: muted),
        ],
        if (showLogs) ...[
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: divider),
          const SizedBox(height: 10),
          _LogBlock(
            title: '路由器内核日志（最近 20 行）',
            text: outcome.remoteLogs,
            fg: fg,
            muted: muted,
          ),
        ],
      ],
    );
  }
}

class _LogBlock extends StatelessWidget {
  const _LogBlock({
    required this.title,
    required this.text,
    required this.fg,
    required this.muted,
  });

  final String title;
  final String text;
  final Color fg;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$title：$text',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11.5, color: muted)),
          const SizedBox(height: 4),
          Text(text, style: MeridianTheme.mono(size: 11.5, color: fg)),
        ],
      ),
    );
  }
}

class _ServiceStatePill extends StatelessWidget {
  const _ServiceStatePill({required this.state});

  final OpenWrtServiceState state;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final (label, color) = switch (state) {
      OpenWrtServiceState.running => ('服务运行中', mc.signalUp),
      OpenWrtServiceState.stopped => ('服务已停止', mc.danger),
      OpenWrtServiceState.unknown => ('服务状态未知', mc.inkSecondary),
    };
    return MeridianPill(
      text: label,
      fg: color,
      icon: Icons.dns_outlined,
      mono: false,
    );
  }
}

class _ServiceStateLine extends StatelessWidget {
  const _ServiceStateLine({required this.state, required this.muted});

  final OpenWrtServiceState state;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final (label, color) = switch (state) {
      OpenWrtServiceState.running => ('运行中', mc.signalUp),
      OpenWrtServiceState.stopped => ('已停止', mc.danger),
      OpenWrtServiceState.unknown => ('未知', muted),
    };
    return Row(
      children: [
        Text('服务状态', style: TextStyle(fontSize: 11.5, color: muted)),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
