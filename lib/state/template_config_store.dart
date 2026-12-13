import 'package:flutter/foundation.dart';

import '../core/config/config_compatibility.dart';
import '../core/config/config_document.dart';
import '../core/config/config_generator.dart';
import '../core/config/config_synthesizer.dart';
import '../core/models/app_settings.dart';
import '../core/models/config_generator_recipe.dart';
import '../core/models/deploy_settings.dart';
import '../core/models/profile_entry.dart';
import '../core/storage/storage_service.dart';
import '../ui/widgets/json_code_viewer.dart';

/// 只向后台传输这一轮合成需要的值，避免闭包捕获控制器或页面。
class GeneratorRequest {
  GeneratorRequest({
    required this.recipe,
    required List<ProfileEntry> profiles,
    this.activeProfile,
    required this.settings,
  }) : profiles = List.unmodifiable(profiles);

  final ConfigGeneratorRecipe recipe;
  final List<ProfileEntry> profiles;
  final ProfileEntry? activeProfile;
  final AppSettings settings;

  bool sameInputs(GeneratorRequest other) =>
      identical(recipe, other.recipe) &&
      identical(settings, other.settings) &&
      identical(activeProfile, other.activeProfile) &&
      listEquals(profiles, other.profiles);

  ConfigGenerateResult generate() => ConfigSynthesizer.generateFromRecipe(
    recipe: recipe,
    profiles: profiles,
    activeProfile: activeProfile,
    settings: settings,
  );

  static ConfigGenerateResult run(GeneratorRequest request) =>
      request.generate();

  bool get large =>
      profiles.fold<int>(0, (sum, p) => sum + p.nodes.length) >= 60;

  Future<ConfigGenerateResult> generateAsync() =>
      large ? compute(GeneratorRequest.run, this) : Future.value(generate());
}

/// 跨页面共享的配置草稿与页面会话缓存。
///
/// 「模板与部署」配置生成器产出或手动编辑的 sing-box 配置 JSON 与
/// 「路由草稿编辑」共用同一份文本：在生成器产出、在路由草稿微调策略组与规则、
/// 再切到 OpenWrt 部署推送，中途切换页面不会丢失编辑内容；同时缓存已加载的
/// 生成方案与部署设置，避免切回页面时重复读取磁盘并整页闪烁重算。
class TemplateConfigStore extends ChangeNotifier {
  TemplateConfigStore() {
    controller.addListener(_onEdit);
  }

  final JsonSyntaxEditingController controller = JsonSyntaxEditingController();
  ConfigGeneratorRecipe? activeRecipe;
  List<ConfigGeneratorRecipe>? cachedRecipes;
  OpenWrtDeploySettings? cachedDeploySettings;
  bool get hasCachedResources =>
      cachedRecipes != null && cachedDeploySettings != null;

  GeneratorRequest? _lastRequest;
  int _revision = 0;
  String _previousText = '';
  bool _writing = false;
  bool _disposed = false;
  bool generating = false;
  bool saving = false;
  bool manual = false;
  String? error;
  int nodeCount = 0;
  int filteredOutCount = 0;
  int duplicateCount = 0;
  List<String> groupTags = const [];
  List<String> warnings = const [];
  bool get canUse => !generating && error == null && hasConfig;
  String? _backup;
  bool get canUndo => _backup != null;
  int get revision => _revision;

  /// 只在完整替换时留一份会话内原文，不把含密钥的草稿写到额外文件。
  void loadDocument(String source) {
    ConfigDocument.parse(source);
    if (source == text && manual) return;
    if (hasConfig && source != text) _backup = text;
    _setManual(source);
  }

  void _setManual(String source) {
    _revision++;
    generating = false;
    manual = true;
    error = null;
    _lastRequest = null;
    _clearSummary();
    _replaceText(source);
    notifyListeners();
  }

  void undoReplacement() {
    final previous = _backup;
    if (previous == null) return;
    _backup = null;
    _setManual(previous);
  }

