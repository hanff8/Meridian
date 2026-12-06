import 'dart:convert';
import 'dart:math';

/// Clash API 控制面凭据的生成与判定。
///
/// 控制面只监听回环地址，但仍需要 secret：同机任何进程（含浏览器里被
/// 诱导访问 `127.0.0.1:<port>` 的页面）都能连上，没有 secret 就等于把
/// 「切换出站 / 读连接 / 关连接」开放给整机。
///
/// 历史上默认值是写死的常量 `merdian-local-token`，所有安装共享同一个
/// 凭据，等同于没有凭据。现在每次启动轮换，旧常量与空值一律视为「需要
/// 重新生成」。
class ClashApiSecret {
  ClashApiSecret._();

  /// 旧版本写死的默认凭据；出现即视为未设置。
  static const String legacyDefault = 'merdian-local-token';

  /// 旧版本写死的默认凭据（改名过渡期的另一种拼写），同样视为未设置。
  static const String legacyDefaultRenamed = 'meridian-local-token';

  static const int _byteLength = 32;

  static final Random _random = Random.secure();

  /// 生成一个新的随机凭据（URL-safe base64，无填充）。
  static String generate() {
    final bytes = List<int>.generate(_byteLength, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  /// 凭据是否需要重新生成：空值、纯空白或任一旧常量。
  static bool needsRotation(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return true;
    return trimmed == legacyDefault || trimmed == legacyDefaultRenamed;
  }

  /// 当前凭据是否可用（存在且不是旧常量）。
  static bool isUsable(String? value) => !needsRotation(value);
}
