import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/models/config_generator_recipe.dart';
import '../../theme/meridian_motion.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_dialog.dart';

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

/// 保存当前配置生成器参数为可复用的自定义方案。
Future<({String name, String description})?> showSaveRecipeDialog(
  BuildContext context, {
  required String initialName,
  String initialDescription = '',
}) {
  return showDialog<({String name, String description})>(
    context: context,
    builder: (_) => _SaveRecipeDialog(
      initialName: initialName,
      initialDescription: initialDescription,
    ),
  );
}

class _SaveRecipeDialog extends StatefulWidget {
  const _SaveRecipeDialog({
    required this.initialName,
    required this.initialDescription,
  });

  final String initialName;
  final String initialDescription;

  @override
  State<_SaveRecipeDialog> createState() => _SaveRecipeDialogState();
}

class _SaveRecipeDialogState extends State<_SaveRecipeDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _descCtrl = TextEditingController(text: widget.initialDescription);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianDialog(
      title: '另存为配置方案',
      icon: Icons.bookmark_add_rounded,
      maxWidth: 440,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '方案名称',
              hintText: '例如：家里软路由 · 仅港日美',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _descCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '备注说明',
              hintText: '记录该方案的适用环境或过滤规则',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) {
              setState(() => _error = '请输入方案名称');
              return;
            }
            Navigator.of(context).pop((
              name: name,
              description: _descCtrl.text.trim(),
            ));
          },
          child: const Text('保存方案'),
        ),
      ],
    );
  }
}

/// 新增或编辑一条自定义关键词过滤策略组。
Future<CustomGeneratorGroup?> showCustomGroupDialog(
  BuildContext context, {
  required Set<String> existingTags,
  CustomGeneratorGroup? initial,
}) {
  return showDialog<CustomGeneratorGroup>(
    context: context,
    builder: (_) => _CustomGroupDialog(
      existingTags: existingTags,
      initial: initial,
    ),
  );
}

class _CustomGroupDialog extends StatefulWidget {
  const _CustomGroupDialog({
    required this.existingTags,
    this.initial,
  });

  final Set<String> existingTags;
  final CustomGeneratorGroup? initial;

  @override
  State<_CustomGroupDialog> createState() => _CustomGroupDialogState();
}

class _CustomGroupDialogState extends State<_CustomGroupDialog> {
  static const _reserved = {
    'direct',
    'block',
    'dns-out',
    'proxy',
    'connect',
    'auto',
    'final',
  };

  late final TextEditingController _tagCtrl;
  late final TextEditingController _includeCtrl;
  late final TextEditingController _excludeCtrl;
  late final TextEditingController _domainsCtrl;
  late GeneratorGroupType _groupType;
  late bool _includeDirect;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _tagCtrl = TextEditingController(text: initial?.tag ?? '');
    _includeCtrl = TextEditingController(
      text: (initial?.includeKeywords ?? const <String>[]).join(', '),
    );
    _excludeCtrl = TextEditingController(
      text: (initial?.excludeKeywords ?? const <String>[]).join(', '),
    );
    _domainsCtrl = TextEditingController(
      text: (initial?.domainSuffixes ?? const <String>[]).join(', '),
    );
    _groupType = initial?.type ?? GeneratorGroupType.selector;
    _includeDirect = initial?.includeDirect ?? false;
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _includeCtrl.dispose();
    _excludeCtrl.dispose();
    _domainsCtrl.dispose();
    super.dispose();
  }

  List<String> _splitTokens(String raw) => raw
      .split(RegExp(r'[,，\n|]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final initial = widget.initial;
    return MeridianDialog(
      title: initial == null ? '新增自定义策略组' : '编辑策略组 · ${initial.tag}',
      icon: Icons.account_tree_rounded,
      maxWidth: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _tagCtrl,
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
              ChoiceChip(
                avatar: const Icon(Icons.checklist_rounded, size: 16),
                label: const Text('手动选择'),
                selected: _groupType == GeneratorGroupType.selector,
                onSelected: (_) =>
                    setState(() => _groupType = GeneratorGroupType.selector),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.speed_rounded, size: 16),
                label: const Text('自动测速'),
                selected: _groupType == GeneratorGroupType.urltest,
                onSelected: (_) =>
                    setState(() => _groupType = GeneratorGroupType.urltest),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _includeCtrl,
            decoration: const InputDecoration(
              labelText: '节点包含关键词（逗号分隔，留空匹配全部）',
              hintText: '例如：香港, HK, 新加坡, SG',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _excludeCtrl,
            decoration: const InputDecoration(
              labelText: '节点排除关键词',
              hintText: '例如：x3, 高倍率, 公益',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _domainsCtrl,
            style: MeridianTheme.mono(size: 12),
            decoration: const InputDecoration(
              labelText: '自动分流域名后缀（可选，逗号分隔）',
              hintText: '例如：emby.example.com, internal.corp',
            ),
          ),
          if (_groupType == GeneratorGroupType.selector) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _includeDirect,
              title: const Text(
                '包含直连选项',
                style: TextStyle(fontSize: 14),
              ),
              onChanged: (v) => setState(() => _includeDirect = v ?? false),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: mc.danger),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final tag = _tagCtrl.text.trim();
            if (tag.isEmpty) {
              setState(() => _error = '请输入策略组名称');
              return;
            }
            if (_reserved.contains(tag) ||
                tag.startsWith('app-') ||
                tag.startsWith('region-')) {
              setState(() => _error = '名称不能与内置保留名或 app-/region- 冲突');
              return;
            }
            if (tag != initial?.tag && widget.existingTags.contains(tag)) {
              setState(() => _error = '已存在同名策略组「$tag」');
              return;
            }
            Navigator.of(context).pop(
              CustomGeneratorGroup(
                id:
                    initial?.id ??
                    'cg-${DateTime.now().millisecondsSinceEpoch}',
                tag: tag,
                type: _groupType,
                includeKeywords: _splitTokens(_includeCtrl.text),
                excludeKeywords: _splitTokens(_excludeCtrl.text),
                includeDirect: _groupType == GeneratorGroupType.selector
                    ? _includeDirect
                    : false,
                domainSuffixes: _splitTokens(_domainsCtrl.text),
              ),
            );
          },
          child: Text(initial == null ? '添加' : '保存'),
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
    final metaStyle = TextStyle(fontSize: 12, color: mc.inkSecondary);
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
          icon: const Icon(Icons.copy_all_rounded, size: 16),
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
}) {
  return showDialog<SaveProfileRequest>(
    context: context,
    builder: (_) => _SaveLocalProfileDialog(initialName: initialName),
  );
}

