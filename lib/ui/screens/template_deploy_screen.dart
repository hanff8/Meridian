import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/config_generator.dart';
import '../../core/deploy/deploy_config_sanitizer.dart';
import '../../core/deploy/openwrt_deployer.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/config_generator_recipe.dart';
import '../../core/models/deploy_settings.dart';
import '../../core/models/profile_entry.dart';
import '../../core/storage/storage_service.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/route_config_editor.dart';
import 'template_deploy/config_generator_tab.dart';
import 'template_deploy/openwrt_deploy_tab.dart';
import 'template_deploy/template_deploy_chrome.dart';
import 'template_deploy/template_deploy_dialogs.dart';

class _GeneratorRequest {
  const _GeneratorRequest({
    required this.recipe,
    required this.profiles,
    required this.activeProfile,
    required this.settings,
  });

  final ConfigGeneratorRecipe recipe;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final AppSettings settings;
}

ConfigGenerateResult _runConfigGenerator(_GeneratorRequest request) {
  return const ConfigGenerator().generate(
    recipe: request.recipe,
    profiles: request.profiles,
    activeProfile: request.activeProfile,
    settings: request.settings,
  );
}

/// 配置生成与 OpenWrt 部署工作台。
///
/// 界面按工作流拆成三个页签（配置生成器 / 路由草稿编辑 / OpenWrt 部署），
/// 各页签的视图与组件位于 `template_deploy/` 子目录；本文件只保留状态、
/// 生成与部署业务逻辑以及三个页签的装配。
class TemplateDeployScreen extends StatefulWidget {
  const TemplateDeployScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<TemplateDeployScreen> createState() => _TemplateDeployScreenState();
}

class _TemplateDeployScreenState extends State<TemplateDeployScreen> {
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

  List<ConfigGeneratorRecipe> _recipes = ConfigGeneratorCatalog.builtIns;
  ConfigGeneratorRecipe _activeRecipe = ConfigGeneratorCatalog.tunGrouped;
  int _nodeCount = 0;
  int _filteredOutCount = 0;
  List<String> _groupTags = const [];
  List<String> _warnings = const [];
  int _timeoutSeconds = 30;
  int _selectedTab = 0;

  /// 多设备预设与「推送前自动备份」开关。
  List<OpenWrtDevicePreset> _presets = const [];
  String _activePresetId = '';
  bool _autoBackup = true;

  bool _loadingRecipes = true;
  bool _generating = false;
  bool _deploying = false;
  bool _foldPreview = false;
  bool _deployTabMounted = false;
  bool _copied = false;
  Timer? _copyResetTimer;
  TemplateDeployOutcome? _outcome;
  int _generationToken = 0;

