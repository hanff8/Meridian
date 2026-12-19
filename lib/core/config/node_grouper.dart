/// 节点按地区/国家归类。
///
/// 机场节点的命名五花八门：`香港 IEPL 01`、`HK-01`、`🇭🇰 香港 02`、
/// `Hong Kong 03` 都可能出现。这里用「关键字 + 旗帜 emoji + 常见缩写」
/// 三路匹配，尽量把同一地区的节点收进一个策略组。
///
/// 匹配是**按优先级顺序**进行的：先匹配到的国家生效。所以像
/// `新加坡` 与 `中国` 这类可能互相包含的情况，需要把更具体的放在前面。
library;

/// 一个地理分组。
class RegionGroup {
  const RegionGroup({
    required this.id,
    required this.label,
    required this.keywords,
    this.emoji = '',
  });

  /// 稳定的内部标识，用作 outbound tag 的一部分。
  final String id;

  /// 展示名，例如「香港」。
  final String label;

  /// 命中该地区的关键字（全部小写比较）。
  final List<String> keywords;

  /// 国旗 emoji，用于 UI 展示；不参与匹配。
  final String emoji;

  /// 策略组出站 tag，带国旗 emoji 前缀（例如 `🇭🇰 香港`）。
  String get groupTag => emoji.isNotEmpty ? '$emoji $label' : label;
}

/// 内置地区表。
///
/// 顺序即匹配优先级：`新加坡` 必须在 `中国` 之前，
/// `香港`/`澳门`/`台湾` 必须在 `中国` 之前。
const List<RegionGroup> regionCatalog = [
  RegionGroup(
    id: 'hk',
    label: '香港',
    emoji: '🇭🇰',
    keywords: ['香港', 'hongkong', 'hong kong', 'hk', 'hkg'],
  ),
  RegionGroup(
    id: 'mo',
    label: '澳门',
    emoji: '🇲🇴',
    keywords: ['澳门', '澳門', 'macao', 'macau', 'mo'],
  ),
  RegionGroup(
    id: 'tw',
    label: '台湾',
    emoji: '🇹🇼',
    keywords: ['台湾', '台灣', '台北', 'taiwan', 'taipei', 'tw', 'tpe'],
  ),
  RegionGroup(
    id: 'sg',
    label: '新加坡',
    emoji: '🇸🇬',
    keywords: ['新加坡', '狮城', 'singapore', 'sg', 'sin'],
  ),
  RegionGroup(
    id: 'jp',
    label: '日本',
    emoji: '🇯🇵',
    keywords: ['日本', '东京', '東京', '大阪', 'japan', 'tokyo', 'osaka', 'jp', 'nrt', 'kix'],
  ),
  RegionGroup(
    id: 'kr',
    label: '韩国',
    emoji: '🇰🇷',
    keywords: ['韩国', '韓國', '首尔', '首爾', 'korea', 'seoul', 'kr', 'icn'],
  ),
  RegionGroup(
    id: 'us',
    label: '美国',
    emoji: '🇺🇸',
    keywords: [
      '美国', '美國', '洛杉矶', '洛杉磯', '硅谷', '西雅图', '纽约',
      'united states', 'america', 'los angeles', 'seattle', 'silicon',
      'new york', 'us', 'usa', 'lax', 'sjc', 'sea', 'nyc',
    ],
  ),
  RegionGroup(
    id: 'gb',
    label: '英国',
    emoji: '🇬🇧',
    keywords: ['英国', '英國', '伦敦', '倫敦', 'united kingdom', 'london', 'uk', 'gb', 'lon'],
  ),
  RegionGroup(
    id: 'de',
    label: '德国',
    emoji: '🇩🇪',
    keywords: ['德国', '德國', '法兰克福', '法蘭克福', 'germany', 'frankfurt', 'de', 'fra'],
  ),
  RegionGroup(
    id: 'nl',
    label: '荷兰',
    emoji: '🇳🇱',
    keywords: ['荷兰', '荷蘭', '阿姆斯特丹', 'netherlands', 'amsterdam', 'nl', 'ams'],
  ),
  RegionGroup(
    id: 'fr',
    label: '法国',
    emoji: '🇫🇷',
    keywords: ['法国', '法國', '巴黎', 'france', 'paris', 'fr', 'cdg'],
  ),
  RegionGroup(
    id: 'ca',
    label: '加拿大',
    emoji: '🇨🇦',
    keywords: ['加拿大', '多伦多', 'canada', 'toronto', 'ca', 'yyz'],
  ),
  RegionGroup(
    id: 'au',
    label: '澳大利亚',
    emoji: '🇦🇺',
    keywords: ['澳大利亚', '澳洲', '悉尼', 'australia', 'sydney', 'au', 'syd'],
  ),
  RegionGroup(
    id: 'ru',
    label: '俄罗斯',
    emoji: '🇷🇺',
    keywords: ['俄罗斯', '俄羅斯', '莫斯科', 'russia', 'moscow', 'ru', 'svo'],
  ),
  RegionGroup(
    id: 'in',
    label: '印度',
    emoji: '🇮🇳',
    keywords: ['印度', '孟买', 'india', 'mumbai', 'in', 'bom'],
  ),
  RegionGroup(
    id: 'tr',
    label: '土耳其',
    emoji: '🇹🇷',
    keywords: ['土耳其', '伊斯坦布尔', 'turkey', 'istanbul', 'tr', 'ist'],
  ),
  RegionGroup(
    id: 'cn',
    label: '中国大陆',
    emoji: '🇨🇳',
    keywords: ['中国', '中國', '大陆', '北京', '上海', '广州', '深圳', 'china', 'beijing', 'shanghai', 'cn'],
  ),
];

