import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/strategy_group_editor.dart';
import 'package:meridian/core/config/strategy_group_resolver.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/models/strategy_group_config.dart';

void main() {
  test('候选与落盘成员按首次出现的顺序去重，不改写草稿', () {
    final editor = StrategyGroupEditor(
      nodeTags: const [' hk ', 'jp', 'hk', ''],
      groupTags: const ['GLOBAL', 'old', 'auto', 'jp'],
      customGroups: const [],
    );
    expect(
      editor.availableMembers(StrategyGroupType.selector, excludeTag: 'old'),
      ['hk', 'jp', 'auto', 'direct'],
    );
    expect(editor.availableMembers(StrategyGroupType.urltest), ['hk', 'jp']);
    const draft = CustomStrategyGroup(
      id: 'g',
      tag: ' speed ',
      type: StrategyGroupType.urltest,
      members: [' jp', 'hk', 'jp ', ' '],
      defaultMember: 'hk',
      interruptExistConnections: true,
    );
    expect(editor.validate(draft), isEmpty);
    final saved = editor.upsert(draft).single;
    expect(saved.tag, 'speed');
    expect(saved.members, ['jp', 'hk']);
    expect(saved.defaultMember, isEmpty);
    expect(saved.interruptExistConnections, isFalse);
    expect(draft.members, hasLength(4));
  });

  test('两个分支共享下游组时只拦截回到当前草稿的环', () {
    StrategyGroupEditor editorWith(String target) => StrategyGroupEditor(
      nodeTags: const ['node'],
      groupTags: const ['left', 'right', 'shared', 'entry'],
      customGroups: [
        const CustomStrategyGroup(id: '1', tag: 'left', members: ['shared']),
        const CustomStrategyGroup(id: '2', tag: 'right', members: ['shared']),
        CustomStrategyGroup(id: '3', tag: 'shared', members: [target]),
        const CustomStrategyGroup(id: '4', tag: 'entry', members: ['node']),
      ],
    );
    const draft = CustomStrategyGroup(
      id: '4',
      tag: 'entry',
      members: ['left', 'right'],
    );
    expect(editorWith('node').validate(draft, editingId: '4'), isEmpty);
    expect(editorWith('entry').validate(draft, editingId: '4'), [
      '策略组之间存在循环引用',
    ]);
  });

  test('离线缓存覆盖组选择、显式失效与配置解析失败回退', () {
    final resolver = StrategyGroupResolver();
    final profile = ProfileEntry(
      id: 'p',
      name: 'p',
      kind: ProfileKind.localConfig,
      updatedAt: DateTime(2026),
      nodes: const [
        ProxyNode(tag: 'a', protocol: 'ss'),
        ProxyNode(tag: 'b', protocol: 'ss'),
      ],
    );
    var calls = 0;
    var malformed = false;
    List<ProxyGroup> resolve(ProfileEntry current) => resolver.resolve(
      runtimeGroups: const [],
      profile: current,
      customGroups: const [],
      synthesize: (_) {
        calls++;
        if (malformed) throw const FormatException();
        return '{"outbounds":[{"type":"selector","tag":"choose","outbounds":["a","b"]}]}';
      },
    );
    expect(resolve(profile).single.now, 'a');
    expect(resolve(profile).single.now, 'a');
    expect(calls, 1);
    final selected = profile.copyWith(
      selectedOutboundsByGroup: {'choose': 'b'},
    );
    expect(resolve(selected).single.now, 'b');
    expect(calls, 2);
    malformed = true;
    resolver.invalidate();
    expect(resolve(selected).map((group) => group.name), ['proxy', 'auto']);
    expect(calls, 3);
  });

  test('运行时仅有 GLOBAL 时仍可选择，有其他组时隐藏 GLOBAL', () {
    final resolver = StrategyGroupResolver();
    const global = ProxyGroup(
      name: 'GLOBAL',
      type: 'Selector',
      now: 'a',
      all: ['a'],
    );
    List<ProxyGroup> resolve(List<ProxyGroup> groups) => resolver.resolve(
      runtimeGroups: groups,
      profile: null,
      customGroups: const [],
      synthesize: (_) => fail('在线时不应重新合成配置'),
    );
    expect(resolve([global]).single.name, 'GLOBAL');
    expect(
      resolve([global, global.copyWith(name: 'proxy')]).single.name,
      'proxy',
    );
  });
}
