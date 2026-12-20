import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meridian/core/config/node_grouper.dart';
import 'package:meridian/ui/widgets/region_flag_badge.dart';

void main() {
  group('resolveRegionCodeForGroup', () {
    test('resolves all 17 regionCatalog groupTags and legacy region-* tags', () {
      for (final region in regionCatalog) {
        expect(resolveRegionCodeForGroup(region.groupTag), region.id);
        expect(resolveRegionCodeForGroup('region-${region.id}'), region.id);
        expect(resolveRegionCodeForGroup(region.label), region.id);
      }
    });

    test('resolves flag emoji pairs and extra legacy codes', () {
      expect(resolveRegionCodeForGroup('🇲🇾 马来西亚'), 'my');
      expect(resolveRegionCodeForGroup('region-th'), 'th');
      expect(resolveRegionCodeForGroup('🇨🇭 瑞士节点'), 'ch');
      expect(resolveRegionCodeForGroup('日本专线'), 'jp');
      expect(resolveRegionCodeForGroup('Singapore'), 'sg');
      expect(resolveRegionCodeForGroup('UK'), 'gb');
    });

    test('returns null for non-region groups and node-like tags', () {
      expect(resolveRegionCodeForGroup('connect'), isNull);
      expect(resolveRegionCodeForGroup('proxy'), isNull);
      expect(resolveRegionCodeForGroup('auto'), isNull);
      expect(resolveRegionCodeForGroup('final'), isNull);
      expect(resolveRegionCodeForGroup('direct'), isNull);
      expect(resolveRegionCodeForGroup('app-ai'), isNull);
      expect(resolveRegionCodeForGroup('app-in'), isNull);
      expect(resolveRegionCodeForGroup('Emby'), isNull);
      expect(resolveRegionCodeForGroup('香港 IEPL 01'), isNull);
    });
  });

  group('resolveRegionCodeForTag & stripLeadingFlagEmoji', () {
    test('resolves node tags with keywords or emoji flags', () {
      expect(resolveRegionCodeForTag('香港 IEPL 01'), 'hk');
      expect(resolveRegionCodeForTag('IEPL 🇯🇵 Tokyo 02'), 'jp');
      expect(resolveRegionCodeForTag('TH-Bangkok-01'), 'th');
      expect(resolveRegionCodeForTag('app-game'), isNull);
    });

    test('strips leading flag emoji cleanly', () {
      expect(stripLeadingFlagEmoji('🇭🇰 香港'), '香港');
      expect(stripLeadingFlagEmoji('🇯🇵  Japan 01'), 'Japan 01');
      expect(stripLeadingFlagEmoji('connect'), 'connect');
    });
  });

  testWidgets('RegionFlagBadge renders all 17 catalog flags, extras, and fallback', (
    tester,
  ) async {
    const extraCodes = <String>[
      'my', 'th', 'vn', 'id', 'ph', 'ch', 'se', 'it', 'es', 'ua', 'pl',
      'fi', 'no', 'ie', 'br', 'ae', 'at', 'be', 'dk', 'pt', 'nz', 'ar',
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in regionCatalog)
                  RegionFlagBadge(
                    key: ValueKey('flag-${r.id}'),
                    regionCode: r.id,
                    size: 38,
                    borderRadius: 10,
                  ),
                for (final code in extraCodes)
                  RegionFlagBadge(
                    key: ValueKey('flag-$code'),
                    regionCode: code,
                    size: 24,
                    borderRadius: 6,
                  ),
                const RegionFlagBadge(
                  key: ValueKey('flag-xx'),
                  regionCode: 'xx',
                  size: 38,
                  borderRadius: 10,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final r in regionCatalog) {
      expect(find.byKey(ValueKey('flag-${r.id}')), findsOneWidget);
    }
    for (final code in extraCodes) {
      expect(find.byKey(ValueKey('flag-$code')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('flag-xx')), findsOneWidget);
    expect(find.text('XX'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
