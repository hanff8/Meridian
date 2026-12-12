import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/meridian_theme.dart';

/// Android 原生 Sub-Store WebView 控制器。
class AndroidSubStoreWebViewController {
  MethodChannel? _channel;

  void _attach(MethodChannel channel) {
    _channel = channel;
  }

  void _detach() {
    _channel = null;
  }

  Future<void> loadUrl(String url) async {
    try {
      await _channel?.invokeMethod<void>('loadUrl', {'url': url});
    } catch (_) {}
  }

  Future<void> reload() async {
    try {
      await _channel?.invokeMethod<void>('reload');
    } catch (_) {}
  }

  Future<bool> goBack() async {
    try {
      return await _channel?.invokeMethod<bool>('goBack') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 包装 Android `SubStoreWebViewFactory` 的内嵌 WebView。
///
/// 在桌面端 Widget 测试模拟 Android 平台时自动渲染轻量占位视图，
/// 避免触发仅 Android 宿主支持的 `AndroidView` 平台通道异常。
class AndroidSubStoreWebView extends StatefulWidget {
  const AndroidSubStoreWebView({
    super.key,
    required this.url,
    required this.controller,
    this.onCanGoBackChanged,
  });

  final String url;
  final AndroidSubStoreWebViewController controller;
  final ValueChanged<bool>? onCanGoBackChanged;

  @override
  State<AndroidSubStoreWebView> createState() => _AndroidSubStoreWebViewState();
}

class _AndroidSubStoreWebViewState extends State<AndroidSubStoreWebView> {
  MethodChannel? _channel;
  int _progress = 0;
  String? _error;

  bool get _isRealAndroid => !kIsWeb && Platform.isAndroid;

  @override
  void didUpdateWidget(covariant AndroidSubStoreWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url && widget.url.trim().isNotEmpty) {
      setState(() {
        _error = null;
        _progress = 10;
      });
      widget.controller.loadUrl(widget.url);
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    widget.controller._detach();
    super.dispose();
  }

  void _onPlatformViewCreated(int viewId) {
    final channel = MethodChannel(
      'dev.meridian.singbox/substore_webview_$viewId',
    );
    _channel = channel;
    widget.controller._attach(channel);
    channel.setMethodCallHandler((call) async {
      if (!mounted) return;
      switch (call.method) {
        case 'onProgress':
          final p = (call.arguments as num?)?.toInt() ?? 0;
          setState(() => _progress = p);
        case 'onPageStarted':
          setState(() {
            _error = null;
            _progress = 15;
          });
        case 'onPageFinished':
          final args = call.arguments as Map?;
          final canGoBack = (args?['canGoBack'] as bool?) ?? false;
          setState(() => _progress = 100);
          widget.onCanGoBackChanged?.call(canGoBack);
        case 'onError':
          setState(() {
            _progress = 100;
            _error = '${call.arguments ?? '页面加载失败'}';
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    if (!_isRealAndroid) {
      // 桌面测试模拟 Android 平台时的安全占位，便于自动化测试断言 URL。
      return Container(
        decoration: BoxDecoration(
          color: mc.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: mc.border),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.web_rounded, size: 32, color: mc.accent),
            const SizedBox(height: 10),
            Text(
              'Android 原生 WebView',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: mc.inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.url,
              textAlign: TextAlign.center,
              style: MeridianTheme.mono(size: 11.5, color: mc.inkSecondary),
            ),
          ],
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: mc.surface,
          border: Border.all(color: mc.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: AndroidView(
                viewType: 'dev.meridian.singbox/substore_webview',
                layoutDirection: TextDirection.ltr,
                creationParams: <String, dynamic>{'url': widget.url},
                creationParamsCodec: const StandardMessageCodec(),
                onPlatformViewCreated: _onPlatformViewCreated,
                gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
              ),
            ),
            if (_progress > 0 && _progress < 100)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  value: _progress / 100.0,
                  minHeight: 2.5,
                  color: mc.accent,
                  backgroundColor: mc.surfaceRecessed,
                ),
              ),
            if (_error != null)
              Positioned.fill(
                child: Container(
                  color: mc.surface.withValues(alpha: 0.96),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 32,
                        color: mc.danger,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '无法连接到 Sub-Store',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: mc.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: mc.inkSecondary),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () {
                          setState(() => _error = null);
                          widget.controller.reload();
                        },
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('重试加载'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
