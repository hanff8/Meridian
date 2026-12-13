import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_generator.dart';
import 'package:meridian/core/config/rule_pipeline_inspector.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';

ProfileEntry _sampleProfile() => ProfileEntry(
  id: 'p1',
  name: 'demo',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026, 1, 1),
  nodes: const [
    ProxyNode(
      tag: '香港 01',
      protocol: 'trojan',
      server: 'hk.example.net',
      serverPort: 443,
      outboundConfig: {
        'type': 'trojan',
        'tag': '香港 01',
        'server': 'hk.example.net',
        'server_port': 443,
        'password': 'secret',
      },
    ),
  ],
);

void main() {
  group('RulePipelineInspector', () {
    test('白名单模式（默认代理）国内域名排在国际与应用域名之前，兜底走代理', () {
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.tunGrouped.copyWith(
          finalPolicy: GeneratorFinalPolicy.selector,
          ruleSource: GeneratorRuleSource.srsRuleSets,
          enableFakeIp: true,
          blockAds: true,
          customGroups: const [
            CustomGeneratorGroup(
              id: 'emby',
              tag: 'Emby 专线',
              includeKeywords: ['香港'],
              domainSuffixes: ['emby.example.com'],
            ),
          ],
        ),
        profiles: [_sampleProfile()],
        settings: const AppSettings(),
      );

      final report = RulePipelineInspector.inspect(result.configJson);
      expect(report.valid, isTrue);
      expect(report.defaultsToProxy, isTrue);
      expect(report.fakeIpEnabled, isTrue);
      expect(report.hasSrsRuleSets, isTrue);

      // 路由链保持白名单顺序：国内直连 → 自定义组 → 应用分流 → 国际代理 → 兜底代理
      expect(report.route.enabled, isTrue);
      expect(report.route.domainOrder, PipelineDomainOrder.chinaFirst);
      final routeChinaIdx = report.route.stages.indexWhere(
        (s) => s.kind == RuleStageKind.chinaDomain,
      );
      final routeCustomIdx = report.route.stages.indexWhere(
        (s) => s.kind == RuleStageKind.customGroup,
      );
      final routeAppIdx = report.route.stages.indexWhere(
        (s) => s.kind == RuleStageKind.appGroup,
      );
      final routeIntlIdx = report.route.stages.indexWhere(
        (s) => s.kind == RuleStageKind.intlDomain,
      );
      expect(routeChinaIdx, greaterThanOrEqualTo(0));
      expect(routeCustomIdx, greaterThan(routeChinaIdx));
      expect(routeAppIdx, greaterThan(routeCustomIdx));
      expect(routeIntlIdx, greaterThan(routeAppIdx));
      expect(report.route.stages[routeChinaIdx].priorityTag, '优先 · 直连例外');
      expect(report.route.stages[routeIntlIdx].priorityTag, '其次 · 代理分流');

      // DNS 链在白名单模式（dns.final == dns-remote）下省略冗余的代理域名规则，
      // 仅保留直连例外 + 尾部 FakeIP 兜底，由 dns-remote 统一兜底解析。
      expect(report.dns.enabled, isTrue);
      expect(report.dns.domainOrder, PipelineDomainOrder.chinaOnly);
      expect(
        report.dns.stages.any((s) => s.kind == RuleStageKind.chinaDomain),
        isTrue,
      );
      expect(
        report.dns.stages.any((s) => s.kind == RuleStageKind.customGroup),
        isFalse,
      );
      expect(
        report.dns.stages.any((s) => s.kind == RuleStageKind.appGroup),
        isFalse,
      );
      expect(
        report.dns.stages.any((s) => s.kind == RuleStageKind.intlDomain),
        isFalse,
      );
      expect(
        report.dns.stages.last.kind,
        RuleStageKind.fakeIpFallback,
      );
      expect(report.dns.finalTarget, 'dns-remote');
      expect(report.route.finalTarget, 'final (默认 connect)');
    });

    test('黑名单模式（默认直连）国际与应用域名排在国内域名之前，兜底走直连', () {
      final result = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.tunGrouped.copyWith(
          finalPolicy: GeneratorFinalPolicy.direct,
          ruleSource: GeneratorRuleSource.srsRuleSets,
          enableFakeIp: true,
        ),
        profiles: [_sampleProfile()],
        settings: const AppSettings(),
      );

      final report = RulePipelineInspector.inspect(result.configJson);
      expect(report.valid, isTrue);
      expect(report.defaultsToProxy, isFalse);

      for (final pipeline in [report.dns, report.route]) {
        expect(pipeline.domainOrder, PipelineDomainOrder.intlFirst);
        final appIdx = pipeline.stages.indexWhere(
          (s) => s.kind == RuleStageKind.appGroup,
        );
        final intlIdx = pipeline.stages.indexWhere(
          (s) => s.kind == RuleStageKind.intlDomain,
        );
        final chinaIdx = pipeline.stages.indexWhere(
          (s) => s.kind == RuleStageKind.chinaDomain,
        );
        expect(appIdx, greaterThanOrEqualTo(0));
        expect(intlIdx, greaterThan(appIdx));
        expect(chinaIdx, greaterThan(intlIdx));
        expect(pipeline.stages[intlIdx].priorityTag, '优先 · 代理例外');
        expect(pipeline.stages[chinaIdx].priorityTag, '其次 · 国内直连');
      }

      expect(report.dns.finalTarget, 'dns-direct');
      expect(report.route.finalTarget, 'direct');
      expect(
        report.dns.stages.any((s) => s.kind == RuleStageKind.fakeIpFallback),
        isFalse,
      );
    });

    test('关闭 DNS 或空/非法 JSON 时安全降级而不抛异常', () {
      final noDns = const ConfigGenerator().generate(
        recipe: ConfigGeneratorCatalog.ruleLite.copyWith(enableDns: false),
        profiles: [_sampleProfile()],
        settings: const AppSettings(),
      );
      final report = RulePipelineInspector.inspect(noDns.configJson);
      expect(report.valid, isTrue);
      expect(report.dns.enabled, isFalse);
      expect(report.route.enabled, isTrue);

      final invalid = RulePipelineInspector.inspect('{bad json');
      expect(invalid.valid, isFalse);
      expect(invalid.parseError, isNotNull);
    });
  });
}
