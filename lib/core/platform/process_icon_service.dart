import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// 提取进程图标的函数签名：返回 PNG 字节，失败返回 `null`。
typedef ProcessIconExtractor =
    Future<Uint8List?> Function(String processPath, String processName);

/// 原生进程图标服务（单例）。
///
/// - 有界缓存（[maxEntries]，按最近使用淘汰），失败结果也会被缓存，避免对同一进程反复提取；
/// - 对同一缓存键的并发请求只触发一次提取；
/// - Windows 使用 Win32 FFI（在后台 isolate 中执行，不会阻塞 UI 线程），
///   macOS 通过 `sips` 转换 `.icns`，其他平台返回 `null`（界面回退到矢量/首字母徽章）。
class ProcessIconService {
  ProcessIconService._();

  static final ProcessIconService instance = ProcessIconService._();

  static const int maxEntries = 256;
  static const int _maxConcurrentExtractions = 2;

  final Map<String, Uint8List?> _cache = <String, Uint8List?>{};
  final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _active = 0;
  int _generation = 0;
  ProcessIconExtractor? _extractorOverride;

  /// 归一化缓存键。路径优先（Windows 下大小写不敏感），否则退回进程名。
  /// 路径与进程名都为空时返回空串，表示无法提取。
  static String cacheKey({required String processPath, String processName = ''}) {
    final path = processPath.trim();
    if (path.isNotEmpty) {
      return Platform.isWindows ? path.toLowerCase() : path;
    }
    final name = processName.trim();
    if (name.isEmpty) return '';
    return 'name:${name.toLowerCase()}';
  }

  /// 同步读取缓存：命中返回 PNG 字节；未命中或已缓存为失败时返回 `null`。
  Uint8List? getCached({required String processPath, String processName = ''}) {
    final key = cacheKey(processPath: processPath, processName: processName);
    if (key.isEmpty || !_cache.containsKey(key)) return null;
    return _touch(key);
  }

  /// 缓存中是否已有该键的结论（含「提取失败」）。
  bool hasResult({required String processPath, String processName = ''}) {
    final key = cacheKey(processPath: processPath, processName: processName);
    return key.isNotEmpty && _cache.containsKey(key);
  }

  /// 异步加载图标；同一缓存键的并发调用共享同一次提取。
  Future<Uint8List?> load({
    required String processPath,
    String processName = '',
  }) {
    final key = cacheKey(processPath: processPath, processName: processName);
    if (key.isEmpty) return Future<Uint8List?>.value(null);
    if (_cache.containsKey(key)) {
      return Future<Uint8List?>.value(_touch(key));
    }
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _extract(key, processPath.trim(), processName.trim());
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _extract(String key, String path, String name) async {
    final generation = _generation;
    Uint8List? result;
    await _acquire();
    try {
      final extractor = _extractorOverride ?? _defaultExtractor;
      result = await extractor(path, name);
    } catch (_) {
      result = null;
    } finally {
      _release();
    }
    if (generation == _generation) {
      _inFlight.remove(key);
      _put(key, result);
    }
    return result;
  }

  Uint8List? _touch(String key) {
    final value = _cache.remove(key);
    _cache[key] = value;
    return value;
  }

  void _put(String key, Uint8List? value) {
    _cache.remove(key);
    _cache[key] = value;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<void> _acquire() async {
    if (_active < _maxConcurrentExtractions) {
      _active++;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    } else if (_active > 0) {
      _active--;
    }
  }

  @visibleForTesting
  int get debugCacheSize => _cache.length;

  @visibleForTesting
  void debugSetExtractor(ProcessIconExtractor? fn) {
    _extractorOverride = fn;
  }

  @visibleForTesting
  void resetForTest() {
    _generation++;
    _cache.clear();
    _inFlight.clear();
    _waiters.clear();
    _active = 0;
    _extractorOverride = null;
  }
}

Future<Uint8List?> _defaultExtractor(String processPath, String processName) {
  // `flutter test` 下不触碰真实系统图标，保证测试与截图基准的确定性。
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return Future<Uint8List?>.value(null);
  }
  return extractProcessIconNative(processPath, processName);
}

/// 真实的平台提取入口（不受测试环境开关影响）。
Future<Uint8List?> extractProcessIconNative(
  String processPath,
  String processName,
) async {
  try {
    if (Platform.isWindows) {
      return await Isolate.run<Uint8List?>(
        () => extractWindowsIconSync(processPath, processName),
      );
    }
    if (Platform.isMacOS) {
      return await _extractMacIcon(processPath);
    }
  } catch (_) {
    // 任何平台错误都回退到矢量徽章。
  }
  return null;
}

// ---------------------------------------------------------------------------
// PNG 编码（纯 Dart）
// ---------------------------------------------------------------------------

final Uint32List _crcTable = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    table[n] = c;
  }
  return table;
}();

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

