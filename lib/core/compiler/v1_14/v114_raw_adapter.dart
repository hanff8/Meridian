import 'dart:convert';

import '../../config/config_document.dart';
import '../singbox_compile_input.dart';
import '../singbox_compile_result.dart';
import '../singbox_target_version.dart';
import 'v114_inbound_emitter.dart';
import 'v114_node_normalizer.dart';

/// 原生直通配置（Raw JSON）的最小控制面衔接适配器。
///
/// 设计边界：
/// - 绝不做 DNS / 路由混合叠加，绝不反向推导回 UI 设置；
/// - 仅清洗已知不兼容的 outbound TLS 字段；
/// - 本机运行时注入受控 `experimental.clash_api`（保留 `external_ui` 等扩展项）；
/// - 仅当 `takeoverLocalInbounds == true` 且非远端导出时，用本机 Mixed/TUN 入站
///   替换原文中的 Mixed/TUN（保留其余自定义入站）；
/// - 安全回写保存的策略组选择至 `selector.default`。
class V114RawAdapter {
  const V114RawAdapter({
    V114InboundEmitter inboundEmitter = const V114InboundEmitter(),
  }) : _inboundEmitter = inboundEmitter;

  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  final V114InboundEmitter _inboundEmitter;

  SingBoxCompileResult compile(
    SingBoxCompileInput input, {
    required SingBoxTargetVersion targetVersion,
  }) {
    final config = input.config;
    final rawText = config.raw.rawJson;
    final doc = ConfigDocument.parse(rawText);
    final root = doc.root;
    final warnings = <String>[];

    // 1. 清洗出站中的已知不兼容 TLS 字段。
    final groupTags = <String>[];
    var nodeCount = 0;
    if (root['outbounds'] is List) {
      final sanitized = <dynamic>[];
      for (final item in root['outbounds'] as List) {
        if (item is! Map) {
          sanitized.add(item);
          continue;
        }
        final outbound = V114NormalizedNodes.normalizeOutbound(
          Map<String, dynamic>.from(item),
        );
        final type = (outbound['type'] as String?)?.toLowerCase() ?? '';
        final tag = (outbound['tag'] as String?) ?? '';
        if (type == 'selector' || type == 'select' || type == 'urltest') {
          if (tag.isNotEmpty) groupTags.add(tag);
          if ((type == 'selector' || type == 'select') &&
              tag.isNotEmpty &&
              tag != 'GLOBAL') {
            final members = <String>[
              for (final member in (outbound['outbounds'] as List? ?? const []))
                if (member is String && member.isNotEmpty) member,
            ];
            final saved = config.selectedOutboundForGroup(tag);
            if (saved != null && members.contains(saved)) {
              outbound['default'] = saved;
            }
          }
        } else if (!const {'direct', 'block', 'dns'}.contains(type)) {
          nodeCount++;
        }
        sanitized.add(outbound);
      }
      root['outbounds'] = sanitized;
    }

    // 2. 本机运行时按开关接管 Mixed/TUN 入站（保留其它入站）。
    if (config.raw.takeoverLocalInbounds && !input.forRemoteExport) {
      final preservedInbounds = <dynamic>[];
      if (root['inbounds'] is List) {
        for (final item in root['inbounds'] as List) {
          if (item is Map) {
            final type = (item['type'] as String?)?.toLowerCase();
            if (type == 'mixed' || type == 'tun') continue;
          }
          preservedInbounds.add(item);
        }
      }
      root['inbounds'] = <dynamic>[
        ..._inboundEmitter.emitLocalDeviceInbounds(input),
        ...preservedInbounds,
      ];
    }

    // 3. 最小控制面衔接：本机运行时确保 Clash API 可被 Meridian 控制。
    if (!input.forRemoteExport) {
      final experimental = root['experimental'] is Map
          ? Map<String, dynamic>.from(root['experimental'] as Map)
          : <String, dynamic>{};
      final existingApi = experimental['clash_api'] is Map
          ? Map<String, dynamic>.from(experimental['clash_api'] as Map)
          : <String, dynamic>{};
      existingApi['external_controller'] =
          '127.0.0.1:${input.effectiveClashApiPort}';
      existingApi['secret'] = input.effectiveClashApiSecret;
      existingApi['default_mode'] = input.runtime.routingMode.apiValue;
      experimental['clash_api'] = existingApi;
      root['experimental'] = experimental;
    }

    return SingBoxCompileResult(
      targetVersion: targetVersion,
      configJson: _prettyEncoder.convert(root),
      configMap: root,
      nodeCount: nodeCount,
      filteredOutCount: 0,
      duplicateCount: 0,
      groupTags: groupTags,
      warnings: warnings,
    );
  }
}
