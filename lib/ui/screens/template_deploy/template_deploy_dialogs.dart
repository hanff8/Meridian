import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/builtin_template.dart';
import '../../../core/config/subscribe_template.dart';
import '../../../core/models/app_settings.dart';
import '../../../core/models/profile_entry.dart';
import '../../../core/models/template_variable.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import 'template_deploy_chrome.dart';

/// 「保存为本地配置文件」弹窗的返回值。
class SaveProfileRequest {
  const SaveProfileRequest({required this.name, required this.activate});

  final String name;
  final bool activate;
}

/// 弹窗关闭动画期间 TextField 仍会重建一帧；立刻 dispose 控制器会触发
/// 「TextEditingController was used after being disposed」。统一延迟释放。
void _disposeLater(TextEditingController controller) {
  unawaited(
    Future<void>.delayed(const Duration(milliseconds: 300), controller.dispose),
  );
}

Future<String?> showImportTemplateDialog(BuildContext context) async {
  final input = TextEditingController();
  final payload = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('导入模板 JSON'),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: input,
          minLines: 8,
          maxLines: 12,
          style: MeridianTheme.mono(size: 12),
          decoration: const InputDecoration(
            labelText: '模板 JSON',
            hintText: '粘贴模板对象或 sing-box 配置 JSON',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TemplateDeployActionButton(
          label: '取消',
          icon: Icons.close_outlined,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        TemplateDeployActionButton(
          label: '保存',
          icon: Icons.check_outlined,
          filled: true,
          onPressed: () => Navigator.of(dialogContext).pop(input.text),
        ),
      ],
    ),
  );
  _disposeLater(input);
  return payload;
}

Future<String?> showImportTemplateUrlDialog(BuildContext context) async {
  final input = TextEditingController();
  final url = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('从 URL 导入模板'),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: input,
          autofocus: true,
          style: MeridianTheme.mono(size: 12),
          decoration: const InputDecoration(
            labelText: '模板 URL',
            hintText: 'https://example.com/template.json',
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TemplateDeployActionButton(
          label: '取消',
          icon: Icons.close_outlined,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        TemplateDeployActionButton(
          label: '拉取',
          icon: Icons.cloud_download_outlined,
          filled: true,
          onPressed: () {
            final text = input.text.trim();
            Navigator.of(dialogContext).pop(text.isEmpty ? null : text);
          },
        ),
      ],
    ),
  );
  _disposeLater(input);
  return url;
}