void _writeChunk(BytesBuilder out, String type, List<int> data) {
  final length = ByteData(4)..setUint32(0, data.length);
  final typeBytes = type.codeUnits;
  out.add(length.buffer.asUint8List());
  out.add(typeBytes);
  out.add(data);
  final crc = ByteData(4)
    ..setUint32(0, _crc32(<int>[...typeBytes, ...data]));
  out.add(crc.buffer.asUint8List());
}

/// 把 8 位 RGBA（非预乘）像素编码为 PNG（color type 6）。
Uint8List encodeRgbaToPng(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.length != width * height * 4) {
    throw ArgumentError(
      'RGBA buffer length ${rgba.length} does not match ${width}x$height',
    );
  }
  final stride = width * 4;
  final raw = Uint8List(height * (stride + 1));
  for (var y = 0; y < height; y++) {
    final rowStart = y * (stride + 1);
    raw[rowStart] = 0; // filter: None
    raw.setRange(rowStart + 1, rowStart + 1 + stride, rgba, y * stride);
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 6) // color type: RGBA
    ..setUint8(10, 0) // compression
    ..setUint8(11, 0) // filter
    ..setUint8(12, 0); // interlace

  final out = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  _writeChunk(out, 'IHDR', ihdr.buffer.asUint8List());
  _writeChunk(out, 'IDAT', ZLibCodec().encode(raw));
  _writeChunk(out, 'IEND', const <int>[]);
  return out.toBytes();
}

// ---------------------------------------------------------------------------
// macOS（尽力而为）：.app 包内 .icns → 64x64 PNG
// ---------------------------------------------------------------------------

Future<Uint8List?> _extractMacIcon(String processPath) async {
  final marker = processPath.indexOf('.app/');
  if (marker < 0) return null;
  final appPath = processPath.substring(0, marker + 4);
  final resources = Directory('$appPath/Contents/Resources');
  if (!resources.existsSync()) return null;

  File? icns;
  try {
    final result = await Process.run('plutil', <String>[
      '-extract',
      'CFBundleIconFile',
      'raw',
      '-o',
      '-',
      '$appPath/Contents/Info.plist',
    ]);
    if (result.exitCode == 0) {
      var name = '${result.stdout}'.trim();
      if (name.isNotEmpty) {
        if (!name.toLowerCase().endsWith('.icns')) name = '$name.icns';
        final candidate = File('${resources.path}/$name');
        if (candidate.existsSync()) icns = candidate;
      }
    }
  } catch (_) {
    // 忽略：回退到扫描 Resources。
  }
  if (icns == null) {
    for (final entity in resources.listSync(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.icns')) {
        icns = entity;
        break;
      }
    }
  }
  if (icns == null) return null;

  final tempDir = await Directory.systemTemp.createTemp('meridian_icon_');
  final out = File('${tempDir.path}/icon.png');
  try {
    final result = await Process.run('sips', <String>[
      '-s',
      'format',
      'png',
      '-z',
      '64',
      '64',
      icns.path,
      '--out',
      out.path,
    ]);
    if (result.exitCode != 0 || !out.existsSync()) return null;
    final bytes = await out.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } finally {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  }
}

// ---------------------------------------------------------------------------
// Windows：Win32 FFI
// ---------------------------------------------------------------------------

const int _shgfiIcon = 0x100;
const int _shgfiLargeIcon = 0x0;
const int _th32csSnapProcess = 0x2;
const int _processQueryLimitedInformation = 0x1000;
const int _invalidHandleValue = -1;
const int _dibRgbColors = 0;

