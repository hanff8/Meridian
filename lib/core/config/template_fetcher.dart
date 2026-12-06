import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 远程模板拉取结果：名称、说明与合成的 sing-box 配置 JSON 文本。
class TemplateFetchResult {
  const TemplateFetchResult({
    required this.name,
    required this.description,
    required this.configJson,
  });

  /// 模板名称（可能为默认值）。
  final String name;

  /// 模板说明（可能为空字符串）。
  final String description;

  /// 可直接保存为订阅模板的 sing-box 配置 JSON 文本。
  final String configJson;
}

/// 网络层错误（连接失败、超时、非 2xx、内容过大等）。
///
/// 与 JSON 解析错误区分：调用方据此给出「网络错误」或「格式错误」提示。
class TemplateFetchException implements Exception {
  TemplateFetchException(this.message, {this.isNetwork = true});

  final String message;

  /// true 表示网络/传输层错误；false 表示内容格式错误。
  final bool isNetwork;

  @override
  String toString() => message;
}

/// 从远程 URL 拉取订阅/模板并解析为 [TemplateFetchResult]。
///
/// 兼容三种输入格式：
///  (a) 纯 sing-box 配置对象（根即为配置）；
///  (b) Meridian 模板对象 {name, description, configJson}；
///  (c) Sub-Store 导出格式（根对象含 configJson）。
///
/// 注意：为避免泄露敏感信息，本类不记录任何 URL 或拉取内容到日志。
class TemplateFetcher {
  TemplateFetcher({
    this.timeout = const Duration(seconds: 15),
    this.maxBytes = 2 * 1024 * 1024,
  });

  /// GET 请求超时时间。
  final Duration timeout;

  /// 允许的最大响应体字节数（默认 2MB）。
  final int maxBytes;

  /// 拉取文本内容。使用 [HttpClient] GET，自动跟随重定向，限制大小。
  ///
  /// 抛出 [TemplateFetchException]（isNetwork = true）表示网络/传输层错误。
  Future<String> fetchText(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      throw TemplateFetchException('URL 格式无效', isNetwork: true);
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw TemplateFetchException('仅支持 http/https 链接', isNetwork: true);
    }

    final client = HttpClient()..connectionTimeout = timeout;

    try {
      final request = await client.getUrl(uri).timeout(
            timeout,
            onTimeout: () {
              throw TemplateFetchException(
                  '请求超时（超过 ${timeout.inSeconds} 秒）');
            },
          );
      request.followRedirects = true;
      request.maxRedirects = 5;
      request.headers.set(
          HttpHeaders.userAgentHeader, 'Meridian/1.0 TemplateFetcher');
      request.headers.set(
          HttpHeaders.acceptHeader, 'application/json, text/plain, */*');

      final response = await request.close().timeout(
            timeout,
            onTimeout: () {
              throw TemplateFetchException(
                  '读取响应超时（超过 ${timeout.inSeconds} 秒）');
            },
          );

      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        // 消费并丢弃响应体，避免连接悬挂。
        await response.drain<void>().catchError((_) {});
        throw TemplateFetchException('服务器返回 HTTP $status');
      }

      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw TemplateFetchException(
            '响应内容过大（超过 ${(maxBytes / (1024 * 1024)).toStringAsFixed(0)}MB）',
          );
        }
      }
      return utf8.decode(bytes, allowMalformed: true);
    } on TemplateFetchException {
      rethrow;
    } on SocketException catch (e) {
      throw TemplateFetchException('网络连接失败：${e.message}');
    } on TimeoutException {
      throw TemplateFetchException('请求超时（超过 ${timeout.inSeconds} 秒）');
    } on HandshakeException {
      throw TemplateFetchException('TLS/证书校验失败');
    } catch (e) {
      throw TemplateFetchException('网络请求失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 拉取并解析远程模板。
  ///
  /// 网络错误抛 [TemplateFetchException]（isNetwork = true）；
  /// 内容无法解析为支持的格式抛 [TemplateFetchException]（isNetwork = false）。
  Future<TemplateFetchResult> fetchTemplate(String url) async {
    final text = await fetchText(url);
    return parseTemplateText(text);
  }

  /// 解析模板文本，供 [fetchTemplate] 复用，也便于单元测试直接调用。
  ///
  /// 格式解析失败抛出 [TemplateFetchException]（isNetwork = false）。
  TemplateFetchResult parseTemplateText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw TemplateFetchException('服务器返回内容为空', isNetwork: false);
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (e) {
      throw TemplateFetchException('内容不是有效的 JSON：$e', isNetwork: false);
    }
    if (decoded is! Map) {
      throw TemplateFetchException('模板 JSON 根节点必须是对象', isNetwork: false);
    }
    final map = Map<String, dynamic>.from(decoded);

    final rawConfig = map['configJson'];
    final fallbackName = _readString(map['name']);
    final fallbackDesc = _readString(map['description']);

    // (b)/(c)：根对象含 configJson —— Meridian 模板对象或 Sub-Store 导出。
    if (rawConfig is String) {
      final cfg = rawConfig.trim();
      if (cfg.isEmpty) {
        throw TemplateFetchException('模板对象的 configJson 为空', isNetwork: false);
      }
      // 校验 configJson 本身是否为合法 JSON 对象。
      _ensureJsonObject(cfg, 'configJson');
      return TemplateFetchResult(
        name: fallbackName ?? '远程模板',
        description: fallbackDesc ?? '从 URL 导入的模板',
        configJson: cfg,
      );
    }
    if (rawConfig is Map) {
      final cfg = const JsonEncoder.withIndent('  ')
          .convert(Map<String, dynamic>.from(rawConfig));
      return TemplateFetchResult(
        name: fallbackName ?? '远程模板',
        description: fallbackDesc ?? '从 URL 导入的模板',
        configJson: cfg,
      );
    }

    // (a)：纯 sing-box 配置 —— 根对象即配置本身。
    // 只有当根对象看起来像 sing-box 配置（含 outbounds/inbounds/dns/route 之一）时才接受，
    // 否则视为未知格式，避免把无关 JSON 误判为配置。
    final looksLikeConfig = map.containsKey('outbounds') ||
        map.containsKey('inbounds') ||
        map.containsKey('dns') ||
        map.containsKey('route') ||
        map.containsKey('log') ||
        map.containsKey('experimental');
    if (!looksLikeConfig) {
      throw TemplateFetchException(
        '无法识别的模板格式（既非 sing-box 配置，也非含 configJson 的模板对象）',
        isNetwork: false,
      );
    }
    final cfg = const JsonEncoder.withIndent('  ').convert(map);
    return TemplateFetchResult(
      name: fallbackName ?? '远程 sing-box 配置',
      description: fallbackDesc ?? '从 URL 导入的 sing-box 配置',
      configJson: cfg,
    );
  }

  void _ensureJsonObject(String text, String field) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw TemplateFetchException(
          '模板对象的 $field 不是合法的 JSON 对象',
          isNetwork: false,
        );
      }
    } on TemplateFetchException {
      rethrow;
    } catch (e) {
      throw TemplateFetchException(
          '模板对象的 $field 不是合法 JSON：$e', isNetwork: false);
    }
  }

  String? _readString(dynamic value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }
}
