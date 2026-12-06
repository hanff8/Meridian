import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/builtin_template.dart';
import '../../core/config/subscribe_template.dart';
import '../../core/config/template_fetcher.dart';
import '../../core/config/subscribe_template_synthesizer.dart';
import '../../core/deploy/deploy_config_sanitizer.dart';
import '../../core/deploy/openwrt_deployer.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/deploy_settings.dart';
import '../../core/models/profile_entry.dart';
import '../../core/models/proxy_node.dart';
import '../../core/models/template_variable.dart';
import '../../core/storage/storage_service.dart';
import '../../state/app_controller.dart';
import '../../state/template_config_store.dart';
import '../theme/meridian_theme.dart';
import '../widgets/json_code_viewer.dart';
import '../widgets/meridian_components.dart';
import '../widgets/route_config_editor.dart';

class _SaveProfileRequest {
  const _SaveProfileRequest({required this.name, required this.activate});

  final String name;
  final bool activate;
}

class _TemplateSynthesisRequest {
  const _TemplateSynthesisRequest({
    required this.template,
    required this.profile,
    required this.settings,
    required this.groups,
    required this.customTextVariables,
  });

  final SubscribeTemplate template;
  final ProfileEntry profile;
  final AppSettings settings;
  final Map<String, List<ProxyNode>> groups;
  final Map<String, String> customTextVariables;
}

TemplateSynthesizeResult _runTemplateSynthesis(
  _TemplateSynthesisRequest request,
) {
  return const SubscribeTemplateSynthesizer().synthesize(
    template: request.template,
    profile: request.profile,
    settings: request.settings,
    groups: request.groups,
    customTextVariables: request.customTextVariables,
  );
}

/// 订阅模板生成与 OpenWrt 部署界面。
///
/// 模板与部署配置均通过 [StorageService] 持久化到本机应用数据目录；
/// 本页不改动全局核心状态，仅读取 [AppController] 的当前配置与设置。
class TemplateDeployScreen extends StatefulWidget {
  const TemplateDeployScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<TemplateDeployScreen> createState() => _TemplateDeployScreenState();
}

class _TemplateDeployScreenState extends State<TemplateDeployScreen> {
  // 复用 controller 的存储实例，避免测试环境读到真实用户目录。
  StorageService get _storage => widget.controller.storage;

  /// 与「路由草稿编辑」页签共用的配置草稿。
  TextEditingController get _jsonController =>
      widget.controller.templateConfig.controller;
  final TextEditingController _hostController =
      TextEditingController(text: '192.168.31.1');
  final TextEditingController _userController =
      TextEditingController(text: 'root');
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _portController =
      TextEditingController(text: '22');
  final TextEditingController _pathController =
      TextEditingController(text: '/etc/sing-box/config.json');
  final TextEditingController _serviceController =
      TextEditingController(text: 'sing-box');

  List<SubscribeTemplate> _templates = const [];
  String? _selectedTemplateId;
  int _nodeCount = 0;
  List<String> _groupTags = const [];
  List<String> _warnings = const [];
  List<TemplateVariable> _variables = const [];
  int _timeoutSeconds = 30;
  int _selectedTab = 0;

  /// 多设备预设与「推送前自动备份」开关。
  List<OpenWrtDevicePreset> _presets = const [];
  String _activePresetId = '';
  bool _autoBackup = true;

  bool _loadingTemplates = true;
  bool _generating = false;
  bool _deploying = false;
  bool _foldPreview = false;
  bool _deployTabMounted = false;
  bool _copied = false;
  Timer? _copyResetTimer;
  _DeployOutcome? _outcome;
  int _generationToken = 0;

  String? _cachedPlaceholderSource;
  List<String> _cachedPlaceholders = const [];

  /// 节点数或模板体积超过阈值时改走后台 Isolate，避免阻塞切页与动画帧。
  static const int _isolateNodeThreshold = 60;
  static const int _isolateTemplateBytesThreshold = 32768;

  @override
  void initState() {
    super.initState();
    if (widget.controller.templateConfig.hasCachedResources) {
      _hydrateFromStoreCache();
    } else {
      _loadInitialData();
    }
  }