/// 把一个节点 tag 归到地区 id；识别不出时返回 null。
String? regionOfTag(String tag) {
  final haystack = tag.toLowerCase();
  for (final region in regionCatalog) {
    for (final keyword in region.keywords) {
      if (_hit(haystack, keyword)) return region.id;
    }
  }
  return null;
}

/// 关键字命中判断。
///
/// 两字母缩写（hk / jp / us …）必须作为独立词出现，否则
/// `tokyo` 里的 `ky` 之类会误命中；中文关键字直接包含即可。
bool _hit(String haystack, String keyword) {
  if (keyword.isEmpty) return false;
  final isShortAscii =
      keyword.length <= 3 && RegExp(r'^[a-z]+$').hasMatch(keyword);
  if (!isShortAscii) return haystack.contains(keyword);

  // 短缩写：要求前后不是字母数字，避免 "us" 命中 "russia"
  final pattern = RegExp(
    '(^|[^a-z0-9])${RegExp.escape(keyword)}([^a-z0-9]|\$)',
  );
  return pattern.hasMatch(haystack);
}

/// 按地区把 tag 列表分组，只保留非空的组，按 [regionCatalog] 顺序输出。
Map<RegionGroup, List<String>> groupByRegion(List<String> tags) {
  final buckets = <String, List<String>>{};
  for (final tag in tags) {
    final id = regionOfTag(tag);
    if (id == null) continue;
    buckets.putIfAbsent(id, () => []).add(tag);
  }

  final result = <RegionGroup, List<String>>{};
  for (final region in regionCatalog) {
    final members = buckets[region.id];
    if (members != null && members.isNotEmpty) {
      result[region] = members;
    }
  }
  return result;
}

/// 全部内置地区的带旗帜策略组 tag 集合。
final Set<String> allRegionGroupTags = {
  for (final r in regionCatalog) r.groupTag,
};

/// 判断给定出站 tag 是否为地区策略组（兼容旧版 `region-*` 与新版国旗标签）。
bool isRegionGroupTag(String tag) =>
    tag.startsWith('region-') || allRegionGroupTags.contains(tag);

/// 按策略组 tag 反查对应的地区定义（兼容新版国旗标签与旧版 `region-<id>`）。
RegionGroup? regionByGroupTag(String tag) {
  for (final region in regionCatalog) {
    if (region.groupTag == tag || tag == 'region-${region.id}') {
      return region;
    }
  }
  return null;
}

/// 识别不出地区的节点。
List<String> ungroupedTags(List<String> tags) =>
    tags.where((t) => regionOfTag(t) == null).toList();
