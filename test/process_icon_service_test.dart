import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meridian/core/models/telemetry_snapshot.dart';
import 'package:meridian/core/platform/process_icon_service.dart';
import 'package:meridian/ui/screens/connections/connection_badges.dart';
import 'package:meridian/ui/screens/connections/connection_models.dart';
import 'package:meridian/ui/theme/meridian_theme.dart';

Uint8List _solidPng({int size = 4}) {
  final rgba = Uint8List(size * size * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 0xE0;
    rgba[i + 1] = 0x20;
    rgba[i + 2] = 0x40;
    rgba[i + 3] = 0xFF;
  }
  return encodeRgbaToPng(rgba, size, size);
}

String _ascii(Uint8List bytes, int start, int length) =>
    String.fromCharCodes(bytes.sublist(start, start + length));

Widget _host(Widget child) => MaterialApp(
  theme: MeridianTheme.build(dark: false),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  final service = ProcessIconService.instance;

  setUp(service.resetForTest);
  tearDown(service.resetForTest);

  group('encodeRgbaToPng', () {
    test('emits PNG signature, IHDR and IEND', () {
      final png = _solidPng(size: 3);
      expect(png.sublist(0, 8), <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      ]);
      // 第一个块：长度 13 + "IHDR"。
      final data = ByteData.sublistView(png);
      expect(data.getUint32(8), 13);
      expect(_ascii(png, 12, 4), 'IHDR');
      expect(data.getUint32(16), 3); // width
      expect(data.getUint32(20), 3); // height
      expect(png[24], 8); // bit depth
      expect(png[25], 6); // RGBA
      // 末尾是空的 IEND 块（长度 0 + "IEND" + CRC）。
      expect(_ascii(png, png.length - 8, 4), 'IEND');
      expect(data.getUint32(png.length - 12), 0);
      expect(
        png.sublist(png.length - 4),
        <int>[0xAE, 0x42, 0x60, 0x82], // IEND 的固定 CRC
      );
    });

    test('rejects mismatched buffer length', () {
      expect(
        () => encodeRgbaToPng(Uint8List(3), 1, 1),
        throwsArgumentError,
      );
    });

    testWidgets('output decodes with the Flutter image codec', (tester) async {
      final png = _solidPng(size: 5);
      final image = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(png);
        final frame = await codec.getNextFrame();
        return frame.image;
      });
      expect(image, isNotNull);
      expect(image!.width, 5);
      expect(image.height, 5);
    });
  });

  group('ProcessIconService cache', () {
    test('concurrent loads share one extraction and getCached hits', () async {
      var calls = 0;
      final gate = Completer<Uint8List?>();
      final png = _solidPng();
      service.debugSetExtractor((path, name) {
        calls++;
        return gate.future;
      });

      final a = service.load(processPath: r'C:\Apps\Foo.exe', processName: 'Foo.exe');
      final b = service.load(processPath: r'C:\Apps\Foo.exe', processName: 'Foo.exe');
      expect(service.getCached(processPath: r'C:\Apps\Foo.exe'), isNull);

      gate.complete(png);
      expect(await a, png);
      expect(await b, png);
      expect(calls, 1);
      expect(service.getCached(processPath: r'C:\Apps\Foo.exe'), png);

      // 缓存命中不再提取。
      expect(await service.load(processPath: r'C:\Apps\Foo.exe'), png);
      expect(calls, 1);
    });

    test('name-only key is case-insensitive and failures are cached', () async {
      var calls = 0;
      service.debugSetExtractor((path, name) async {
        calls++;
        return null;
      });
      expect(await service.load(processPath: '', processName: 'Chrome'), isNull);
      expect(await service.load(processPath: '', processName: 'chrome'), isNull);
      expect(calls, 1);
      expect(service.hasResult(processPath: '', processName: 'CHROME'), isTrue);
    });

    test('empty path and name never extract', () async {
      var calls = 0;
      service.debugSetExtractor((path, name) async {
        calls++;
        return _solidPng();
      });
      expect(await service.load(processPath: ' ', processName: ''), isNull);
      expect(calls, 0);
    });

    test('extractor errors resolve to null', () async {
      service.debugSetExtractor((path, name) async => throw StateError('boom'));
      expect(await service.load(processPath: '/bin/x'), isNull);
    });

    test('cache is bounded to maxEntries', () async {
      service.debugSetExtractor((path, name) async => _solidPng(size: 1));
      for (var i = 0; i < ProcessIconService.maxEntries + 20; i++) {
        await service.load(processPath: '/app/$i');
      }
      expect(service.debugCacheSize, ProcessIconService.maxEntries);
      // 最早的条目已被淘汰，最新的仍在。
      expect(service.getCached(processPath: '/app/0'), isNull);
      expect(
        service.getCached(
          processPath: '/app/${ProcessIconService.maxEntries + 19}',
        ),
        isNotNull,
      );
    });
  });

  group('processPath propagation', () {
    test('fromClashJson reads processPath and process fallback', () {
      final a = ActiveConnection.fromClashJson({
        'id': '1',
        'metadata': {
          'processPath': r'C:\Program Files\App\app.exe',
          'host': 'a.com',
          'destinationPort': '443',
        },
      });
      expect(a.processPath, r'C:\Program Files\App\app.exe');
      expect(a.processName, 'app.exe');

      final b = ActiveConnection.fromClashJson({
        'id': '2',
        'metadata': {'process': '/usr/bin/curl'},
      });
      expect(b.processPath, '/usr/bin/curl');
      expect(b.processName, 'curl');

      final c = ActiveConnection.fromClashJson({
        'id': '3',
        'metadata': {'process': 'chrome.exe'},
      });
      expect(c.processPath, '');
      expect(c.processName, 'chrome.exe');

      expect(a.copyWith(uploadSpeed: 9).processPath, a.processPath);
    });

    test('buildConnectionFacets propagates first non-empty processPath', () {
      ActiveConnection conn(String id, String path) => ActiveConnection(
        id: id,
        network: 'TCP',
        type: 'HTTP',
        destination: 'a.com:443',
        rule: 'Match',
        chains: const ['proxy'],
        uploadBytes: 0,
        downloadBytes: 0,
        startTime: DateTime(2026),
        processName: 'app.exe',
        processPath: path,
      );
      final entries = [
        ConnSortEntry.fromView(ConnView(conn('1', ''))),
        ConnSortEntry.fromView(ConnView(conn('2', r'C:\x\app.exe'))),
        ConnSortEntry.fromView(ConnView(conn('3', r'C:\y\app.exe'))),
      ];
      expect(entries[1].processPath, r'C:\x\app.exe');
      final facets = buildConnectionFacets(entries, ConnectionFacetMode.client);
      final app = facets.firstWhere((f) => f.key == 'app.exe');
      expect(app.count, 3);
      expect(app.processPath, r'C:\x\app.exe');
    });
  });

  group('ConnectionProcessBadge', () {
    testWidgets('renders Image when extractor returns PNG bytes', (
      tester,
    ) async {
      final png = _solidPng();
      service.debugSetExtractor((path, name) async => png);

      await tester.pumpWidget(
        _host(
          const ConnectionProcessBadge(
            label: 'Foo.exe',
            processPath: '/apps/Foo.exe',
          ),
        ),
      );
      expect(find.byType(Image), findsNothing);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);

      // 第二次构建同步命中缓存：首帧就是 Image，无回退闪烁。
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        _host(
          const ConnectionProcessBadge(
            label: 'Foo.exe',
            processPath: '/apps/Foo.exe',
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('falls back to monogram when extractor returns null', (
      tester,
    ) async {
      service.debugSetExtractor((path, name) async => null);

      await tester.pumpWidget(
        _host(
          const ConnectionProcessBadge(
            label: 'Foo.exe',
            processPath: '/apps/Foo.exe',
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      expect(find.text('F'), findsOneWidget);
    });

    testWidgets('host badge never loads a process icon', (tester) async {
      var calls = 0;
      service.debugSetExtractor((path, name) async {
        calls++;
        return _solidPng();
      });
      await tester.pumpWidget(
        _host(
          const ConnectionProcessBadge(
            label: 'example.com',
            processPath: '/apps/Foo.exe',
            isHost: true,
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      expect(calls, 0);
    });
  });

  group('Windows Win32 FFI', () {
    test('struct sizes match the x64 Win32 layouts', () {
      expect(debugWin32StructSizes(), <String, int>{
        'SHFILEINFOW': 696,
        'ICONINFO': 32,
        'BITMAP': 32,
        'BITMAPINFOHEADER': 40,
        'PROCESSENTRY32W': 568,
      });
    }, skip: !Platform.isWindows);

    test('extracts a real icon from explorer.exe', () async {
      final png = await extractProcessIconNative(
        r'C:\Windows\explorer.exe',
        'explorer.exe',
      );
      expect(png, isNotNull);
      expect(png!.length, greaterThan(100));
      expect(png.sublist(0, 8), <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
      ]);
      expect(_ascii(png, png.length - 8, 4), 'IEND');

      // 解压 IDAT，确认图标不是全透明/全黑的空白图。
      final view = ByteData.sublistView(png);
      final width = view.getUint32(16);
      final height = view.getUint32(20);
      final idatLength = view.getUint32(33);
      expect(_ascii(png, 37, 4), 'IDAT');
      final raw = ZLibCodec().decode(png.sublist(41, 41 + idatLength));
      expect(raw.length, height * (width * 4 + 1));
      var visible = 0;
      var colored = 0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final o = y * (width * 4 + 1) + 1 + x * 4;
          if (raw[o + 3] != 0) visible++;
          if (raw[o + 3] != 0 && (raw[o] | raw[o + 1] | raw[o + 2]) != 0) {
            colored++;
          }
        }
      }
      expect(visible, greaterThan(width * height ~/ 10));
      expect(colored, greaterThan(0));
    }, skip: !Platform.isWindows);

    test('resolves a running process by name', () async {
      final png = await extractProcessIconNative('', 'explorer');
      expect(png, isNotNull);
      expect(png!.length, greaterThan(100));
    }, skip: !Platform.isWindows);

    test('returns null for a missing file with unknown name', () async {
      final png = await extractProcessIconNative(
        r'C:\definitely\missing\nope.exe',
        '',
      );
      expect(png, isNull);
    }, skip: !Platform.isWindows);
  });
}
