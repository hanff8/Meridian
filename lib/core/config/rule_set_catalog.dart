// 规则集目录：常用 `.srs` 预设、规则集中心 URL 模板与占位符渲染。
//
// 纯 Dart：不 import Flutter。UI 层只消费这里的常量与函数，避免预设 tag
// 与下载地址在多个面板里各写一份。

import 'dart:convert';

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

/// 可搜索的规则集目录条目。
///
/// 纯 Dart 值对象，合并了官方 `SagerNet/sing-geosite` / `sing-geoip` 目录、
/// 本地已缓存条目与当前生效配置中的自定义条目。
class RuleSetCatalogItem {
  const RuleSetCatalogItem({
    required this.tag,
    required this.label,
    required this.category,
    required this.description,
    required this.url,
    this.format = RouteRuleSetFormat.binary,
    this.isCached = false,
    this.isAdded = false,
  });

  final String tag;
  final String label;
  final String category;
  final String description;
  final String url;
  final RouteRuleSetFormat format;
  final bool isCached;
  final bool isAdded;

  RuleSetCatalogItem copyWith({
    String? tag,
    String? label,
    String? category,
    String? description,
    String? url,
    RouteRuleSetFormat? format,
    bool? isCached,
    bool? isAdded,
  }) {
    return RuleSetCatalogItem(
      tag: tag ?? this.tag,
      label: label ?? this.label,
      category: category ?? this.category,
      description: description ?? this.description,
      url: url ?? this.url,
      format: format ?? this.format,
      isCached: isCached ?? this.isCached,
      isAdded: isAdded ?? this.isAdded,
    );
  }
}

const String _geositeBase =
    'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/';
const String _geoipBase =
    'https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/';

