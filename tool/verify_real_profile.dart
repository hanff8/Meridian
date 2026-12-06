// Verifies that real profiles loaded from profiles.json synthesize into a
// config the bundled sing-box core accepts.
// Run with: dart run tool/verify_real_profile.dart
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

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

  final base = '${Platform.environment['HOME']}/Library/Application Support/dev.meridian.singbox';
  final profilesFile = File('$base/profiles.json');
  if (!profilesFile.existsSync()) {
    stderr.writeln('No profiles.json at ${profilesFile.path}');
    exitCode = 2;
    return;
  }
  final raw = jsonDecode(profilesFile.readAsStringSync()) as List;
  final workDir = Directory('${Directory.current.path}/build/verify-real')
    ..createSync(recursive: true);
  final settings = AppSettings(
    mixedPort: 17891,
    clashApiPort: 19192,
    allowLan: false,
    tunEnabled: true,
  );
  final engine = FfiSingBoxEngine(customLibraryPath: library);
  print('core version: ${await engine.getCoreVersion()}');

  var failures = 0;
  for (var i = 0; i < raw.length; i++) {
    final profile = ProfileEntry.fromJson(Map<String, dynamic>.from(raw[i] as Map));
    final config = ConfigSynthesizer.synthesize(profile: profile, settings: settings);
    File('${workDir.path}/profile_$i.json').writeAsStringSync(config);
    try {
      await engine.checkConfig(config, workDir: workDir.path);
      print('[OK]   profile $i "${profile.name}" (${profile.nodes.length} nodes)');
    } catch (e) {
      failures++;
      print('[FAIL] profile $i "${profile.name}": $e');
    }
  }
  print(failures == 0 ? 'ALL PROFILES OK' : '$failures PROFILE(S) FAILED');
  exitCode = failures == 0 ? 0 : 1;
}
