// End-to-end smoke test: Dart FFI -> embedded sing-box v1.14.6 -> Clash API.
// Run with: dart run tool/ffi_smoke.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:meridian/core/clash_api/clash_api_client.dart';
import 'package:meridian/core/config/config_synthesizer.dart';
import 'package:meridian/core/engine/ffi_engine.dart';
import 'package:meridian/core/models/app_settings.dart';
import 'package:meridian/core/models/profile_entry.dart';

Future<void> main() async {
  final library = Platform.isMacOS
      ? 'native/macos/libboxcore.dylib'
      : Platform.isLinux
          ? 'native/linux/libboxcore.so'
          : 'native/windows/boxcore.dll';
  if (!File(library).existsSync()) {
    stderr.writeln('Missing core library: $library');
    exitCode = 2;
    return;
  }

  final workDir = Directory('${Directory.current.path}/build/ffi-smoke')
    ..createSync(recursive: true);
  final settings = AppSettings(
    mixedPort: 17890,
    clashApiPort: 19191,
    allowLan: false,
    tunEnabled: false,
  );
  final profile = ProfileEntry(
    id: 'ffi-smoke',
    name: 'ffi-smoke',
    kind: ProfileKind.builtIn,
    updatedAt: DateTime.now(),
  );
  final config = ConfigSynthesizer.synthesize(
    profile: profile,
    settings: settings,
  );
  File('${workDir.path}/config.json').writeAsStringSync(config);

  final engine = FfiSingBoxEngine(customLibraryPath: library);
  final clash = ClashApiClient(
    address: settings.clashApiAddress,
    secret: settings.clashApiSecret,
  );

  try {
    print('core version: ${await engine.getCoreVersion()}');
    await engine.checkConfig(config, workDir: workDir.path);
    print('config check: OK');
    await engine.start(config, workDir: workDir.path);
    print('engine start: OK');

    final status = await engine.getStatus();
    print('status: ${status.running}, version=${status.coreVersion}');

    var ping = false;
    for (var i = 0; i < 20 && !ping; i++) {
      ping = await clash.ping();
      if (!ping) await Future.delayed(const Duration(milliseconds: 200));
    }
    print('clash api ping: $ping');
    if (!ping) throw StateError('Clash API did not come up');

    print('clash version: ${await clash.fetchVersion()}');
    final proxies = await clash.fetchProxies();
    print('clash groups: ${proxies.groups.map((g) => g.name).join(', ')}');

    final logs = await engine.drainEngineLogs();
    print('core logs captured: ${logs.length}');
  } finally {
    await engine.stop();
    await clash.closeStreams();
    print('engine stopped');
  }
}
