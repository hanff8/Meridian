import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/subscribe_template.dart';
import '../../core/config/subscribe_template_synthesizer.dart';
import '../../core/config/template_fetcher.dart';
import '../../core/deploy/deploy_config_sanitizer.dart';
import '../../core/deploy/openwrt_deployer.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/deploy_settings.dart';
import '../../core/models/profile_entry.dart';
import '../../core/models/proxy_node.dart';
import '../../core/models/template_variable.dart';
import '../../core/storage/storage_service.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/route_config_editor.dart';
import 'template_deploy/openwrt_deploy_tab.dart';
import 'template_deploy/template_deploy_chrome.dart';
import 'template_deploy/template_deploy_dialogs.dart';
import 'template_deploy/template_studio_tab.dart';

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
///
/// 界面按工作流拆成三个页签（模板生成 / 路由草稿编辑 / OpenWrt 部署），
/// 各页签的视图与组件位于 `template_deploy/` 子目录；本文件只保留状态、
/// 业务逻辑与三个页签的装配。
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
  final TextEditingController _hostController = TextEditingController(
    text: '192.168.31.1',
  );
  final TextEditingController _userController = TextEditingController(
    text: 'root',
  );
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _portController = TextEditingController(
    text: '22',
  );
  final TextEditingController _pathController = TextEditingController(
    text: '/etc/sing-box/config.json',
  );
  final TextEditingController _serviceController = TextEditingController(
    text: 'sing-box',
  );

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
  TemplateDeployOutcome? _outcome;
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
    _selectedTemplateId =
        hasDraft && templates.any((template) => template.id == draftTemplateId)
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
      final prefix =
          config['subscription_prefix'] ??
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
        detectedPlaceholders ??
        _detectedPlaceholders(template ?? _selectedTemplate());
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
      _variables = _variables.where((variable) => variable.key != key).toList();
    });
    _commitVariables();
  }

  Future<void> _addVariable() async {
    final existingKeys = _variables.map((variable) => variable.key).toList();
    final created = await showAddVariableDialog(
      context,
      profiles: widget.controller.profiles,
      existingKeys: existingKeys,
    );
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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
      _jsonController.text = const JsonEncoder.withIndent(
        '  ',
      ).convert(decoded);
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
    await showDeployConfigPreviewDialog(
      context,
      configText: formatted,
      isPreformatted: isValidJson,
      target: target,
      remoteConfigPath: _pathController.text.trim(),
      serviceName: _serviceController.text.trim(),
      byteLength: byteLength,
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
    final payload = await showImportTemplateDialog(context);
    if (payload == null || payload.trim().isEmpty) return;
    try {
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
    }
  }

  /// 从远程 URL 拉取模板并保存为自定义模板。
  Future<void> _importTemplateFromUrl() async {
    final url = await showImportTemplateUrlDialog(context);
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
  Future<void> _previewTemplate() async {
    final template = _selectedTemplate();
    if (template == null) {
      _showError('请先导入或选择一个模板');
      return;
    }
    await showTemplatePreviewDialog(
      context,
      template: template,
      settings: widget.controller.settings,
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
    final result = await showSaveLocalProfileDialog(
      context,
      initialName: '模板配置 · ${template?.name ?? '未命名'}',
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
      'presets': (presets ?? _presets)
          .map((preset) => preset.toJson())
          .toList(),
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
    final name = await showSavePresetDialog(
      context,
      initialName: activeMatches.isEmpty
          ? '路由器 ${_presets.length + 1}'
          : activeMatches.first.name,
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
    final matches = _presets
        .where((preset) => preset.id == id)
        .toList(growable: false);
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
    final matches = _presets
        .where((preset) => preset.id == id)
        .toList(growable: false);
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
    final nextPresets = _presets
        .where((preset) => preset.id != id)
        .toList(growable: false);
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
      _outcome = TemplateDeployOutcome(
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
      _outcome = TemplateDeployOutcome(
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
            TemplateDeployActionButton(
              label: '取消',
              icon: Icons.close_outlined,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            TemplateDeployActionButton(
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
    _runDeploy(label: label, action: (deployer) => action(deployer, sanitized));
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
        _outcome = TemplateDeployOutcome(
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

    final hPad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, hPad, hPad, 0),
          child: MeridianPageHeader(
            title: '模板与部署',
            badge: MeridianPill(
              text: _nodeCount > 0
                  ? '$_nodeCount 节点 · ${_groupTags.length} 组'
                  : '未生成配置',
              icon: Icons.description_outlined,
              mono: false,
            ),
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: TemplateDeploySegmentBar(
            selectedIndex: _selectedTab,
            onSelect: (index) => setState(() {
              _selectedTab = index;
              if (index == 2) _deployTabMounted = true;
            }),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: IndexedStack(
            index: _selectedTab,
            children: [
              TemplateStudioTab(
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
                OpenWrtDeployTab(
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

/// 模板草稿的策略组 / 路由规则编辑。
///
/// 编辑对象是「模板与部署」页共享的 JSON 草稿，与当前运行配置无关；
/// 因此保留一句显式说明，避免用户误以为改动会立即生效。
class _RouteDraftTab extends StatelessWidget {
  const _RouteDraftTab({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(22, 0, 22, 10),
          child: TemplateInfoBanner(
            icon: Icons.info_outline_rounded,
            text:
                '此页编辑的是本页模板生成 / 推送所用的配置草稿，'
                '不直接影响当前运行配置',
          ),
        ),
        Expanded(child: RouteConfigEditor(controller: controller)),
      ],
    );
  }
}
