import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../models/app_settings.dart';

import '../models/telemetry_snapshot.dart';
import '../util/log_level.dart';
import 'sing_box_engine.dart';

typedef _BoxZeroArgNative = ffi.Pointer<Utf8> Function();
typedef _BoxZeroArgDart = ffi.Pointer<Utf8> Function();

typedef _BoxOneStrNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _BoxOneStrDart = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);

typedef _BoxTwoStrNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);
typedef _BoxTwoStrDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
);

typedef _BoxReadLogsNative = ffi.Pointer<Utf8> Function(ffi.Int64);
typedef _BoxReadLogsDart = ffi.Pointer<Utf8> Function(int);

typedef _BoxFreeNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _BoxFreeDart = void Function(ffi.Pointer<Utf8>);

class _FfiBindings {
  _FfiBindings(String libraryPath)
      : _lib = ffi.DynamicLibrary.open(libraryPath) {
    version = _lib.lookupFunction<_BoxZeroArgNative, _BoxZeroArgDart>(
      'BoxVersion',
    );
    checkConfig = _lib.lookupFunction<_BoxOneStrNative, _BoxOneStrDart>(
      'BoxCheckConfig',
    );
    start = _lib.lookupFunction<_BoxTwoStrNative, _BoxTwoStrDart>('BoxStart');
    reload = _lib.lookupFunction<_BoxTwoStrNative, _BoxTwoStrDart>('BoxReload');
    stop = _lib.lookupFunction<_BoxZeroArgNative, _BoxZeroArgDart>('BoxStop');
    status = _lib.lookupFunction<_BoxZeroArgNative, _BoxZeroArgDart>(
      'BoxStatus',
    );
    readLogs = _lib.lookupFunction<_BoxReadLogsNative, _BoxReadLogsDart>(
      'BoxReadLogs',
    );
    freeString = _lib.lookupFunction<_BoxFreeNative, _BoxFreeDart>(
      'BoxFreeString',
    );
  }

  final ffi.DynamicLibrary _lib;
  late final _BoxZeroArgDart version;
  late final _BoxOneStrDart checkConfig;
  late final _BoxTwoStrDart start;
  late final _BoxTwoStrDart reload;
  late final _BoxZeroArgDart stop;
  late final _BoxZeroArgDart status;
  late final _BoxReadLogsDart readLogs;
  late final _BoxFreeDart freeString;

  String consumePtr(ffi.Pointer<Utf8> ptr) {
    if (ptr == ffi.nullptr) return '{}';
    try {
      return ptr.toDartString();
    } finally {
      freeString(ptr);
    }
  }
}

class FfiSingBoxEngine implements SingBoxEngine {
  FfiSingBoxEngine({this.customLibraryPath = ''});

  String customLibraryPath;
  int _lastLogSeq = 0;
  // Resolve once at construction: the Go core calls chdir(workDir) on start,
  // so later relative lookups would otherwise miss the embedded library.
  String? _resolvedLibraryPath;

  String? _engineLibraryPath() =>
      _resolvedLibraryPath ??= resolveLibraryPath(customPath: customLibraryPath);

  @override
  String get driverId => 'ffi';

  @override
  String get driverLabel => '内嵌 Go 核心 (libbox FFI)';

  /// 测试用：置为 true 时所有探测都返回 null。
  ///
  /// 「内嵌动态库已检测 / 未找到」这类状态行会出现在 golden 里，而探测结果
  /// 取决于开发机上有没有 `native/windows/boxcore.dll`。不钉死就会「本地有库
  /// 就红、CI 没库就绿」。golden 用例把它设成 true（代表「未找到」），
  /// tearDown 复位。不要在产品代码里碰它。
  static bool debugSimulateMissingLibrary = false;

  static String? resolveLibraryPath({String customPath = ''}) {
    if (debugSimulateMissingLibrary) return null;
    if (customPath.trim().isNotEmpty) {
      final custom = File(customPath.trim());
      if (custom.existsSync()) return custom.resolveSymbolicLinksSync();
    }

    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final cwd = Directory.current.path;

    final candidates = <String>[
      if (Platform.isMacOS) ...[
        '$exeDir/../Frameworks/libboxcore.dylib',
        '$exeDir/../Resources/libboxcore.dylib',
        '$cwd/native/macos/libboxcore.dylib',
      ],
      if (Platform.isLinux) ...[
        '$exeDir/lib/libboxcore.so',
        '$exeDir/libboxcore.so',
        '$cwd/native/linux/libboxcore.so',
      ],
      if (Platform.isWindows) ...[
        '$exeDir\\boxcore.dll',
        '$cwd\\native\\windows\\boxcore.dll',
      ],
    ];

    for (final path in candidates) {
      final file = File(path);
      if (file.existsSync()) {
        return file.resolveSymbolicLinksSync();
      }
    }
    return null;
  }