/// SHFILEINFOW（x64 共 696 字节）。
final class _ShFileInfoW extends Struct {
  @IntPtr()
  external int hIcon;
  @Int32()
  external int iIcon;
  @Uint32()
  external int dwAttributes;
  @Array(260)
  external Array<Uint16> szDisplayName;
  @Array(80)
  external Array<Uint16> szTypeName;
}

/// ICONINFO（x64 共 32 字节，`xHotspot` 之后有 4 字节对齐填充）。
final class _IconInfo extends Struct {
  @Int32()
  external int fIcon;
  @Uint32()
  external int xHotspot;
  @Uint32()
  external int yHotspot;
  @IntPtr()
  external int hbmMask;
  @IntPtr()
  external int hbmColor;
}

/// BITMAP（x64 共 32 字节，`bmBitsPixel` 之后有 4 字节对齐填充）。
final class _Bitmap extends Struct {
  @Int32()
  external int bmType;
  @Int32()
  external int bmWidth;
  @Int32()
  external int bmHeight;
  @Int32()
  external int bmWidthBytes;
  @Uint16()
  external int bmPlanes;
  @Uint16()
  external int bmBitsPixel;
  external Pointer<Void> bmBits;
}

/// BITMAPINFOHEADER（40 字节）。
final class _BitmapInfoHeader extends Struct {
  @Uint32()
  external int biSize;
  @Int32()
  external int biWidth;
  @Int32()
  external int biHeight;
  @Uint16()
  external int biPlanes;
  @Uint16()
  external int biBitCount;
  @Uint32()
  external int biCompression;
  @Uint32()
  external int biSizeImage;
  @Int32()
  external int biXPelsPerMeter;
  @Int32()
  external int biYPelsPerMeter;
  @Uint32()
  external int biClrUsed;
  @Uint32()
  external int biClrImportant;
}

/// PROCESSENTRY32W（x64 共 568 字节：`th32ProcessID` 后 4 字节填充使
/// `th32DefaultHeapID` 8 字节对齐，`szExeFile` 位于偏移 44，末尾补齐到 8 字节倍数）。
final class _ProcessEntry32W extends Struct {
  @Uint32()
  external int dwSize;
  @Uint32()
  external int cntUsage;
  @Uint32()
  external int th32ProcessID;
  @IntPtr()
  external int th32DefaultHeapID;
  @Uint32()
  external int th32ModuleID;
  @Uint32()
  external int cntThreads;
  @Uint32()
  external int th32ParentProcessID;
  @Int32()
  external int pcPriClassBase;
  @Uint32()
  external int dwFlags;
  @Array(260)
  external Array<Uint16> szExeFile;
}

/// 返回各 Win32 结构体在当前 ABI 下的实际大小（x64 期望值：
/// SHFILEINFOW=696、ICONINFO=32、BITMAP=32、BITMAPINFOHEADER=40、PROCESSENTRY32W=568）。
@visibleForTesting
Map<String, int> debugWin32StructSizes() => <String, int>{
  'SHFILEINFOW': sizeOf<_ShFileInfoW>(),
  'ICONINFO': sizeOf<_IconInfo>(),
  'BITMAP': sizeOf<_Bitmap>(),
  'BITMAPINFOHEADER': sizeOf<_BitmapInfoHeader>(),
  'PROCESSENTRY32W': sizeOf<_ProcessEntry32W>(),
};

typedef _SHGetFileInfoWN =
    IntPtr Function(
      Pointer<Utf16>,
      Uint32,
      Pointer<_ShFileInfoW>,
      Uint32,
      Uint32,
    );
typedef _SHGetFileInfoWD =
    int Function(Pointer<Utf16>, int, Pointer<_ShFileInfoW>, int, int);

typedef _ExtractIconExWN =
    Uint32 Function(
      Pointer<Utf16>,
      Int32,
      Pointer<IntPtr>,
      Pointer<IntPtr>,
      Uint32,
    );
typedef _ExtractIconExWD =
    int Function(Pointer<Utf16>, int, Pointer<IntPtr>, Pointer<IntPtr>, int);

typedef _HandleToIntN = Int32 Function(IntPtr);
typedef _HandleToIntD = int Function(int);

typedef _GetIconInfoN = Int32 Function(IntPtr, Pointer<_IconInfo>);
typedef _GetIconInfoD = int Function(int, Pointer<_IconInfo>);