  void _applyLoadedResources({
    required List<SubscribeTemplate> templates,
    required OpenWrtDeploySettings settings,
    required List<TemplateVariable> variables,
  }) {
    _templates = templates;
    _variables = variables;
    final draft = widget.controller.templateConfig;
    final draftTemplateId = draft.selectedTemplateId;
    final hasDraft = draft.hasConfig;
    _selectedTemplateId = hasDraft &&
            templates.any((template) => template.id == draftTemplateId)
        ? draftTemplateId
        : (templates.isNotEmpty ? templates.first.id : null);
    // 进入页面即渲染一次预览，用户不用先点「生成配置」；
    // 但已有草稿（可能已在路由页编辑过）时不覆盖，并恢复上次的生成摘要。
    if (hasDraft) {
      _nodeCount = draft.nodeCount;
      _groupTags = draft.groupTags;
      _warnings = draft.warnings;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _generateConfig(silent: true);
      });
    }
    _hostController.text = settings.host;
    _userController.text = settings.user;
    _passwordController.text = settings.password;
    _portController.text = settings.port.toString();
    _pathController.text = settings.remoteConfigPath;
    _serviceController.text = settings.serviceName;
    _timeoutSeconds = settings.timeoutSeconds;
    _presets = List<OpenWrtDevicePreset>.from(settings.presets);
    _activePresetId = settings.activePresetId;
    // 当前激活预设的 autoBackup 优先；没有预设时沿用默认 true。
    final active = _presets
        .where((preset) => preset.id == _activePresetId)
        .toList(growable: false);
    _autoBackup = active.isEmpty ? true : active.first.autoBackup;
    _loadingTemplates = false;
  }

  void _hydrateFromStoreCache() {
    final draft = widget.controller.templateConfig;
    _applyLoadedResources(
      templates: draft.cachedTemplates!,
      settings: draft.cachedDeploySettings!,
      variables: draft.cachedVariables!,
    );
  }

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    _hostController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    _portController.dispose();
    _pathController.dispose();
    _serviceController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final results = await Future.wait<Object>([
        _storage.loadTemplates(),
        _storage.loadDeploySettings(),
        _storage.loadTemplateVariables(),
      ]);
      if (!mounted) return;
      final templates = results[0] as List<SubscribeTemplate>;
      final settings = results[1] as OpenWrtDeploySettings;
      final variables = results[2] as List<TemplateVariable>;
      final draft = widget.controller.templateConfig;
      draft.cachedTemplates = templates;
      draft.cachedDeploySettings = settings;
      draft.cachedVariables = variables;
      setState(() {
        _applyLoadedResources(
          templates: templates,
          settings: settings,
          variables: variables,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingTemplates = false);
      _showError('加载本机模板或部署设置失败：$e');
    }
  }

  /// 按订阅前缀把当前节点整理为模板合成器需要的分组映射。
  Map<String, List<ProxyNode>> _buildGroups(ProfileEntry profile) {
    final groups = <String, List<ProxyNode>>{};
    for (final node in profile.nodes) {
      final config = node.outboundConfig;
      final prefix = config['subscription_prefix'] ??
          config['group_prefix'] ??
          config['prefix'] ??
          config['节点前缀'];
      var key = prefix is String && prefix.trim().isNotEmpty
          ? prefix.trim()
          : '默认分组';
      if (prefix == null) {
        final parts = node.tag.split('|');
        if (parts.length > 1 && parts.first.trim().isNotEmpty) {
          key = parts.first.trim();
        }
      }
      groups.putIfAbsent(key, () => <ProxyNode>[]).add(node);
    }
    return groups;
  }

  /// 当前模板检测到的占位符（含可绑定的 `{all}`），按模板内容缓存。
  List<String> _detectedPlaceholders(SubscribeTemplate? template) {
    if (template == null) {
      _cachedPlaceholderSource = null;
      _cachedPlaceholders = const [];
      return const [];
    }
    final source = template.configJson;
    if (_cachedPlaceholderSource == source) {
      return _cachedPlaceholders;
    }
    final detected = SubscribeTemplateSynthesizer.extractPlaceholders(source);
    _cachedPlaceholderSource = source;
    _cachedPlaceholders = detected;
    return detected;
  }

  /// 显式变量 + 自动检测出的占位符（默认绑定当前活动订阅）。
  ///
  /// 检测到的占位符即使没有保存过变量也会出现在列表里，保证
  /// 「TUN 完整模板」「分组增强模板」这类含 `{all}` 的模板开箱即可解析。
  List<TemplateVariable> _effectiveVariables({
    SubscribeTemplate? template,
    List<String>? detectedPlaceholders,
  }) {
    final result = <TemplateVariable>[..._variables];
    final seen = <String>{for (final variable in _variables) variable.key};
    final placeholders =
        detectedPlaceholders ?? _detectedPlaceholders(template ?? _selectedTemplate());
    for (final key in placeholders) {
      if (seen.add(key)) {
        result.add(TemplateVariable(key: key));
      }
    }
    return result;
  }

  List<ProxyNode> _nodesForVariable(
    TemplateVariable variable,
    ProfileEntry profile,
  ) {
    if (variable.profileId == TemplateVariable.allProfilesToken) {
      final nodes = <ProxyNode>[];
      final seen = <String>{};
      for (final entry in widget.controller.profiles) {
        for (final node in entry.nodes) {
          if (seen.add(node.tag)) nodes.add(node);
        }
      }
      return nodes;
    }
    if (variable.profileId == TemplateVariable.activeProfileToken ||
        variable.profileId.isEmpty) {
      return profile.nodes;
    }
    for (final entry in widget.controller.profiles) {
      if (entry.id == variable.profileId) return entry.nodes;
    }
    return profile.nodes;
  }

  /// 只更新内存草稿，供文本输入过程中实时反映；真正落盘与重算在提交时。
  void _updateVariableDraft(TemplateVariable variable) {
    setState(() {
      final next = <TemplateVariable>[..._variables];
      final index = next.indexWhere((item) => item.key == variable.key);
      if (index >= 0) {
        next[index] = variable;
      } else {
        next.add(variable);
      }
      _variables = next;
    });
  }

  Future<void> _commitVariables() async {
    widget.controller.templateConfig.cachedVariables = _variables;
    try {
      await _storage.saveTemplateVariables(_variables);
    } catch (e) {
      _showError('保存占位符变量失败：$e');
    }
    // 变量会影响节点分组与文本替换，提交后立即刷新预览。
    await _generateConfig(silent: true);
  }

  void _upsertVariable(TemplateVariable variable) {
    _updateVariableDraft(variable);
    _commitVariables();
  }

  void _deleteVariable(String key) {
    setState(() {
      _variables = _variables
          .where((variable) => variable.key != key)
          .toList();
    });
    _commitVariables();
  }

  Future<void> _addVariable() async {
    final keyController = TextEditingController();
    final textController = TextEditingController();
    var kind = TemplateVariableKind.nodeGroup;
    var profileId = TemplateVariable.activeProfileToken;
    String? error;
    final existingKeys = _variables.map((variable) => variable.key).toList();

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
                      _ConsoleButton(
                        label: '订阅节点',
                        icon: Icons.hub_outlined,
                        filled: kind == TemplateVariableKind.nodeGroup,
                        onPressed: () => setDialogState(
                          () => kind = TemplateVariableKind.nodeGroup,
                        ),
                      ),
                      _ConsoleButton(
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
                        for (final profile in widget.controller.profiles)
                          DropdownMenuItem<String>(
                            value: profile.id,
                            child: Text(
                              profile.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) => setDialogState(
                        () => profileId = value ?? TemplateVariable.activeProfileToken,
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
              _ConsoleButton(
                label: '取消',
                icon: Icons.close_outlined,
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
              _ConsoleButton(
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

    keyController.dispose();
    textController.dispose();
    if (created != null) _upsertVariable(created);
  }

  SubscribeTemplate? _selectedTemplate() {
    for (final template in _templates) {
      if (template.id == _selectedTemplateId) return template;
    }
    return _templates.isEmpty ? null : _templates.first;
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 生成配置。[silent] 为 true 时不弹成功提示，用于自动预览。
  Future<void> _generateConfig({bool silent = false}) async {
    final template = _selectedTemplate();
    if (template == null) {
      _showError('请先导入或选择一个模板');
      return;
    }
    final profile = widget.controller.activeProfile;
    if (profile == null) {
      _showError('请先在「订阅」页选择配置文件');
      return;
    }
    final token = ++_generationToken;
    setState(() => _generating = true);
    try {
      final groups = _buildGroups(profile);
      final explicitKeys = <String>{for (final v in _variables) v.key};
      final textVariables = <String, String>{};
      for (final variable in _effectiveVariables(template: template)) {
        // `{all}` / `{default}` / `{默认}` 始终是节点组变量：即使旧数据把它
        // 存成了文本型，也按节点绑定处理，避免文本替换破坏节点展开。
        final isAlias = TemplateVariable.isNodeGroupAlias(variable.key);
        if (!isAlias && variable.kind == TemplateVariableKind.text) {
          if (variable.textValue.isNotEmpty) {
            textVariables[variable.key] = variable.textValue;
          }
          continue;
        }
        // 自动检测出的 {all} 没有显式绑定，不要塞进 groups：交给合成器按
        // 旧语义处理（普通模板汇总全部节点，分组模板按 profile.nodes 生成）。
        // 只有用户改过绑定时才注入，保证默认输出与升级前完全一致。
        if (isAlias && !explicitKeys.contains(variable.key)) {
          continue;
        }
        final hasPrefixGroup =
            !explicitKeys.contains(variable.key) &&
            (groups[variable.key]?.isNotEmpty ?? false);
        if (!hasPrefixGroup) {
          // 节点组变量按绑定目标注入 groups，供 {变量名} 展开。
          groups[variable.key] = _nodesForVariable(variable, profile);
        }
      }
      final request = _TemplateSynthesisRequest(
        template: template,
        profile: profile,
        settings: widget.controller.settings,
        groups: groups,
        customTextVariables: textVariables,
      );
      final totalNodes =
          profile.nodes.length +
          groups.values.fold<int>(0, (sum, list) => sum + list.length);
      final offload =
          totalNodes >= _isolateNodeThreshold ||
          template.configJson.length >= _isolateTemplateBytesThreshold;
      final result = offload
          ? await compute(_runTemplateSynthesis, request)
          : _runTemplateSynthesis(request);
      if (!mounted || token != _generationToken) return;
      _jsonController.text = result.configJson;
      final draft = widget.controller.templateConfig;
      draft.selectedTemplateId = template.id;
      draft.nodeCount = result.nodeCount;
      draft.groupTags = List<String>.from(result.groupTags);
      draft.warnings = List<String>.from(result.warnings);
      setState(() {
        _nodeCount = result.nodeCount;
        _groupTags = List<String>.from(result.groupTags);
        _warnings = List<String>.from(result.warnings);
        _copied = false;
      });
      if (!silent) _showInfo('配置已生成');
    } catch (e) {
      if (mounted && token == _generationToken) {
        _showError('生成配置失败：$e');
      }
    } finally {
      if (mounted && token == _generationToken) {
        setState(() => _generating = false);
      }
    }
  }

  void _markCopied() {
    if (!mounted) return;
    setState(() => _copied = true);
    _copyResetTimer?.cancel();
    _copyResetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _copyJson() async {
    final text = _jsonController.text;
    if (text.trim().isEmpty) {
      _showError('当前没有可复制的配置 JSON');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _markCopied();
    _showInfo('配置 JSON 已复制');
  }

  void _formatJson() {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      _showError('当前没有可格式化的配置 JSON');
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      _jsonController.text = const JsonEncoder.withIndent('  ').convert(decoded);
      _showInfo('配置已格式化');
    } catch (e) {
      _showError('JSON 格式无效：$e');
    }
  }

  Future<void> _previewConfig() async {
    final raw = _jsonController.text;
    if (raw.trim().isEmpty) {
      _showError('请先在模板页生成配置');
      return;
    }
    String formatted;
    var isValidJson = false;
    try {
      formatted = const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
      isValidJson = true;
    } catch (_) {
      formatted = raw;
    }
    final host = _hostController.text.trim();
    final port = _portController.text.trim();
    final target = port.isEmpty ? host : '$host:$port';
    final byteLength = utf8.encode(formatted).length;
    await showDialog<void>(
      context: context,
      builder: (context) => _PreviewDialog(
        configText: formatted,
        isPreformatted: isValidJson,
        target: target,
        remoteConfigPath: _pathController.text.trim(),
        serviceName: _serviceController.text.trim(),
        byteLength: byteLength,
      ),
    );
  }

  void _clearJson() {
    setState(() {
      widget.controller.templateConfig.reset();
      _nodeCount = 0;
      _groupTags = const [];
      _warnings = const [];
      _copied = false;
    });
  }

  Future<void> _importTemplate() async {
    final input = TextEditingController();
    try {
      final payload = await showDialog<String>(
        context: context,
        builder: (dialogContext) {
          return AlertDialog(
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
              _ConsoleButton(
                label: '取消',
                icon: Icons.close_outlined,
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
              _ConsoleButton(
                label: '保存',
                icon: Icons.check_outlined,
                filled: true,
                onPressed: () => Navigator.of(dialogContext).pop(input.text),
              ),
            ],
          );
        },
      );
      if (payload == null || payload.trim().isEmpty) return;
      final decoded = jsonDecode(payload);
      if (decoded is! Map) {
        throw const FormatException('模板 JSON 根节点必须是对象');
      }
      final map = Map<String, dynamic>.from(decoded);
      final configRaw = map['configJson'];
      final configJson = configRaw is String
          ? configRaw
          : const JsonEncoder.withIndent('  ').convert(configRaw ?? map);
      final name = (map['name'] as String?)?.trim();
      final template = SubscribeTemplate(
        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
        name: (name == null || name.isEmpty)
            ? '自定义模板 ${_templates.length + 1}'
            : name,
        description: (map['description'] as String?) ?? '用户导入的自定义模板',
        configJson: configJson,
        isBuiltIn: false,
      );
      final updated = <SubscribeTemplate>[
        ..._templates.where((item) => item.id != template.id),
        template,
      ];
      await _storage.saveTemplates(updated);
      widget.controller.templateConfig.cachedTemplates = updated;
      if (!mounted) return;
      setState(() {
        _templates = updated;
        _selectedTemplateId = template.id;
      });
      if (widget.controller.activeProfile != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _generateConfig(silent: true);
        });
      }
      _showInfo('模板已导入并设为当前模板');
    } on FormatException catch (e) {
      _showError('模板 JSON 格式错误：$e');
    } catch (e) {
      _showError('导入模板失败：$e');
    } finally {
      input.dispose();
    }
  }

  /// 从远程 URL 拉取模板并保存为自定义模板。
  Future<void> _importTemplateFromUrl() async {
    final input = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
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
            _ConsoleButton(
              label: '取消',
              icon: Icons.close_outlined,
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            _ConsoleButton(
              label: '拉取',
              icon: Icons.cloud_download_outlined,
              filled: true,
              onPressed: () {
                final text = input.text.trim();
                Navigator.of(dialogContext).pop(text.isEmpty ? null : text);
              },
            ),
          ],
        );
      },
    );
    input.dispose();
    if (url == null || url.trim().isEmpty) return;

    _showInfo('正在从 URL 拉取模板…');
    try {
      final result = await TemplateFetcher().fetchTemplate(url);
      final template = SubscribeTemplate(
        id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
        name: result.name.isEmpty
            ? '自定义模板 ${_templates.length + 1}'
            : result.name,
        description: result.description,
        configJson: result.configJson,
        isBuiltIn: false,
      );
      final updated = <SubscribeTemplate>[
        ..._templates.where((item) => item.id != template.id),
        template,
      ];
      await _storage.saveTemplates(updated);
      widget.controller.templateConfig.cachedTemplates = updated;
      if (!mounted) return;
      setState(() {
        _templates = updated;
        _selectedTemplateId = template.id;
      });
      if (widget.controller.activeProfile != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _generateConfig(silent: true);
        });
      }
      _showInfo('远程模板已导入并设为当前模板');
    } on TemplateFetchException catch (e) {
      _showError(e.isNetwork ? '网络错误：${e.message}' : '模板格式错误：${e.message}');
    } catch (e) {
      _showError('从 URL 导入模板失败：$e');
    }
  }

  /// 预览选中模板的本体：名称、描述、来源、字节数与完整模板 JSON。
  ///
  /// 分组增强模板的 configJson 只是动态生成标记，此时展示说明，
  /// 并附上当前已生成的配置作为参考。
  Future<void> _previewTemplate() async {
    final template = _selectedTemplate();
    if (template == null) {
      _showError('请先导入或选择一个模板');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _TemplatePreviewDialog(
        template: template,
        settings: widget.controller.settings,
      ),
    );
  }

  /// 把当前生成（或手动编辑过）的配置导入「订阅与配置」并设为当前配置。
  Future<void> _importGeneratedConfig() async {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      _showError('请先生成配置');
      return;
    }
    final template = _selectedTemplate();
    final name = '模板配置 · ${template?.name ?? '未命名'}';
    try {
      await widget.controller.importLocalContent(name: name, content: raw);
      _showInfo('已导入「$name」并设为当前配置');
    } catch (e) {
      _showError('导入为当前配置失败：$e');
    }
  }

  /// 「保存为本地配置文件」：名称可改，并可选择是否立即设为当前配置。
  Future<void> _saveAsLocalProfile() async {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      _showError('请先生成配置');
      return;
    }
    final template = _selectedTemplate();
    final nameCtrl = TextEditingController(
      text: '模板配置 · ${template?.name ?? '未命名'}',
    );
    var activate = true;
    final result = await showDialog<_SaveProfileRequest>(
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
                _SaveProfileRequest(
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
    // showDialog 返回时关闭动画仍在构建 TextField，立即 dispose 会触发
    // 「TextEditingController was used after being disposed」。等退场结束再释放。
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameCtrl.dispose,
      ),
    );
    if (result == null) return;

    final previousActiveId = widget.controller.activeProfileId;
    try {
      await widget.controller.importLocalContent(
        name: result.name,
        content: raw,
      );
      if (!result.activate &&
          previousActiveId.isNotEmpty &&
          previousActiveId != widget.controller.activeProfileId) {
        // importLocalContent 按设计会把新配置设为当前；用户取消勾选时
        // 切回原配置，保持「只保存、不激活」的语义。
        await widget.controller.selectProfile(previousActiveId);
      }
      _showInfo(
        result.activate
            ? '已保存「${result.name}」并设为当前配置'
            : '已保存「${result.name}」，未切换当前配置',
      );
    } catch (e) {
      _showError('保存为本地配置文件失败：$e');
    }
  }

  OpenWrtDeploySettings? _readDeploySettings({
    List<OpenWrtDevicePreset>? presets,
    String? activePresetId,
  }) {
    final port = int.tryParse(_portController.text.trim());
    if (port == null || port <= 0 || port > 65535) {
      _showError('SSH 端口必须是 1 到 65535 之间的数字');
      return null;
    }
    return OpenWrtDeploySettings.fromJson(<String, dynamic>{
      'host': _hostController.text.trim(),
      'user': _userController.text.trim(),
      'password': _passwordController.text,
      'port': port,
      'remoteConfigPath': _pathController.text.trim(),
      'serviceName': _serviceController.text.trim(),
      'timeoutSeconds': _timeoutSeconds,
      'presets': (presets ?? _presets).map((preset) => preset.toJson()).toList(),
      'activePresetId': activePresetId ?? _activePresetId,
    });
  }

  Future<void> _persistDeploySettings(OpenWrtDeploySettings settings) async {
    await _storage.saveDeploySettings(settings);
    widget.controller.templateConfig.cachedDeploySettings = settings;
  }

  /// 把当前表单保存成一台设备预设；名称通过小对话框输入。
  Future<void> _savePreset() async {
    final activeMatches = _presets
        .where((preset) => preset.id == _activePresetId)
        .toList(growable: false);
    final nameCtrl = TextEditingController(
      text: activeMatches.isEmpty
          ? '路由器 ${_presets.length + 1}'
          : activeMatches.first.name,
    );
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
            onPressed: () => Navigator.of(dialogContext).pop(
              nameCtrl.text.trim(),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameCtrl.dispose,
      ),
    );
    if (name == null || name.isEmpty) return;

    final port = int.tryParse(_portController.text.trim());
    if (port == null || port <= 0 || port > 65535) {
      _showError('SSH 端口必须是 1 到 65535 之间的数字');
      return;
    }
    final id = _activePresetId.isNotEmpty
        ? _activePresetId
        : 'preset-${DateTime.now().millisecondsSinceEpoch}';
    final preset = OpenWrtDevicePreset(
      id: id,
      name: name,
      host: _hostController.text.trim(),
      port: port,
      user: _userController.text.trim(),
      password: _passwordController.text,
      remoteConfigPath: _pathController.text.trim(),
      serviceName: _serviceController.text.trim(),
      timeoutSeconds: _timeoutSeconds,
      autoBackup: _autoBackup,
    );
    final nextPresets = <OpenWrtDevicePreset>[
      for (final item in _presets)
        if (item.id != id) item,
      preset,
    ];
    final settings = _readDeploySettings(
      presets: nextPresets,
      activePresetId: id,
    );
    if (settings == null) return;
    try {
      await _persistDeploySettings(settings);
      if (!mounted) return;
      setState(() {
        _presets = nextPresets;
        _activePresetId = id;
      });
      _showInfo('预设「$name」已保存');
    } catch (e) {
      _showError('保存预设失败：$e');
    }
  }

  /// 切换预设：把预设字段填回表单并持久化 activePresetId。
  Future<void> _selectPreset(String id) async {
    final matches =
        _presets.where((preset) => preset.id == id).toList(growable: false);
    if (matches.isEmpty) return;
    final preset = matches.first;
    setState(() {
      _activePresetId = id;
      _hostController.text = preset.host;
      _userController.text = preset.user;
      _passwordController.text = preset.password;
      _portController.text = preset.port.toString();
      _pathController.text = preset.remoteConfigPath;
      _serviceController.text = preset.serviceName;
      _timeoutSeconds = preset.timeoutSeconds;
      _autoBackup = preset.autoBackup;
    });
    final settings = _readDeploySettings(activePresetId: id);
    if (settings == null) return;
    try {
      await _persistDeploySettings(settings);
    } catch (e) {
      _showError('保存预设选择失败：$e');
    }
  }

  Future<void> _deletePreset(String id) async {
    final matches =
        _presets.where((preset) => preset.id == id).toList(growable: false);
    if (matches.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除预设「${matches.first.name}」？'),
        content: const Text('只删除本机保存的设备信息，不影响路由器。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final nextPresets =
        _presets.where((preset) => preset.id != id).toList(growable: false);
    final nextActive = _activePresetId == id ? '' : _activePresetId;
    final settings = _readDeploySettings(
      presets: nextPresets,
      activePresetId: nextActive,
    );
    if (settings == null) return;
    try {
      await _persistDeploySettings(settings);
      if (!mounted) return;
      setState(() {
        _presets = nextPresets;
        _activePresetId = nextActive;
      });
      _showInfo('预设已删除');
    } catch (e) {
      _showError('删除预设失败：$e');
    }
  }

  Future<void> _saveDeploySettingsOnly() async {
    final settings = _readDeploySettings();
    if (settings == null) return;
    try {
      await _storage.saveDeploySettings(settings);
      widget.controller.templateConfig.cachedDeploySettings = settings;
      _showInfo('部署设置已仅保存在本机');
    } catch (e) {
      _showError('保存部署设置失败：$e');
    }
  }

  String _redactOutput(String value) {
    final secret = _passwordController.text;
    if (secret.isEmpty) return value;
    return value.replaceAll(secret, '[已隐藏]');
  }

  void _recordOutcome(String label, DeployResult result) {
    if (!mounted) return;
    setState(() {
      _outcome = _DeployOutcome(
        label: label,
        success: result.success,
        exitCode: result.exitCode,
        stdout: _redactOutput(result.stdout),
        stderr: _redactOutput(result.stderr),
      );
    });
  }

  void _recordException(String label, Object error) {
    if (!mounted) return;
    setState(() {
      _outcome = _DeployOutcome(
        label: label,
        success: false,
        exitCode: null,
        stdout: '',
        stderr: _redactOutput(error.toString()),
      );
    });
  }

  Future<void> _runDeploy({
    required String label,
    required Future<DeployResult> Function(OpenWrtDeployer deployer) action,
    bool confirm = false,
  }) async {
    if (confirm) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('确认$label？'),
          content: const Text('这将影响 OpenWrt 设备上的 sing-box 服务状态。'),
          actions: [
            _ConsoleButton(
              label: '取消',
              icon: Icons.close_outlined,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            _ConsoleButton(
              label: '确认',
              icon: Icons.check_outlined,
              filled: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final settings = _readDeploySettings();
    if (settings == null) return;
    setState(() => _deploying = true);
    try {
      await _storage.saveDeploySettings(settings);
      widget.controller.templateConfig.cachedDeploySettings = settings;
      final deployer = OpenWrtDeployer(settings: settings, runner: null);
      final result = await action(deployer);
      if (!mounted) return;
      _recordOutcome(label, result);
    } catch (e) {
      _showError('$label 失败：$e');
      _recordException(label, e);
    } finally {
      if (mounted) setState(() => _deploying = false);
    }
  }

  void _runWithConfig({
    required String label,
    required Future<DeployResult> Function(
      OpenWrtDeployer deployer,
      String configJson,
    )
    action,
  }) {
    final configJson = _jsonController.text;
    if (configJson.trim().isEmpty) {
      _showError('请先在模板页生成配置 JSON');
      return;
    }
    // 草稿里的 clash_api 带的是本机控制面凭据与本机端口。推到路由器前必须
    // 换掉：共用凭据等于把本机控制面的访问权交出去，而 0.0.0.0 监听会把
    // 路由器出站切换能力开放给整个 LAN。
    final deploySettings = _readDeploySettings();
    if (deploySettings == null) return;
    final sanitized = applyDeployClashApiOverride(
      configJson,
      secret: deploySettings.remoteClashApiSecret,
      listen: kDeployClashApiListen,
    );
    _runDeploy(
      label: label,
      action: (deployer) => action(deployer, sanitized),
    );
  }

  /// 推送并启动，成功后追加重启后的服务状态与最近 20 行路由器日志。
  Future<void> _pushAndStartWithFeedback() async {
    final configJson = _jsonController.text;
    if (configJson.trim().isEmpty) {
      _showError('请先在模板页生成配置 JSON');
      return;
    }
    final deploySettings = _readDeploySettings();
    if (deploySettings == null) return;
    final sanitized = applyDeployClashApiOverride(
      configJson,
      secret: deploySettings.remoteClashApiSecret,
      listen: kDeployClashApiListen,
    );
    setState(() => _deploying = true);
    try {
      await _persistDeploySettings(deploySettings);
      final deployer = OpenWrtDeployer(settings: deploySettings);
      final result = await deployer.deployAndStart(
        sanitized,
        autoBackup: _autoBackup,
      );
      OpenWrtServiceState? serviceState;
      var logs = '';
      var logNote = '';
      if (result.success) {
        serviceState = await deployer.serviceState();
        final logResult = await deployer.recentLogs();
        if (logResult.success) {
          logs = _redactOutput(logResult.stdout).trim();
          if (logs.isEmpty) logs = '（路由器暂无 sing-box 日志输出）';
        } else {
          logNote = '读取日志失败：${_redactOutput(logResult.stderr).trim()}';
        }
      }
      if (!mounted) return;
      setState(() {
        _outcome = _DeployOutcome(
          label: '推送并启动',
          success: result.success,
          exitCode: result.exitCode,
          stdout: _redactOutput(result.stdout),
          stderr: [
            _redactOutput(result.stderr),
            if (logNote.isNotEmpty) logNote,
          ].where((text) => text.trim().isNotEmpty).join('\n'),
          serviceState: serviceState,
          remoteLogs: logs,
        );
      });
    } catch (error) {
      _recordException('推送并启动', error);
    } finally {
      if (mounted) setState(() => _deploying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedTemplate = _selectedTemplate();
    final detectedPlaceholders = _detectedPlaceholders(selectedTemplate);
    final effectiveVariables = _effectiveVariables(
      template: selectedTemplate,
      detectedPlaceholders: detectedPlaceholders,
    );
    final explicitVariableKeys = <String>{
      for (final variable in _variables) variable.key,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(22, 22, 22, 0),
          child: MeridianPageHeader(
            title: '模板与部署',
            subtitle: '选模板生成配置，再推送到 OpenWrt 设备',
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: _WorkflowSteps(
            activeStep: switch (_selectedTab) {
              1 => 2,
              2 => 4,
              _ => 1,
            },
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _TabStrip(
              labels: const <String>['模板生成', '路由草稿编辑', 'OpenWrt 部署'],
              selectedIndex: _selectedTab,
              onSelect: (index) => setState(() {
                _selectedTab = index;
                if (index == 2) _deployTabMounted = true;
              }),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: IndexedStack(
            index: _selectedTab,
            children: [
              _TemplateTab(
                loading: _loadingTemplates,
                generating: _generating,
                copied: _copied,
                templates: _templates,
                selectedTemplateId: _selectedTemplateId,
                selectedTemplate: selectedTemplate,
                nodeCount: _nodeCount,
                groupTags: _groupTags,
                warnings: _warnings,
                jsonController: _jsonController,
                detectedPlaceholders: detectedPlaceholders,
                variables: effectiveVariables,
                explicitVariableKeys: explicitVariableKeys,
                profiles: widget.controller.profiles,
                foldPreview: _foldPreview,
                onFoldPreviewChanged: (value) =>
                    setState(() => _foldPreview = value),
                onVariableDraftChanged: _updateVariableDraft,
                onVariableCommitted: _commitVariables,
                onVariableChanged: _upsertVariable,
                onVariableDeleted: _deleteVariable,
                onAddVariable: _addVariable,
                onSelectTemplate: (value) {
                  setState(() => _selectedTemplateId = value);
                  // 切模板立即刷新预览，不必再点生成。
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _generateConfig(silent: true);
                  });
                },
                onGenerate: _generateConfig,
                onImport: _importTemplate,
                onImportFromUrl: _importTemplateFromUrl,
                onPreviewTemplate: _previewTemplate,
                onImportConfig: _importGeneratedConfig,
                onSaveAsProfile: _saveAsLocalProfile,
                onCopyJson: _copyJson,
                onFormatJson: _formatJson,
                onClearJson: _clearJson,
              ),
              // 路由草稿编辑：原「路由与 DNS · 路由编辑」页签，跟随模板工作流。
              _RouteDraftTab(
                controller: widget.controller.templateConfig.controller,
              ),
              if (_deployTabMounted)
                _DeployTab(
                  hostController: _hostController,
                  portController: _portController,
                  userController: _userController,
                  passwordController: _passwordController,
                  pathController: _pathController,
                  serviceController: _serviceController,
                  enabled: !_deploying,
                  deploying: _deploying,
                  outcome: _outcome,
                  presets: _presets,
                  activePresetId: _activePresetId,
                  autoBackup: _autoBackup,
                  onAutoBackupChanged: (value) =>
                      setState(() => _autoBackup = value),
                  onSelectPreset: _selectPreset,
                  onSavePreset: _savePreset,
                  onDeletePreset: _deletePreset,
                  onSaveSettings: _saveDeploySettingsOnly,
                  onTestConnection: () => _runDeploy(
                    label: '连通性测试',
                    action: (deployer) => deployer.testConnection(),
                  ),
                  onPushAndStart: _pushAndStartWithFeedback,
                  onPushConfig: () => _runWithConfig(
                    label: '推送配置',
                    action: (deployer, config) => deployer.pushConfig(config),
                  ),
                  onPreview: _previewConfig,
                  onStart: () => _runDeploy(
                    label: '启动服务',
                    action: (deployer) => deployer.controlService('start'),
                  ),
                  onStop: () => _runDeploy(
                    label: '停止服务',
                    confirm: true,
                    action: (deployer) => deployer.controlService('stop'),
                  ),
                  onRestart: () => _runDeploy(
                    label: '重启服务',
                    confirm: true,
                    action: (deployer) => deployer.controlService('restart'),
                  ),
                  onStatus: () => _runDeploy(
                    label: '查询状态',
                    action: (deployer) => deployer.serviceStatus(),
                  ),
                )
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeployOutcome {
  const _DeployOutcome({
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

/// 模板草稿的策略组 / 路由规则编辑。
///
/// 编辑对象是「模板与部署」页共享的 JSON 草稿，与当前运行配置无关；
/// 因此保留一句显式说明，避免用户误以为改动会立即生效。
class _RouteDraftTab extends StatelessWidget {
  const _RouteDraftTab({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
          child: Text(
            '此页编辑的是本页模板生成 / 推送所用的配置草稿，不直接影响当前运行配置',
            style: TextStyle(fontSize: 11.5, height: 1.5, color: mc.inkMuted),
          ),
        ),
        Expanded(child: RouteConfigEditor(controller: controller)),
      ],
    );
  }
}

/// 模板与部署的四步工作流指示器。
///
/// 步骤与页签不是一一对应：「预览 JSON」包含在「模板生成」页内，
/// 所以这里用 activeStep 单独表达当前所处阶段，而不是直接复用页签索引。
class _WorkflowSteps extends StatelessWidget {
  const _WorkflowSteps({required this.activeStep});

  final int activeStep;

  static const List<({int step, String label})> _steps = [
    (step: 1, label: '模板与变量'),
    (step: 2, label: '路由草稿编辑'),
    (step: 3, label: '预览 JSON'),
    (step: 4, label: '本地保存 / OpenWrt 部署'),
  ];

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in _steps)
          Builder(
            builder: (context) {
              final active = entry.step == activeStep;
              final done = entry.step < activeStep;
              final color = active
                  ? mc.accent
                  : done
                      ? mc.signalUp
                      : mc.inkMuted;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: active ? mc.accentSoft : mc.surfaceRecessed,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active ? mc.accent : mc.border,
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? mc.accent : Colors.transparent,
                        shape: BoxShape.circle,
                        border: Border.all(color: color, width: 1),
                      ),
                      child: Text(
                        '${entry.step}',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: active ? Colors.white : color,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      entry.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active ? mc.inkPrimary : mc.inkSecondary,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.labels,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: mc.surfaceRecessed,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: mc.border, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              _FocusableTab(
                label: labels[i],
                selected: selectedIndex == i,
                onTap: () => onSelect(i),
              ),
              if (i != labels.length - 1) const SizedBox(width: 3),
            ],
          ],
        ),
      ),
    );
  }
}

class _FocusableTab extends StatefulWidget {
  const _FocusableTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FocusableTab> createState() => _FocusableTabState();
}

class _FocusableTabState extends State<_FocusableTab> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;
  bool _hovered = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final borderColor = _focused
        ? mc.accent
        : widget.selected
            ? mc.border
            : Colors.transparent;
    return Focus(
      focusNode: _focusNode,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: widget.label,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.selected
                    ? mc.surface
                    : (_hovered ? mc.surfaceHover : Colors.transparent),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: borderColor, width: _focused ? 1.4 : 1),
                boxShadow: widget.selected
                    ? [
                        BoxShadow(
                          color: mc.cardShadow,
                          blurRadius: 5,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight:
                      widget.selected ? FontWeight.w600 : FontWeight.w500,
                  color: widget.selected || _hovered
                      ? mc.inkPrimary
                      : mc.inkSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({
    required this.children,
    this.header,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget? header;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: mc.border, width: 1),
        boxShadow: MeridianTheme.cardShadowFor(mc),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          ...children,
        ],
      ),
    );
  }
}

class _CardHeading extends StatelessWidget {
  const _CardHeading({required this.title, this.description});

  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Semantics(
      header: true,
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
          if (description != null) ...[
            const SizedBox(height: 4),
            Text(
              description!,
              style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _DesktopBadge extends StatelessWidget {
  const _DesktopBadge({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: mc.border, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 110),
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: MeridianTheme.tabular(
                size: 11.5,
                weight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconActionButton extends StatefulWidget {
  const _IconActionButton({
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;

  @override
  State<_IconActionButton> createState() => _IconActionButtonState();
}

class _IconActionButtonState extends State<_IconActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: widget.active
                  ? mc.signalUpSoft
                  : (_hovered ? mc.surfaceHover : Colors.transparent),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(
              widget.icon,
              size: 16,
              color: widget.onPressed == null
                  ? mc.inkMuted.withValues(alpha: 0.5)
                  : widget.active
                      ? mc.signalUp
                      : (_hovered ? mc.inkPrimary : mc.inkSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConsoleButton extends StatelessWidget {
  const _ConsoleButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.tone,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final style = ButtonStyle(
      animationDuration: const Duration(milliseconds: 150),
      mouseCursor: WidgetStateProperty.resolveWith<MouseCursor>((states) {
        if (states.contains(WidgetState.disabled)) return SystemMouseCursors.basic;
        return SystemMouseCursors.click;
      }),
      side: WidgetStateProperty.resolveWith<BorderSide?>((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: mc.accent, width: 1.4);
        }
        if (states.contains(WidgetState.disabled)) {
          return BorderSide(color: mc.border);
        }
        return BorderSide(
          color: filled ? mc.accent.withValues(alpha: 0) : mc.border,
          width: 1,
        );
      }),
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return mc.surfaceRecessed;
        if (states.contains(WidgetState.hovered) && !filled) return mc.surfaceHover;
        return filled ? mc.accent : mc.surface;
      }),
      foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) return mc.inkMuted;
        if (filled) return onPrimary;
        return tone ?? mc.inkPrimary;
      }),
      overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return mc.accentSoft;
        }
        return null;
      }),
      textStyle: WidgetStateProperty.all<TextStyle?>(
        const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      padding: WidgetStateProperty.all<EdgeInsetsGeometry>(
        const EdgeInsets.symmetric(horizontal: 13),
      ),
      minimumSize: WidgetStateProperty.all<Size>(const Size(0, 32)),
      shape: WidgetStateProperty.all<OutlinedBorder>(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      elevation: WidgetStateProperty.all<double>(0),
    );
    final iconWidget = Icon(
      icon,
      size: 16,
      color: onPressed == null
          ? mc.inkMuted
          : (filled ? onPrimary : (tone ?? mc.inkSecondary)),
    );
    return filled
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: Text(label),
            style: style,
          )
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: Text(label),
            style: style,
          );
  }
}

class _TemplateSelect extends StatefulWidget {
  const _TemplateSelect({
    required this.value,
    required this.templates,
    required this.onChanged,
  });

  final String value;
  final List<SubscribeTemplate> templates;
  final ValueChanged<String?> onChanged;

  @override
  State<_TemplateSelect> createState() => _TemplateSelectState();
}

class _TemplateSelectState extends State<_TemplateSelect> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: mc.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _hovered ? mc.borderStrong : mc.border,
            width: 1,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: widget.value,
            isExpanded: true,
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: mc.inkSecondary,
            ),
            style: TextStyle(
              fontSize: 13,
              color: mc.inkPrimary,
              fontWeight: FontWeight.w500,
            ),
            dropdownColor: mc.surface,
            menuMaxHeight: 280,
            items: widget.templates
                .map(
                  (template) => DropdownMenuItem<String>(
                    value: template.id,
                    child: Text(
                      (template.isBuiltIn ? '内置 · ' : '自定义 · ') +
                          template.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: widget.onChanged,
          ),
        ),
      ),
    );
  }
}

class _TemplateTab extends StatelessWidget {
  const _TemplateTab({
    required this.loading,
    required this.generating,
    required this.copied,
    required this.templates,
    required this.selectedTemplateId,
    required this.selectedTemplate,
    required this.nodeCount,
    required this.groupTags,
    required this.warnings,
    required this.jsonController,
    required this.detectedPlaceholders,
    required this.variables,
    required this.explicitVariableKeys,
    required this.profiles,
    required this.foldPreview,
    required this.onFoldPreviewChanged,
    required this.onVariableDraftChanged,
    required this.onVariableCommitted,
    required this.onVariableChanged,
    required this.onVariableDeleted,
    required this.onAddVariable,
    required this.onSelectTemplate,
    required this.onGenerate,
    required this.onImport,
    required this.onImportFromUrl,
    required this.onPreviewTemplate,
    required this.onImportConfig,
    required this.onSaveAsProfile,
    required this.onCopyJson,
    required this.onFormatJson,
    required this.onClearJson,
  });

  final bool loading;
  final bool generating;
  final bool copied;
  final List<SubscribeTemplate> templates;
  final String? selectedTemplateId;
  final SubscribeTemplate? selectedTemplate;
  final int nodeCount;
  final List<String> groupTags;
  final List<String> warnings;
  final TextEditingController jsonController;
  final List<String> detectedPlaceholders;
  final List<TemplateVariable> variables;
  final Set<String> explicitVariableKeys;
  final List<ProfileEntry> profiles;
  final bool foldPreview;
  final ValueChanged<bool> onFoldPreviewChanged;
  final ValueChanged<TemplateVariable> onVariableDraftChanged;
  final Future<void> Function() onVariableCommitted;
  final ValueChanged<TemplateVariable> onVariableChanged;
  final ValueChanged<String> onVariableDeleted;
  final VoidCallback onAddVariable;
  final ValueChanged<String> onSelectTemplate;
  final VoidCallback onGenerate;
  final VoidCallback onImport;
  final VoidCallback onImportFromUrl;
  final VoidCallback onPreviewTemplate;
  final VoidCallback onImportConfig;
  final VoidCallback onSaveAsProfile;
  final VoidCallback onCopyJson;
  final VoidCallback onFormatJson;
  final VoidCallback onClearJson;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final groupLabel = groupTags.isEmpty ? '无' : groupTags.join('、');
    final hasJson = TemplateConfigStore.hasNonWhitespace(jsonController.text);

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _PanelCard(
          header: const _CardHeading(
            title: '选择模板',
            description: '模板来源：内置模板 / Sub-Store / 本地导入。选择后生成配置。',
          ),
          children: [
            const SizedBox(height: 10),
            if (loading)
              Text(
                '正在读取本机模板…',
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              )
            else if (templates.isEmpty)
              Text(
                '暂无可用模板，请先导入模板 JSON。',
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '模板',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: mc.inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        _TemplateSelect(
                          value: selectedTemplateId ?? templates.first.id,
                          templates: templates,
                          onChanged: (value) {
                            if (value != null) onSelectTemplate(value);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Padding(
                    padding: const EdgeInsets.only(top: 22),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ConsoleButton(
                          label: generating ? '生成中…' : '生成配置',
                          icon: Icons.auto_awesome_outlined,
                          filled: true,
                          onPressed: generating || loading ? null : onGenerate,
                        ),
                        const SizedBox(width: 8),
                        _ConsoleButton(
                          label: '导入模板',
                          icon: Icons.file_upload_outlined,
                          onPressed: generating ? null : onImport,
                        ),
                        const SizedBox(width: 8),
                        _ConsoleButton(
                          label: '从 URL 导入',
                          icon: Icons.cloud_download_outlined,
                          onPressed: generating ? null : onImportFromUrl,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    selectedTemplate?.description ?? '导入模板后将在此显示说明。',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: selectedTemplate == null
                          ? mc.inkMuted
                          : mc.inkSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _ConsoleButton(
                  label: '预览模板',
                  icon: Icons.visibility_outlined,
                  onPressed: selectedTemplate == null ? null : onPreviewTemplate,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _PlaceholderVariablesPanel(
          detectedPlaceholders: detectedPlaceholders,
          variables: variables,
          explicitKeys: explicitVariableKeys,
          profiles: profiles,
          onDraftChanged: onVariableDraftChanged,
          onCommitted: onVariableCommitted,
          onChanged: onVariableChanged,
          onDeleted: onVariableDeleted,
          onAdd: onAddVariable,
        ),
        const SizedBox(height: 12),
        _PanelCard(
          padding: EdgeInsets.zero,
          header: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: mc.border, width: 1)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '配置预览',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                      _DesktopBadge(label: '节点数', value: '$nodeCount'),
                      _DesktopBadge(label: '策略组', value: groupLabel),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _IconActionButton(
                      icon: Icons.unfold_more_rounded,
                      tooltip: '折叠预览',
                      active: foldPreview,
                      onPressed: hasJson
                          ? () => onFoldPreviewChanged(true)
                          : null,
                    ),
                    _IconActionButton(
                      icon: Icons.edit_note_rounded,
                      tooltip: '编辑 JSON',
                      active: !foldPreview,
                      onPressed: hasJson
                          ? () => onFoldPreviewChanged(false)
                          : null,
                    ),
                    _IconActionButton(
                      icon: copied ? Icons.check_rounded : Icons.copy_all_outlined,
                      tooltip: copied ? '已复制' : '复制',
                      active: copied,
                      onPressed: onCopyJson,
                    ),
                    _IconActionButton(
                      icon: Icons.format_align_left_outlined,
                      tooltip: '格式化 JSON',
                      onPressed: onFormatJson,
                    ),
                    _IconActionButton(
                      icon: Icons.delete_outline,
                      tooltip: '清空',
                      onPressed: onClearJson,
                    ),
                  ],
                ),
              ],
            ),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (warnings.isNotEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: mc.warningSoft,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: mc.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '生成提示',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: mc.warning,
                            ),
                          ),
                          for (final warning in warnings)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                warning,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: mc.inkPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (foldPreview && hasJson)
                    JsonCodeViewer(json: jsonController.text, maxHeight: 360)
                  else
                    _CodeEditor(
                      controller: jsonController,
                      hasContent: hasJson,
                    ),
                  const SizedBox(height: 12),
                  Text(
                    '「保存为本地配置文件」可直接写入「订阅与配置」，'
                    '并按需决定是否立即激活；之后仍可继续编辑 JSON。',
                    style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      _ConsoleButton(
                        label: '导入为当前配置',
                        icon: Icons.playlist_add_check_circle_outlined,
                        onPressed: hasJson ? onImportConfig : null,
                      ),
                      _ConsoleButton(
                        label: '保存为本地配置文件',
                        icon: Icons.save_alt_rounded,
                        filled: true,
                        onPressed: hasJson ? onSaveAsProfile : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 占位符变量面板：自动列出模板检测到的 `{变量名}`，并允许绑定订阅或文本。
class _PlaceholderVariablesPanel extends StatelessWidget {
  const _PlaceholderVariablesPanel({
    required this.detectedPlaceholders,
    required this.variables,
    required this.explicitKeys,
    required this.profiles,
    required this.onDraftChanged,
    required this.onCommitted,
    required this.onChanged,
    required this.onDeleted,
    required this.onAdd,
  });

  final List<String> detectedPlaceholders;
  final List<TemplateVariable> variables;
  final Set<String> explicitKeys;
  final List<ProfileEntry> profiles;
  final ValueChanged<TemplateVariable> onDraftChanged;
  final Future<void> Function() onCommitted;
  final ValueChanged<TemplateVariable> onChanged;
  final ValueChanged<String> onDeleted;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return _PanelCard(
      header: const _CardHeading(
        title: '占位符变量',
        description: '把模板里的 {变量名} 绑定到订阅节点组或固定文本；'
            '自动检测到的占位符默认绑定当前活动订阅。',
      ),
      children: [
        const SizedBox(height: 10),
        if (detectedPlaceholders.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final key in detectedPlaceholders)
                _PlaceholderChip(
                  label: key,
                  auto: !explicitKeys.contains(key),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (variables.isEmpty)
          Text(
            detectedPlaceholders.isEmpty
                ? '当前模板没有检测到占位符，可手动新增 {变量名}。'
                : '占位符将按当前活动订阅解析节点。',
            style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
          )
        else
          for (var i = 0; i < variables.length; i++) ...[
            _VariableRow(
              key: ValueKey<String>('variable-${variables[i].key}'),
              variable: variables[i],
              explicit: explicitKeys.contains(variables[i].key),
              profiles: profiles,
              onDraftChanged: onDraftChanged,
              onCommitted: onCommitted,
              onChanged: onChanged,
              onDeleted: () => onDeleted(variables[i].key),
            ),
            if (i != variables.length - 1)
              Divider(height: 16, thickness: 1, color: mc.borderSubtle),
          ],
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: _ConsoleButton(
            label: '新增变量',
            icon: Icons.add_rounded,
            onPressed: onAdd,
          ),
        ),
      ],
    );
  }
}

class _PlaceholderChip extends StatelessWidget {
  const _PlaceholderChip({required this.label, required this.auto});

  final String label;
  final bool auto;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: auto ? '自动检测：默认绑定当前活动订阅' : '自定义变量',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: mc.accentSoft,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: mc.accent.withValues(alpha: 0.3)),
        ),
        child: Text(
          '{$label}',
          style: MeridianTheme.mono(
            size: 11.5,
            weight: FontWeight.w600,
            color: mc.accent,
          ),
        ),
      ),
    );
  }
}

class _VariableRow extends StatelessWidget {
  const _VariableRow({
    super.key,
    required this.variable,
    required this.explicit,
    required this.profiles,
    required this.onDraftChanged,
    required this.onCommitted,
    required this.onChanged,
    required this.onDeleted,
  });

  final TemplateVariable variable;
  final bool explicit;
  final List<ProfileEntry> profiles;
  final ValueChanged<TemplateVariable> onDraftChanged;
  final Future<void> Function() onCommitted;
  final ValueChanged<TemplateVariable> onChanged;
  final VoidCallback onDeleted;

  String get _effectiveProfileId {
    if (variable.profileId == TemplateVariable.activeProfileToken ||
        variable.profileId == TemplateVariable.allProfilesToken ||
        profiles.any((profile) => profile.id == variable.profileId)) {
      return variable.profileId;
    }
    return TemplateVariable.activeProfileToken;
  }

  @override
  Widget build(BuildContext context) {
    // `{all}` 等节点组别名只允许绑定订阅，不能切换成文本变量。
    final isAlias = TemplateVariable.isNodeGroupAlias(variable.key);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _PlaceholderChip(label: variable.key, auto: !explicit),
        if (!isAlias)
          SizedBox(
            width: 118,
            child: _MiniSelect<TemplateVariableKind>(
              value: variable.kind,
              items: [
                for (final kind in TemplateVariableKind.values)
                  DropdownMenuItem<TemplateVariableKind>(
                    value: kind,
                    child: Text(kind.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (kind) {
                if (kind == null) return;
                onChanged(
                  variable.copyWith(
                    kind: kind,
                    profileId: _effectiveProfileId,
                  ),
                );
              },
            ),
          ),
        if (isAlias || variable.kind == TemplateVariableKind.nodeGroup)
          SizedBox(
            width: 190,
            child: _MiniSelect<String>(
              value: _effectiveProfileId,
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
                    child: Text(profile.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (profileId) {
                if (profileId == null) return;
                onChanged(variable.copyWith(profileId: profileId));
              },
            ),
          )
        else
          SizedBox(
            width: 210,
            child: _VariableTextInput(
              variable: variable,
              onChanged: onDraftChanged,
              onCommitted: onCommitted,
            ),
          ),
        if (explicit)
          _IconActionButton(
            icon: Icons.delete_outline,
            tooltip: '删除变量',
            onPressed: onDeleted,
          ),
      ],
    );
  }
}

/// 紧凑下拉框，复用主题 token；窄屏下由外层 Wrap 换行。
class _MiniSelect<T> extends StatelessWidget {
  const _MiniSelect({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: mc.surface,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: mc.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 16,
            color: mc.inkSecondary,
          ),
          dropdownColor: mc.surface,
          style: TextStyle(fontSize: 12, color: mc.inkPrimary),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// 文本变量的输入框；编辑过程中只更新草稿，失焦/提交时落盘并刷新预览。
class _VariableTextInput extends StatefulWidget {
  const _VariableTextInput({
    required this.variable,
    required this.onChanged,
    required this.onCommitted,
  });

  final TemplateVariable variable;
  final ValueChanged<TemplateVariable> onChanged;
  final Future<void> Function() onCommitted;

  @override
  State<_VariableTextInput> createState() => _VariableTextInputState();
}

class _VariableTextInputState extends State<_VariableTextInput> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.variable.textValue,
  );

  @override
  void didUpdateWidget(covariant _VariableTextInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.variable.textValue != widget.variable.textValue &&
        _controller.text != widget.variable.textValue) {
      _controller.text = widget.variable.textValue;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return TextField(
      controller: _controller,
      style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
      decoration: InputDecoration(
        isDense: true,
        hintText: '替换文本',
        hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 9,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: mc.accent, width: 1.3),
        ),
      ),
      onChanged: (value) =>
          widget.onChanged(widget.variable.copyWith(textValue: value)),
      onEditingComplete: widget.onCommitted,
      onTapOutside: (_) => widget.onCommitted(),
    );
  }
}

class _CodeEditor extends StatelessWidget {
  const _CodeEditor({required this.controller, required this.hasContent});

  final TextEditingController controller;
  final bool hasContent;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      height: 360,
      decoration: BoxDecoration(
        color: mc.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: mc.border, width: 1),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                child: TextField(
                  controller: controller,
                  minLines: null,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  style: MeridianTheme.mono(size: 12.5, height: 1.5),
                  cursorColor: mc.accent,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    filled: false,
                  ),
                ),
              ),
            ),
          ),
          if (!hasContent)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.data_object_outlined,
                        size: 28,
                        color: mc.inkMuted.withValues(alpha: 0.7),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '尚未生成配置',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: mc.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '选择模板后点击「生成配置」，结果会显示在这里。',
                        style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DeployTab extends StatelessWidget {
  const _DeployTab({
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
  final _DeployOutcome? outcome;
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
    final mc = context.mc;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _PanelCard(
          header: const _CardHeading(
            title: '设备预设',
            description: '保存多台 OpenWrt 路由器的连接信息；切换预设会填回下方表单。',
          ),
          children: [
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
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ConsoleButton(
                  label: '保存为预设',
                  icon: Icons.bookmark_add_outlined,
                  onPressed: enabled ? onSavePreset : null,
                ),
                if (activePresetId.isNotEmpty)
                  _ConsoleButton(
                    label: '删除当前预设',
                    icon: Icons.bookmark_remove_outlined,
                    tone: mc.danger,
                    onPressed:
                        enabled ? () => onDeletePreset(activePresetId) : null,
                  ),
              ],
            ),
            const SizedBox(height: 10),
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
        const SizedBox(height: 12),
        _PanelCard(
          header: const _CardHeading(
            title: '连接设置',
            description: '填写设备地址与认证信息，设置仅保存在本机。',
          ),
          children: [
            const SizedBox(height: 10),
            if (deploying)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '正在执行…',
                  style: TextStyle(fontSize: 11.5, color: mc.accent),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: _DeployField(
                    controller: hostController,
                    label: '主机地址',
                    enabled: enabled,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: _DeployField(
                    controller: portController,
                    label: 'SSH 端口',
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _DeployField(
              controller: userController,
              label: '用户名',
              enabled: enabled,
            ),
            const SizedBox(height: 12),
            _DeployField(
              controller: passwordController,
              label: '密码',
              enabled: enabled,
              obscureText: true,
              helperText: '仅保存在本机，请勿在公共设备保存',
            ),
            const SizedBox(height: 12),
            _DeployField(
              controller: pathController,
              label: '远端配置路径',
              enabled: enabled,
            ),
            const SizedBox(height: 12),
            _DeployField(
              controller: serviceController,
              label: '服务名',
              enabled: enabled,
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ConsoleButton(
                  label: '保存设置',
                  icon: Icons.save_outlined,
                  onPressed: enabled ? onSaveSettings : null,
                ),
                _ConsoleButton(
                  label: '连通性测试',
                  icon: Icons.link_outlined,
                  onPressed: enabled ? onTestConnection : null,
                ),
                _ConsoleButton(
                  label: '推送并启动',
                  icon: Icons.rocket_launch_outlined,
                  filled: true,
                  onPressed: enabled ? onPushAndStart : null,
                ),
                _ConsoleButton(
                  label: '推送配置',
                  icon: Icons.cloud_upload_outlined,
                  onPressed: enabled ? onPushConfig : null,
                ),
                _ConsoleButton(
                  label: '预览配置',
                  icon: Icons.visibility_outlined,
                  onPressed: enabled ? onPreview : null,
                ),
                _ConsoleButton(
                  label: '启动',
                  icon: Icons.play_arrow_outlined,
                  onPressed: enabled ? onStart : null,
                ),
                _ConsoleButton(
                  label: '停止',
                  icon: Icons.stop_circle_outlined,
                  tone: mc.danger,
                  onPressed: enabled ? onStop : null,
                ),
                _ConsoleButton(
                  label: '重启',
                  icon: Icons.restart_alt_outlined,
                  tone: mc.warning,
                  onPressed: enabled ? onRestart : null,
                ),
                _ConsoleButton(
                  label: '查询状态',
                  icon: Icons.monitor_heart_outlined,
                  onPressed: enabled ? onStatus : null,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _PanelCard(
          header: const _CardHeading(title: '执行结果'),
          children: [
            const SizedBox(height: 12),
            if (outcome == null)
              Text(
                '尚无操作记录。',
                style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
              )
            else
              _ResultPanel(outcome: outcome!),
          ],
        ),
      ],
    );
  }
}

class _DeployField extends StatelessWidget {
  const _DeployField({
    required this.controller,
    required this.label,
    required this.enabled,
    this.obscureText = false,
    this.keyboardType,
    this.helperText,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool obscureText;
  final TextInputType? keyboardType;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: mc.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          enabled: enabled,
          obscureText: obscureText,
          keyboardType: keyboardType,
          style: TextStyle(fontSize: 13, color: mc.inkPrimary),
          decoration: InputDecoration(
            hintText: helperText,
            helperText: helperText,
            helperMaxLines: helperText == null ? null : 2,
            filled: true,
            fillColor: mc.surface,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            hintStyle: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: mc.accent, width: 1.3),
            ),
          ),
        ),
      ],
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.outcome});

  final _DeployOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final statusText = outcome.success ? '成功' : '失败';
    final statusColor = outcome.success ? mc.signalUp : mc.danger;
    final statusIcon = outcome.success
        ? Icons.check_circle_outline
        : Icons.error_outline;
    final exitCodeText = outcome.exitCode == null
        ? ''
        : '，退出码 ${outcome.exitCode}';
    final semanticsLabel =
        '最近一次操作，${outcome.label}，$statusText$exitCodeText';
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(statusIcon, size: 16, color: statusColor),
              const SizedBox(width: 6),
              Text(
                '${outcome.label}：$statusText',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: statusColor,
                ),
              ),
              const Spacer(),
              if (outcome.exitCode != null) ...[
                Text(
                  '退出码',
                  style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                ),
                const SizedBox(width: 5),
                Text(
                  outcome.exitCode.toString(),
                  style: MeridianTheme.tabular(
                    size: 12,
                    color: mc.inkSecondary,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: mc.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                  _LogBlock(
                    title: '路由器内核日志（最近 20 行）',
                    text: outcome.remoteLogs,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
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
        Text(
          '服务状态',
          style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
        ),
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
          Text(
            title,
            style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
          ),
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
        _ConsoleButton(
          label: '复制模板 JSON',
          icon: Icons.copy_all_outlined,
          onPressed: copyText.isEmpty ? null : () => _copy(context, copyText),
        ),
        _ConsoleButton(
          label: '关闭',
          icon: Icons.close_outlined,
          filled: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _PreviewDialog extends StatelessWidget {
  const _PreviewDialog({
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
            _PreviewMetaRow(
              label: '服务名',
              value: serviceName,
              style: metaStyle,
            ),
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
        _ConsoleButton(
          label: '复制',
          icon: Icons.copy_all_outlined,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: configText));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('配置已复制到剪贴板')),
            );
          },
        ),
        _ConsoleButton(
          label: '关闭',
          icon: Icons.close_outlined,
          filled: true,
          onPressed: () => Navigator.of(context).pop(),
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
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          ),
          Expanded(child: SelectableText(value, style: style)),
        ],
      ),
    );
  }
}
