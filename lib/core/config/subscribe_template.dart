/// 订阅模板元数据与内置模板目录。
///
/// 模板主体是一份合法的 sing-box JSON；Meridian 扩展字段（占位符、filter、
/// providers.auto_set_outbounds_dns）会在合成阶段被消费并从输出中移除。
class SubscribeTemplate {
  const SubscribeTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.configJson,
    this.isBuiltIn = false,
  });

  final String id;
  final String name;
  final String description;
  final String configJson;
  final bool isBuiltIn;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'configJson': configJson,
        'isBuiltIn': isBuiltIn,
      };

  factory SubscribeTemplate.fromJson(Map<String, dynamic> json) {
    String read(String key, [String fallback = '']) {
      final value = json[key];
      return value is String && value.trim().isNotEmpty ? value : fallback;
    }

    return SubscribeTemplate(
      id: read('id', 'custom'),
      name: read('name', '自定义模板'),
      description: read('description'),
      configJson: read('configJson'),
      isBuiltIn: (json['isBuiltIn'] as bool?) ?? false,
    );
  }
}

/// 内置模板目录。ID 由 UI 直接引用，别名仅为兼容旧称呼。
class SubscribeTemplateCatalog {
  static const List<SubscribeTemplate> builtIns = [
    SubscribeTemplate(
      id: 'tun-full',
      name: 'TUN 完整模板（sing-box 1.14）',
      description: '移植上游 config_template_tun.json，修正 DNS/TUN 结构，支持多订阅分组、节点过滤与前缀。',
      configJson: _tunFullConfigJson,
      isBuiltIn: true,
    ),
    SubscribeTemplate(
      id: 'grouped',
      name: '分组增强模板（地区 + 应用）',
      description: '出站按国家/地区与应用（流媒体、AI、社交等）分组，'
          'DNS 国内外分离解析，路由规则完整。节点分组在生成时按当前配置动态计算。',
      configJson: _groupedConfigJson,
      isBuiltIn: true,
    ),
    SubscribeTemplate(
      id: 'rule-lite',
      name: '规则模式精简模板',
      description: '仅保留 mixed 入站、代理/直连分流与基础 DNS，适合快速开启规则模式。',
      configJson: _ruleLiteConfigJson,
      isBuiltIn: true,
    ),
  ];

  static SubscribeTemplate? byId(String id) {
    final needle = id.trim();
    for (final template in builtIns) {
      if (template.id == needle) return template;
    }
    switch (needle.toLowerCase()) {
      case 'tun':
      case 'full':
      case 'upstream-tun':
      case 'config_template_tun':
        return builtIns.first;
      case 'rule':
      case 'lite':
      case 'simple-rule':
        return builtIns.last;
      default:
        return null;
    }
  }
}