typedef _GetDCN = IntPtr Function(IntPtr);
typedef _GetDCD = int Function(int);

typedef _ReleaseDCN = Int32 Function(IntPtr, IntPtr);
typedef _ReleaseDCD = int Function(int, int);

typedef _GetObjectWN = Int32 Function(IntPtr, Int32, Pointer<Void>);
typedef _GetObjectWD = int Function(int, int, Pointer<Void>);

typedef _GetDIBitsN =
    Int32 Function(
      IntPtr,
      IntPtr,
      Uint32,
      Uint32,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
    );
typedef _GetDIBitsD =
    int Function(int, int, int, int, Pointer<Void>, Pointer<Void>, int);

typedef _CreateSnapshotN = IntPtr Function(Uint32, Uint32);
typedef _CreateSnapshotD = int Function(int, int);

typedef _Process32N = Int32 Function(IntPtr, Pointer<_ProcessEntry32W>);
typedef _Process32D = int Function(int, Pointer<_ProcessEntry32W>);

typedef _OpenProcessN = IntPtr Function(Uint32, Int32, Uint32);
typedef _OpenProcessD = int Function(int, int, int);

typedef _QueryImageNameN =
    Int32 Function(IntPtr, Uint32, Pointer<Uint16>, Pointer<Uint32>);
typedef _QueryImageNameD =
    int Function(int, int, Pointer<Uint16>, Pointer<Uint32>);

class _Win32 {
  _Win32() {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final shell32 = DynamicLibrary.open('shell32.dll');
    final user32 = DynamicLibrary.open('user32.dll');
    final gdi32 = DynamicLibrary.open('gdi32.dll');

    createSnapshot = kernel32
        .lookupFunction<_CreateSnapshotN, _CreateSnapshotD>(
          'CreateToolhelp32Snapshot',
        );
    process32First = kernel32.lookupFunction<_Process32N, _Process32D>(
      'Process32FirstW',
    );
    process32Next = kernel32.lookupFunction<_Process32N, _Process32D>(
      'Process32NextW',
    );
    openProcess = kernel32.lookupFunction<_OpenProcessN, _OpenProcessD>(
      'OpenProcess',
    );
    queryImageName = kernel32
        .lookupFunction<_QueryImageNameN, _QueryImageNameD>(
          'QueryFullProcessImageNameW',
        );
    closeHandle = kernel32.lookupFunction<_HandleToIntN, _HandleToIntD>(
      'CloseHandle',
    );

    shGetFileInfo = shell32.lookupFunction<_SHGetFileInfoWN, _SHGetFileInfoWD>(
      'SHGetFileInfoW',
    );
    extractIconEx = shell32.lookupFunction<_ExtractIconExWN, _ExtractIconExWD>(
      'ExtractIconExW',
    );

    destroyIcon = user32.lookupFunction<_HandleToIntN, _HandleToIntD>(
      'DestroyIcon',
    );
    getIconInfo = user32.lookupFunction<_GetIconInfoN, _GetIconInfoD>(
      'GetIconInfo',
    );
    getDC = user32.lookupFunction<_GetDCN, _GetDCD>('GetDC');
    releaseDC = user32.lookupFunction<_ReleaseDCN, _ReleaseDCD>('ReleaseDC');

    getObject = gdi32.lookupFunction<_GetObjectWN, _GetObjectWD>('GetObjectW');
    getDIBits = gdi32.lookupFunction<_GetDIBitsN, _GetDIBitsD>('GetDIBits');
    deleteObject = gdi32.lookupFunction<_HandleToIntN, _HandleToIntD>(
      'DeleteObject',
    );
  }

  late final _CreateSnapshotD createSnapshot;
  late final _Process32D process32First;
  late final _Process32D process32Next;
  late final _OpenProcessD openProcess;
  late final _QueryImageNameD queryImageName;
  late final _HandleToIntD closeHandle;
  late final _SHGetFileInfoWD shGetFileInfo;
  late final _ExtractIconExWD extractIconEx;
  late final _HandleToIntD destroyIcon;
  late final _GetIconInfoD getIconInfo;
  late final _GetDCD getDC;
  late final _ReleaseDCD releaseDC;
  late final _GetObjectWD getObject;
  late final _GetDIBitsD getDIBits;
  late final _HandleToIntD deleteObject;
}

