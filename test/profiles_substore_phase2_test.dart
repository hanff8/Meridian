import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';
import 'package:meridian/core/models/proxy_node.dart';
import 'package:meridian/core/parser/subscription_fetcher.dart';
import 'package:meridian/core/storage/storage_service.dart';
import 'package:meridian/state/app_controller.dart';
import 'package:meridian/ui/screens/profiles_screen.dart';
import 'package:meridian/ui/screens/substore_screen.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';
import 'package:meridian/ui/widgets/json_code_viewer.dart';

/// Phase 2.3（订阅与配置）+ 2.9（Sub-Store）验收测试。
///
/// 覆盖：
///   1. Subscription-Userinfo 头解析（小数 / 科学计数法 / 空格）与配额派生值；
///   2. 导入 / 刷新持久化配额，卡片展示进度条、剩余流量与到期高亮；
///   3. 自动更新策略持久化与启动静默刷新（离线失败不打扰）；
///   4. 原始订阅配置 / 运行时最终生效配置双态切换；
///   5. 剪贴板自动识别与移动端扫码引导；
///   6. WebView2 Runtime 缺失降级卡片；
///   7. Sub-Store -> Meridian 订阅一键导入并刷新配置计数。

const _quotaHeader =
    'upload=1000; download=2000; total=10000; expire=1790000000';

const _nodeLink =
    'vless://b831381d-6324-4d53-ad4f-8cda48b30811@vl.example.com:443?security=tls#VL-1';

