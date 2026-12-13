import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/config_compatibility.dart';
import 'package:meridian/core/config/config_document.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/config/route_editor.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/parser/share_uri_parser.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/template_config_store.dart';

import 'support/fake_engine.dart';

const _legacy = '''
{
  "dns":{"servers":[{"tag":"local","address":"local"}],"final":"local"},
  "outbounds":[{"type":"direct","tag":"direct"},{"type":"block","tag":"deny"}],
  "route":{"rules":[{"domain_suffix":["example.org"],"outbound":"deny"},{"ip_is_private":true,"outbound":"direct"}],"final":"direct"}
}
''';

MigrationPlan _plan(String text) =>
    ConfigCompatibility.preview(text, target: 'v1.14.6');

void main() {
  test('从本地导入原生 JSON、预览生效内容、重新读取保留原文与未知字段', () async {
    final dir = await Directory.systemTemp.createTemp('meridian-document-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    final controller = AppController(
      storage: storage,
      engineOverride: FakeEngine(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    const raw = '''
  {"outbounds":[{"type":"direct","tag":"internet"}],
    "route":{"rules":[{"domain_suffix":["b","a"],"extra":123,"outbound":"internet"}],"final":"internet"},
    "experimental":{"clash_api":{"external_ui":"my-panel"}},"future":{"nested":[3,1,2]}}
''';
    final source = ConfigDocument.parse(raw);
    final preview = controller.previewRuntimeDocument(source);
    expect(preview.root['future'], source.root['future']);
    expect(
      preview.root['route']['rules'].first,
      source.root['route']['rules'].first,
    );
    expect(
      preview.root['experimental']['clash_api']['external_ui'],
      'my-panel',
    );
    final profile = await controller.importLocalContent(
      name: '导入样本',
      content: raw,
    );
    expect(controller.activeProfileId, profile.id);
    final reloaded = await StorageService(
      overrideBaseDir: dir.path,
    ).loadKernelConfigs();
    expect(
      reloaded.configs.firstWhere((item) => item.id == profile.id).raw.rawJson,
      raw,
    );
    final copy = await controller.importLocalContent(
      name: '旧版副本',
      content: _legacy,
      activate: false,
    );
    expect(copy.rawSingBoxJson, _legacy);
    expect(controller.activeProfileId, profile.id);
    final noOutbound = controller.previewRuntimeDocument(
      ConfigDocument.parse('{"log":{"level":"info"}}'),
    );
    expect(noOutbound.root['route'], isNull);
  });

  test('导入原文、未知协议和 TLS 扩展字段保真', () {
    const raw =
        '  {"future":{"payload":[null,2,1]},"outbounds":[{"type":"future","tag":"x","tls":{"enabled":true,"future_tls":true}}]}\n';
    final payload = ShareUriParser.parsePayload(raw);
    expect(payload.rawSingBoxJson, raw);
    expect(payload.nodes.single.outboundConfig['tls']['future_tls'], true);
    expect(_plan(raw).candidate.source, raw);
    expect(
      ConfigDocument.parse(raw).overlay({
        'log': {'level': 'warn'},
      }).root['future'],
      jsonDecode(raw)['future'],
    );
  });
  test('合并递归保留对象，删除键，按顺序整体替换数组且不修改来源', () {
    final doc = ConfigDocument.parse(
      '{"route":{"final":"d","rules":[1,2,3],"old":true}}',
    );
    final merged = doc.overlay({
      'route': {
        'rules': [3, 1, 3, 2],
        'old': null,
        'custom': true,
      },
    });
    expect(merged.root['route'], {
      'final': 'd',
      'rules': [3, 1, 3, 2],
      'custom': true,
    });
    expect(doc.root, jsonDecode(doc.source));
    expect(doc.changesTo(merged.root), [
      '替换数组  route.rules  (3 → 4)',
      '删除  route.old',
      '新增  route.custom',
    ]);
    expect(() => ConfigDocument.parse('[]'), throwsFormatException);
  });
  test('引用校验包含 endpoint、DNS、规则集和路由，允许没有模板标签的原生配置', () {
    expect(
      ConfigDocument.parse(
        '{"endpoints":[{"tag":"edge"}],"route":{"final":"edge"}}',
      ).issues(),
      isEmpty,
    );
    final doc = ConfigDocument.parse(
      '{"dns":{"final":"missing"},"route":{"rules":[{"rule_set":["missing"],"outbound":"direct"}]}}',
    );
    expect(doc.issues(), hasLength(3));
    expect(doc.validate, throwsFormatException);
  });
  test('方案未知字段与覆盖经存储、编辑和重新生成仍保留', () async {
    final temp = await Directory.systemTemp.createTemp('meridian-recipe-');
    addTearDown(() => temp.delete(recursive: true));
    final storage = StorageService(overrideBaseDir: temp.path);
    final recipe = ConfigGeneratorRecipe.fromJson({
      ...ConfigGeneratorCatalog.ruleLite.toJson(),
      'new_metadata': {'revision': 9},
      'overrides': {
        'log': {'level': 'debug'},
        'ntp': {'enabled': false},
        'future': [2, 1],
      },
    });
    await storage.saveGeneratorRecipes([recipe]);
    final saved = (await storage.loadGeneratorRecipes()).first.copyWith(
      mixedPort: 8123,
    );
    expect(saved.toJson()['new_metadata'], {'revision': 9});
    final result = ConfigSynthesizer.generateFromRecipe(
      recipe: saved,
      profiles: const [],
      settings: const AppSettings(),
    );
    expect(result.configMap['future'], [2, 1]);
    expect(result.configMap['log'], {'level': 'debug', 'timestamp': true});
    expect(result.configMap['ntp']['enabled'], false);
  });
  test('读取失败保留原始文件，阻止后续保存覆盖无法理解的版本', () async {
    final temp = await Directory.systemTemp.createTemp('meridian-recipe-');
    addTearDown(() => temp.delete(recursive: true));
    final storage = StorageService(overrideBaseDir: temp.path);
    const raw = '{"future_recipes":[{"id":"custom"}]}';
    final file = await File(
      '${temp.path}/generator_recipes.json',
    ).writeAsString(raw);
    final recipes = await storage.loadGeneratorRecipes();
    expect(recipes, isNotEmpty);
    await storage.saveGeneratorRecipes(recipes);
    expect(storage.lastWriteError, isNotNull);
    expect(await file.readAsString(), raw);
  });
  test('修改策略组保留已有默认成员与扩展属性', () {
    final doc = ConfigDocument.parse(
      '{"outbounds":[{"tag":"g","type":"selector","outbounds":["a","b"],"default":"b","future":3}]}',
    );
    final root = updateStrategyGroup(
      doc.root,
      0,
      tag: 'g',
      type: 'selector',
      members: ['a', 'b', 'c'],
    );
    expect(root['outbounds'][0]['default'], 'b');
    expect(root['outbounds'][0]['future'], 3);
  });
  test('旧版地址、DNS、缓存键迁移保留未知字段并保持幂等', () {
    final plan = _plan('''{
    "inbounds":[{"type":"tun","inet4_address":"10.0.0.1/30","inet6_address":["fd00::1/126"]}],
    "dns":{"independent_cache":true,"servers":[{"address":"https://1.1.1.1:8443/query","extra":17}]},
    "experimental":{"cache_file":{"store_rdrc":true}},
    "future_section":[2,1]
   }''');
    expect(plan.applicable, isTrue);
    final root = plan.candidate.root;
    expect(root['inbounds'][0]['address'], ['10.0.0.1/30', 'fd00::1/126']);
    expect(root['dns']['servers'][0], {
      'type': 'https',
      'server': '1.1.1.1',
      'server_port': 8443,
      'path': '/query',
      'extra': 17,
    });
    expect(root['experimental']['cache_file'], {'store_dns': true});
    expect(root['future_section'], [2, 1]);
    expect(_plan(plan.candidate.source).changes, isEmpty);
  });
  test('混合格式、歧义引用、未知内核阻止自动迁移', () {
    for (final raw in [
      '{"inbounds":[{"type":"tun","inet4_address":"old","address":["new"]}]}',
      '{"dns":{"servers":[{"type":"local","address":"local"}]}}',
      '{"experimental":{"cache_file":{"store_rdrc":true,"store_dns":false}}}',
      _legacy.replaceFirst('"final":"direct"', '"final":"deny"'),
    ]) {
      expect(_plan(raw).conflicts, isNotEmpty);
      expect(_plan(raw).applicable, isFalse);
    }
    final unsupported = ConfigCompatibility.preview(_legacy, target: '1.15.0');
    expect(unsupported.applicable, isFalse);
    expect(unsupported.candidate.source, _legacy);
  });
  test('失败、并发编辑、成功回退均保护原文', () async {
    final store = TemplateConfigStore()..loadDocument(_legacy);
    addTearDown(store.dispose);
    final plan = _plan(_legacy);
    await expectLater(
      store.migrate(plan, (_, _) async => throw StateError('拒绝')),
      throwsStateError,
    );
    expect(store.text, _legacy);
    expect(store.canUndo, isFalse);
    await expectLater(
      store.migrate(plan, (_, _) async {
        store.controller.text = '{}';
      }),
      throwsStateError,
    );
    expect(store.text, '{}');
    store.controller.text = _legacy;
    await store.migrate(plan, (source, version) async {
      expect(version, '1.14.6');
    });
    expect(store.text, plan.candidate.source);
    expect(store.manual, isTrue);
    store.undoReplacement();
    expect(store.text, _legacy);
    expect(store.canUndo, isFalse);
  });
  test('真实内核通过旧配置迁移后的 check 和 start', () async {
    final engine = FfiSingBoxEngine();
    expect(await engine.isAvailable(), isTrue);
    final version = await engine.getCoreVersion();
    expect(
      ConfigCompatibility.normalize(version),
      ConfigCompatibility.bundledVersion,
    );
    final plan = ConfigCompatibility.preview(_legacy, target: version);
    expect(plan.applicable, isTrue);
    expect(plan.candidate.root['route']['rules'][0]['action'], 'reject');
    expect(plan.candidate.root['route']['rules'][1]['outbound'], 'direct');
    final tmp = await Directory.systemTemp.createTemp('meridian-migration-');
    final cwd = Directory.current;
    try {
      await engine.checkConfig(plan.candidate.source, workDir: tmp.path);
      await engine.start(plan.candidate.source, workDir: tmp.path);
      expect((await engine.getStatus()).running, isTrue);
    } finally {
      await engine.stop();
      Directory.current = cwd;
      await tmp.delete(recursive: true);
    }
  });
}