/// 同步提取 Windows 进程图标并编码为 PNG。会做磁盘与 GDI I/O，
/// 因此必须在后台 isolate 中调用（见 [extractProcessIconNative]）。
@visibleForTesting
Uint8List? extractWindowsIconSync(String processPath, String processName) {
  if (!Platform.isWindows) return null;
  final api = _Win32();

  var path = processPath.trim();
  if (path.isEmpty || !File(path).existsSync()) {
    final resolved = processName.trim().isEmpty
        ? null
        : _resolveWindowsProcessPath(api, processName.trim());
    if (resolved == null) return null;
    path = resolved;
  }

  final pathPtr = path.toNativeUtf16();
  final shfi = calloc<_ShFileInfoW>();
  var hIcon = 0;
  try {
    final result = api.shGetFileInfo(
      pathPtr,
      0,
      shfi,
      sizeOf<_ShFileInfoW>(),
      _shgfiIcon | _shgfiLargeIcon,
    );
    if (result != 0) hIcon = shfi.ref.hIcon;

    if (hIcon == 0) {
      final large = calloc<IntPtr>();
      final small = calloc<IntPtr>();
      try {
        final count = api.extractIconEx(pathPtr, 0, large, small, 1);
        if (count > 0) {
          hIcon = large.value;
          if (hIcon == 0) {
            hIcon = small.value;
          } else if (small.value != 0) {
            api.destroyIcon(small.value);
          }
        }
      } finally {
        calloc.free(large);
        calloc.free(small);
      }
    }
    if (hIcon == 0) return null;

    try {
      return _iconToPng(api, hIcon);
    } finally {
      api.destroyIcon(hIcon);
    }
  } finally {
    calloc.free(pathPtr);
    calloc.free(shfi);
  }
}

String _stripExe(String value) {
  final lower = value.toLowerCase();
  return lower.endsWith('.exe') ? lower.substring(0, lower.length - 4) : lower;
}

/// 在正在运行的进程中按名称查找可执行文件完整路径。
String? _resolveWindowsProcessPath(_Win32 api, String processName) {
  final lastSep = processName.lastIndexOf(RegExp(r'[\\/]'));
  final wanted = _stripExe(
    lastSep >= 0 ? processName.substring(lastSep + 1) : processName,
  );
  if (wanted.isEmpty) return null;

  final snapshot = api.createSnapshot(_th32csSnapProcess, 0);
  if (snapshot == _invalidHandleValue || snapshot == 0) return null;

  final entry = calloc<_ProcessEntry32W>();
  final nameBuffer = calloc<Uint16>(1024);
  final sizePtr = calloc<Uint32>();
  try {
    entry.ref.dwSize = sizeOf<_ProcessEntry32W>();
    var ok = api.process32First(snapshot, entry) != 0;
    while (ok) {
      final units = <int>[];
      for (var i = 0; i < 260; i++) {
        final unit = entry.ref.szExeFile[i];
        if (unit == 0) break;
        units.add(unit);
      }
      if (_stripExe(String.fromCharCodes(units)) == wanted) {
        final handle = api.openProcess(
          _processQueryLimitedInformation,
          0,
          entry.ref.th32ProcessID,
        );
        if (handle != 0) {
          try {
            sizePtr.value = 1024;
            if (api.queryImageName(handle, 0, nameBuffer, sizePtr) != 0) {
              final length = sizePtr.value;
              final found = String.fromCharCodes(
                nameBuffer.asTypedList(length),
              );
              if (found.isNotEmpty && File(found).existsSync()) return found;
            }
          } finally {
            api.closeHandle(handle);
          }
        }
      }
      ok = api.process32Next(snapshot, entry) != 0;
    }
    return null;
  } finally {
    api.closeHandle(snapshot);
    calloc.free(entry);
    calloc.free(nameBuffer);
    calloc.free(sizePtr);
  }
}

