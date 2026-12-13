import 'package:flutter/material.dart';

import '../../../core/config/config_compatibility.dart';
import '../../../core/config/config_document.dart';
import '../../../core/models/profile_entry.dart';
import '../../../state/app_controller.dart';
import '../../../state/template_config_store.dart';
import '../../theme/meridian_theme.dart';
import '../../widgets/json_code_viewer.dart';
import '../../widgets/meridian_components.dart';
import 'template_deploy_chrome.dart';

part 'config_review.dart';

/// 所有弹窗先编辑临时副本，关闭弹窗不会写回工作区。
class ConfigWorkspace extends StatelessWidget {
  const ConfigWorkspace({
    super.key,
    required this.controller,
    required this.request,
    required this.onPatch,
    required this.onLoaded,
    required this.onUndo,
  });
  final AppController controller;
  final GeneratorRequest request;
  final ValueChanged<Map<String, dynamic>> onPatch;
  final VoidCallback onLoaded;
  final VoidCallback onUndo;

  TemplateConfigStore get draft => controller.templateConfig;

  Future<void> _edit(BuildContext context, {required bool load}) async {
    final revision = draft.revision;
    final manual = draft.manual && draft.hasConfig;
    final profiles = controller.profiles.where((p) => p.hasRawJson).toList();
    final result = await showDialog<ConfigDocument>(
      context: context,
      builder: (_) => _DocumentEditor(
        load: load,
        profiles: profiles,
        manual: manual,
        request: request,
        source: draft.text,
      ),
    );
    if (result == null || !context.mounted) return;
    if (draft.revision != revision) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('草稿已变化，请重新预览后应用')));
      return;
    }
    if (!load && !manual) {
      onPatch(result.root);
    } else {
      draft.loadDocument(result.source);
      onLoaded();
    }
  }

  Future<void> _review(BuildContext context) async {
    try {
      final source = ConfigDocument.parse(draft.text);
      final version = await controller.configTargetVersion().catchError(
        (_) => '',
      );
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => _Review(
          controller: controller,
          source: source,
          target: version.isEmpty
              ? ConfigCompatibility.bundledVersion
              : version,
          detected: version.isNotEmpty,
        ),
      );
    } on FormatException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('JSON 格式错误 · ${e.message}')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MeridianTheme.isCompact(context);
    final busy = draft.generating || draft.saving;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TemplateDeployActionButton(
          label: '载入 JSON',
          icon: Icons.file_open_outlined,
          compact: compact,
          onPressed: busy ? null : () => _edit(context, load: true),
        ),
        TemplateDeployActionButton(
          label: draft.manual && draft.hasConfig ? '编辑字段' : '高级覆盖',
          icon: Icons.tune_rounded,
          compact: compact,
          onPressed: busy ? null : () => _edit(context, load: false),
        ),
        TemplateDeployActionButton(
          label: '检查与迁移',
          icon: Icons.fact_check_outlined,
          filled: true,
          compact: compact,
          onPressed: draft.canUse ? () => _review(context) : null,
        ),
        if (draft.canUndo)
          TextButton.icon(
            onPressed: busy ? null : onUndo,
            icon: const Icon(Icons.undo_rounded, size: 17),
            label: const Text('回退原文'),
          ),
      ],
    );
  }
}

class _ToolFrame extends StatelessWidget {
  const _ToolFrame({
    required this.title,
    required this.subtitle,
    required this.body,
    required this.actions,
    this.notice,
    this.busy = false,
  });
  final String title;
  final String subtitle;
  final Widget body;
  final List<Widget> actions;
  final String? notice;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final small = MediaQuery.sizeOf(context).width < 700;
    final pad = small ? 14.0 : 22.0;
    return PopScope(
      canPop: !busy,
      child: Dialog(
        insetPadding: EdgeInsets.all(small ? 8 : 32),
        backgroundColor: mc.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(
          width: 950,
          height: 710,
          child: LayoutBuilder(
            builder: (context, box) {
              final panel = Padding(
                padding: EdgeInsets.all(pad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: small ? 18 : 21,
                              fontWeight: FontWeight.w700,
                              color: mc.inkPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: busy ? null : () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: mc.inkSecondary,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Expanded(child: body),
                    if (notice != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 76),
                          child: SingleChildScrollView(
                            primary: false,
                            child: SelectableText(
                              notice!,
                              style: TextStyle(
                                color: mc.inkSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: actions,
                    ),
                  ],
                ),
              );
              final min = box.maxWidth < 650 ? 590.0 : 420.0;
              return box.maxHeight < min
                  ? SingleChildScrollView(
                      primary: false,
                      child: SizedBox(height: min, child: panel),
                    )
                  : panel;
            },
          ),
        ),
      ),
    );
  }
}

