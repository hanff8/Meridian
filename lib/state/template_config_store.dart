import 'package:flutter/widgets.dart';

import '../core/models/config_generator_recipe.dart';
import '../core/models/deploy_settings.dart';
import '../ui/widgets/json_code_viewer.dart';

/// 跨页面共享的配置草稿与页面会话缓存。
///
/// 「模板与部署」配置生成器产出或手动编辑的 sing-box 配置 JSON 与
/// 「路由草稿编辑」共用同一份文本：在生成器产出、在路由草稿微调策略组与规则、
/// 再切到 OpenWrt 部署推送，中途切换页面不会丢失编辑内容；同时缓存已加载的
/// 生成方案与部署设置，避免切回页面时重复读取磁盘并整页闪烁重算。
class TemplateConfigStore {
  /// 带 JSON 语法高亮的控制器；仍是 [TextEditingController] 子类，
  /// 「路由草稿编辑」等既有消费方无需改动。
  final JsonSyntaxEditingController controller = JsonSyntaxEditingController();

  /// 当前选中的配置生成方案 ID 与正在编辑的方案草稿。
  String? selectedRecipeId;
  ConfigGeneratorRecipe? activeRecipe;

  /// 最近一次生成的节点数、被过滤节点数、分组标签与告警。
  int nodeCount = 0;
  int filteredOutCount = 0;
  List<String> groupTags = const [];
  List<String> warnings = const [];

  /// 已从磁盘加载过的生成方案与 OpenWrt 部署设置缓存。
  List<ConfigGeneratorRecipe>? cachedRecipes;
  OpenWrtDeploySettings? cachedDeploySettings;

  bool get hasCachedResources =>
      cachedRecipes != null && cachedDeploySettings != null;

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

  /// 清空草稿与随附的生成摘要（保留已加载的方案/设置缓存）。
  void reset() {
    controller.clear();
    nodeCount = 0;
    filteredOutCount = 0;
    groupTags = const [];
    warnings = const [];
  }

  void dispose() => controller.dispose();
}
