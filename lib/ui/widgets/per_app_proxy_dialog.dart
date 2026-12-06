import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';

/// 已安装应用信息。
///
/// 原生端返回的 Map 在这里做一次容错归一化：字段缺失 / 类型不对一律降级，
/// 避免某个 ROM 的 `getInstalledApplications` 差异让整页崩溃。
class InstalledAppInfo {
  const InstalledAppInfo({
    required this.name,
    required this.packageName,
    this.isSystem = false,
    this.iconBase64 = '',
  });

  final String name;
  final String packageName;
  final bool isSystem;
  final String iconBase64;

  factory InstalledAppInfo.fromMap(Map<String, dynamic> map) {
    return InstalledAppInfo(
      name: '${map['name'] ?? map['packageName'] ?? ''}'.trim(),
      packageName: '${map['packageName'] ?? ''}'.trim(),
      isSystem: map['isSystem'] == true,
      iconBase64: '${map['iconBase64'] ?? ''}'.trim(),
    );
  }
}

/// Android 分应用代理应用选择弹窗。
///
/// 数据来自 `MobileMethodChannelEngine.getInstalledApps()`；测试可注入
/// [injectedApps] 或 [appsLoader]，避免依赖真实 MethodChannel。
/// 用户点击「确定」时直接把包名列表写回设置并热重载。
class PerAppProxyDialog extends StatefulWidget {
  const PerAppProxyDialog({
    super.key,
    required this.controller,
    this.injectedApps,
    this.appsLoader,
  });

  final AppController controller;

  /// 测试注入的已安装应用列表。
  final List<Map<String, dynamic>>? injectedApps;

  /// 测试注入的异步加载器；优先级高于 [injectedApps]。
  final Future<List<Map<String, dynamic>>> Function()? appsLoader;

  @override
  State<PerAppProxyDialog> createState() => _PerAppProxyDialogState();
}

class _PerAppProxyDialogState extends State<PerAppProxyDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selected = <String>{};
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};

  List<InstalledAppInfo> _apps = const [];
  bool _loading = true;
  bool _showSystem = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.controller.settings.perAppProxyPackages);
    _searchCtrl.addListener(_onSearchChanged);
    _loadApps();
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadApps() async {
    try {
      final raw = widget.appsLoader != null
          ? await widget.appsLoader!()
          : widget.injectedApps ??
              await widget.controller.mobileEngine.getInstalledApps();
      if (!mounted) return;
      setState(() {
        _apps = raw
            .whereType<Map>()
            .map((item) => InstalledAppInfo.fromMap(
                  Map<String, dynamic>.from(item),
                ))
            .where((app) => app.packageName.isNotEmpty)
            .toList(growable: false);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = '读取已安装应用失败：$error';
        _loading = false;
      });
    }
  }

  List<InstalledAppInfo> get _filtered {
    final keyword = _searchCtrl.text.trim().toLowerCase();
    return _apps.where((app) {
      if (!_showSystem && app.isSystem) return false;
      if (keyword.isEmpty) return true;
      return app.name.toLowerCase().contains(keyword) ||
          app.packageName.toLowerCase().contains(keyword);
    }).toList(growable: false);
  }

  Uint8List? _iconBytes(InstalledAppInfo app) {
    if (_iconCache.containsKey(app.packageName)) {
      return _iconCache[app.packageName];
    }
    Uint8List? bytes;
    if (app.iconBase64.isNotEmpty) {
      try {
        bytes = base64Decode(app.iconBase64);
      } catch (_) {
        bytes = null;
      }
    }
    _iconCache[app.packageName] = bytes;
    return bytes;
  }

  void _toggle(InstalledAppInfo app, bool value) {
    setState(() {
      if (value) {
        _selected.add(app.packageName);
      } else {
        _selected.remove(app.packageName);
      }
    });
  }

  void _selectAllVisible() {
    setState(() {
      for (final app in _filtered) {
        _selected.add(app.packageName);
      }
    });
  }

  void _invertVisible() {
    setState(() {
      for (final app in _filtered) {
        if (!_selected.remove(app.packageName)) {
          _selected.add(app.packageName);
        }
      }
    });
  }

  Future<void> _confirm() async {
    final settings = widget.controller.settings;
    final packages = _selected.toList(growable: false)
      ..sort();
    await widget.controller.updateSettings(
      settings.copyWith(perAppProxyPackages: packages),
      reloadCore: true,
    );
    if (mounted) Navigator.of(context).pop(packages);
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final filtered = _filtered;
    final width = (MediaQuery.of(context).size.width - 64).clamp(280.0, 560.0);
    final height = MediaQuery.of(context).size.height * 0.72;

    return AlertDialog(
      title: Text(
        '选择分应用代理应用',
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: mc.inkPrimary,
        ),
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: width,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _searchCtrl,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                hintText: '搜索应用名或包名',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  label: const Text(
                    '显示系统应用',
                    style: TextStyle(fontSize: 12),
                  ),
                  selected: _showSystem,
                  onSelected: (value) => setState(() => _showSystem = value),
                ),
                OutlinedButton(
                  onPressed: filtered.isEmpty ? null : _selectAllVisible,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 30),
                  ),
                  child: const Text('全选', style: TextStyle(fontSize: 12)),
                ),
                OutlinedButton(
                  onPressed: filtered.isEmpty ? null : _invertVisible,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 30),
                  ),
                  child: const Text('反选', style: TextStyle(fontSize: 12)),
                ),
                Text(
                  '已选 ${_selected.length} 个',
                  style: TextStyle(fontSize: 11.5, color: mc.inkSecondary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _loadError != null
                      ? Center(
                          child: Text(
                            _loadError!,
                            style: TextStyle(fontSize: 12, color: mc.danger),
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Text(
                                _apps.isEmpty ? '未读取到已安装应用' : '没有匹配的应用',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: mc.inkMuted,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final app = filtered[index];
                                final checked =
                                    _selected.contains(app.packageName);
                                return CheckboxListTile(
                                  dense: true,
                                  value: checked,
                                  visualDensity: VisualDensity.compact,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  onChanged: (value) =>
                                      _toggle(app, value ?? false),
                                  secondary: _AppIcon(
                                    bytes: _iconBytes(app),
                                    colors: mc,
                                  ),
                                  title: Text(
                                    app.name.isEmpty
                                        ? app.packageName
                                        : app.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: mc.inkPrimary,
                                    ),
                                  ),
                                  subtitle: Text(
                                    app.isSystem
                                        ? '${app.packageName} · 系统应用'
                                        : app.packageName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeridianTheme.mono(
                                      size: 10.5,
                                      color: mc.inkMuted,
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _loading ? null : _confirm,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({required this.bytes, required this.colors});

  final Uint8List? bytes;
  final MeridianColors colors;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors.surfaceRecessed,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.android_rounded,
        size: 19,
        color: colors.signalUp,
      ),
    );
    if (bytes == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.memory(
        bytes!,
        width: 34,
        height: 34,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