String _tmpDir(String name) {
  final dir = Directory('${Directory.systemTemp.path}/merdian_phase2_$name');
  if (dir.existsSync()) {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
  dir.createSync(recursive: true);
  return dir.path;
}

Future<AppController> _makeController(
  String name, {
  required List<ProfileEntry> profiles,
  http.Client? httpClient,
}) async {
  final dir = _tmpDir(name);
  final storage = StorageService(overrideBaseDir: dir);
  await storage.saveSettings(
    const AppSettings(
      enginePreference: EngineDriverPreference.externalProcess,
    ),
  );
  await storage.saveProfiles(profiles);
  await storage.saveActiveProfileId(profiles.first.id);
  final controller = AppController(
    storage: StorageService(overrideBaseDir: dir),
    subscriptionFetcher: httpClient == null
        ? null
        : SubscriptionFetcher(httpClient: httpClient),
  );
  await controller.initialize();
  addTearDown(() {
    controller.dispose();
    try {
      Directory(dir).deleteSync(recursive: true);
    } catch (_) {}
  });
  return controller;
}

/// widget 测试里初始化控制器必须走真实异步：
/// `testWidgets` 的 fake-async 会卡住真实文件 IO / 引擎探测。
Future<AppController> _makeControllerForWidget(
  WidgetTester tester,
  String name, {
  required List<ProfileEntry> profiles,
  http.Client? httpClient,
}) async {
  final controller = await tester.runAsync(
    () => _makeController(name, profiles: profiles, httpClient: httpClient),
  );
  return controller!;
}

ProfileEntry _nodeProfile({
  String id = 'local-1',
  String name = '本地配置',
  ProfileKind kind = ProfileKind.localConfig,
  String subscriptionUrl = '',
  SubscriptionQuota? quota,
  DateTime? updatedAt,
  bool autoUpdateEnabled = false,
  int autoUpdateHours = 24,
  bool updateOnStartup = false,
  String? rawSingBoxJson,
}) {
  return ProfileEntry(
    id: id,
    name: name,
    kind: kind,
    updatedAt: updatedAt ?? DateTime.now(),
    subscriptionUrl: subscriptionUrl,
    nodes: const [
      ProxyNode(
        tag: 'VL-1',
        protocol: 'vless',
        server: 'vl.example.com',
        serverPort: 443,
      ),
    ],
    rawSingBoxJson: rawSingBoxJson,
    quota: quota,
    autoUpdateEnabled: autoUpdateEnabled,
    autoUpdateHours: autoUpdateHours,
    updateOnStartup: updateOnStartup,
  );
}

ProfileEntry _subscriptionProfile({
  String id = 'sub-1',
  String name = '测试订阅',
  SubscriptionQuota? quota,
  DateTime? updatedAt,
  bool autoUpdateEnabled = false,
  int autoUpdateHours = 24,
  bool updateOnStartup = false,
}) {
  return _nodeProfile(
    id: id,
    name: name,
    kind: ProfileKind.subscription,
    subscriptionUrl: 'https://sub.example.test/list',
    quota: quota,
    updatedAt: updatedAt,
    autoUpdateEnabled: autoUpdateEnabled,
    autoUpdateHours: autoUpdateHours,
    updateOnStartup: updateOnStartup,
  );
}

SubscriptionQuota _quota({
  required int used,
  required int total,
  Duration? expiresIn,
}) {
  return SubscriptionQuota(
    uploadBytes: 0,
    downloadBytes: used,
    totalBytes: total,
    expireEpochSec: expiresIn == null
        ? null
        : DateTime.now().add(expiresIn).millisecondsSinceEpoch ~/ 1000,
  );
}

Widget _app(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeridianTheme.build(dark: false),
      home: Scaffold(body: child),
    );

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _mockClipboard(WidgetTester tester, String text) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': text};
      }
      return null;
    },
  );
  addTearDown(() {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
}

void main() {
  tearDown(() => AppSettings.debugPlatformOverride = null);

  group('Subscription-Userinfo 解析与配额派生值', () {
    test('容忍小数、科学计数法与多余空格', () {
      final quota = SubscriptionQuota.parseHeader(
        ' upload = 1.5e3 ; download = "2048" ; total = 4,096 ; '
        'expire = 1790000000 ',
      );
      expect(quota, isNotNull);
      expect(quota!.uploadBytes, 1500);
      expect(quota.downloadBytes, 2048);
      expect(quota.totalBytes, 4096);
      expect(quota.expireEpochSec, 1790000000);
      expect(quota.usedBytes, 3548);
      expect(quota.remainingBytes, 548);
      expect(quota.usageRatio, closeTo(3548 / 4096, 0.0001));
    });

    test('没有 upload/download/total 时返回 null', () {
      expect(SubscriptionQuota.parseHeader(null), isNull);
      expect(SubscriptionQuota.parseHeader('   '), isNull);
      expect(SubscriptionQuota.parseHeader('expire=1790000000'), isNull);
    });

    test('剩余流量、已过期与 7 天内到期判定', () {
      final expired = _quota(
        used: 120,
        total: 100,
        expiresIn: const Duration(days: -1),
      );
      expect(expired.remainingBytes, 0);
      expect(expired.isExpired, isTrue);
      expect(expired.isExpiringSoon, isFalse);

      final soon = _quota(
        used: 50,
        total: 100,
        expiresIn: const Duration(days: 3),
      );
      expect(soon.isExpired, isFalse);
      expect(soon.isExpiringSoon, isTrue);

      final later = _quota(
        used: 50,
        total: 100,
        expiresIn: const Duration(days: 30),
      );
      expect(later.isExpired, isFalse);
      expect(later.isExpiringSoon, isFalse);
    });
  });

  group('插入订阅与刷新持久化配额', () {
    test('importSubscriptionUrl 解析响应头并写入 ProfileEntry.quota', () async {
      final client = MockClient(
        (request) async => http.Response(
          _nodeLink,
          200,
          headers: const {'subscription-userinfo': _quotaHeader},
        ),
      );
      final controller = await _makeController(
        'import_quota',
        profiles: [_nodeProfile()],
        httpClient: client,
      );

      final entry = await controller.importSubscriptionUrl(
        url: 'https://sub.example.test/list',
        customName: '机场 A',
      );

      expect(entry.quota, isNotNull);
      expect(entry.quota!.uploadBytes, 1000);
      expect(entry.quota!.downloadBytes, 2000);
      expect(entry.quota!.totalBytes, 10000);
      expect(entry.quota!.expireEpochSec, 1790000000);
      expect(entry.nodes, isNotEmpty);
      expect(controller.profiles.length, 2);
    });

    test('refreshSubscription 用新响应头覆盖配额', () async {
      final client = MockClient(
        (request) async => http.Response(
          _nodeLink,
          200,
          headers: const {
            'subscription-userinfo':
                'upload=0; download=5000; total=20000; expire=1800000000',
          },
        ),
      );
      final profile = _subscriptionProfile(
        quota: _quota(used: 10, total: 100),
      );
      final controller = await _makeController(
        'refresh_quota',
        profiles: [profile],
        httpClient: client,
      );

      await controller.refreshSubscription(profile.id);

      final refreshed = controller.profiles.single;
      expect(refreshed.quota!.downloadBytes, 5000);
      expect(refreshed.quota!.totalBytes, 20000);
      expect(refreshed.updatedAt.isAfter(profile.updatedAt), isTrue);
    });
  });

  group('自动更新策略', () {
    test('updateProfileAutoUpdate 落盘并只改目标订阅', () async {
      final profile = _subscriptionProfile();
      final controller = await _makeController(
        'auto_update_persist',
        profiles: [profile],
      );

      await controller.updateProfileAutoUpdate(
        profile.id,
        autoUpdateEnabled: true,
        autoUpdateHours: 12,
        updateOnStartup: true,
      );

      final updated = controller.profiles.single;
      expect(updated.autoUpdateEnabled, isTrue);
      expect(updated.autoUpdateHours, 12);
      expect(updated.updateOnStartup, isTrue);

      final stored = await controller.storage.loadSubscriptions();
      expect(stored.single.autoUpdateEnabled, isTrue);
      expect(stored.single.autoUpdateHours, 12);
      expect(stored.single.updateOnStartup, isTrue);
    });

    test('启动时静默刷新到期订阅，离线失败不弹错误横幅', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(
          _nodeLink,
          200,
          headers: const {'subscription-userinfo': _quotaHeader},
        );
      });
      final profile = _subscriptionProfile(
        updatedAt: DateTime.now().subtract(const Duration(days: 2)),
        autoUpdateEnabled: true,
        autoUpdateHours: 24,
      );
      final controller = await _makeController(
        'silent_due',
        profiles: [profile],
        httpClient: client,
      );

      // initialize 末尾的 unawaited 静默刷新会先跑；再显式调用一次确认幂等。
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await controller.refreshDueSubscriptionsSilently();

      expect(calls, greaterThanOrEqualTo(1));
      expect(controller.profiles.single.quota!.totalBytes, 10000);
      expect(controller.errorBanner, isNull);
      expect(controller.infoBanner, isNull);
    });

    test('离线失败被吞掉，保留原配置与配额', () async {
      final client = MockClient(
        (request) async => throw const SocketException('offline'),
      );
      final oldQuota = _quota(used: 10, total: 100);
      final profile = _subscriptionProfile(
        quota: oldQuota,
        updateOnStartup: true,
      );
      final controller = await _makeController(
        'silent_offline',
        profiles: [profile],
        httpClient: client,
      );

      await Future<void>.delayed(const Duration(milliseconds: 80));
      await controller.refreshDueSubscriptionsSilently();

      expect(controller.profiles.single.quota!.totalBytes, 100);
      expect(controller.errorBanner, isNull);
    });
  });

  group('订阅卡片 UI', () {
    testWidgets('展示流量进度条、剩余流量与到期高亮', (tester) async {
      _setSize(tester, const Size(920, 1100));
      final controller = await _makeControllerForWidget(
        tester,
        'card_quota',
        profiles: [
          _subscriptionProfile(
            id: 'soon',
            name: '近期套餐',
            quota: _quota(
              used: 30 * 1024 * 1024 * 1024,
              total: 100 * 1024 * 1024 * 1024,
              expiresIn: const Duration(days: 3),
            ),
          ),
          _subscriptionProfile(
            id: 'expired',
            name: '历史套餐',
            quota: _quota(
              used: 90 * 1024 * 1024 * 1024,
              total: 100 * 1024 * 1024 * 1024,
              expiresIn: const Duration(days: -2),
            ),
          ),
        ],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      expect(find.textContaining('剩余'), findsNWidgets(2));
      expect(find.textContaining('即将到期'), findsOneWidget);
      expect(find.textContaining('已过期'), findsOneWidget);

      final context = tester.element(find.byType(ProfilesScreen));
      final mc = context.mc;
      final soonText = tester.widget<Text>(find.textContaining('即将到期'));
      final expiredText = tester.widget<Text>(find.textContaining('已过期'));
      expect(soonText.style?.color, mc.warning);
      expect(expiredText.style?.color, mc.danger);
    });

    testWidgets('卡片自动更新入口可修改间隔并持久化', (tester) async {
      _setSize(tester, const Size(920, 900));
      final profile = _subscriptionProfile();
      final controller = await _makeControllerForWidget(
        tester,
        'card_auto_update',
        profiles: [profile],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('自动更新 ·'));
      await tester.pumpAndSettle();
      expect(find.text('自动更新 · 测试订阅'), findsOneWidget);

      await tester.tap(find.text('自动更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('12 小时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final updated = controller.profiles.single;
      expect(updated.autoUpdateEnabled, isTrue);
      expect(updated.autoUpdateHours, 12);
    });
  });

  group('原始配置 / 运行时配置切换', () {
    testWidgets('JSON 检视弹窗可在两种视图间切换并复制', (tester) async {
      _setSize(tester, const Size(1000, 1100));
      final raw = jsonEncode({
        'raw-marker': true,
        'outbounds': [
          {'type': 'direct', 'tag': 'direct'},
        ],
      });
      final profile = _nodeProfile(name: '原生 JSON', rawSingBoxJson: raw);
      final controller = await _makeControllerForWidget(
        tester,
        'json_switch',
        profiles: [profile],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('JSON 编辑'));
      await tester.pumpAndSettle();

      expect(find.text('原始订阅配置'), findsOneWidget);
      expect(find.text('运行时最终生效配置'), findsOneWidget);

      // 可编辑配置默认进入编辑模式，先切到折叠预览再断言 JSON 内容。
      await tester.tap(find.text('折叠预览'));
      await tester.pumpAndSettle();

      var viewer = tester.widget<JsonCodeViewer>(
        find.byType(JsonCodeViewer).first,
      );
      expect(viewer.json, contains('raw-marker'));
      expect(viewer.json, isNot(contains('clash_api')));

      await tester.tap(find.text('运行时最终生效配置'));
      await tester.pumpAndSettle();

      viewer = tester.widget<JsonCodeViewer>(
        find.byType(JsonCodeViewer).first,
      );
      expect(viewer.json, contains('clash_api'));
      expect(viewer.json, contains('external_controller'));
      expect(find.textContaining('由当前设置合成'), findsOneWidget);

      await tester.tap(find.text('原始订阅配置'));
      await tester.pumpAndSettle();
      viewer = tester.widget<JsonCodeViewer>(
        find.byType(JsonCodeViewer).first,
      );
      expect(viewer.json, contains('raw-marker'));
    });

    testWidgets('链接型订阅的原始视图退化为节点摘要', (tester) async {
      _setSize(tester, const Size(1000, 1100));
      final profile = _subscriptionProfile(name: '链接订阅');
      final controller = await _makeControllerForWidget(
        tester,
        'json_summary',
        profiles: [profile],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('JSON 编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('折叠预览'));
      await tester.pumpAndSettle();

      final viewer = tester.widget<JsonCodeViewer>(
        find.byType(JsonCodeViewer).first,
      );
      expect(viewer.json, contains('"nodes"'));
      expect(viewer.json, contains('VL-1'));
    });
  });

  group('移动端导入体验', () {
    testWidgets('剪贴板订阅链接一键填充', (tester) async {
      _setSize(tester, const Size(920, 900));
      _mockClipboard(tester, 'https://sub.example.test/clip');
      final controller = await _makeControllerForWidget(
        tester,
        'clipboard_url',
        profiles: [_nodeProfile()],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加远程订阅'));
      await tester.pumpAndSettle();

      expect(find.text('从剪贴板识别并填充'), findsOneWidget);
      await tester.tap(find.text('从剪贴板识别并填充'));
      await tester.pumpAndSettle();

      final urlField = tester
          .widgetList<TextField>(find.byType(TextField))
          .firstWhere((field) => field.decoration?.labelText == '订阅 URL');
      expect(urlField.controller?.text, 'https://sub.example.test/clip');
    });

    testWidgets('剪贴板分享链接跳转到节点导入弹窗', (tester) async {
      _setSize(tester, const Size(920, 900));
      _mockClipboard(tester, _nodeLink);
      final controller = await _makeControllerForWidget(
        tester,
        'clipboard_share',
        profiles: [_nodeProfile()],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加远程订阅'));
      await tester.pumpAndSettle();

      expect(find.text('从剪贴板识别到分享链接 · 一键导入'), findsOneWidget);
      await tester.tap(find.text('从剪贴板识别到分享链接 · 一键导入'));
      await tester.pumpAndSettle();

      expect(find.text('导入节点链接或 sing-box JSON'), findsOneWidget);
      final contentField = tester
          .widgetList<TextField>(find.byType(TextField))
          .firstWhere(
            (field) => (field.decoration?.labelText ?? '').contains('每行一条分享链接'),
          );
      expect(contentField.controller?.text, _nodeLink);
    });

    testWidgets('Android 上显示扫码入口并给出剪贴板引导', (tester) async {
      _setSize(tester, const Size(920, 900));
      AppSettings.debugPlatformOverride = TargetPlatform.android;
      _mockClipboard(tester, '');
      final controller = await _makeControllerForWidget(
        tester,
        'qr_entry',
        profiles: [_nodeProfile()],
      );

      await tester.pumpWidget(_app(ProfilesScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加远程订阅'));
      await tester.pumpAndSettle();
      expect(find.text('扫描二维码导入'), findsOneWidget);

      await tester.tap(find.text('扫描二维码导入'));
      await tester.pumpAndSettle();

      expect(find.textContaining('当前版本不内置相机扫码插件'), findsOneWidget);
      expect(find.textContaining('暂未识别到'), findsOneWidget);
    });
  });

  group('Sub-Store WebView2 降级', () {
    testWidgets('缺失 Runtime 时展示下载指引与系统浏览器入口', (tester) async {
      var opened = false;
      await tester.pumpWidget(
        _app(
          WebView2FallbackCard(
            workspaceUrl: 'http://127.0.0.1:3001/?api=http%3A%2F%2F127.0.0.1%3A3001',
            onOpenInBrowser: () => opened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('WebView2 Runtime'), findsWidgets);
      final urlText = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(urlText.data, webView2DownloadUrl);

      await tester.tap(find.text('使用系统默认浏览器打开工作台'));
      expect(opened, isTrue);
    });

    test('WebView2 缺失错误识别', () {
      expect(
        isWebView2RuntimeMissingError(
          PlatformException(
            code: 'WebView2RuntimeNotFound',
            message: 'WebView2 runtime is not installed',
          ),
        ),
        isTrue,
      );
      expect(
        isWebView2RuntimeMissingError(
          PlatformException(code: 'ERR', message: 'render process crashed'),
        ),
        isFalse,
      );
    });
  });

  group('Sub-Store -> Meridian 订阅联动', () {
    testWidgets('一键导入后配置计数立即刷新', (tester) async {
      _setSize(tester, const Size(1000, 900));
      _mockClipboard(tester, 'https://sub.example.test/substore-output');
      final client = MockClient(
        (request) async => http.Response(
          _nodeLink,
          200,
          headers: const {'subscription-userinfo': _quotaHeader},
        ),
      );
      final controller = await _makeControllerForWidget(
        tester,
        'substore_import',
        profiles: [_nodeProfile()],
        httpClient: client,
      );
      expect(controller.profiles.length, 1);

      await tester.pumpWidget(
        _app(SubStoreScreen(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('导入当前订阅链接到 Meridian'));
      await tester.pumpAndSettle();

      expect(find.text('导入当前订阅链接到 Meridian'), findsOneWidget);
      await tester.tap(find.text('导入到订阅与配置'));
      // 导入会真实落盘；让真实事件循环把文件 IO 跑完再 settle。
      for (var i = 0; i < 20; i++) {
        if (find.text('导入到订阅与配置').evaluate().isEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(controller.profiles.length, 2);
      expect(controller.profiles.last.subscriptionUrl,
          'https://sub.example.test/substore-output');
      expect(find.textContaining('当前共 2 个配置'), findsOneWidget);
    });
  });
}