// 上游 TUN 模板的 sing-box 1.14 修正版：
// - dns.servers 使用 type/tag/server 结构，不再使用旧版 address；
// - tun 入站使用 address/mtu/stack，不再使用 inet4_address；
// - 路由规则用 ip_is_private 替代已移除的 geoip；
// - {all} / {机场1} / filter / providers.auto_set_outbounds_dns 为模板扩展字段。
const String _tunFullConfigJson = r'''{
  "dns": {
    "servers": [
      {
        "type": "https",
        "tag": "remote_cf",
        "server": "1.0.0.1",
        "server_port": 443,
        "tls": {"enabled": true, "server_name": "cloudflare-dns.com"},
        "strategy": "prefer_ipv4"
      },
      {
        "type": "udp",
        "tag": "local",
        "server": "114.114.114.114"
      },
      {"type": "local", "tag": "block"}
    ],
    "rules": [
      {"clash_mode": "direct", "server": "local"}
    ],
    "final": "local",
    "strategy": "prefer_ipv4"
  },
  "inbounds": [
    {"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890},
    {
      "type": "tun",
      "tag": "tun-in",
      "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
      "mtu": 9000,
      "auto_route": true,
      "strict_route": true,
      "stack": "mixed"
    }
  ],
  "outbounds": [
    {"type": "selector", "tag": "proxy", "outbounds": ["auto", "{all}"]},
    {
      "type": "selector",
      "tag": "netflix",
      "outbounds": ["{机场1}", "{机场2|❤️ }"],
      "filter": [
        {"action": "include", "keywords": ["sg", "新加坡", "tw", "台湾"]},
        {"action": "exlude", "keywords": ["ˣ²"], "for": ["机场1"]}
      ]
    },
    {"type": "selector", "tag": "speedtest", "outbounds": ["direct", "proxy"]},
    {
      "type": "urltest",
      "tag": "auto",
      "outbounds": ["{all}"],
      "url": "https://www.gstatic.com/generate_204",
      "interval": "3m",
      "tolerance": 50
    },
    {"type": "direct", "tag": "direct"},
    {"type": "block", "tag": "block"},
    {"type": "dns", "tag": "dns-out"}
  ],
  "route": {
    "rules": [
      {"port": 53, "outbound": "dns-out"},
      {"protocol": "dns", "outbound": "dns-out"},
      {"ip_is_private": true, "outbound": "direct"},
      {"clash_mode": "direct", "outbound": "direct"},
      {"clash_mode": "global", "outbound": "proxy"},
      {"domain_suffix": ["netflix.com"], "outbound": "netflix"},
      {"domain_keyword": ["speedtest"], "outbound": "speedtest"}
    ],
    "final": "proxy",
    "auto_detect_interface": true
  },
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:19090",
      "external_ui": "ui",
      "secret": "",
      "default_mode": "rule",
      "store_selected": true
    }
  },
  "providers": {
    "auto_set_outbounds_dns": {"proxy": "remote_cf", "direct": "local"}
  }
}''';

/// 精简 rule 模式模板：不启用 TUN，不含自动 DNS 派生。
const String _ruleLiteConfigJson = r'''{
  "dns": {
    "servers": [
      {
        "type": "https",
        "tag": "remote_cf",
        "server": "1.1.1.1",
        "server_port": 443,
        "tls": {"enabled": true, "server_name": "cloudflare-dns.com"}
      },
      {
        "type": "udp",
        "tag": "local",
        "server": "223.5.5.5"
      }
    ],
    "rules": [
      {"clash_mode": "direct", "server": "local"}
    ],
    "final": "remote_cf"
  },
  "inbounds": [
    {"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890}
  ],
  "outbounds": [
    {"type": "selector", "tag": "proxy", "outbounds": ["auto", "{all}"]},
    {
      "type": "urltest",
      "tag": "auto",
      "outbounds": ["{all}"],
      "url": "https://www.gstatic.com/generate_204",
      "interval": "5m",
      "tolerance": 50
    },
    {"type": "direct", "tag": "direct"},
    {"type": "block", "tag": "block"},
    {"type": "dns", "tag": "dns-out"}
  ],
  "route": {
    "rules": [
      {"port": 53, "outbound": "dns-out"},
      {"protocol": "dns", "outbound": "dns-out"},
      {"ip_is_private": true, "outbound": "direct"},
      {"clash_mode": "direct", "outbound": "direct"},
      {"clash_mode": "global", "outbound": "proxy"}
    ],
    "final": "proxy",
    "auto_detect_interface": true
  },
  "experimental": {
    "clash_api": {
      "external_controller": "127.0.0.1:19090",
      "default_mode": "rule"
    }
  }
}''';

/// 分组增强模板的占位标记。
///
/// 该模板无法用静态 JSON 表达：地区组与应用组依赖当前配置里的节点。
/// 合成器识别到这个标记后会走动态生成分支；它的骨架固定用 `{all}` 汇总
/// 节点，所以 `extractPlaceholders` 对这种模板直接返回 `['all']`，
/// 「占位符变量」面板可以显示并改绑 `{all}`。
const String _groupedConfigJson = '{"__builtin_grouped__": true}';
