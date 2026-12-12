import 'package:flutter/material.dart';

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

/// 页签 3「OpenWrt 部署」：响应式双栏部署台。
///
/// 宽屏左栏是设备预设与连接表单，右栏是分组的部署 / 服务控制与实时执行
/// 结果终端；窄屏退化为单列堆叠，操作按钮按层级分组而不是平铺一大片。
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

  @override
  Widget build(BuildContext context) {
    final leftColumn = <Widget>[
      _PresetCard(
        presets: presets,
        activePresetId: activePresetId,
        enabled: enabled,
        onSelectPreset: onSelectPreset,
        onSavePreset: onSavePreset,
        onDeletePreset: onDeletePreset,
      ),
      const SizedBox(height: 12),
      _ConnectionCard(
        hostController: hostController,
        portController: portController,
        userController: userController,
        passwordController: passwordController,
        pathController: pathController,
        serviceController: serviceController,
        enabled: enabled,
        autoBackup: autoBackup,
        onAutoBackupChanged: onAutoBackupChanged,
        onSaveSettings: onSaveSettings,
        onTestConnection: onTestConnection,
      ),
    ];
    final controlCard = _ControlCard(
      enabled: enabled,
      deploying: deploying,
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
              ...leftColumn,
              const SizedBox(height: 12),
              controlCard,
              const SizedBox(height: 12),
              _ResultCard(outcome: outcome, fillHeight: false),
            ],
          );
        }
        final leftWidth = (constraints.maxWidth - 16) * 0.46;
        return Padding(
          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, hPad),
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
                  children: leftColumn,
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
                      child: _ResultCard(outcome: outcome, fillHeight: true),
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

class _PresetCard extends StatelessWidget {
  const _PresetCard({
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
    final mc = context.mc;
    return MeridianCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '设备预设',
            icon: Icons.router_outlined,
            trailing: [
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
                  onPressed: enabled
                      ? () => onDeletePreset(activePresetId)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (presets.isEmpty)
            Text(
              '尚无设备预设，填写下方连接信息后可保存为预设。',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in presets)
                  ChoiceChip(
                    label: Text(
                      preset.name,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: preset.id == activePresetId,
                    onSelected: enabled
                        ? (_) => onSelectPreset(preset.id)
                        : null,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.hostController,
    required this.portController,
    required this.userController,
    required this.passwordController,
    required this.pathController,
    required this.serviceController,
    required this.enabled,
    required this.autoBackup,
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
  final ValueChanged<bool> onAutoBackupChanged;
  final VoidCallback onSaveSettings;
  final VoidCallback onTestConnection;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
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
                onPressed: enabled ? onSaveSettings : null,
              ),
              TemplateDeployActionButton(
                label: '连通性测试',
                icon: Icons.link_outlined,
                compact: true,
                onPressed: enabled ? onTestConnection : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '填写设备地址与认证信息，设置仅保存在本机。',
            style: TextStyle(fontSize: 11, height: 1.45, color: mc.inkMuted),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 460) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TemplateDeployField(
                      controller: hostController,
                      label: '主机地址',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: portController,
                      label: 'SSH 端口',
                      enabled: enabled,
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: userController,
                      label: '用户名',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: passwordController,
                      label: '密码',
                      enabled: enabled,
                      obscureText: true,
                      helperText: '仅保存在本机，请勿在公共设备保存',
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: pathController,
                      label: '远端配置路径',
                      enabled: enabled,
                    ),
                    const SizedBox(height: 12),
                    TemplateDeployField(
                      controller: serviceController,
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
                          controller: hostController,
                          label: '主机地址',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 1,
                        child: TemplateDeployField(
                          controller: portController,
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
                          controller: userController,
                          label: '用户名',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TemplateDeployField(
                          controller: passwordController,
                          label: '密码',
                          enabled: enabled,
                          obscureText: true,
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
                          controller: pathController,
                          label: '远端配置路径',
                          enabled: enabled,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TemplateDeployField(
                          controller: serviceController,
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
            value: autoBackup,
            onChanged: enabled
                ? (value) => onAutoBackupChanged(value ?? true)
                : null,
            title: const Text(
              '推送前自动备份路由器原配置',
              style: TextStyle(fontSize: 12.5),
            ),
            subtitle: Text(
              '关闭后 deployAndStart 会跳过 cp 备份步骤',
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
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TemplateSectionHeaderWithTrailing(
            title: '部署与服务控制',
            icon: Icons.rocket_launch_outlined,
            trailing: [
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
          _GroupLabel(text: '配置部署'),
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
          _GroupLabel(text: '远端服务控制'),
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

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.outcome, required this.fillHeight});

  final TemplateDeployOutcome? outcome;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final result = outcome;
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
      if (result?.serviceState != null)
        _ServiceStatePill(state: result!.serviceState!),
    ];

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: TemplateSectionHeaderWithTrailing(
        title: '执行结果',
        icon: Icons.receipt_long_outlined,
        trailing: trailing,
      ),
    );
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: mc.surfaceRecessed,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: mc.border),
        ),
        child: result == null
            ? _EmptyOutcome()
            : SingleChildScrollView(child: _OutcomeBody(outcome: result)),
      ),
    );

    return MeridianCard(
      padding: EdgeInsets.zero,
      child: fillHeight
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
  const _OutcomeBody({required this.outcome});

  final TemplateDeployOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final statusColor = outcome.success ? mc.signalUp : mc.danger;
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
              Text(
                '退出码',
                style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
              ),
              const SizedBox(width: 5),
              Text(
                outcome.exitCode.toString(),
                style: MeridianTheme.tabular(size: 12, color: mc.inkSecondary),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        _LogBlock(
          title: '标准输出',
          text: outcome.stdout.isEmpty ? '（空）' : outcome.stdout,
        ),
        const SizedBox(height: 10),
        Divider(height: 1, thickness: 1, color: mc.border),
        const SizedBox(height: 10),
        _LogBlock(
          title: '错误输出',
          text: outcome.stderr.isEmpty ? '（空）' : outcome.stderr,
        ),
        if (outcome.serviceState != null) ...[
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: mc.border),
          const SizedBox(height: 10),
          _ServiceStateLine(state: outcome.serviceState!),
        ],
        if (outcome.remoteLogs.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: mc.border),
          const SizedBox(height: 10),
          _LogBlock(title: '路由器内核日志（最近 20 行）', text: outcome.remoteLogs),
        ],
      ],
    );
  }
}

class _LogBlock extends StatelessWidget {
  const _LogBlock({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      container: true,
      label: '$title：$text',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11.5, color: mc.inkSecondary)),
          const SizedBox(height: 4),
          SelectableText(
            text,
            style: MeridianTheme.mono(size: 11.5, color: mc.inkPrimary),
          ),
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
  const _ServiceStateLine({required this.state});

  final OpenWrtServiceState state;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final (label, color) = switch (state) {
      OpenWrtServiceState.running => ('运行中', mc.signalUp),
      OpenWrtServiceState.stopped => ('已停止', mc.danger),
      OpenWrtServiceState.unknown => ('未知', mc.inkSecondary),
    };
    return Row(
      children: [
        Text('服务状态', style: TextStyle(fontSize: 11.5, color: mc.inkSecondary)),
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