/// 官方 `SagerNet/sing-geosite` 与 `SagerNet/sing-geoip` 精选规则集目录。
const List<RuleSetCatalogItem> kSingBoxRuleSetCatalog = <RuleSetCatalogItem>[
  // ── 国内与地区 ──────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-cn',
    label: 'CN 域名',
    category: '国内与地区',
    description: '中国大陆常见站点域名（含 Google/Apple 中国站等）',
    url: '${_geositeBase}geosite-cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-cn',
    label: 'CN IP',
    category: '国内与地区',
    description: '中国大陆 IP 地址段',
    url: '${_geoipBase}geoip-cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-private',
    label: '局域网域名',
    category: '国内与地区',
    description: '局域网与私有网络域名（localhost / .local / .lan）',
    url: '${_geositeBase}geosite-private.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-private',
    label: '局域网 IP',
    category: '国内与地区',
    description: '私有与保留 IP 段',
    url: '${_geoipBase}geoip-private.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-geolocation-!cn',
    label: '非中国大陆域名',
    category: '国内与地区',
    description: '非中国大陆站点域名集合（geolocation-!cn）',
    url: '${_geositeBase}geosite-geolocation-!cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-hk',
    label: '香港 IP',
    category: '国内与地区',
    description: '中国香港地区 IP 地址段',
    url: '${_geoipBase}geoip-hk.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-tw',
    label: '台湾 IP',
    category: '国内与地区',
    description: '中国台湾地区 IP 地址段',
    url: '${_geoipBase}geoip-tw.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-jp',
    label: '日本 IP',
    category: '国内与地区',
    description: '日本地区 IP 地址段',
    url: '${_geoipBase}geoip-jp.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-sg',
    label: '新加坡 IP',
    category: '国内与地区',
    description: '新加坡地区 IP 地址段',
    url: '${_geoipBase}geoip-sg.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-us',
    label: '美国 IP',
    category: '国内与地区',
    description: '美国地区 IP 地址段',
    url: '${_geoipBase}geoip-us.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-kr',
    label: '韩国 IP',
    category: '国内与地区',
    description: '韩国地区 IP 地址段',
    url: '${_geoipBase}geoip-kr.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-gb',
    label: '英国 IP',
    category: '国内与地区',
    description: '英国地区 IP 地址段',
    url: '${_geoipBase}geoip-gb.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-de',
    label: '德国 IP',
    category: '国内与地区',
    description: '德国地区 IP 地址段',
    url: '${_geoipBase}geoip-de.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-fr',
    label: '法国 IP',
    category: '国内与地区',
    description: '法国地区 IP 地址段',
    url: '${_geoipBase}geoip-fr.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-ca',
    label: '加拿大 IP',
    category: '国内与地区',
    description: '加拿大地区 IP 地址段',
    url: '${_geoipBase}geoip-ca.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-au',
    label: '澳大利亚 IP',
    category: '国内与地区',
    description: '澳大利亚地区 IP 地址段',
    url: '${_geoipBase}geoip-au.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-in',
    label: '印度 IP',
    category: '国内与地区',
    description: '印度地区 IP 地址段',
    url: '${_geoipBase}geoip-in.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-ru',
    label: '俄罗斯 IP',
    category: '国内与地区',
    description: '俄罗斯地区 IP 地址段',
    url: '${_geoipBase}geoip-ru.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-telegram',
    label: 'Telegram IP',
    category: '国内与地区',
    description: 'Telegram 官方服务器 IP 段',
    url: '${_geoipBase}geoip-telegram.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-netflix',
    label: 'Netflix IP',
    category: '国内与地区',
    description: 'Netflix 流媒体服务器 IP 段',
    url: '${_geoipBase}geoip-netflix.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-google',
    label: 'Google IP',
    category: '国内与地区',
    description: 'Google 谷歌服务器 IP 段',
    url: '${_geoipBase}geoip-google.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-apple',
    label: 'Apple IP',
    category: '国内与地区',
    description: 'Apple 苹果服务器 IP 段',
    url: '${_geoipBase}geoip-apple.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-facebook',
    label: 'Facebook IP',
    category: '国内与地区',
    description: 'Meta / Facebook 服务器 IP 段',
    url: '${_geoipBase}geoip-facebook.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geoip-twitter',
    label: 'Twitter IP',
    category: '国内与地区',
    description: 'X / Twitter 服务器 IP 段',
    url: '${_geoipBase}geoip-twitter.srs',
  ),

  // ── AI 服务 ─────────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-openai',
    label: 'OpenAI',
    category: 'AI 服务',
    description: 'OpenAI / ChatGPT / API 相关 AI 服务域名',
    url: '${_geositeBase}geosite-openai.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-anthropic',
    label: 'Anthropic',
    category: 'AI 服务',
    description: 'Anthropic / Claude 相关 AI 服务域名',
    url: '${_geositeBase}geosite-anthropic.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-google-gemini',
    label: 'Google Gemini',
    category: 'AI 服务',
    description: 'Google Gemini / AI Studio 域名',
    url: '${_geositeBase}geosite-google-gemini.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-ai-!cn',
    label: '海外 AI 集合',
    category: 'AI 服务',
    description: '海外常见 AI 大模型与工具集合',
    url: '${_geositeBase}geosite-category-ai-!cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-perplexity',
    label: 'Perplexity',
    category: 'AI 服务',
    description: 'Perplexity AI 搜索服务域名',
    url: '${_geositeBase}geosite-perplexity.srs',
  ),

  // ── 流媒体 ──────────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-netflix',
    label: 'Netflix',
    category: '流媒体',
    description: 'Netflix 奈飞流媒体视频域名',
    url: '${_geositeBase}geosite-netflix.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-youtube',
    label: 'YouTube',
    category: '流媒体',
    description: 'YouTube 油管视频流媒体域名',
    url: '${_geositeBase}geosite-youtube.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-disney',
    label: 'Disney+',
    category: '流媒体',
    description: 'Disney+ 迪士尼流媒体域名',
    url: '${_geositeBase}geosite-disney.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-spotify',
    label: 'Spotify',
    category: '流媒体',
    description: 'Spotify 音乐流媒体域名',
    url: '${_geositeBase}geosite-spotify.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-tiktok',
    label: 'TikTok',
    category: '流媒体',
    description: 'TikTok 国际版短视频流媒体域名',
    url: '${_geositeBase}geosite-tiktok.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-bilibili',
    label: 'Bilibili',
    category: '流媒体',
    description: '哔哩哔哩 B站 视频与港澳台流媒体域名',
    url: '${_geositeBase}geosite-bilibili.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-twitch',
    label: 'Twitch',
    category: '流媒体',
    description: 'Twitch 游戏直播流媒体域名',
    url: '${_geositeBase}geosite-twitch.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-hbo',
    label: 'HBO / Max',
    category: '流媒体',
    description: 'HBO 与 Max 流媒体视频域名',
    url: '${_geositeBase}geosite-hbo.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-primevideo',
    label: 'Prime Video',
    category: '流媒体',
    description: 'Amazon Prime Video 流媒体域名',
    url: '${_geositeBase}geosite-primevideo.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-bahamut',
    label: '巴哈姆特',
    category: '流媒体',
    description: '巴哈姆特动画疯视频流媒体域名',
    url: '${_geositeBase}geosite-bahamut.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-niconico',
    label: 'Niconico',
    category: '流媒体',
    description: '日本 Niconico 动画流媒体域名',
    url: '${_geositeBase}geosite-niconico.srs',
  ),

  // ── 科技与开发 ──────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-google',
    label: 'Google',
    category: '科技与开发',
    description: 'Google 谷歌搜索与全套服务域名',
    url: '${_geositeBase}geosite-google.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-googlefcm',
    label: 'Google FCM',
    category: '科技与开发',
    description: 'Google FCM 消息推送服务域名',
    url: '${_geositeBase}geosite-googlefcm.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-google-play',
    label: 'Google Play',
    category: '科技与开发',
    description: 'Google Play 应用商店域名',
    url: '${_geositeBase}geosite-google-play.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-apple',
    label: 'Apple',
    category: '科技与开发',
    description: 'Apple 苹果全套服务与商店域名',
    url: '${_geositeBase}geosite-apple.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-apple-cn',
    label: 'Apple 中国直连',
    category: '科技与开发',
    description: 'Apple 苹果中国大陆可直连域名',
    url: '${_geositeBase}geosite-apple-cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-icloud',
    label: 'iCloud',
    category: '科技与开发',
    description: 'Apple 苹果 iCloud 云服务域名',
    url: '${_geositeBase}geosite-icloud.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-microsoft',
    label: 'Microsoft',
    category: '科技与开发',
    description: 'Microsoft 微软全套服务与系统域名',
    url: '${_geositeBase}geosite-microsoft.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-microsoft@cn',
    label: 'Microsoft 中国直连',
    category: '科技与开发',
    description: 'Microsoft 微软中国大陆可直连域名',
    url: '${_geositeBase}geosite-microsoft@cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-github',
    label: 'GitHub',
    category: '科技与开发',
    description: 'GitHub 代码托管与静态资源域名',
    url: '${_geositeBase}geosite-github.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-gitlab',
    label: 'GitLab',
    category: '科技与开发',
    description: 'GitLab 代码托管平台域名',
    url: '${_geositeBase}geosite-gitlab.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-docker',
    label: 'Docker',
    category: '科技与开发',
    description: 'Docker Hub 镜像仓库与服务域名',
    url: '${_geositeBase}geosite-docker.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-cloudflare',
    label: 'Cloudflare',
    category: '科技与开发',
    description: 'Cloudflare CDN 与开发者服务域名',
    url: '${_geositeBase}geosite-cloudflare.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-aws',
    label: 'AWS',
    category: '科技与开发',
    description: 'Amazon Web Services 云计算服务域名',
    url: '${_geositeBase}geosite-aws.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-vercel',
    label: 'Vercel',
    category: '科技与开发',
    description: 'Vercel 前端托管与部署平台域名',
    url: '${_geositeBase}geosite-vercel.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-huggingface',
    label: 'Hugging Face',
    category: '科技与开发',
    description: 'Hugging Face 开源模型仓库域名',
    url: '${_geositeBase}geosite-huggingface.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-dev',
    label: '开发者工具',
    category: '科技与开发',
    description: '常见开发者社区、包管理器与文档站点',
    url: '${_geositeBase}geosite-category-dev.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-scholar-!cn',
    label: '海外学术',
    category: '科技与开发',
    description: '海外学术论文与数据库站点集合',
    url: '${_geositeBase}geosite-category-scholar-!cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-wikimedia',
    label: '维基百科',
    category: '科技与开发',
    description: 'Wikipedia / Wikimedia 维基系列域名',
    url: '${_geositeBase}geosite-wikimedia.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-notion',
    label: 'Notion',
    category: '科技与开发',
    description: 'Notion 笔记与协作办公平台域名',
    url: '${_geositeBase}geosite-notion.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-zoom',
    label: 'Zoom',
    category: '科技与开发',
    description: 'Zoom 视频会议与办公协作域名',
    url: '${_geositeBase}geosite-zoom.srs',
  ),

  // ── 社交与通讯 ──────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-telegram',
    label: 'Telegram',
    category: '社交与通讯',
    description: 'Telegram 电报即时通讯域名',
    url: '${_geositeBase}geosite-telegram.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-twitter',
    label: 'Twitter / X',
    category: '社交与通讯',
    description: 'X / Twitter 社交平台域名',
    url: '${_geositeBase}geosite-twitter.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-discord',
    label: 'Discord',
    category: '社交与通讯',
    description: 'Discord 语音与社区通讯域名',
    url: '${_geositeBase}geosite-discord.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-meta',
    label: 'Meta',
    category: '社交与通讯',
    description: 'Meta 旗下全套社交服务域名',
    url: '${_geositeBase}geosite-meta.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-facebook',
    label: 'Facebook',
    category: '社交与通讯',
    description: 'Facebook 社交网络域名',
    url: '${_geositeBase}geosite-facebook.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-instagram',
    label: 'Instagram',
    category: '社交与通讯',
    description: 'Instagram 图片社交平台域名',
    url: '${_geositeBase}geosite-instagram.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-whatsapp',
    label: 'WhatsApp',
    category: '社交与通讯',
    description: 'WhatsApp 即时通讯域名',
    url: '${_geositeBase}geosite-whatsapp.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-reddit',
    label: 'Reddit',
    category: '社交与通讯',
    description: 'Reddit 社区论坛域名',
    url: '${_geositeBase}geosite-reddit.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-line',
    label: 'LINE',
    category: '社交与通讯',
    description: 'LINE 即时通讯服务域名',
    url: '${_geositeBase}geosite-line.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-slack',
    label: 'Slack',
    category: '社交与通讯',
    description: 'Slack 团队协作通讯域名',
    url: '${_geositeBase}geosite-slack.srs',
  ),

  // ── 游戏平台 ────────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-steam',
    label: 'Steam',
    category: '游戏平台',
    description: 'Steam 游戏商店与社区域名',
    url: '${_geositeBase}geosite-steam.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-steam@cn',
    label: 'Steam 中国直连',
    category: '游戏平台',
    description: 'Steam 中国大陆下载 CDN 直连域名',
    url: '${_geositeBase}geosite-steam@cn.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-epicgames',
    label: 'Epic Games',
    category: '游戏平台',
    description: 'Epic Games 游戏平台域名',
    url: '${_geositeBase}geosite-epicgames.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-playstation',
    label: 'PlayStation',
    category: '游戏平台',
    description: 'Sony PlayStation 游戏网络域名',
    url: '${_geositeBase}geosite-playstation.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-nintendo',
    label: 'Nintendo',
    category: '游戏平台',
    description: '任天堂 Switch / eShop 游戏域名',
    url: '${_geositeBase}geosite-nintendo.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-xbox',
    label: 'Xbox',
    category: '游戏平台',
    description: 'Microsoft Xbox 游戏网络域名',
    url: '${_geositeBase}geosite-xbox.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-riot',
    label: 'Riot Games',
    category: '游戏平台',
    description: '拳头游戏（英雄联盟 / 无畏契约）域名',
    url: '${_geositeBase}geosite-riot.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-games',
    label: '游戏集合',
    category: '游戏平台',
    description: '常见游戏平台与发行商域名集合',
    url: '${_geositeBase}geosite-category-games.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-games@cn',
    label: '游戏中国直连',
    category: '游戏平台',
    description: '游戏平台中国大陆可直连下载域名',
    url: '${_geositeBase}geosite-category-games@cn.srs',
  ),

  // ── 广告与隐私 ──────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'category-ads-all',
    label: '广告拦截（兼容）',
    category: '广告与隐私',
    description: '常见广告与跟踪域名集合，可直接 reject（兼容简写）',
    url: '${_geositeBase}geosite-category-ads-all.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-ads-all',
    label: '广告拦截全集',
    category: '广告与隐私',
    description: '官方全部广告与跟踪域名集合，可直接 reject',
    url: '${_geositeBase}geosite-category-ads-all.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-ads',
    label: '常规广告拦截',
    category: '广告与隐私',
    description: '常规广告域名集合',
    url: '${_geositeBase}geosite-category-ads.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-privacy',
    label: '隐私与追踪',
    category: '广告与隐私',
    description: '遥测统计与跨站追踪域名集合',
    url: '${_geositeBase}geosite-privacy.srs',
  ),

  // ── 电商与金融 ──────────────────────────────────────────────────────────────
  RuleSetCatalogItem(
    tag: 'geosite-amazon',
    label: 'Amazon',
    category: '电商与金融',
    description: 'Amazon 亚马逊电商购物域名',
    url: '${_geositeBase}geosite-amazon.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-paypal',
    label: 'PayPal',
    category: '电商与金融',
    description: 'PayPal 贝宝跨境支付域名',
    url: '${_geositeBase}geosite-paypal.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-stripe',
    label: 'Stripe',
    category: '电商与金融',
    description: 'Stripe 在线支付服务域名',
    url: '${_geositeBase}geosite-stripe.srs',
  ),
  RuleSetCatalogItem(
    tag: 'geosite-category-cryptocurrency',
    label: '加密货币',
    category: '电商与金融',
    description: '常见加密货币交易所与钱包域名',
    url: '${_geositeBase}geosite-category-cryptocurrency.srs',
  ),
];