class _DocumentEditor extends StatefulWidget {
  const _DocumentEditor({
    required this.load,
    required this.manual,
    required this.request,
    required this.source,
    required this.profiles,
  });
  final bool load;
  final bool manual;
  final GeneratorRequest request;
  final String source;
  final List<ProfileEntry> profiles;
  @override
  State<_DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<_DocumentEditor> {
  late final _editor = JsonSyntaxEditingController(
    text: widget.load
        ? ''
        : ConfigDocument.encoder.convert(
            widget.manual ? const {} : widget.request.recipe.overrides,
          ),
  );
  ConfigDocument? _base;
  ConfigDocument? _result;
  ConfigDocument? _patch;
  String? _error;
  bool _busy = false;
  bool _showResult = false;
  List<String> _changes = const [];
  int _mode = 0;

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {
      _result = null;
      _error = null;
      _changes = const [];
      _showResult = false;
    });
  }

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final document = ConfigDocument.parse(_editor.text);
      if (widget.load) {
        if (document.root.isEmpty) throw const FormatException('配置对象不能为空');
        _changes = [
          '将完整载入原文，保留未知字段和数组顺序。',
          '顶层字段 · ${document.root.keys.join('、')}',
        ];
        _result = document;
      } else {
        _patch = document;
        if (widget.manual) {
          _base = ConfigDocument.parse(widget.source);
        } else if (_base == null) {
          final input = widget.request;
          final base = GeneratorRequest(
            recipe: input.recipe.copyWith(overrides: const {}),
            profiles: input.profiles,
            activeProfile: input.activeProfile,
            settings: input.settings,
          );
          _base = ConfigDocument.parse((await base.generateAsync()).configJson);
        }
        final candidate = _base!.overlay(document.root);
        // 清空已有覆盖也会改变结果，预览以当前草稿为比较基准。
        final before = !widget.manual && widget.source.trim().isNotEmpty
            ? ConfigDocument.parse(widget.source)
            : _base!;
        _changes = before.changesTo(candidate.root);
        if (!widget.manual) candidate.validate();
        _result = candidate;
      }
    } on FormatException catch (e) {
      _error =
          '检查失败 · ${e.message}${e.offset == null ? '' : '（位置 ${e.offset}）'}';
    } catch (e) {
      _error = '无法生成预览 · $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setField(String group, String key, dynamic value) {
    try {
      final root = ConfigDocument.parse(_editor.text).root;
      final parts = group.split('.');
      final parents = <Map<String, dynamic>>[];
      var map = root;
      for (final part in parts) {
        parents.add(map);
        if (map.containsKey(part) && map[part] is! Map) {
          throw FormatException('$group 已被删除或类型冲突，请先在 JSON 中调整');
        }
        map =
            map.putIfAbsent(part, () => <String, dynamic>{})
                as Map<String, dynamic>;
      }
      if (value == null) {
        map.remove(key);
        for (var i = parts.length - 1; i >= 0 && map.isEmpty; i--) {
          map = parents[i]..remove(parts[i]);
        }
      } else {
        map[key] = value;
      }
      _editor.text = ConfigDocument.encoder.convert(root);
      _changed();
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Widget _fields(BuildContext context) {
    final mc = context.mc;
    Map<String, dynamic> patch;
    try {
      patch = ConfigDocument.parse(_editor.text).root;
    } on FormatException {
      return const Text('请先在 JSON 中修正语法。');
    }
    Widget option(
      String group,
      String key,
      String title,
      List<dynamic> choices,
    ) {
      dynamic item = patch;
      for (final part in group.split('.')) {
        item = item is Map ? item[part] : null;
      }
      final value = item is Map ? item[key] : null;
      final custom =
          item is Map && item.containsKey(key) && !choices.contains(value);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: mc.inkPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    '$group.$key',
                    style: MeridianTheme.mono(size: 11, color: mc.inkMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 116,
              child: DropdownButton<String>(
                isExpanded: true,
                value: custom ? 'custom' : value?.toString() ?? 'inherit',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontSize: 13),
                items: [
                  const DropdownMenuItem(value: 'inherit', child: Text('跟随原值')),
                  if (custom)
                    const DropdownMenuItem(
                      value: 'custom',
                      enabled: false,
                      child: Text('JSON 指定'),
                    ),
                  for (final v in choices)
                    DropdownMenuItem(
                      value: v.toString(),
                      child: Text(
                        v == true
                            ? '开启'
                            : v == false
                            ? '关闭'
                            : v.toString(),
                      ),
                    ),
                ],
                onChanged: (v) => _setField(
                  group,
                  key,
                  choices.where((c) => c.toString() == v).firstOrNull,
                ),
              ),
            ),
          ],
        ),
      );
    }

    const toggle = [true, false];
    return ListView(
      primary: false,
      children: [
        option('log', 'level', '日志级别', [
          'trace',
          'debug',
          'info',
          'warn',
          'error',
          'fatal',
          'panic',
        ]),
        option('log', 'timestamp', '日志时间戳', toggle),
        option('log', 'disabled', '禁用日志', toggle),
        option('dns', 'disable_cache', '禁用 DNS 缓存', toggle),
        option('dns', 'disable_expire', '禁用缓存过期', toggle),
        option('route', 'auto_detect_interface', '自动探测出站接口', toggle),
        option('experimental.cache_file', 'enabled', '持久化缓存', toggle),
        option('experimental.cache_file', 'store_dns', '保存 DNS 缓存', toggle),
        option(
          'experimental.cache_file',
          'store_fakeip',
          '保存 FakeIP 映射',
          toggle,
        ),
        option('ntp', 'enabled', '网络时间同步', toggle),
      ],
    );
  }

  Widget _input(BuildContext context) {
    final mc = context.mc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.load && widget.profiles.isNotEmpty)
          DropdownButton<String>(
            isExpanded: true,
            hint: const Text('从已有配置载入原文…'),
            items: [
              for (final profile in widget.profiles)
                DropdownMenuItem(
                  value: profile.id,
                  child: Text(profile.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy
                ? null
                : (id) {
                    _editor.text = widget.profiles
                        .firstWhere((p) => p.id == id)
                        .rawSingBoxJson!;
                    _changed();
                  },
          )
        else if (!widget.load)
          Wrap(
            spacing: 8,
            children: [
              MeridianFilterChip(
                label: '常用字段',
                selected: _mode == 0,
                onSelected: () => setState(() => _mode = 0),
              ),
              MeridianFilterChip(
                label: '高级 JSON',
                selected: _mode == 1,
                onSelected: () => setState(() => _mode = 1),
              ),
            ],
          ),
        const SizedBox(height: 8),
        Expanded(
          child: IgnorePointer(
            ignoring: _busy,
            child: !widget.load && _mode == 0
                ? _fields(context)
                : TextField(
                    key: const ValueKey('document-input'),
                    controller: _editor,
                    expands: true,
                    minLines: null,
                    maxLines: null,
                    readOnly: _busy,
                    style: MeridianTheme.mono(size: 13, color: mc.inkPrimary),
                    textAlignVertical: TextAlignVertical.top,
                    decoration: InputDecoration(
                      hintText: widget.load ? '粘贴完整的 sing-box JSON' : '输入覆盖对象',
                      filled: true,
                      fillColor: mc.surfaceRecessed,
                    ),
                    onChanged: (_) => _changed(),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final load = widget.load;
    final mc = context.mc;
    final ready = _result != null;
    final compact = MediaQuery.sizeOf(context).width < 720;
    final review = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                load ? '载入预览' : '变更预览 · ${_changes.length}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: mc.inkPrimary,
                ),
              ),
            ),
            if (ready)
              TextButton(
                onPressed: () => setState(() => _showResult = !_showResult),
                child: Text(_showResult ? '查看变更' : '完整结果'),
              ),
          ],
        ),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: mc.surfaceRecessed,
              borderRadius: BorderRadius.circular(12),
            ),
            child: !ready
                ? Center(
                    child: Text(
                      '点击「预览变更」查看结果',
                      style: TextStyle(color: mc.inkMuted),
                    ),
                  )
                : _showResult
                ? _Code(text: _result!.formatted)
                : ListView(
                    primary: false,
                    children: [
                      if (_changes.isEmpty) const Text('没有内容变更'),
                      for (final change in _changes)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            change,
                            style: TextStyle(
                              fontSize: 13,
                              color: mc.inkPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
    return _ToolFrame(
      title: load
          ? '载入原始配置'
          : widget.manual
          ? '编辑草稿字段'
          : '高级覆盖',
      subtitle: load
          ? '载入后暂停自动生成，不更改原配置。旧格式可以先载入，再检查与迁移。'
          : '${widget.manual ? '只修改当前手动草稿。' : '覆盖优先于方案参数，点击「保存方案」后持久化。'}对象逐键合并，数组整体替换并保留顺序，null 删除字段。',
      busy: _busy,
      notice: _error,
      body: compact
          ? (ready ? review : _input(context))
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 6, child: _input(context)),
                const SizedBox(width: 18),
                Expanded(flex: 5, child: review),
              ],
            ),
      actions: [
        if (ready && compact)
          TextButton(onPressed: _changed, child: const Text('返回编辑')),
        if (!ready)
          FilledButton(
            onPressed: _busy ? null : _preview,
            child: Text(_busy ? '预览中…' : '预览变更'),
          ),
        if (ready)
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              !load && !widget.manual ? _patch : _result,
            ),
            child: Text(
              load
                  ? '载入草稿'
                  : widget.manual
                  ? '应用到草稿'
                  : '应用覆盖',
            ),
          ),
      ],
    );
  }
}

class _Code extends StatelessWidget {
  const _Code({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    primary: false,
    child: SelectableText(
      text,
      style: MeridianTheme.mono(size: 12, color: context.mc.inkPrimary),
    ),
  );
}
