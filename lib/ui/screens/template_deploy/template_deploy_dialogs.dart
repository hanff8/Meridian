import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/models/config_generator_recipe.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_dialog.dart';
import 'template_deploy_chrome.dart';

/// 「保存为本地配置文件」弹窗的返回值。
class SaveProfileRequest {
  const SaveProfileRequest({
    required this.name,
    required this.activate,
    this.saveAsNew = false,
  });

  final String name;
  final bool activate;
  final bool saveAsNew;
}

/// 弹窗关闭动画期间 TextField 仍会重建一帧；立刻 dispose 控制器会触发
/// 「TextEditingController was used after being disposed」。统一延迟释放。
void _disposeLater(TextEditingController controller) {
  unawaited(
    Future<void>.delayed(const Duration(milliseconds: 300), controller.dispose),
  );
}

/// 保存当前配置生成器参数为可复用的自定义方案。
Future<({String name, String description})?> showSaveRecipeDialog(
  BuildContext context, {
  required String initialName,
  String initialDescription = '',
}) async {
  final nameCtrl = TextEditingController(text: initialName);
  final descCtrl = TextEditingController(text: initialDescription);
  String? error;

  final result = await showDialog<({String name, String description})>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final mc = dialogContext.mc;
        return MeridianDialog(
          title: '另存为配置方案',
          icon: Icons.bookmark_add_outlined,
          maxWidth: 440,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '方案名称',
                  hintText: '例如：家里软路由 · 仅港日美',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '备注说明（可选）',
                  hintText: '记录该方案的适用环境或过滤规则',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(fontSize: 11.5, color: mc.danger),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) {
                  setDialogState(() => error = '请输入方案名称');
                  return;
                }
                Navigator.of(dialogContext).pop((
                  name: name,
                  description: descCtrl.text.trim(),
                ));
              },
              child: const Text('保存方案'),
            ),
          ],
        );
      },
    ),
  );

  _disposeLater(nameCtrl);
  _disposeLater(descCtrl);
  return result;
}

