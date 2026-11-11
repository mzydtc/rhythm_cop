import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Numeric input with a common validation and stepping policy for all methods.
class RhythmNumberField extends StatefulWidget {
  const RhythmNumberField({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    this.step = 1,
    this.allowedValues,
    this.integerOnly = false,
    this.unit,
    this.style,
    this.enabled = true,
    this.commitOnSubmit = false,
    this.onChanged,
    this.onSaved,
    this.onSubmit,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final double step;
  final List<int>? allowedValues;
  final bool integerOnly;
  final String? unit;
  final TextStyle? style;
  final bool enabled;
  final bool commitOnSubmit;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onSaved;
  final VoidCallback? onSubmit;

  @override
  State<RhythmNumberField> createState() => _RhythmNumberFieldState();
}

class _RhythmNumberFieldState extends State<RhythmNumberField> {
  late final _editor = TextEditingController(text: _format(widget.value));
  bool _synchronizing = false;

  static String _format(double value) {
    final rounded = double.parse(value.toStringAsFixed(6));
    return rounded == rounded.truncateToDouble()
        ? rounded.toInt().toString()
        : rounded.toString();
  }

  double? _parse(String text) {
    final value = double.tryParse(text);
    if (value == null ||
        !value.isFinite ||
        value < widget.min ||
        value > widget.max ||
        (widget.integerOnly && value != value.truncateToDouble())) {
      return null;
    }
    final allowed = widget.allowedValues;
    return allowed == null || allowed.contains(value) ? value : null;
  }

  @override
  void didUpdateWidget(covariant RhythmNumberField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final value = widget.value;
    if (oldWidget.value != value && _parse(_editor.text) != value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.value == value && _parse(_editor.text) != value) {
          _setText(value);
        }
      });
    }
  }

  void _setText(double value) {
    final text = _format(value);
    _synchronizing = true;
    try {
      _editor.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } finally {
      _synchronizing = false;
    }
  }

  void _adjust(int direction) {
    if (!widget.enabled) return;
    final current = _parse(_editor.text) ?? widget.value;
    final allowed = widget.allowedValues;
    final double next;
    if (allowed != null) {
      final candidates = direction > 0 ? allowed : allowed.reversed;
      final target = candidates
          .where((value) => direction > 0 ? value > current : value < current)
          .firstOrNull;
      if (target == null) return;
      next = target.toDouble();
    } else {
      final stepped = double.parse(
        (current + direction * widget.step).toStringAsFixed(6),
      );
      next = stepped.clamp(widget.min, widget.max);
    }
    if (next == current) return;
    _setText(next);
    widget.onChanged?.call(next);
  }

  void _commit(String text) {
    if (!widget.enabled) return;
    final value = _parse(text);
    if (value != null && widget.commitOnSubmit && value != widget.value) {
      widget.onChanged?.call(value);
    }
    widget.onSubmit?.call();
  }

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerSignal: (event) {
      if (!widget.enabled ||
          event is! PointerScrollEvent ||
          event.scrollDelta.dy == 0) {
        return;
      }
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (_) => _adjust(event.scrollDelta.dy < 0 ? 1 : -1),
      );
    },
    child: ShadInputFormField(
      controller: _editor,
      label: Text(widget.label),
      enabled: widget.enabled,
      style: widget.style,
      keyboardType: TextInputType.numberWithOptions(
        signed: widget.min < 0,
        decimal: !widget.integerOnly && widget.allowedValues == null,
      ),
      textInputAction: TextInputAction.done,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: (text) {
        if (!widget.enabled || _parse(text) != null) return null;
        final allowed = widget.allowedValues;
        if (widget.integerOnly) {
          return '请输入 ${_format(widget.min)} 到 ${_format(widget.max)} 的整数';
        }
        return allowed != null
            ? '可用值：${allowed.join(' / ')}'
            : '请输入 ${_format(widget.min)} 到 ${_format(widget.max)}';
      },
      onChanged: (text) {
        if (_synchronizing || !widget.enabled || widget.commitOnSubmit) return;
        final value = _parse(text);
        if (value != null && value != widget.value) {
          widget.onChanged?.call(value);
        }
      },
      onSaved: (text) {
        final value = _parse(text ?? '');
        if (value != null) widget.onSaved?.call(value);
      },
      onSubmitted: _commit,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.unit case final unit?) Text(unit),
          const SizedBox(width: 4),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _arrow(1, LucideIcons.chevronUp, '增加'),
              _arrow(-1, LucideIcons.chevronDown, '减少'),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _arrow(int direction, IconData icon, String action) => ShadTooltip(
    builder: (_) => Text('$action${widget.label}'),
    child: ShadIconButton.ghost(
      key: ValueKey('${widget.label}-$action'),
      width: 22,
      height: 16,
      padding: EdgeInsets.zero,
      enabled: widget.enabled,
      onPressed: widget.enabled ? () => _adjust(direction) : null,
      icon: Icon(icon, size: 13, semanticLabel: '$action${widget.label}'),
    ),
  );
}
