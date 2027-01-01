import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/config/config_document.dart';
import '../../state/template_config_store.dart';
import '../../core/deploy/deploy_config_sanitizer.dart';
import '../../core/deploy/openwrt_deployer.dart';
import '../../core/models/config_generator_recipe.dart';
import '../../core/models/deploy_settings.dart';
import '../../core/storage/storage_service.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';
import '../widgets/route_config_editor.dart';
import 'template_deploy/config_generator_tab.dart';
import 'template_deploy/config_workspace.dart';
import 'template_deploy/openwrt_deploy_tab.dart';
import 'template_deploy/template_deploy_chrome.dart';
import 'template_deploy/template_deploy_dialogs.dart';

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

  TemplateConfigStore get _draft => widget.controller.templateConfig;
  List<ConfigGeneratorRecipe> get _recipes =>
      _draft.cachedRecipes ?? ConfigGeneratorCatalog.builtIns;
  ConfigGeneratorRecipe get _activeRecipe =>
      _draft.activeRecipe ?? _recipes.first;
  int _timeoutSeconds = 30;
  int _selectedTab = 0;

  /// 多设备预设与「推送前自动备份」开关。
  List<OpenWrtDevicePreset> _presets = const [];
  String _activePresetId = '';
  bool _autoBackup = true;

  bool _loadingRecipes = true;
  bool _deploying = false;
  GeneratorPreviewMode _previewMode = GeneratorPreviewMode.pipeline;
  bool _deployTabMounted = false;
  bool _copied = false;
  Timer? _copyResetTimer;
  TemplateDeployOutcome? _outcome;
  @override
  void initState() {
    super.initState();
    _draft.addListener(_updateView);
    widget.controller.addListener(_sourcesChanged);
    if (_draft.hasCachedResources) {
      _hydrateFromStoreCache();
    } else {
      _loadInitialData();
    }
  }

  void _applyLoadedResources({
    required List<ConfigGeneratorRecipe> recipes,
    required OpenWrtDeploySettings settings,
  }) {
    _draft.cachedRecipes = recipes.isEmpty
        ? ConfigGeneratorCatalog.builtIns
        : recipes;
    _draft.activeRecipe ??= _recipes.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sourcesChanged();
    });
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
    widget.controller.removeListener(_sourcesChanged);
    _draft.removeListener(_updateView);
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
      final warning = _storage.recipeReadError;
      if (warning != null) _showError(warning);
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
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 72),
          showCloseIcon: true,
        ),
      );
  }

  void _updateView() {
    if (mounted) setState(() {});
  }

  GeneratorRequest _request(ConfigGeneratorRecipe recipe) => GeneratorRequest(
    recipe: recipe,
    profiles: widget.controller.subscriptionProfiles,
    activeProfile: widget.controller.activeSubscriptionProfile,
    settings: widget.controller.settings,
  );

  void _sourcesChanged() {
    if (!_loadingRecipes) _draft.refresh(_request(_activeRecipe));
  }

  void _selectRecipe(String id) {
    _updateRecipe(_recipes.firstWhere((recipe) => recipe.id == id));
  }

  void _updateRecipe(ConfigGeneratorRecipe next) {
    setState(() => _draft.activeRecipe = next);
    _draft.refresh(_request(next), force: _draft.manual && !_draft.hasConfig);
  }

  Future<void> _persistRecipes(
    List<ConfigGeneratorRecipe> recipes,
    String message, {
    ConfigGeneratorRecipe? select,
  }) async {
    final original = _activeRecipe;
    try {
      await _draft.saveRecipes(_storage, recipes);
      if (!mounted) return;
      if (select != null &&
          (identical(original, _activeRecipe) ||
              !recipes.any((r) => r.id == _activeRecipe.id))) {
        _updateRecipe(select);
      }
      _showInfo(message);
    } catch (e) {
      _showError('保存方案失败：$e');
    }
  }

  Future<void> _saveCurrentRecipe() => _persistRecipes([
    for (final recipe in _recipes)
      recipe.id == _activeRecipe.id ? _activeRecipe : recipe,
  ], '方案「${_activeRecipe.name}」已保存');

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
    await _persistRecipes(updated, '已另存方案「${created.name}」', select: created);
  }

  Future<void> _resetRecipe() async {
    final current = _activeRecipe;
    final builtIn = ConfigGeneratorCatalog.byId(current.id);
    final target = builtIn ?? _recipes.firstWhere((r) => r.id == current.id);
    final scope = builtIn == null
        ? '将放弃未保存的参数修改，恢复到上次保存的版本。'
        : '将恢复内置默认参数，覆盖这个方案已保存和未保存的修改。';
    final preview = _draft.manual ? '手动编辑的 JSON 和路由草稿会保留。' : '配置预览会自动更新。';
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '重置「${current.name}」的设置？',
      message: '$scope$preview\n其他方案和当前运行配置不受影响。',
      confirmLabel: '确认重置',
      destructive: true,
    );
    if (!mounted || confirmed != true || !identical(current, _activeRecipe)) {
      return;
    }
    if (builtIn == null) {
      _updateRecipe(target);
      _showInfo('已恢复「${target.name}」上次保存的设置');
      return;
    }
    final updated = <ConfigGeneratorRecipe>[
      for (final item in _recipes)
        if (item.id == builtIn.id) builtIn else item,
    ];
    await _persistRecipes(updated, '已恢复「${builtIn.name}」默认参数', select: builtIn);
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
    await _persistRecipes(nextRecipes, '方案已删除', select: nextActive);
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

  Future<void> _undoReplacement() async {
    final revision = _draft.revision;
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '回退到替换前的原文？',
      message: '当前草稿及后续编辑将被替换。已保存的方案、订阅和运行配置不会变化。',
      confirmLabel: '确认回退',
      destructive: true,
    );
    if (!mounted || confirmed != true || revision != _draft.revision) return;
    _draft.undoReplacement();
    setState(() => _previewMode = GeneratorPreviewMode.edit);
  }

  Future<void> _generateConfig() async {
    if (_draft.manual && _draft.hasConfig) {
      final confirmed = await showMeridianConfirmDialog(
        context,
        title: '替换手动编辑的草稿？',
        message: '将按当前参数重新生成配置，JSON 和路由草稿中的手动修改都会被替换。',
        confirmLabel: '重新生成',
        destructive: true,
      );
      if (!mounted || confirmed != true) return;
    }
    await _draft.refresh(_request(_activeRecipe), force: true);
  }

  String? _readOutput() {
    if (!_draft.canUse) {
      _showError(_draft.generating ? '正在生成配置，请稍候' : '请先成功生成配置或填写 JSON 草稿');
      return null;
    }
    try {
      final document = ConfigDocument.parse(_draft.text);
      if (document.root.isEmpty) throw const FormatException('配置不能为空');
      document.validate();
      return document.source;
    } on FormatException catch (e) {
      _showError('配置检查失败 · ${e.message}');
      return null;
    }
  }

  Future<void> _copyJson() async {
    if (_draft.generating || _draft.error != null) {
      _showError('当前配置尚未生成成功，请检查参数后重试');
      return;
    }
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
      _draft.format();
      _showInfo('JSON 已格式化');
    } catch (e) {
      _showError('JSON 格式无效：$e');
    }
  }

  Future<void> _clearJson() async {
    if (_draft.manual && _draft.hasConfig) {
      final confirmed = await showMeridianConfirmDialog(
        context,
        title: '清空手动草稿？',
        message: 'JSON 编辑和路由微调将一并清空。',
        confirmLabel: '清空',
        destructive: true,
      );
      if (!mounted || confirmed != true) return;
    }
    _draft.reset();
  }

  Future<void> _previewConfig() async {
    final text = _readOutput();
    if (text == null) return;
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
    final raw = _readOutput();
    if (raw == null) return;
    final defaultName = '生成配置 · ${_activeRecipe.name}';
    final name = await showImportConfigNameDialog(
      context,
      defaultName: defaultName,
    );
    if (!mounted || name == null) return;
    try {
      await widget.controller.upsertGeneratedKernelConfig(
        name: name,
        rawJson: raw,
        activate: true,
        saveAsNew: false,
      );
      _showInfo('已更新生成配置「$name」并设为当前配置');
    } catch (e) {
      _showError('导入为当前配置失败：$e');
    }
  }

  /// 「保存为本地配置文件」：默认覆盖生成器唯一配置槽，勾选「另存为新内核配置」才新建。
  Future<void> _saveAsLocalProfile() async {
    final raw = _readOutput();
    if (raw == null) return;
    final result = await showSaveLocalProfileDialog(
      context,
      initialName: '生成配置 · ${_activeRecipe.name}',
    );
    if (result == null) return;

    final activate =
        result.activate || widget.controller.activeKernelConfig == null;
    try {
      await widget.controller.upsertGeneratedKernelConfig(
        name: result.name,
        rawJson: raw,
        activate: activate,
        saveAsNew: result.saveAsNew,
      );
      _showInfo(
        activate ? '已保存「${result.name}」并设为当前配置' : '已保存「${result.name}」，未切换当前配置',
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
    final configJson = _readOutput();
    if (configJson == null) return;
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
    final configJson = _readOutput();
    if (configJson == null) return;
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

  String _currentTransportHint() {
    final settings = OpenWrtDeploySettings.fromJson(<String, dynamic>{
      'host': _hostController.text.trim(),
      'port': int.tryParse(_portController.text.trim()) ?? 22,
      'username': _userController.text.trim(),
      'password': _passwordController.text,
      'remoteConfigPath': _pathController.text.trim(),
      'serviceName': _serviceController.text.trim(),
    });
    return OpenWrtDeployer(settings: settings).describeTransport();
  }

  @override
  Widget build(BuildContext context) {
    final hPad = MeridianTheme.isCompact(context) ? 14.0 : 20.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, hPad, hPad, 0),
          child: LayoutBuilder(
            builder: (context, constraints) => MeridianPageHeader(
              title: '模板与部署',
              subtitle:
                  '离线组装与编辑独立 config.json 草稿，不影响当前运行中的配置，确认后再导入本机或部署至 OpenWrt',
              actions: [
                if (!_loadingRecipes)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: ConfigWorkspace(
                      controller: widget.controller,
                      request: _request(_activeRecipe),
                      onPatch: (patch) => _updateRecipe(
                        _activeRecipe.copyWith(overrides: patch),
                      ),
                      onLoaded: () => setState(
                        () => _previewMode = GeneratorPreviewMode.edit,
                      ),
                      onUndo: _undoReplacement,
                    ),
                  ),
              ],
              badge: _draft.manual
                  ? const MeridianPill(text: '手动草稿', mono: false)
                  : null,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              TemplateDeploySegmentBar(
                selectedIndex: _selectedTab,
                onSelect: (index) => setState(() {
                  _selectedTab = index;
                  if (index == 2) _deployTabMounted = true;
                }),
              ),
              _WorkflowContextStrip(activeIndex: _selectedTab),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: MeridianCrossFadeStack(
            index: _selectedTab,
            children: [
              ConfigGeneratorTab(
                loading: _loadingRecipes,
                draft: _draft,
                copied: _copied,
                profiles: widget.controller.subscriptionProfiles,
                activeProfile: widget.controller.activeSubscriptionProfile,
                previewMode: _previewMode,
                onPreviewModeChanged: (value) =>
                    setState(() => _previewMode = value),
                onSelectRecipe: _selectRecipe,
                onRecipeChanged: _updateRecipe,
                onSaveRecipe: _saveCurrentRecipe,
                onSaveRecipeAs: _saveRecipeAs,
                onDeleteRecipe: _deleteCurrentRecipe,
                onResetRecipe: _resetRecipe,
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
                onImportConfig: _importGeneratedConfig,
                onOpenDeploy: () => setState(() {
                  _selectedTab = 2;
                  _deployTabMounted = true;
                }),
                draftName: _activeRecipe.name,
                isManualDraft: _draft.manual,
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
                  draftJson: _jsonController.text,
                  draftName: _activeRecipe.name,
                  isManualDraft: _draft.manual,
                  transportHint: _currentTransportHint(),
                  onClearOutcome: () => setState(() => _outcome = null),
                  onJumpToGenerator: () => setState(() => _selectedTab = 0),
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

/// 三步工作流上下文提示条，直观标示当前所处的离线草稿阶段。
class _WorkflowContextStrip extends StatelessWidget {
  const _WorkflowContextStrip({required this.activeIndex});

  final int activeIndex;

  static const List<String> _steps = <String>[
    '1. 组装配置草稿',
    '2. 微调路由与策略组',
    '3. 导入本机或部署路由器',
  ];

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < _steps.length; i++) ...[
            if (i > 0)
              Text(
                '·',
                style: TextStyle(
                  fontSize: 12,
                  color: mc.inkMuted.withValues(alpha: 0.7),
                ),
              ),
            Text(
              _steps[i],
              style: TextStyle(
                fontSize: 12,
                fontWeight: i == activeIndex
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: i == activeIndex ? accent : mc.inkMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 路由草稿编辑器：编辑对象是「模板与部署」页共享的配置草稿。
class _RouteDraftTab extends StatelessWidget {
  const _RouteDraftTab({
    required this.controller,
    required this.onImportConfig,
    required this.onOpenDeploy,
    required this.draftName,
    required this.isManualDraft,
  });

  final TextEditingController controller;
  final VoidCallback onImportConfig;
  final VoidCallback onOpenDeploy;
  final String draftName;
  final bool isManualDraft;

  @override
  Widget build(BuildContext context) {
    return RouteConfigEditor(
      controller: controller,
      onImportConfig: onImportConfig,
      onOpenDeploy: onOpenDeploy,
      draftName: draftName,
      isManualDraft: isManualDraft,
    );
  }
}
