// 规则集目录：常用 `.srs` 预设、规则集中心 URL 模板与占位符渲染。
//
// 纯 Dart：不 import Flutter。UI 层只消费这里的常量与函数，避免预设 tag
// 与下载地址在多个面板里各写一份。

import '../models/dns_route_options.dart';

/// 官方 / 社区常用的 sing-box v1.14 `.srs` 规则集预设。
class SingBoxRuleSetPreset {
  const SingBoxRuleSetPreset({
    required this.tag,
    required this.label,
    required this.url,
    required this.description,
  });

  final String tag;
  final String label;
  final String url;
  final String description;
}

const List<SingBoxRuleSetPreset> kSingBoxRuleSetPresets =
    <SingBoxRuleSetPreset>[
  SingBoxRuleSetPreset(
    tag: 'geosite-cn',
    label: 'geosite-cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
    description: '国内常见站点域名（含 Google/Apple 中国站等）',
  ),
  SingBoxRuleSetPreset(
    tag: 'geoip-cn',
    label: 'geoip-cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs',
    description: '中国大陆 IP 段',
  ),
  SingBoxRuleSetPreset(
    tag: 'category-ads-all',
    label: 'category-ads-all',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs',
    description: '常见广告 / 跟踪域名，可直接 reject',
  ),
  SingBoxRuleSetPreset(
    tag: 'geosite-geolocation-!cn',
    label: 'geolocation-!cn',
    url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-geolocation-!cn.srs',
    description: '非中国大陆站点（geolocation-!cn）',
  ),
];

/// 规则集中心模板预设：一键填入 `AppSettings.ruleSetHubTemplate`。
class RuleSetHubTemplatePreset {
  const RuleSetHubTemplatePreset({
    required this.name,
    required this.template,
  });

  final String name;
  final String template;
}

const List<RuleSetHubTemplatePreset> kRuleSetHubTemplates =
    <RuleSetHubTemplatePreset>[
  RuleSetHubTemplatePreset(
    name: 'GitHub 官方源',
    template:
        'https://raw.githubusercontent.com/SagerNet/sing-{kind}/rule-set/{tag}.{ext}',
  ),
  RuleSetHubTemplatePreset(
    name: 'jsDelivr CDN',
    template:
        'https://cdn.jsdelivr.net/gh/SagerNet/sing-{kind}@rule-set/{tag}.{ext}',
  ),
  RuleSetHubTemplatePreset(
    name: 'GitHub 镜像',
    template:
        'https://ghfast.top/https://raw.githubusercontent.com/SagerNet/sing-{kind}/rule-set/{tag}.{ext}',
  ),
];

/// 按 tag 找预设；找不到返回 null。
SingBoxRuleSetPreset? findRuleSetPreset(String tag) {
  final normalized = tag.trim();
  for (final preset in kSingBoxRuleSetPresets) {
    if (preset.tag == normalized) return preset;
  }
  return null;
}

/// 渲染规则集中心 URL 模板。
///
/// 支持 `{tag}`、`{kind}`（`geoip-*` → geoip，其余 → geosite）与 `{ext}`
/// （binary → `srs`，source → `json`）。空模板、缺少协议头或仍残留未知
/// 占位符时返回空字符串，调用方据此回退到规则集自身的 `url`。
String renderRuleSetUrlTemplate(
  String template, {
  required String tag,
  required RouteRuleSetFormat format,
}) {
  var rendered = template.trim();
  if (rendered.isEmpty) return '';
  final rawTag = tag.trim();
  if (rawTag.isEmpty) return '';
  // sing-geosite 的实际文件名带 `geosite-` 前缀，但预设 tag 为了贴近 Clash
  // 习惯写成 `category-ads-all`。统一在这里归一化，UI 不再维护第二份特判。
  final normalizedTag =
      rawTag == 'category-ads-all' ? 'geosite-category-ads-all' : rawTag;
  final kind = normalizedTag.startsWith('geoip-') ? 'geoip' : 'geosite';
  final ext = format == RouteRuleSetFormat.binary ? 'srs' : 'json';
  rendered = rendered
      .replaceAll('{tag}', normalizedTag)
      .replaceAll('{kind}', kind)
      .replaceAll('{ext}', ext);
  if (rendered.contains('{') || rendered.contains('}')) return '';
  final lower = rendered.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) return '';
  return rendered;
}

/// 把预设转换成可直接写入设置的规则集条目。
///
/// [hubTemplate] 非空且能渲染时优先使用规则集中心模板；否则回退到预设
/// 自带的固定 URL，保持旧单测与旧行为兼容。
RouteRuleSetEntry presetRuleSetEntry(
  SingBoxRuleSetPreset preset, {
  String? id,
  String hubTemplate = '',
}) {
  final rendered = renderRuleSetUrlTemplate(
    hubTemplate,
    tag: preset.tag,
    format: RouteRuleSetFormat.binary,
  );
  return RouteRuleSetEntry(
    id: id ?? 'rule-set-${preset.tag}-${DateTime.now().millisecondsSinceEpoch}',
    tag: preset.tag,
    type: RouteRuleSetType.remote,
    format: RouteRuleSetFormat.binary,
    url: rendered.isEmpty ? preset.url : rendered,
    updateInterval: '1d',
    enabled: true,
  );
}
