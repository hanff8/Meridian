import 'package:flutter/material.dart';

import '../../core/net/port_inspector.dart';
import '../theme/meridian_theme.dart';
import 'meridian_components.dart';

/// 端口被占用时用户做出的处理选择。
enum PortConflictChoice {
  /// 取消本次启动。
  cancel,

  /// 终止占用进程后继续启动。
  killAndStart,

  /// 打开设置修改端口。
  changePort,
}

/// 弹出端口占用提示对话框，将是否终止占用进程的决定交由用户。
Future<PortConflictChoice> showPortConflictDialog(
  BuildContext context, {
  required PortOccupant occupant,
  required String serviceName,
  bool allowChangePort = false,
}) async {
  final choice = await showDialog<PortConflictChoice>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      final mc = ctx.mc;
      final procLabel = occupant.isCurrentProcess
          ? '当前 Meridian 进程'
          : (occupant.processName?.isNotEmpty == true
              ? occupant.processName!
              : '未知进程');
      final pidLabel = occupant.pid != null
          ? '${occupant.pid}'
          : '未能识别（可能需要管理员权限）';

      return AlertDialog(
        backgroundColor: mc.surfaceElevated,
        titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
        contentPadding: const EdgeInsets.fromLTRB(22, 6, 22, 16),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: mc.warningSoft,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: mc.warning.withValues(alpha: 0.3)),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.warning_amber_rounded,
                size: 19,
                color: mc.warning,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '端口 ${occupant.port} 已被占用',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: mc.inkPrimary,
                    ),
                  ),
                  Text(
                    '启动 $serviceName 前检测到端口冲突',
                    style: TextStyle(fontSize: 12, color: mc.inkSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                occupant.canKill
                    ? '当前端口正被其他进程监听。你可以选择终止该占用进程后自动启动，或取消并改用其他端口。'
                    : (occupant.isCurrentProcess
                        ? '该端口正被当前 Meridian 进程自身占用，请先停止对应服务或更换端口。'
                        : '未能获取可终止的进程 PID，请手动关闭占用该端口的程序，或在设置中更换端口。'),
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: mc.inkSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: mc.borderSubtle),
                ),
                child: Column(
                  children: [
                    _DetailRow(
                      label: '冲突地址',
                      value: occupant.localAddress ??
                          '127.0.0.1:${occupant.port}',
                      mono: true,
                    ),
                    const SizedBox(height: 8),
                    _DetailRow(
                      label: '占用进程',
                      value: procLabel,
                      mono: occupant.processName != null,
                    ),
                    const SizedBox(height: 8),
                    _DetailRow(
                      label: '进程 PID',
                      value: pidLabel,
                      mono: occupant.pid != null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(PortConflictChoice.cancel),
            child: const Text('取消'),
          ),
          if (allowChangePort)
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(ctx).pop(PortConflictChoice.changePort),
              icon: const Icon(Icons.tune_rounded, size: 15),
              label: const Text('修改端口'),
            ),
          if (occupant.canKill)
            FilledButton.icon(
              onPressed: () =>
                  Navigator.of(ctx).pop(PortConflictChoice.killAndStart),
              style: FilledButton.styleFrom(
                backgroundColor: mc.danger,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.dangerous_outlined, size: 16),
              label: const Text('结束占用进程并启动'),
            ),
        ],
      );
    },
  );
  return choice ?? PortConflictChoice.cancel;
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: mc.inkMuted),
          ),
        ),
        Expanded(
          child: MeridianPill(
            text: value,
            mono: mono,
            fg: mc.inkPrimary,
            bg: mc.surface,
          ),
        ),
      ],
    );
  }
}