/// 读取位图为自上而下的 32 位 BGRA 缓冲区。
Uint8List? _readBgra(_Win32 api, int hdc, int hbm, int width, int height) {
  final bmi = calloc<Uint8>(sizeOf<_BitmapInfoHeader>() + 1024);
  final byteCount = width * height * 4;
  final bits = calloc<Uint8>(byteCount);
  try {
    bmi.cast<_BitmapInfoHeader>().ref
      ..biSize = sizeOf<_BitmapInfoHeader>()
      ..biWidth = width
      ..biHeight = -height // 负值：自上而下
      ..biPlanes = 1
      ..biBitCount = 32
      ..biCompression = 0; // BI_RGB
    final lines = api.getDIBits(
      hdc,
      hbm,
      0,
      height,
      bits.cast<Void>(),
      bmi.cast<Void>(),
      _dibRgbColors,
    );
    if (lines == 0) return null;
    return Uint8List.fromList(bits.asTypedList(byteCount));
  } finally {
    calloc.free(bmi);
    calloc.free(bits);
  }
}

Uint8List? _iconToPng(_Win32 api, int hIcon) {
  final info = calloc<_IconInfo>();
  final bmp = calloc<_Bitmap>();
  var hdc = 0;
  var hbmColor = 0;
  var hbmMask = 0;
  try {
    if (api.getIconInfo(hIcon, info) == 0) return null;
    hbmColor = info.ref.hbmColor;
    hbmMask = info.ref.hbmMask;

    final dimsSource = hbmColor != 0 ? hbmColor : hbmMask;
    if (dimsSource == 0) return null;
    if (api.getObject(dimsSource, sizeOf<_Bitmap>(), bmp.cast<Void>()) == 0) {
      return null;
    }
    final width = bmp.ref.bmWidth;
    var height = bmp.ref.bmHeight;
    if (width <= 0 || height <= 0 || width > 512 || height > 1024) return null;

    hdc = api.getDC(0);
    if (hdc == 0) return null;

    final Uint8List rgba;
    if (hbmColor != 0) {
      final bgra = _readBgra(api, hdc, hbmColor, width, height);
      if (bgra == null) return null;
      var hasAlpha = false;
      for (var i = 3; i < bgra.length; i += 4) {
        if (bgra[i] != 0) {
          hasAlpha = true;
          break;
        }
      }
      if (!hasAlpha) {
        // 旧式无 alpha 图标：用 AND 掩码（bit 0 = 不透明）决定透明度。
        final mask = hbmMask != 0
            ? _readBgra(api, hdc, hbmMask, width, height)
            : null;
        for (var i = 0; i < bgra.length; i += 4) {
          final opaque = mask != null
              ? (mask[i] | mask[i + 1] | mask[i + 2]) == 0
              : (bgra[i] | bgra[i + 1] | bgra[i + 2]) != 0;
          bgra[i + 3] = opaque ? 0xFF : 0x00;
        }
      }
      rgba = _bgraToRgba(bgra);
    } else {
      // 单色图标：位图高度是 2 倍，上半为 AND 掩码，下半为 XOR 位图。
      height = height ~/ 2;
      if (height <= 0) return null;
      final full = _readBgra(api, hdc, hbmMask, width, height * 2);
      if (full == null) return null;
      final out = Uint8List(width * height * 4);
      for (var p = 0; p < width * height; p++) {
        final andBit = full[p * 4] != 0;
        final xorBit = full[(width * height + p) * 4] != 0;
        final o = p * 4;
        if (andBit && !xorBit) {
          out[o + 3] = 0; // 透明
        } else {
          final v = xorBit ? 0xFF : 0x00;
          out[o] = v;
          out[o + 1] = v;
          out[o + 2] = v;
          out[o + 3] = 0xFF;
        }
      }
      rgba = out;
    }
    return encodeRgbaToPng(rgba, width, height);
  } finally {
    if (hdc != 0) api.releaseDC(0, hdc);
    if (hbmColor != 0) api.deleteObject(hbmColor);
    if (hbmMask != 0) api.deleteObject(hbmMask);
    calloc.free(info);
    calloc.free(bmp);
  }
}

Uint8List _bgraToRgba(Uint8List bgra) {
  final out = Uint8List(bgra.length);
  for (var i = 0; i < bgra.length; i += 4) {
    out[i] = bgra[i + 2];
    out[i + 1] = bgra[i + 1];
    out[i + 2] = bgra[i];
    out[i + 3] = bgra[i + 3];
  }
  return out;
}