Future<TemplateVariable?> showAddVariableDialog(
  BuildContext context, {
  required List<ProfileEntry> profiles,
  required List<String> existingKeys,
}) async {
  final keyController = TextEditingController();
  final textController = TextEditingController();
  var kind = TemplateVariableKind.nodeGroup;
  var profileId = TemplateVariable.activeProfileToken;
  String? error;

  final created = await showDialog<TemplateVariable>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final mc = dialogContext.mc;
        return AlertDialog(
          backgroundColor: mc.surface,
          title: const Text('新增占位符变量', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: keyController,
                  autofocus: true,
                  style: MeridianTheme.mono(size: 13),
                  decoration: const InputDecoration(
                    labelText: '变量名',
                    hintText: '例如 custom_dns（不含花括号）',
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TemplateDeployActionButton(
                      label: '订阅节点',
                      icon: Icons.hub_outlined,
                      filled: kind == TemplateVariableKind.nodeGroup,
                      onPressed: () => setDialogState(
                        () => kind = TemplateVariableKind.nodeGroup,
                      ),
                    ),
                    TemplateDeployActionButton(
                      label: '文本值',
                      icon: Icons.text_fields_outlined,
                      filled: kind == TemplateVariableKind.text,
                      onPressed: () => setDialogState(
                        () => kind = TemplateVariableKind.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (kind == TemplateVariableKind.nodeGroup)
                  DropdownButtonFormField<String>(
                    initialValue: profileId,
                    decoration: const InputDecoration(labelText: '关联订阅'),
                    items: [
                      const DropdownMenuItem<String>(
                        value: TemplateVariable.activeProfileToken,
                        child: Text('当前活动订阅'),
                      ),
                      const DropdownMenuItem<String>(
                        value: TemplateVariable.allProfilesToken,
                        child: Text('合并全部订阅'),
                      ),
                      for (final profile in profiles)
                        DropdownMenuItem<String>(
                          value: profile.id,
                          child: Text(
                            profile.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setDialogState(
                      () => profileId =
                          value ?? TemplateVariable.activeProfileToken,
                    ),
                  )
                else
                  TextField(
                    controller: textController,
                    style: MeridianTheme.mono(size: 13),
                    decoration: const InputDecoration(
                      labelText: '替换文本',
                      hintText: '例如 https://1.1.1.1/dns-query',
                    ),
                  ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error!,
                    style: TextStyle(fontSize: 11.5, color: mc.danger),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TemplateDeployActionButton(
              label: '取消',
              icon: Icons.close_outlined,
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            TemplateDeployActionButton(
              label: '添加',
              icon: Icons.check_outlined,
              filled: true,
              onPressed: () {
                final key = TemplateVariable.normalizeKey(keyController.text);
                final validation = TemplateVariable.validateKey(
                  key,
                  existing: existingKeys,
                );
                if (validation != null) {
                  setDialogState(() => error = validation);
                  return;
                }
                Navigator.of(dialogContext).pop(
                  TemplateVariable(
                    key: key,
                    kind: kind,
                    profileId: profileId,
                    textValue: textController.text,
                  ),
                );
              },
            ),
          ],
        );
      },
    ),
  );

  _disposeLater(keyController);
  _disposeLater(textController);
  return created;
}

/// 模板本体预览：名称、来源、描述、字节数与**保留占位符的模板 JSON**。
///
/// 无论内置模板还是自定义模板，这里展示的都是模板本体：
/// - 普通 / 自定义模板直接格式化 `configJson`，保留 `{all}`、`{机场1}`、
///   `{机场2|❤️ }`、`filter`、`providers` 与自定义 `{变量}`；
/// - 分组增强模板的 configJson 只是 `__builtin_grouped__` 标记，改用
///   [BuiltinTemplate.buildTemplatePreviewJson] 的骨架（地区组用 `{all}`
///   与 filter，不含当前订阅里的真实节点）。
///
/// 预览绝不展示展开后的运行配置，字节数与「复制模板 JSON」也以模板本体为准。
Future<void> showTemplatePreviewDialog(
  BuildContext context, {
  required SubscribeTemplate template,
  required AppSettings settings,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _TemplatePreviewDialog(template: template, settings: settings),
  );
}

class _TemplatePreviewDialog extends StatelessWidget {
  const _TemplatePreviewDialog({
    required this.template,
    required this.settings,
  });

  final SubscribeTemplate template;
  final AppSettings settings;

  static const String _groupedMarker = '__builtin_grouped__';

  bool get _isDynamic => template.configJson.contains(_groupedMarker);

  ({String text, bool isValidJson}) _formatTemplate() {
    final raw = _isDynamic
        ? BuiltinTemplate.buildTemplatePreviewJson(settings: settings)
        : template.configJson.trim();
    if (raw.isEmpty) return (text: '（模板内容为空）', isValidJson: false);
    if (_isDynamic) return (text: raw, isValidJson: true);
    try {
      return (
        text: const JsonEncoder.withIndent('  ').convert(jsonDecode(raw)),
        isValidJson: true,
      );
    } catch (_) {
      return (text: raw, isValidJson: false);
    }
  }

  Future<void> _copy(BuildContext context, String text) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已复制到剪贴板')));
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final metaStyle = TextStyle(fontSize: 11.5, color: mc.inkSecondary);
    final formatted = _formatTemplate();
    final copyText = formatted.text;
    final byteLength = utf8.encode(copyText).length;

    return AlertDialog(
      backgroundColor: mc.surface,
      title: Text(
        '模板预览 · ${template.name}',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: mc.inkPrimary,
        ),
      ),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PreviewMetaRow(
              label: '名称',
              value: template.name,
              style: metaStyle,
            ),
            _PreviewMetaRow(
              label: '来源',
              value: template.isBuiltIn ? '内置模板' : '自定义模板',
              style: metaStyle,
            ),
            _PreviewMetaRow(
              label: '描述',
              value: template.description.isEmpty
                  ? '（无描述）'
                  : template.description,
              style: metaStyle,
            ),
            _PreviewMetaRow(
              label: '字节数',
              value: '$byteLength 字节',
              style: metaStyle,
            ),
            const SizedBox(height: 12),
            if (_isDynamic) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: mc.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: mc.border),
                ),
                child: Text(
                  '分组增强模板按当前订阅动态生成地区组与应用组。'
                  '下方为模板骨架：地区组用 {all} 占位并按 filter 关键字过滤，'
                  '生成时才会展开为真实节点。',
                  style: TextStyle(fontSize: 11.5, color: mc.inkPrimary),
                ),
              ),
              const SizedBox(height: 12),
            ],
            JsonCodeViewer(
              json: copyText,
              maxHeight: 340,
              showCopy: true,
              isPreformatted: formatted.isValidJson,
            ),
          ],
        ),
      ),
      actions: [
        TemplateDeployActionButton(
          label: '复制模板 JSON',
          icon: Icons.copy_all_outlined,
          onPressed: copyText.isEmpty ? null : () => _copy(context, copyText),
        ),
        TemplateDeployActionButton(
          label: '关闭',
          icon: Icons.close_outlined,
          filled: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// 推送前预览：目标、远端路径、服务名、字节数与待推送配置。
Future<void> showDeployConfigPreviewDialog(
  BuildContext context, {
  required String configText,
  required bool isPreformatted,
  required String target,
  required String remoteConfigPath,
  required String serviceName,
  required int byteLength,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _DeployPreviewDialog(
      configText: configText,
      isPreformatted: isPreformatted,
      target: target,
      remoteConfigPath: remoteConfigPath,
      serviceName: serviceName,
      byteLength: byteLength,
    ),
  );
}

class _DeployPreviewDialog extends StatelessWidget {
  const _DeployPreviewDialog({
    required this.configText,
    required this.target,
    required this.remoteConfigPath,
    required this.serviceName,
    required this.byteLength,
    this.isPreformatted = false,
  });

  final String configText;
  final String target;
  final String remoteConfigPath;
  final String serviceName;
  final int byteLength;
  final bool isPreformatted;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final metaStyle = TextStyle(fontSize: 11.5, color: mc.inkSecondary);
    return AlertDialog(
      backgroundColor: mc.surface,
      title: Text(
        '预览待推送配置',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: mc.inkPrimary,
        ),
      ),
      content: SizedBox(
        width: 680,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PreviewMetaRow(label: '目标', value: target, style: metaStyle),
            _PreviewMetaRow(
              label: '远端路径',
              value: remoteConfigPath,
              style: metaStyle,
            ),
            _PreviewMetaRow(label: '服务名', value: serviceName, style: metaStyle),
            _PreviewMetaRow(
              label: '字节数',
              value: '$byteLength 字节',
              style: metaStyle,
            ),
            const SizedBox(height: 12),
            JsonCodeViewer(
              json: configText,
              maxHeight: 380,
              showCopy: true,
              isPreformatted: isPreformatted,
            ),
          ],
        ),
      ),
      actions: [
        TemplateDeployActionButton(
          label: '复制',
          icon: Icons.copy_all_outlined,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: configText));
            if (!context.mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('配置已复制到剪贴板')));
          },
        ),
        TemplateDeployActionButton(
          label: '关闭',
          icon: Icons.close_outlined,
          filled: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// 「保存为本地配置文件」：名称可改，并可选择是否立即设为当前配置。
Future<SaveProfileRequest?> showSaveLocalProfileDialog(
  BuildContext context, {
  required String initialName,
}) async {
  final nameCtrl = TextEditingController(text: initialName);
  var activate = true;
  final result = await showDialog<SaveProfileRequest>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: const Text('保存为本地配置文件'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: '配置名称'),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: activate,
                title: const Text(
                  '保存后立即设为当前激活配置',
                  style: TextStyle(fontSize: 12.5),
                ),
                onChanged: (value) =>
                    setDialogState(() => activate = value ?? true),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              SaveProfileRequest(
                name: nameCtrl.text.trim().isEmpty
                    ? '模板配置'
                    : nameCtrl.text.trim(),
                activate: activate,
              ),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  _disposeLater(nameCtrl);
  return result;
}

/// 把当前部署表单保存成设备预设时的名称输入。
Future<String?> showSavePresetDialog(
  BuildContext context, {
  required String initialName,
}) async {
  final nameCtrl = TextEditingController(text: initialName);
  final name = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('保存为设备预设'),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '预设名称'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(nameCtrl.text.trim()),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  _disposeLater(nameCtrl);
  return name;
}

class _PreviewMetaRow extends StatelessWidget {
  const _PreviewMetaRow({
    required this.label,
    required this.value,
    required this.style,
  });

  final String label;
  final String value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          ),
          Expanded(child: SelectableText(value, style: style)),
        ],
      ),
    );
  }
}