class _IndexedRuleSet {
  const _IndexedRuleSet({
    required this.item,
    required this.tagLower,
    required this.labelLower,
    required this.categoryLower,
    required this.descLower,
    required this.order,
  });

  final RuleSetCatalogItem item;
  final String tagLower;
  final String labelLower;
  final String categoryLower;
  final String descLower;
  final int order;
}

class _RankedRuleSet {
  const _RankedRuleSet(this.entry, this.rank);

  final _IndexedRuleSet entry;
  final int rank;
}

/// 预归一化内存规则集搜索索引。
///
/// 构造时完成去重、状态合并与字段小写化；每次按键检索零正则、零 I/O，
/// 仅做线性字符串匹配与小型结果排序。
class RuleSetSearchIndex {
  RuleSetSearchIndex({
    List<RuleSetCatalogItem> catalog = kSingBoxRuleSetCatalog,
    Iterable<RuleSetCatalogItem> extraItems = const <RuleSetCatalogItem>[],
    Set<String> cachedTags = const <String>{},
    Set<String> addedTags = const <String>{},
  }) {
    final normalizedCached = <String>{
      for (final tag in cachedTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    };
    final normalizedAdded = <String>{
      for (final tag in addedTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    };
    final byTag = <String, _IndexedRuleSet>{};
    var order = 0;

    void put(RuleSetCatalogItem raw, {required bool isExtra}) {
      final tag = raw.tag.trim();
      if (tag.isEmpty) return;
      final existing = byTag[tag];
      final cached =
          raw.isCached || normalizedCached.contains(tag) || (existing?.item.isCached ?? false);
      final added =
          raw.isAdded || normalizedAdded.contains(tag) || (existing?.item.isAdded ?? false);

      final RuleSetCatalogItem merged;
      final int entryOrder;
      if (existing == null) {
        merged = RuleSetCatalogItem(
          tag: tag,
          label: raw.label.trim().isEmpty ? tag : raw.label,
          category: raw.category,
          description: raw.description,
          url: raw.url,
          format: raw.format,
          isCached: cached,
          isAdded: added,
        );
        entryOrder = order++;
      } else {
        // 保留目录里更完整的中文描述与分类，同时补齐空缺 URL 与实时状态。
        final prev = existing.item;
        final label = isExtra
            ? (prev.label.trim().isNotEmpty ? prev.label : raw.label)
            : (raw.label.trim().isNotEmpty ? raw.label : prev.label);
        final category = isExtra
            ? (prev.category.trim().isNotEmpty ? prev.category : raw.category)
            : (raw.category.trim().isNotEmpty ? raw.category : prev.category);
        final description = isExtra
            ? (prev.description.trim().isNotEmpty
                ? prev.description
                : raw.description)
            : (raw.description.trim().isNotEmpty
                ? raw.description
                : prev.description);
        final url = prev.url.trim().isNotEmpty ? prev.url : raw.url;
        merged = RuleSetCatalogItem(
          tag: tag,
          label: label.trim().isEmpty ? tag : label,
          category: category,
          description: description,
          url: url,
          format: isExtra ? prev.format : raw.format,
          isCached: cached,
          isAdded: added,
        );
        entryOrder = existing.order;
      }

      byTag[tag] = _IndexedRuleSet(
        item: merged,
        tagLower: tag.toLowerCase(),
        labelLower: merged.label.toLowerCase(),
        categoryLower: merged.category.toLowerCase(),
        descLower: merged.description.toLowerCase(),
        order: entryOrder,
      );
    }

    for (final item in catalog) {
      put(item, isExtra: false);
    }
    for (final item in extraItems) {
      put(item, isExtra: true);
    }

    _entries = List<_IndexedRuleSet>.unmodifiable(byTag.values);
    final uniqueCategories = <String>{};
    for (final entry in _entries) {
      final cat = entry.item.category.trim();
      if (cat.isNotEmpty) {
        uniqueCategories.add(cat);
      }
    }
    _categories = List<String>.unmodifiable(uniqueCategories);

    final ordered = List<_IndexedRuleSet>.of(_entries)
      ..sort((a, b) {
        if (a.item.isCached != b.item.isCached) {
          return a.item.isCached ? -1 : 1;
        }
        return a.order.compareTo(b.order);
      });
    _emptyQueryItems = List<RuleSetCatalogItem>.unmodifiable(
      ordered.map((e) => e.item),
    );
  }

  late final List<_IndexedRuleSet> _entries;
  late final List<String> _categories;
  late final List<RuleSetCatalogItem> _emptyQueryItems;

  /// 索引内去重后的规则集总数。
  int get totalCount => _entries.length;

  /// 索引内按出现顺序排列的非空唯一分类列表。
  List<String> get categories => _categories;

  /// 搜索规则集条目；[limit] 为 null 时返回全部匹配项。
  ///
  /// 传入非空 [category] 时仅在对应分类中检索。
  /// 排序优先级：完全匹配 tag (0) > tag 前缀匹配 (1) > tag 子串匹配 (2) >
  /// label / category / description 子串匹配 (3)；同级优先已缓存，其次短 tag，
  /// 最后按字典序排列。
  List<RuleSetCatalogItem> search(
    String query, {
    int? limit,
    String? category,
  }) {
    if (limit != null && limit <= 0) return const <RuleSetCatalogItem>[];
    final filterCat =
        (category != null && category.isNotEmpty) ? category : null;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      final base = filterCat == null
          ? _emptyQueryItems
          : _emptyQueryItems
              .where((item) => item.category == filterCat)
              .toList(growable: false);
      if (limit == null || base.length <= limit) return base;
      return base.sublist(0, limit);
    }

    final ranked = <_RankedRuleSet>[];
    for (final entry in _entries) {
      if (filterCat != null && entry.item.category != filterCat) {
        continue;
      }
      final int rank;
      if (entry.tagLower == q) {
        rank = 0;
      } else if (entry.tagLower.startsWith(q)) {
        rank = 1;
      } else if (entry.tagLower.contains(q)) {
        rank = 2;
      } else if (entry.labelLower.contains(q) ||
          entry.categoryLower.contains(q) ||
          entry.descLower.contains(q)) {
        rank = 3;
      } else {
        continue;
      }
      ranked.add(_RankedRuleSet(entry, rank));
    }

    ranked.sort((a, b) {
      final rankCmp = a.rank.compareTo(b.rank);
      if (rankCmp != 0) return rankCmp;
      if (a.entry.item.isCached != b.entry.item.isCached) {
        return a.entry.item.isCached ? -1 : 1;
      }
      final lenCmp = a.entry.tagLower.length.compareTo(b.entry.tagLower.length);
      if (lenCmp != 0) return lenCmp;
      return a.entry.tagLower.compareTo(b.entry.tagLower);
    });

    final count = (limit != null && ranked.length > limit)
        ? limit
        : ranked.length;
    return List<RuleSetCatalogItem>.generate(
      count,
      (i) => ranked[i].entry.item,
      growable: false,
    );
  }
}

/// 便捷搜索入口；高频输入场景请复用 [RuleSetSearchIndex]。
List<RuleSetCatalogItem> searchRuleSetCatalog(
  String query, {
  List<RuleSetCatalogItem> catalog = kSingBoxRuleSetCatalog,
  Iterable<RuleSetCatalogItem> extraItems = const <RuleSetCatalogItem>[],
  Set<String> cachedTags = const <String>{},
  Set<String> addedTags = const <String>{},
  int? limit,
  String? category,
}) {
  return RuleSetSearchIndex(
    catalog: catalog,
    extraItems: extraItems,
    cachedTags: cachedTags,
    addedTags: addedTags,
  ).search(query, limit: limit, category: category);
}

/// 由远程目录的 `tag` 与 `kind`（`geosite` / `geoip`）构造统一的目录条目。
RuleSetCatalogItem buildRemoteRuleSetCatalogItem({
  required String tag,
  required String kind,
}) {
  final normalizedKind =
      kind.trim().toLowerCase() == 'geoip' ? 'geoip' : 'geosite';
  final normalizedTag = tag.trim();
  final baseUrl = normalizedKind == 'geoip' ? _geoipBase : _geositeBase;
  return RuleSetCatalogItem(
    tag: normalizedTag,
    label: normalizedTag,
    category: normalizedKind == 'geoip'
        ? '官方扩展 (geoip)'
        : '官方扩展 (geosite)',
    description: normalizedKind == 'geoip'
        ? 'SagerNet 官方 sing-geoip 规则集'
        : 'SagerNet 官方 sing-geosite 规则集',
    url: '$baseUrl$normalizedTag.srs',
  );
}

String? _extractSrsTag(String rawPath) {
  final trimmed = rawPath.trim();
  if (trimmed.isEmpty) return null;
  final base = trimmed.split('/').last.trim();
  if (!base.toLowerCase().endsWith('.srs')) return null;
  final tag = base.substring(0, base.length - 4).trim();
  return tag.isEmpty ? null : tag;
}

/// 解析 jsDelivr Data API (`?structure=flat`) 返回的规则集列表 JSON。
///
/// 示例结构：`{"files":[{"name":"/geosite-openai.srs"},...]}`。
/// JSON 非法或结构不匹配时返回空列表，便于上层回退到其他数据源。
List<RuleSetCatalogItem> parseJsDelivrRuleSetCatalog(
  String jsonBody, {
  required String kind,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonBody);
  } catch (_) {
    return const <RuleSetCatalogItem>[];
  }
  if (decoded is! Map) return const <RuleSetCatalogItem>[];
  final files = decoded['files'];
  if (files is! List) return const <RuleSetCatalogItem>[];

