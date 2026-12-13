part of 'config_workspace.dart';

class _Review extends StatefulWidget {
  const _Review({
    required this.controller,
    required this.source,
    required this.target,
    required this.detected,
  });
  final AppController controller;
  final ConfigDocument source;
  final String target;
  final bool detected;
  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  late final _plan = ConfigCompatibility.preview(
    widget.source.source,
    target: widget.target,
  );
  late final _issues = _plan.candidate.issues();
  late final _runtime = _previewRuntime();
  late final _runtimeChanges = _runtime == null
      ? ['无法推导运行配置，请先处理旧字段或配置错误。']
      : _plan.candidate.changesTo(_runtime.root);
  bool _busy = false;
  String? _notice;
  int _tab = 0;

  ConfigDocument? _previewRuntime() {
    try {
      return widget.controller.previewRuntimeDocument(_plan.candidate);
    } catch (_) {
      return null;
    }
  }

  Future<void> _run({required bool migrate}) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      if (migrate) {
        await widget.controller.templateConfig.migrate(_plan, (
          source,
          version,
        ) async {
          await widget.controller.validateConfigJson(
            source,
            targetVersion: version,
          );
        });
        if (mounted) Navigator.of(context).pop();
      } else {
        _notice = await widget.controller.validateConfigJson(
          _tab == 3 ? _runtime!.source : widget.source.source,
        );
      }
    } catch (e) {
      _notice = '未更改草稿 · $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _summary(BuildContext context) {
    final mc = context.mc;
    Widget section(String name, List<String> lines, Color color) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            name,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                line,
                style: TextStyle(
                  color: mc.inkSecondary,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ),
        ],
      ),
    );
    return ListView(
      primary: false,
      children: [
        if (_plan.conflicts.isNotEmpty || _issues.isNotEmpty)
          section('需手动处理', [..._plan.conflicts, ..._issues], mc.danger),
        section(
          '升级变更 · ${_plan.changes.length}',
          _plan.changes.isEmpty
              ? ['未发现可自动转换的旧字段。未知字段保留，具体支持情况由内核校验。']
              : _plan.changes,
          mc.accent,
        ),
        if (_plan.notes.isNotEmpty) section('需要确认的行为', _plan.notes, mc.warning),
        section('应用到本机时的额外变更 · ${_runtimeChanges.length}', [
          '端口、TUN、控制接口等受本机设置管理，以下变更不会写回原文。',
          ..._runtimeChanges,
        ], mc.inkPrimary),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tabs = ['变更清单', '原始 JSON', '迁移后', if (_runtime != null) '本机结果'];
    return _ToolFrame(
      title: '兼容性检查',
      subtitle:
          '${widget.detected ? '当前内核' : '未检测到版本，按内置目标预览'} · sing-box ${_plan.target}。迁移只替换草稿，可回退原文。校验不会启动隧道。',
      notice: _notice,
      busy: _busy,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final (index, label) in tabs.indexed)
                MeridianFilterChip(
                  label: label,
                  selected: _tab == index,
                  onSelected: _busy
                      ? () {}
                      : () => setState(() {
                          _tab = index;
                          _notice = null;
                        }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: switch (_tab) {
                  1 => _Code(text: widget.source.source),
                  2 => _Code(text: _plan.candidate.formatted),
                  3 => _Code(text: _runtime!.formatted),
                  _ => _summary(context),
                },
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => _run(migrate: false),
          child: Text(_tab == 3 ? '校验本机结果' : '校验原文'),
        ),
        if (_plan.changes.isNotEmpty && _tab != 3)
          FilledButton(
            onPressed:
                !_busy && widget.detected && _plan.applicable && _issues.isEmpty
                ? () => _run(migrate: true)
                : null,
            child: const Text('校验并迁移'),
          ),
        if (_busy)
          const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    );
  }
}
