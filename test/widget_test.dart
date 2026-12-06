import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/shell/meridian_shell.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

void main() {
  testWidgets('Meridian shell renders the instrument console with a cold controller',
      (WidgetTester tester) async {
    final controller = AppController(
      storage: StorageService(overrideBaseDir: '/tmp/merdian-widget-test'),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: MeridianTheme.build(dark: false),
        home: MeridianShell(controller: controller),
      ),
    );
    await tester.pump();

    expect(find.text('Meridian'), findsOneWidget);
    expect(find.text('控制台'), findsOneWidget);
    expect(find.text('未连接'), findsAtLeastNWidgets(1));
    expect(find.text('实时流量'), findsOneWidget);
    expect(find.text('启动代理'), findsOneWidget);
    expect(find.text('系统代理'), findsOneWidget);
    expect(find.text('路由模式'), findsOneWidget);
  });
}
