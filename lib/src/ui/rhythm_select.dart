import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Adds wheel selection to a closed dropdown while preserving popup scrolling.
class RhythmSelect<T extends Object> extends StatefulWidget {
  const RhythmSelect({
    super.key,
    required this.value,
    required this.options,
    required this.label,
    required this.onChanged,
    this.wheelEnabled = true,
    this.beforeOpen,
  });

  final T? value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;
  final bool wheelEnabled;
  final Future<void> Function()? beforeOpen;

  @override
  State<RhythmSelect<T>> createState() => _RhythmSelectState<T>();
}

class _RhythmSelectState<T extends Object> extends State<RhythmSelect<T>> {
  late final _selection = ShadSelectController<T>(initialValue: _values);
  final _popover = ShadPopoverController();

  Set<T> get _values => {
    if (widget.value case final value? when widget.options.contains(value))
      value,
  };

  @override
  void didUpdateWidget(covariant RhythmSelect<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        _selection.value.any((item) => !widget.options.contains(item))) {
      _selection.value = _values;
    }
  }

  @override
  void dispose() {
    _selection.dispose();
    _popover.dispose();
    super.dispose();
  }

  bool get _enabled =>
      widget.onChanged != null &&
      (widget.options.isNotEmpty || widget.beforeOpen != null);

  Future<void> _refreshAndOpen() async {
    if (_popover.isOpen) {
      _popover.hide();
      return;
    }
    await widget.beforeOpen!();
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && widget.options.isNotEmpty) _popover.show();
  }

  void _scroll(PointerSignalEvent event) {
    if (!_enabled ||
        _popover.isOpen ||
        event is! PointerScrollEvent ||
        event.scrollDelta.dy == 0) {
      return;
    }
    final current = _selection.value.firstOrNull;
    final index = current == null ? -1 : widget.options.indexOf(current);
    final direction = event.scrollDelta.dy < 0 ? -1 : 1;
    final target = index < 0
        ? (direction > 0 ? 0 : widget.options.length - 1)
        : index + direction;
    if (target < 0 || target >= widget.options.length) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final value = widget.options[target];
      _selection.value = {value};
      widget.onChanged?.call(value);
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerSignal: widget.wheelEnabled ? _scroll : null,
    child: ShadSelect<T>(
      onPressed: widget.beforeOpen == null ? null : _refreshAndOpen,
      controller: _selection,
      popoverController: _popover,
      enabled: _enabled,
      placeholder: const Text('未选择'),
      selectedOptionBuilder: (_, value) =>
          Text(widget.label(value), overflow: TextOverflow.ellipsis),
      options: [
        for (final value in widget.options)
          ShadOption(
            value: value,
            child: Text(widget.label(value), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        if (value != null) widget.onChanged?.call(value);
      },
    ),
  );
}