  /// 节点总数超过阈值时改走后台 Isolate，避免阻塞切页与动画帧。
  static const int _isolateNodeThreshold = 60;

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
    required List<ConfigGeneratorRecipe> recipes,
    required OpenWrtDeploySettings settings,
  }) {
    _recipes = recipes.isEmpty ? ConfigGeneratorCatalog.builtIns : recipes;
    final draft = widget.controller.templateConfig;
    final hasDraft = draft.hasConfig;

    if (draft.activeRecipe != null) {
      _activeRecipe = draft.activeRecipe!;
    } else if (draft.selectedRecipeId != null &&
        _recipes.any((r) => r.id == draft.selectedRecipeId)) {
      _activeRecipe = _recipes.firstWhere(
        (r) => r.id == draft.selectedRecipeId,
      );
    } else {
      _activeRecipe = _recipes.first;
    }

    if (hasDraft) {
      _nodeCount = draft.nodeCount;
      _filteredOutCount = draft.filteredOutCount;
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
    final active = _presets
        .where((preset) => preset.id == _activePresetId)
        .toList(growable: false);
    _autoBackup = active.isEmpty ? true : active.first.autoBackup;
    _loadingRecipes = false;
  }

  void _hydrateFromStoreCache() {
    final draft = widget.controller.templateConfig;
    _applyLoadedResources(
      recipes: draft.cachedRecipes!,
      settings: draft.cachedDeploySettings!,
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
        _storage.loadGeneratorRecipes(),
        _storage.loadDeploySettings(),
      ]);
      if (!mounted) return;
      final recipes = results[0] as List<ConfigGeneratorRecipe>;
      final settings = results[1] as OpenWrtDeploySettings;
      final draft = widget.controller.templateConfig;
      draft.cachedRecipes = recipes;
      draft.cachedDeploySettings = settings;
      setState(() {
        _applyLoadedResources(recipes: recipes, settings: settings);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingRecipes = false);
      _showError('加载配置方案或部署设置失败：$e');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _selectRecipe(String id) {
    final match = _recipes.where((r) => r.id == id).toList(growable: false);
    if (match.isEmpty) return;
    final next = match.first;
    setState(() => _activeRecipe = next);
    widget.controller.templateConfig
      ..selectedRecipeId = next.id
      ..activeRecipe = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _generateConfig(silent: true);
    });
  }

  void _updateRecipe(ConfigGeneratorRecipe next) {
    setState(() => _activeRecipe = next);
    widget.controller.templateConfig
      ..selectedRecipeId = next.id
      ..activeRecipe = next;
    _generateConfig(silent: true);
  }

  Future<void> _saveCurrentRecipe() async {
    final updated = <ConfigGeneratorRecipe>[
      for (final item in _recipes)
        if (item.id == _activeRecipe.id) _activeRecipe else item,
      if (!_recipes.any((item) => item.id == _activeRecipe.id)) _activeRecipe,
    ];
    try {
      await _storage.saveGeneratorRecipes(updated);
      widget.controller.templateConfig.cachedRecipes = updated;
      if (!mounted) return;
      setState(() => _recipes = updated);
      _showInfo('方案「${_activeRecipe.name}」已保存');
    } catch (e) {
      _showError('保存方案失败：$e');
    }
  }

  Future<void> _saveRecipeAs() async {
    final res = await showSaveRecipeDialog(
      context,
      initialName: '${_activeRecipe.name}（自定义）',
      initialDescription: _activeRecipe.description,
    );
    if (res == null) return;
    final created = _activeRecipe.copyWith(
      id: 'recipe-${DateTime.now().millisecondsSinceEpoch}',
      name: res.name,
      description: res.description,
      isBuiltIn: false,
    );
    final updated = <ConfigGeneratorRecipe>[..._recipes, created];
    try {
      await _storage.saveGeneratorRecipes(updated);
      widget.controller.templateConfig
        ..cachedRecipes = updated
        ..selectedRecipeId = created.id
        ..activeRecipe = created;
      if (!mounted) return;
      setState(() {
        _recipes = updated;
        _activeRecipe = created;
      });
      _showInfo('已另存方案「${created.name}」');
    } catch (e) {
      _showError('另存方案失败：$e');
    }
  }

  Future<void> _resetBuiltInRecipe() async {
    final builtIn = ConfigGeneratorCatalog.byId(_activeRecipe.id);
    if (builtIn == null) return;
    final updated = <ConfigGeneratorRecipe>[
      for (final item in _recipes)
        if (item.id == builtIn.id) builtIn else item,
    ];
    try {
      await _storage.saveGeneratorRecipes(updated);
      widget.controller.templateConfig
        ..cachedRecipes = updated
        ..selectedRecipeId = builtIn.id
        ..activeRecipe = builtIn;
      if (!mounted) return;
      setState(() {
        _recipes = updated;
        _activeRecipe = builtIn;
      });
      _generateConfig(silent: true);
      _showInfo('已恢复「${builtIn.name}」默认参数');
    } catch (e) {
      _showError('重置方案失败：$e');
    }
  }

  Future<void> _deleteCurrentRecipe() async {
    if (_activeRecipe.isBuiltIn) return;
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '删除方案「${_activeRecipe.name}」？',
      message: '删除后无法恢复，但不影响已生成的配置文件。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (confirmed != true) return;
    final remaining = _recipes
        .where((r) => r.id != _activeRecipe.id)
        .toList(growable: false);
    final nextRecipes = remaining.isEmpty
        ? ConfigGeneratorCatalog.builtIns
        : remaining;
    final nextActive = nextRecipes.first;
    try {
      await _storage.saveGeneratorRecipes(nextRecipes);
      widget.controller.templateConfig
        ..cachedRecipes = nextRecipes
        ..selectedRecipeId = nextActive.id
        ..activeRecipe = nextActive;
      if (!mounted) return;
      setState(() {
        _recipes = nextRecipes;
        _activeRecipe = nextActive;
      });
      _generateConfig(silent: true);
      _showInfo('方案已删除');
    } catch (e) {
      _showError('删除方案失败：$e');
    }
  }

  Future<void> _addCustomGroup() async {
    final existing = <String>{
      for (final g in _activeRecipe.customGroups) g.tag,
    };
    final created = await showCustomGroupDialog(
      context,
      existingTags: existing,
    );
    if (created == null) return;
    _updateRecipe(
      _activeRecipe.copyWith(
        customGroups: <CustomGeneratorGroup>[
          ..._activeRecipe.customGroups,
          created,
        ],
      ),
    );
  }

  Future<void> _editCustomGroup(CustomGeneratorGroup target) async {
    final existing = <String>{
      for (final g in _activeRecipe.customGroups)
        if (g.id != target.id) g.tag,
    };
    final edited = await showCustomGroupDialog(
      context,
      existingTags: existing,
      initial: target,
    );
    if (edited == null) return;
    _updateRecipe(
      _activeRecipe.copyWith(
        customGroups: <CustomGeneratorGroup>[
          for (final g in _activeRecipe.customGroups)
            if (g.id == target.id) edited else g,
        ],
      ),
    );
  }

  void _deleteCustomGroup(String id) {
    _updateRecipe(
      _activeRecipe.copyWith(
        customGroups: _activeRecipe.customGroups
            .where((g) => g.id != id)
            .toList(growable: false),
      ),
    );
  }

  Future<void> _generateConfig({bool silent = false}) async {
    final profiles = widget.controller.profiles;
    final activeProfile = widget.controller.activeProfile;
    if (profiles.isEmpty && activeProfile == null) {
      if (!silent) _showError('当前没有可用订阅配置，请先在订阅页导入节点');
      return;
    }

    final token = ++_generationToken;
    setState(() => _generating = true);
    try {
      final totalNodes = profiles.fold<int>(
        0,
        (sum, item) => sum + item.nodes.length,
      );
      final request = _GeneratorRequest(
        recipe: _activeRecipe,
        profiles: List<ProfileEntry>.from(profiles),
        activeProfile: activeProfile,
        settings: widget.controller.settings,
      );
      final result = totalNodes >= _isolateNodeThreshold
          ? await compute(_runConfigGenerator, request)
          : _runConfigGenerator(request);

      if (!mounted || token != _generationToken) return;
      _jsonController.text = result.configJson;
      widget.controller.templateConfig
        ..selectedRecipeId = _activeRecipe.id
        ..activeRecipe = _activeRecipe
        ..nodeCount = result.nodeCount
        ..filteredOutCount = result.filteredOutCount
        ..groupTags = result.groupTags
        ..warnings = result.warnings;
      setState(() {
        _nodeCount = result.nodeCount;
        _filteredOutCount = result.filteredOutCount;
        _groupTags = result.groupTags;
        _warnings = result.warnings;
      });
      if (!silent) {
        _showInfo(
          '配置已生成（${result.nodeCount} 节点，${result.groupTags.length} 组）',
        );
      }
    } catch (e) {
      if (!mounted || token != _generationToken) return;
      if (!silent) _showError('生成配置失败：$e');
    } finally {
      if (mounted && token == _generationToken) {
        setState(() => _generating = false);
      }
    }
  }

  Future<void> _copyJson() async {
    final text = _jsonController.text.trim();
    if (text.isEmpty) {
      _showError('没有可复制的配置内容');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _copyResetTimer?.cancel();
    if (mounted) {
      setState(() => _copied = true);
      _copyResetTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copied = false);
      });
    }
    _showInfo('配置已复制到剪贴板');
  }

  void _formatJson() {
    final text = _jsonController.text.trim();
    if (text.isEmpty) {
      _showError('没有可格式化的 JSON');
      return;
    }
    try {
      final decoded = jsonDecode(text);
      _jsonController.text = const JsonEncoder.withIndent('  ').convert(
        decoded,
      );
      _showInfo('JSON 已格式化');
    } catch (e) {
      _showError('JSON 格式无效：$e');
    }
  }

  void _clearJson() {
    widget.controller.templateConfig.reset();
    setState(() {
      _nodeCount = 0;
      _filteredOutCount = 0;
      _groupTags = const [];
      _warnings = const [];
    });
  }

  Future<void> _previewConfig() async {
    final text = _jsonController.text.trim();
    if (text.isEmpty) {
      _showError('请先在配置生成器产出配置 JSON');
      return;
    }
    String formatted = text;
    var isValidJson = false;
    try {
      formatted = const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
      isValidJson = true;
    } catch (_) {}
    final host = _hostController.text.trim();
    final port = _portController.text.trim();
    final user = _userController.text.trim();
    final path = _pathController.text.trim();
    final service = _serviceController.text.trim();
    await showDeployConfigPreviewDialog(
      context,
      configText: formatted,
      isPreformatted: isValidJson,
      target:
          '${user.isEmpty ? 'root' : user}@${host.isEmpty ? '（未填主机）' : host}:${port.isEmpty ? '22' : port}',
      remoteConfigPath: path.isEmpty ? '/etc/sing-box/config.json' : path,
      serviceName: service.isEmpty ? 'sing-box' : service,
      byteLength: utf8.encode(text).length,
    );
  }

  /// 把当前生成（或手动编辑过）的配置导入「订阅与配置」并设为当前配置。
  Future<void> _importGeneratedConfig() async {
    final raw = _jsonController.text.trim();
    if (raw.isEmpty) {
      _showError('请先生成配置');
      return;
    }
    final name = '生成配置 · ${_activeRecipe.name}';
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
    final result = await showSaveLocalProfileDialog(
      context,
      initialName: '生成配置 · ${_activeRecipe.name}',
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
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '删除预设「${matches.first.name}」？',
      message: '只删除本机保存的设备信息，不影响路由器。',
      confirmLabel: '删除',
      destructive: true,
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
      final confirmed = await showMeridianConfirmDialog(
        context,
        title: '确认$label？',
        message: '这将影响 OpenWrt 设备上的 sing-box 服务状态。',
        confirmLabel: '确认',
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
      _showError('请先在配置生成器产出配置 JSON');
      return;
    }
    final deploySettings = _readDeploySettings();
    if (deploySettings == null) return;
    final sanitized = applyDeployClashApiOverride(
      configJson,
      secret: deploySettings.remoteClashApiSecret,
      listen: kDeployClashApiListen,
    );
    _runDeploy(label: label, action: (deployer) => action(deployer, sanitized));
  }

  Future<void> _pushAndStartWithFeedback() async {
    final configJson = _jsonController.text;
    if (configJson.trim().isEmpty) {
      _showError('请先在配置生成器产出配置 JSON');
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
              ConfigGeneratorTab(
                loading: _loadingRecipes,
                generating: _generating,
                copied: _copied,
                recipes: _recipes,
                recipe: _activeRecipe,
                profiles: widget.controller.profiles,
                activeProfile: widget.controller.activeProfile,
                nodeCount: _nodeCount,
                filteredOutCount: _filteredOutCount,
                groupTags: _groupTags,
                warnings: _warnings,
                jsonController: _jsonController,
                foldPreview: _foldPreview,
                onFoldPreviewChanged: (value) =>
                    setState(() => _foldPreview = value),
                onSelectRecipe: _selectRecipe,
                onRecipeChanged: _updateRecipe,
                onSaveRecipe: _saveCurrentRecipe,
                onSaveRecipeAs: _saveRecipeAs,
                onDeleteRecipe: _deleteCurrentRecipe,
                onResetBuiltInRecipe: _resetBuiltInRecipe,
                onAddCustomGroup: _addCustomGroup,
                onEditCustomGroup: _editCustomGroup,
                onDeleteCustomGroup: _deleteCustomGroup,
                onGenerate: _generateConfig,
                onImportConfig: _importGeneratedConfig,
                onSaveAsProfile: _saveAsLocalProfile,
                onCopyJson: _copyJson,
                onFormatJson: _formatJson,
                onClearJson: _clearJson,
              ),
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

/// 路由草稿编辑器：编辑对象是「模板与部署」页共享的配置草稿。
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
                '此页编辑的是配置生成器产出 / 推送所用的配置草稿，'
                '不直接影响当前运行配置',
          ),
        ),
        Expanded(child: RouteConfigEditor(controller: controller)),
      ],
    );
  }
}
