import 'package:flutter/widgets.dart';

/// 仅在当前子树处于激活页签（`TickerMode.of(context) == true`）时订阅 [listenable]。
///
/// - 切到后台页签（`TickerMode` 变为 `false`）时立即 `removeListener`，避免后台无效重建。
/// - 重新切回前台（`TickerMode` 变为 `true`）时立即 `addListener`，并触发一次重建以同步最新状态。
class ActiveListenableBuilder extends StatefulWidget {
  const ActiveListenableBuilder({
    super.key,
    required this.listenable,
    required this.builder,
    this.child,
  });

  final Listenable listenable;
  final TransitionBuilder builder;
  final Widget? child;

  @override
  State<ActiveListenableBuilder> createState() =>
      _ActiveListenableBuilderState();
}

class _ActiveListenableBuilderState extends State<ActiveListenableBuilder> {
  bool _subscribed = false;
  bool _skipNextBuild = false;
  Widget? _lastBuiltWidget;

  void _subscribe() {
    if (_subscribed) return;
    widget.listenable.addListener(_handleChange);
    _subscribed = true;
  }

  void _unsubscribe() {
    if (!_subscribed) return;
    widget.listenable.removeListener(_handleChange);
    _subscribed = false;
  }

  void _handleChange() {
    if (!_subscribed || !mounted) return;
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.of(context);
    if (active) {
      if (!_subscribed) {
        _subscribe();
        // didChangeDependencies 之后框架会自动调用一次 build() 同步最新状态。
        _skipNextBuild = false;
      }
    } else if (_subscribed) {
      _unsubscribe();
      _skipNextBuild = _lastBuiltWidget != null;
    }
  }

  @override
  void didUpdateWidget(ActiveListenableBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.listenable, widget.listenable)) {
      if (_subscribed) {
        oldWidget.listenable.removeListener(_handleChange);
        widget.listenable.addListener(_handleChange);
      }
      _skipNextBuild = false;
    } else if (!identical(oldWidget.child, widget.child)) {
      _skipNextBuild = false;
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    _lastBuiltWidget = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_skipNextBuild && _lastBuiltWidget != null) {
      _skipNextBuild = false;
      return _lastBuiltWidget!;
    }
    _skipNextBuild = false;
    final built = widget.builder(context, widget.child);
    _lastBuiltWidget = built;
    return built;
  }
}