  String _requireLibraryPath() {
    final resolved = _engineLibraryPath();
    if (resolved == null) {
      throw Exception(
        '未找到内嵌核心动态库 (libboxcore)，请运行 ./scripts/build_core.sh 或切换为外部进程模式',
      );
    }
    return resolved;
  }

  @override
  Future<bool> isAvailable() async {
    // 移动端没有桌面动态库，一律走 MethodChannel 引擎。
    if (AppSettings.isMobileHost) return false;
    return _engineLibraryPath() != null;
  }

  @override
  Future<String> getCoreVersion() async {
    final libPath = _engineLibraryPath();
    if (libPath == null) return '';
    return Isolate.run(() {
      final b = _FfiBindings(libPath);
      final raw = b.consumePtr(b.version());
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (map['version'] as String?) ?? (map['message'] as String?) ?? '';
    });
  }

  @override
  Future<void> checkConfig(String configJson, {required String workDir}) async {
    final libPath = _requireLibraryPath();
    final response = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      final cfgPtr = configJson.toNativeUtf8();
      try {
        return b.consumePtr(b.checkConfig(cfgPtr));
      } finally {
        calloc.free(cfgPtr);
      }
    });
    _ensureOk(response, '配置校验失败');
  }

  @override
  Future<void> start(String configJson, {required String workDir}) async {
    final libPath = _requireLibraryPath();
    final response = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      final cfgPtr = configJson.toNativeUtf8();
      final dirPtr = workDir.toNativeUtf8();
      try {
        return b.consumePtr(b.start(cfgPtr, dirPtr));
      } finally {
        calloc.free(cfgPtr);
        calloc.free(dirPtr);
      }
    });
    _ensureOk(response, '启动 sing-box 核心失败');
  }

  @override
  Future<void> reload(String configJson, {required String workDir}) async {
    final libPath = _requireLibraryPath();
    final response = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      final cfgPtr = configJson.toNativeUtf8();
      final dirPtr = workDir.toNativeUtf8();
      try {
        return b.consumePtr(b.reload(cfgPtr, dirPtr));
      } finally {
        calloc.free(cfgPtr);
        calloc.free(dirPtr);
      }
    });
    _ensureOk(response, '重载 sing-box 核心失败');
  }

  @override
  Future<void> stop() async {
    final libPath = _engineLibraryPath();
    if (libPath == null) return;
    final response = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      return b.consumePtr(b.stop());
    });
    _ensureOk(response, '停止 sing-box 核心失败');
  }

  @override
  Future<EngineRuntimeStatus> getStatus() async {
    final libPath = _engineLibraryPath();
    if (libPath == null) {
      return EngineRuntimeStatus(
        running: false,
        driverName: driverLabel,
      );
    }
    final raw = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      return b.consumePtr(b.status());
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final startedAtMs = (map['startedAt'] as num?)?.toInt() ?? 0;
    final lastError = (map['lastError'] as String?) ?? '';
    return EngineRuntimeStatus(
      running: (map['running'] as bool?) ?? false,
      driverName: driverLabel,
      coreVersion: (map['version'] as String?) ?? '',
      startedAt: startedAtMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(startedAtMs)
          : null,
      memoryBytes: (map['memoryBytes'] as num?)?.toInt() ?? 0,
      lastError: lastError.isEmpty ? null : lastError,
    );
  }

  @override
  Future<List<CoreLogEntry>> drainEngineLogs() async {
    final libPath = _engineLibraryPath();
    if (libPath == null) return const [];
    final since = _lastLogSeq;
    final raw = await Isolate.run(() {
      final b = _FfiBindings(libPath);
      return b.consumePtr(b.readLogs(since));
    });
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final nextSeq = (map['nextSeq'] as num?)?.toInt() ?? _lastLogSeq;
    if (nextSeq > _lastLogSeq) {
      _lastLogSeq = nextSeq;
    }
    final logsRaw = (map['logs'] as List?) ?? const [];
    return logsRaw.whereType<Map>().map((item) {
      final seq = (item['seq'] as num?)?.toInt() ?? 0;
      final ts = (item['timestamp'] as num?)?.toInt() ?? 0;
      return CoreLogEntry(
        sequence: seq,
        timestamp: ts > 0
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : DateTime.now(),
        level: normalizeLogLevel(item['level'] as String?),
        message: (item['message'] as String?) ?? '',
        source: 'libbox-ffi',
      );
    }).toList();
  }

  void _ensureOk(String responseJson, String prefix) {
    final decoded = jsonDecode(responseJson);
    if (decoded is Map && decoded['ok'] == true) return;
    final err = decoded is Map ? (decoded['error'] ?? responseJson) : responseJson;
    throw Exception('$prefix: $err');
  }
}
