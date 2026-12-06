import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/dns_query_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_test_$name');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir.path;
}

AppController _controller(String name) {
  return AppController(
    storage: StorageService(overrideBaseDir: _tmpDir(name)),
  );
}

Widget _wrap(AppController controller, {bool dark = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MeridianTheme.build(dark: dark),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => DnsQueryScreen(controller: controller),
      ),
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  testWidgets('DNS 查询页在 360x800 下渲染且不溢出', (tester) async {
    final controller = _controller('dns_query_narrow');
    _setSize(tester, const Size(360, 800));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    expect(find.byType(DnsQueryScreen), findsOneWidget);
    expect(find.text('DNS 查询'), findsOneWidget);
    expect(find.text('手动解析'), findsOneWidget);
    expect(find.text('隧道尚未启动'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DNS 查询页在桌面宽度下渲染且不溢出', (tester) async {
    final controller = _controller('dns_query_desktop');
    _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(_wrap(controller, dark: true));
    await tester.pump();

    expect(find.byType(DnsQueryScreen), findsOneWidget);
    expect(find.text('手动解析'), findsOneWidget);
    expect(find.text('清空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未连接时打开手动解析弹窗不抛异常', (tester) async {
    final controller = _controller('dns_query_manual');
    _setSize(tester, const Size(800, 900));
    await tester.pumpWidget(_wrap(controller));
    await tester.pump();

    await tester.tap(find.text('手动解析'));
    await tester.pumpAndSettle();

    expect(find.text('手动 DNS 解析'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