  Future<void> migrate(
    MigrationPlan plan,
    Future<void> Function(String, String) check,
  ) async {
    if (!plan.applicable || generating || plan.original.source != text) {
      throw StateError('无法应用该迁移，请重新检查当前草稿');
    }
    final snapshot = _revision;
    final candidate = plan.candidate.source;
    ConfigDocument.parse(candidate).validate();
    await check(candidate, plan.target);
    if (_disposed || _revision != snapshot || plan.original.source != text) {
      throw StateError('校验期间草稿已变化，未应用迁移');
    }
    loadDocument(candidate);
  }

  String get text => controller.text;

  bool get hasConfig => hasNonWhitespace(controller.text);

  /// 避免在 100KB+ JSON 上调用 `trim()` 分配新字符串。
  static bool hasNonWhitespace(String value) {
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      if (code != 32 && code != 9 && code != 10 && code != 13) {
        return true;
      }
    }
    return false;
  }

  void _onEdit() {
    if (_previousText == text) return; // 光标移动不算编辑。
    final hadConfig = hasNonWhitespace(_previousText);
    _previousText = text;
    if (_writing) return;
    final refresh =
        !manual || hadConfig != hasConfig || generating || error != null;
    _revision++;
    generating = false;
    manual = true;
    error = null;
    _clearSummary();
    if (refresh) notifyListeners();
  }

  void _replaceText(String value) {
    _writing = true;
    try {
      controller.text = value;
    } finally {
      _writing = false;
    }
  }

  void format() {
    if (generating) throw StateError('正在生成，请稍候');
    _replaceText(ConfigDocument.parse(text).formatted);
    _revision++;
    notifyListeners();
  }

  /// 只接受最后一次请求。路由页或编辑器写入草稿会同时取消在途结果。
  Future<void> refresh(GeneratorRequest request, {bool force = false}) async {
    activeRecipe = request.recipe;
    if (!force && (manual || (_lastRequest?.sameInputs(request) ?? false))) {
      return;
    }
    _lastRequest = request;
    final revision = ++_revision;
    generating = true;
    error = null;
    notifyListeners();
    try {
      if (request.profiles.isEmpty &&
          request.activeProfile == null &&
          !request.recipe.overrides.containsKey('outbounds')) {
        throw const FormatException('请先在「订阅与配置」中导入节点，或直接粘贴配置 JSON。');
      }
      // 连续输入过滤词时只把最后一次请求送到后台。
      if (request.large && !force) {
        await Future<void>.delayed(const Duration(milliseconds: 160));
        if (revision != _revision) return;
      }
      final result = request.large
          ? await request.generateAsync()
          : request.generate();
      if (revision != _revision) return;
      if (manual && hasConfig) _backup = text;
      _replaceText(result.configJson);
      manual = false;
      nodeCount = result.nodeCount;
      filteredOutCount = result.filteredOutCount;
      duplicateCount = result.duplicateCount;
      groupTags = result.groupTags;
      warnings = result.warnings;
    } catch (e) {
      if (revision != _revision) return;
      error = e is FormatException ? e.message : '生成失败，检查方案与节点后重试。';
      _lastRequest = null;
    } finally {
      if (revision == _revision) {
        generating = false;
        notifyListeners();
      }
    }
  }

  /// 防止同时写同一个临时文件。存储层可能只记录错误而不抛出异常。
  Future<void> saveRecipes(
    StorageService storage,
    List<ConfigGeneratorRecipe> recipes,
  ) async {
    if (saving) throw StateError('正在保存方案');
    saving = true;
    notifyListeners();
    try {
      await storage.saveGeneratorRecipes(recipes);
      final failure = storage.lastWriteError;
      if (failure != null) throw StateError(failure);
      cachedRecipes = recipes;
    } finally {
      saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _clearSummary() {
    nodeCount = filteredOutCount = duplicateCount = 0;
    groupTags = warnings = const [];
  }

  void reset() {
    _backup = null;
    _revision++;
    _lastRequest = null;
    generating = manual = false;
    error = null;
    _clearSummary();
    _replaceText('');
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    controller.dispose();
    super.dispose();
  }
}