  final byTag = <String, RuleSetCatalogItem>{};
  for (final entry in files) {
    if (entry is! Map) continue;
    final name = entry['name'];
    if (name is! String) continue;
    final tag = _extractSrsTag(name);
    if (tag == null) continue;
    byTag.putIfAbsent(
      tag,
      () => buildRemoteRuleSetCatalogItem(tag: tag, kind: kind),
    );
  }
  final items = byTag.values.toList()
    ..sort((a, b) => a.tag.compareTo(b.tag));
  return List<RuleSetCatalogItem>.unmodifiable(items);
}

/// 解析 GitHub Git Trees API 返回的规则集列表 JSON。
///
/// 示例结构：`{"tree":[{"path":"geosite-openai.srs","type":"blob"},...]}`。
/// JSON 非法或结构不匹配时返回空列表。
List<RuleSetCatalogItem> parseGithubTreeRuleSetCatalog(
  String jsonBody, {
  required String kind,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonBody);
  } catch (_) {
    return const <RuleSetCatalogItem>[];
  }
  if (decoded is! Map) return const <RuleSetCatalogItem>[];
  final tree = decoded['tree'];
  if (tree is! List) return const <RuleSetCatalogItem>[];

  final byTag = <String, RuleSetCatalogItem>{};
  for (final entry in tree) {
    if (entry is! Map) continue;
    final type = entry['type'];
    if (type != null && type != 'blob') continue;
    final path = entry['path'];
    if (path is! String) continue;
    final tag = _extractSrsTag(path);
    if (tag == null) continue;
    byTag.putIfAbsent(
      tag,
      () => buildRemoteRuleSetCatalogItem(tag: tag, kind: kind),
    );
  }
  final items = byTag.values.toList()
    ..sort((a, b) => a.tag.compareTo(b.tag));
  return List<RuleSetCatalogItem>.unmodifiable(items);
}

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