class _SaveLocalProfileDialog extends StatefulWidget {
  const _SaveLocalProfileDialog({required this.initialName});

  final String initialName;

  @override
  State<_SaveLocalProfileDialog> createState() =>
      _SaveLocalProfileDialogState();
}

class _SaveLocalProfileDialogState extends State<_SaveLocalProfileDialog> {
  late final TextEditingController _nameCtrl;
  bool _activate = true;
  bool _saveAsNew = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MeridianDialog(
      title: '保存为本地配置文件',
      icon: Icons.save_rounded,
      maxWidth: 420,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(labelText: '配置名称'),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _activate,
            title: const Text(
              '保存后立即设为当前激活配置',
              style: TextStyle(fontSize: 14),
            ),
            onChanged: (value) => setState(() => _activate = value ?? true),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _saveAsNew,
            title: const Text(
              '另存为新内核配置',
              style: TextStyle(fontSize: 14),
            ),
            onChanged: (value) => setState(() => _saveAsNew = value ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            SaveProfileRequest(
              name: _nameCtrl.text.trim().isEmpty
                  ? '生成配置'
                  : _nameCtrl.text.trim(),
              activate: _activate,
              saveAsNew: _saveAsNew,
            ),
          ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 「导入为当前配置」时的命名弹窗。
///
/// 输入框初始为空，`hintText` 展示 [defaultName]：留空直接点击「导入」或按回车
/// 返回 [defaultName]；填写非空文本则返回去除首尾空白后的名称；取消返回 `null`。
Future<String?> showImportConfigNameDialog(
  BuildContext context, {
  required String defaultName,
}) {
  return showMeridianDialog<String>(
    context: context,
    builder: (_) => _ImportConfigNameDialog(defaultName: defaultName),
  );
}

class _ImportConfigNameDialog extends StatefulWidget {
  const _ImportConfigNameDialog({required this.defaultName});

  final String defaultName;

  @override
  State<_ImportConfigNameDialog> createState() =>
      _ImportConfigNameDialogState();
}

class _ImportConfigNameDialogState extends State<_ImportConfigNameDialog> {
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _nameCtrl.text.trim();
    Navigator.of(context).pop(trimmed.isEmpty ? widget.defaultName : trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return MeridianDialog(
      title: '导入为当前配置',
      icon: Icons.check_circle_rounded,
      maxWidth: 420,
      content: TextField(
        controller: _nameCtrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: '配置名称',
          hintText: widget.defaultName,
          helperText: '留空将使用默认名称：${widget.defaultName}',
          helperMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('导入'),
        ),
      ],
    );
  }
}

/// 把当前部署表单保存成设备预设时的名称输入。
Future<String?> showSavePresetDialog(
  BuildContext context, {
  required String initialName,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _SavePresetDialog(initialName: initialName),
  );
}

class _SavePresetDialog extends StatefulWidget {
  const _SavePresetDialog({required this.initialName});

  final String initialName;

  @override
  State<_SavePresetDialog> createState() => _SavePresetDialogState();
}

class _SavePresetDialogState extends State<_SavePresetDialog> {
  late final TextEditingController _nameCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MeridianDialog(
      title: '保存为设备预设',
      icon: Icons.router_rounded,
      maxWidth: 400,
      content: TextField(
        controller: _nameCtrl,
        autofocus: true,
        decoration: const InputDecoration(labelText: '预设名称'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_nameCtrl.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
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
              style: TextStyle(fontSize: 12, color: mc.inkMuted),
            ),
          ),
          Expanded(child: SelectableText(value, style: style)),
        ],
      ),
    );
  }
}
