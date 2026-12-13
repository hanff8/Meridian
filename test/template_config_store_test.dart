import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/config_generator_recipe.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/state/template_config_store.dart';

ProfileEntry _source(int count) => ProfileEntry(
  id: 'sample',
  name: '示例订阅',
  kind: ProfileKind.subscription,
  updatedAt: DateTime(2026),
  nodes: List.generate(
    count,
    (i) => ProxyNode(
      tag: '节点$i',
      protocol: 'trojan',
      server: 'n$i.example.org',
      serverPort: 443,
      outboundConfig: {
        'tag': '节点$i',
        'type': 'trojan',
        'server': 'n$i.example.org',
        'server_port': 443,
        'password': 'demo',
      },
    ),
  ),
);

GeneratorRequest _request(int count) => GeneratorRequest(
  recipe: ConfigGeneratorCatalog.ruleLite,
  profiles: [_source(count)],
  settings: const AppSettings(),
);

void main() {
  late TemplateConfigStore draft;
  setUp(() => draft = TemplateConfigStore());
  tearDown(() => draft.dispose());

  test('手动修改后，切换方案、订阅变化和格式化不会覆盖草稿', () async {
    await draft.refresh(_request(2));
    expect(draft.nodeCount, 2);
    draft.controller.text = '{"outbounds":[{"type":"direct","tag":"direct"}]}';
    draft.format();
    final edited = draft.text;
    await draft.refresh(_request(3));
    expect(draft.manual, isTrue);
    expect(draft.nodeCount, 0);
    expect(draft.text, edited);
    await draft.refresh(_request(3), force: true);
    expect(draft.manual, isFalse);
    expect(draft.nodeCount, 3);
  });
  test('后台任务不得覆盖后续编辑或清空操作', () async {
    final pending = draft.refresh(_request(60), force: true);
    expect(draft.generating, isTrue);
    draft.controller.text = '{"manual":true}';
    await pending;
    expect(draft.text, '{"manual":true}');
    final next = draft.refresh(_request(61), force: true);
    draft.reset();
    await next;
    expect(draft.hasConfig, isFalse);
    expect(draft.generating, isFalse);
  });
  test('大订阅切换到小订阅时只应用最新结果', () async {
    final pending = draft.refresh(_request(62));
    await draft.refresh(_request(3));
    await pending;
    expect(draft.nodeCount, 3);
    expect(draft.canUse, isTrue);
    await draft.refresh(_request(60), force: true);
    expect(draft.nodeCount, 60);
  });
  test('生成失败保留旧文本但禁止继续使用，恢复后解除限制', () async {
    await draft.refresh(_request(2));
    final previous = draft.text;
    await draft.refresh(
      GeneratorRequest(
        recipe: ConfigGeneratorCatalog.ruleLite,
        profiles: const [],
        settings: const AppSettings(),
      ),
    );
    expect(draft.text, previous);
    expect(draft.error, isNotNull);
    expect(draft.canUse, isFalse);
    await draft.refresh(_request(1));
    expect(draft.canUse, isTrue);
  });
  test('仅保存本地配置不触发临时切换，也不修改 DNS 或路由设置', () async {
    final dir = await Directory.systemTemp.createTemp('meridian-save-');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(overrideBaseDir: dir.path);
    await storage.saveProfiles([_source(1)]);
    await storage.saveActiveProfileId('sample');
    await storage.saveSettings(
      const AppSettings(
        enginePreference: EngineDriverPreference.externalProcess,
      ),
    );
    final controller = AppController(storage: storage);
    addTearDown(controller.dispose);
    await controller.initialize();
    final before = controller.settings.toJson();
    final beforeActiveConfigId = controller.activeKernelConfigId;
    final beforeConfigsCount = controller.kernelConfigs.length;
    final observed = <String>[];
    controller.addListener(() => observed.add(controller.activeKernelConfigId));
    await controller.importLocalContent(
      name: '保存副本',
      content: _request(3).generate().configJson,
      activate: false,
    );
    expect(observed.every((id) => id == beforeActiveConfigId), isTrue);
    expect(controller.settings.toJson(), before);
    final loaded = await storage.loadKernelConfigs();
    expect(loaded.activeConfigId, beforeActiveConfigId);
    expect(loaded.configs, hasLength(beforeConfigsCount + 1));
  });
}
