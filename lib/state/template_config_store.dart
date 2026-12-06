import 'package:flutter/widgets.dart';

import '../core/config/subscribe_template.dart';
import '../core/models/deploy_settings.dart';
import '../core/models/template_variable.dart';
import '../ui/widgets/json_code_viewer.dart';

/// 跨页面共享的模板配置草稿与页面会话缓存。
///
/// 「模板与部署」生成或手动编辑的 sing-box 配置 JSON 与
/// 「路由与 DNS · 路由编辑」共用同一份文本：
/// 在模板页生成、在路由页调整策略组与规则，再回到模板页推送，
/// 中途切换页面不会丢失编辑内容；同时缓存已加载的模板、变量与部署设置，
/// 避免每次切回「模板与部署」都重复读取磁盘并整页闪烁重算。
class TemplateConfigStore {
  /// 带 JSON 语法高亮的控制器；仍是 [TextEditingController] 子类，
  /// 「路由与 DNS · 路由编辑」等既有消费方无需改动。
  final JsonSyntaxEditingController controller = JsonSyntaxEditingController();

  /// 生成草稿所用的模板；重新进入模板页时据此恢复下拉框选项。
  String? selectedTemplateId;

  /// 最近一次生成的节点数、分组标签与告警，供模板页恢复预览摘要。
  int nodeCount = 0;
  List<String> groupTags = const [];
  List<String> warnings = const [];

  /// 已从磁盘加载过的模板、占位符变量与 OpenWrt 部署设置缓存。
  /// 任何写盘操作后都会同步更新，确保切回页面时零 IO 即时恢复。
  List<SubscribeTemplate>? cachedTemplates;
  List<TemplateVariable>? cachedVariables;
  OpenWrtDeploySettings? cachedDeploySettings;

  bool get hasCachedResources =>
      cachedTemplates != null &&
      cachedVariables != null &&
      cachedDeploySettings != null;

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

  /// 清空草稿与随附的生成摘要（保留已加载的模板/设置缓存）。
  void reset() {
    controller.clear();
    nodeCount = 0;
    groupTags = const [];
    warnings = const [];
  }

  void dispose() => controller.dispose();
}