/// 新增或编辑一条自定义关键词过滤策略组。
Future<CustomGeneratorGroup?> showCustomGroupDialog(
  BuildContext context, {
  required Set<String> existingTags,
  CustomGeneratorGroup? initial,
}) async {
  final tagCtrl = TextEditingController(text: initial?.tag ?? '');
  final includeCtrl = TextEditingController(
    text: (initial?.includeKeywords ?? const <String>[]).join(', '),
  );
  final excludeCtrl = TextEditingController(
    text: (initial?.excludeKeywords ?? const <String>[]).join(', '),
  );
  final domainsCtrl = TextEditingController(
    text: (initial?.domainSuffixes ?? const <String>[]).join(', '),
  );
  var groupType = initial?.type ?? GeneratorGroupType.selector;
  var includeDirect = initial?.includeDirect ?? false;
  String? error;

  List<String> splitTokens(String raw) => raw
      .split(RegExp(r'[,，\n|]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  const reserved = {'direct', 'block', 'dns-out', 'proxy', 'connect', 'auto', 'final'};

  final result = await showDialog<CustomGeneratorGroup>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final mc = dialogContext.mc;
        return MeridianDialog(
          title: initial == null ? '新增自定义策略组' : '编辑策略组 · ${initial.tag}',
          icon: Icons.account_tree_outlined,
          maxWidth: 480,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: tagCtrl,
                autofocus: initial == null,
                decoration: const InputDecoration(
                  labelText: '策略组名称 (tag)',
                  hintText: '例如：Emby 专线、低倍率节点',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  TemplateDeployActionButton(
                    label: '手动选择 (selector)',
                    icon: Icons.checklist_rounded,
                    filled: groupType == GeneratorGroupType.selector,
                    compact: true,
                    onPressed: () => setDialogState(
                      () => groupType = GeneratorGroupType.selector,
                    ),
                  ),
                  TemplateDeployActionButton(
                    label: '自动测速 (urltest)',
                    icon: Icons.speed_rounded,
                    filled: groupType == GeneratorGroupType.urltest,
                    compact: true,
                    onPressed: () => setDialogState(
                      () => groupType = GeneratorGroupType.urltest,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: includeCtrl,
                decoration: const InputDecoration(
                  labelText: '节点包含关键词（逗号分隔，留空匹配全部）',
                  hintText: '例如：香港, HK, 新加坡, SG',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: excludeCtrl,
                decoration: const InputDecoration(
                  labelText: '节点排除关键词（可选，逗号分隔）',
                  hintText: '例如：x3, 高倍率, 公益',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: domainsCtrl,
                style: MeridianTheme.mono(size: 12.5),
                decoration: const InputDecoration(
                  labelText: '自动分流域名后缀（可选，逗号分隔）',
                  hintText: '例如：emby.example.com, internal.corp',
                ),
              ),
              if (groupType == GeneratorGroupType.selector) ...[
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: includeDirect,
                  title: const Text(
                    '包含 direct 直连选项',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  onChanged: (v) =>
                      setDialogState(() => includeDirect = v ?? false),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: TextStyle(fontSize: 11.5, color: mc.danger),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final tag = tagCtrl.text.trim();
                if (tag.isEmpty) {
                  setDialogState(() => error = '请输入策略组名称');
                  return;
                }
                if (reserved.contains(tag) ||
                    tag.startsWith('app-') ||
                    tag.startsWith('region-')) {
                  setDialogState(() => error = '名称不能与内置保留名或 app-/region- 冲突');
                  return;
                }
                if (tag != initial?.tag && existingTags.contains(tag)) {
                  setDialogState(() => error = '已存在同名策略组「$tag」');
                  return;
                }
                Navigator.of(dialogContext).pop(
                  CustomGeneratorGroup(
                    id:
                        initial?.id ??
                        'cg-${DateTime.now().millisecondsSinceEpoch}',
                    tag: tag,
                    type: groupType,
                    includeKeywords: splitTokens(includeCtrl.text),
                    excludeKeywords: splitTokens(excludeCtrl.text),
                    includeDirect: groupType == GeneratorGroupType.selector
                        ? includeDirect
                        : false,
                    domainSuffixes: splitTokens(domainsCtrl.text),
                  ),
                );
              },
              child: Text(initial == null ? '添加' : '保存'),
            ),
          ],
        );
      },
    ),
  );

  _disposeLater(tagCtrl);
  _disposeLater(includeCtrl);
  _disposeLater(excludeCtrl);
  _disposeLater(domainsCtrl);
  return result;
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
    return MeridianDialog(
      title: '预览待推送配置',
      icon: Icons.preview_rounded,
      maxWidth: 700,
      content: Column(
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
      actions: [
        OutlinedButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: configText));
            if (!context.mounted) return;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('配置已复制到剪贴板')));
          },
          icon: const Icon(Icons.copy_all_outlined, size: 15),
          label: const Text('复制'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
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
  var saveAsNew = false;
  final result = await showDialog<SaveProfileRequest>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => MeridianDialog(
        title: '保存为本地配置文件',
        icon: Icons.save_outlined,
        maxWidth: 420,
        content: Column(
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
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: saveAsNew,
              title: const Text(
                '另存为新内核配置（默认更新生成器配置）',
                style: TextStyle(fontSize: 12.5),
              ),
              onChanged: (value) =>
                  setDialogState(() => saveAsNew = value ?? false),
            ),
          ],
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
                    ? '生成配置'
                    : nameCtrl.text.trim(),
                activate: activate,
                saveAsNew: saveAsNew,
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

/// 「导入为当前配置」时的命名弹窗。
///
/// 输入框初始为空，`hintText` 展示 [defaultName]：留空直接点击「导入」或按回车
/// 返回 [defaultName]；填写非空文本则返回去除首尾空白后的名称；取消返回 `null`。
Future<String?> showImportConfigNameDialog(
  BuildContext context, {
  required String defaultName,
}) async {
  final nameCtrl = TextEditingController();
  final result = await showMeridianDialog<String>(
    context: context,
    builder: (dialogContext) {
      void submit() {
        final trimmed = nameCtrl.text.trim();
        Navigator.of(dialogContext).pop(trimmed.isEmpty ? defaultName : trimmed);
      }

      return MeridianDialog(
        title: '导入为当前配置',
        icon: Icons.check_circle_outline_rounded,
        maxWidth: 420,
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            labelText: '配置名称',
            hintText: defaultName,
            helperText: '留空将使用默认名称：$defaultName',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: submit,
            child: const Text('导入'),
          ),
        ],
      );
    },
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
    builder: (dialogContext) => MeridianDialog(
      title: '保存为设备预设',
      icon: Icons.router_outlined,
      maxWidth: 400,
      content: TextField(
        controller: nameCtrl,
        autofocus: true,
        decoration: const InputDecoration(labelText: '预设名称'),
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
