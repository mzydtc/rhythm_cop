import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../models/rhythm_draft.dart';
import '../models/rhythm_score.dart';

/// Draws a written note or rest without depending on a system music font.
class RhythmNoteSymbol extends StatelessWidget {
  const RhythmNoteSymbol({super.key, required this.event, this.size = 28});

  final RhythmDraftEvent event;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _SymbolPainter(
      event.kind == RhythmEventKind.rest,
      event.value,
      event.dots,
      IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface,
    ),
  );
}

class _SymbolPainter extends CustomPainter {
  const _SymbolPainter(this.rest, this.value, this.dots, this.color);

  final bool rest;
  final RhythmNoteValue value;
  final int dots;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32, size.height / 32);
    final ink = Paint()..color = color;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7;
    final denominator = value.denominator;
    final flags = math.max(0, denominator.bitLength - 3);
    if (rest) {
      _drawRest(canvas, ink, stroke, denominator, flags);
    } else {
      canvas.save();
      canvas.translate(12, 23);
      canvas.rotate(-0.28);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 11, height: 7),
        denominator >= 4 ? ink : stroke,
      );
      canvas.restore();
      if (denominator >= 2) {
        canvas.drawLine(const Offset(17, 22), const Offset(17, 3), stroke);
        for (var i = 0; i < flags; i++) {
          final top = 3.0 + i * 3.4;
          canvas.drawPath(
            Path()
              ..moveTo(17, top)
              ..cubicTo(18, top + 3, 26, top + 4, 23, top + 10)
              ..cubicTo(24, top + 6, 19, top + 5, 17, top + 4)
              ..close(),
            ink,
          );
        }
      }
    }
    for (var dot = 0; dot < dots; dot++) {
      canvas.drawCircle(Offset(22 + dot * 3.6, 23), 1.15, ink);
    }
    canvas.restore();
  }

  void _drawRest(
    Canvas canvas,
    Paint ink,
    Paint stroke,
    int denominator,
    int flags,
  ) {
    if (denominator <= 2) {
      canvas.drawLine(const Offset(4, 23), const Offset(21, 23), stroke);
      canvas.drawRect(Rect.fromLTWH(7, denominator == 1 ? 23 : 19, 11, 4), ink);
    } else if (denominator == 4) {
      canvas.drawPath(
        Path()
          ..moveTo(10, 5)
          ..lineTo(18, 14)
          ..lineTo(13.5, 20)
          ..lineTo(18, 25)
          ..quadraticBezierTo(9, 22, 12.5, 29)
          ..quadraticBezierTo(7, 27, 9.5, 23)
          ..lineTo(9, 19)
          ..lineTo(14, 13)
          ..close(),
        ink,
      );
    } else {
      final top = flags > 2 ? 4.0 : 9.0;
      canvas.drawLine(Offset(17, top + 2), const Offset(11, 28), stroke);
      for (var i = 0; i < flags; i++) {
        final y = top + i * 3.8;
        final stem = 17 - (y - top) * 0.22;
        canvas.drawCircle(Offset(stem - 5, y + 1), 2.1, ink);
        canvas.drawPath(
          Path()
            ..moveTo(stem - 5, y + 2)
            ..quadraticBezierTo(stem - 3, y + 6, stem, y + 2),
          stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SymbolPainter oldDelegate) =>
      rest != oldDelegate.rest ||
      value != oldDelegate.value ||
      dots != oldDelegate.dots ||
      color != oldDelegate.color;
}

/// A rhythm staff for the selected measure and voice.
class RhythmNoteLane extends StatefulWidget {
  const RhythmNoteLane({
    super.key,
    required this.events,
    required this.bar,
    required this.selected,
    required this.onSelect,
    required this.onTail,
    this.tiesToNext = false,
  });

  final List<RhythmDraftEvent> events;
  final RhythmDraftBar bar;
  final Set<int> selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onTail;
  final bool tiesToNext;

  @override
  State<RhythmNoteLane> createState() => _RhythmNoteLaneState();
}

class _RhythmNoteLaneState extends State<RhythmNoteLane> {
  static const _height = 110.0;
  static const _staffY = 59.0;
  static const _margin = 14.0;
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(RhythmNoteLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.events.length > oldWidget.events.length &&
        widget.selected.contains(widget.events.length - 1)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          final end = widget.events.fold(
            _margin,
            (x, event) => x + _slotWidth(event),
          );
          final position = _scroll.position;
          final target = end + 48 - position.viewportDimension;
          if (target > position.pixels) {
            _scroll.jumpTo(math.min(target, position.maxScrollExtent));
          }
        }
      });
    }
  }

  double _slotWidth(RhythmDraftEvent event) =>
      (event.duration.asDouble * 58).clamp(54.0, 168.0);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ratioStyle = (theme.textTheme.labelSmall ?? const TextStyle())
        .copyWith(
          color: colors.primary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        );
    final scrollBehavior = ScrollConfiguration.of(context);
    return SizedBox(
      height: _height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.46),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final slots = <_NoteSlot>[];
              var x = _margin;
              var beat = 0.0;
              for (final event in widget.events) {
                final duration = event.duration.asDouble;
                final slotWidth = _slotWidth(event);
                slots.add((left: x, width: slotWidth, start: beat));
                x += slotWidth;
                beat += duration;
              }
              final tail = x + 24;
              final duration = widget.bar.duration.asDouble;
              final end = beat + 1e-8 >= duration
                  ? x
                  : math.max(
                      tail + 32,
                      x + ((duration - beat) * 58).clamp(0.0, 280.0),
                    );
              final contentWidth = math.max(
                width,
                math.max(end, tail + 19) + _margin,
              );
              final measures = _groupMarkers(slots, x, end, beat, duration);

              return ScrollConfiguration(
                behavior: scrollBehavior.copyWith(
                  scrollbars: false,
                  dragDevices: {
                    ...scrollBehavior.dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: contentWidth > width,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: contentWidth,
                      height: _height,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _StaffPainter(
                                  _margin,
                                  end,
                                  _staffY,
                                  colors.outlineVariant,
                                  colors.primary,
                                  ratioStyle,
                                  measures,
                                  slots,
                                  widget.events,
                                  widget.tiesToNext,
                                ),
                              ),
                            ),
                          ),
                          for (final (index, slot) in slots.indexed)
                            Positioned(
                              left: slot.left + 2,
                              top: 25,
                              bottom: 13,
                              width: slot.width - 4,
                              child: _note(context, index),
                            ),
                          Positioned(
                            left: tail - 19,
                            top: _staffY - 19,
                            child: IconButton.outlined(
                              tooltip: '从声部末尾继续输入',
                              iconSize: 19,
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(38),
                                backgroundColor: colors.surface,
                              ),
                              onPressed: widget.onTail,
                              icon: const Icon(Icons.add),
                            ),
                          ),
                          if (slots.isEmpty && width > 225)
                            Positioned(
                              left: 66,
                              top: 31,
                              child: Text(
                                '点击节奏型输入',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  List<double> _groupMarkers(
    List<_NoteSlot> slots,
    double x,
    double end,
    double beat,
    double duration,
  ) {
    final markers = <double>[];
    var point = 0.0;
    for (final group in widget.bar.groups) {
      point += group * 4 / widget.bar.beatUnit;
      if (point >= duration - 1e-8) break;
      if (point >= beat) {
        markers.add(x + (end - x) * (point - beat) / (duration - beat));
        continue;
      }
      final index = slots.lastIndexWhere((slot) => slot.start <= point);
      final slot = slots[index];
      markers.add(
        slot.left +
            slot.width *
                (point - slot.start) /
                widget.events[index].duration.asDouble,
      );
    }
    return markers;
  }

  Widget _note(BuildContext context, int index) {
    final event = widget.events[index];
    final selected = widget.selected.contains(index);
    final colors = Theme.of(context).colorScheme;
    final caption = _durationText(event.duration);
    final kind = switch (event.kind) {
      RhythmEventKind.attack => '音符',
      RhythmEventKind.rest => '休止符',
      RhythmEventKind.tie => '延音',
    };
    final ratio = event.actual == event.normal
        ? ''
        : '，${event.actual}:${event.normal} 连音';
    final label = '第 ${index + 1} 个$kind，$caption 四分拍$ratio';
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: selected ? colors.primary : Colors.transparent),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: () => widget.onSelect(index),
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: selected
              ? colors.primaryContainer.withValues(alpha: 0.38)
              : Colors.transparent,
          shape: shape,
          child: InkWell(
            key: ValueKey('rhythm-editor-event-$index'),
            customBorder: shape,
            onTap: () => widget.onSelect(index),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconTheme.merge(
                  data: IconThemeData(
                    color: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                  child: RhythmNoteSymbol(event: event, size: 36),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 15,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      caption,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: selected
                            ? colors.onPrimaryContainer
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _durationText(RhythmPosition duration) => duration.denominator == 1
    ? '${duration.numerator}'
    : '${duration.numerator}/${duration.denominator}';

typedef _NoteSlot = ({double left, double width, double start});

class _StaffPainter extends CustomPainter {
  const _StaffPainter(
    this.left,
    this.right,
    this.y,
    this.lineColor,
    this.accent,
    this.ratioStyle,
    this.markers,
    this.slots,
    this.events,
    this.tiesToNext,
  );

  final double left;
  final double right;
  final double y;
  final Color lineColor;
  final Color accent;
  final TextStyle ratioStyle;
  final List<double> markers;
  final List<_NoteSlot> slots;
  final List<RhythmDraftEvent> events;
  final bool tiesToNext;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = lineColor;
    canvas.drawLine(Offset(left, y), Offset(right, y), line);
    for (final x in [left, right, ...markers]) {
      final height = x == left || x == right ? 11 : 5;
      canvas.drawLine(Offset(x, y - height), Offset(x, y + height), line);
    }

    final ink = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35;
    for (var i = 0; i < events.length; i++) {
      if (events[i].kind != RhythmEventKind.tie) continue;
      final start = i == 0 ? left : _head(i - 1) + 6;
      final end = _head(i) - 5;
      canvas.drawPath(
        Path()
          ..moveTo(start, y + 7)
          ..quadraticBezierTo((start + end) / 2, y + 19, end, y + 7),
        ink,
      );
    }
    if (tiesToNext && events.isNotEmpty) {
      final start = _head(events.length - 1) + 6;
      canvas.drawPath(
        Path()
          ..moveTo(start, y + 7)
          ..quadraticBezierTo((start + right) / 2, y + 18, right, y + 11),
        ink,
      );
    }
    for (var start = 0; start < events.length;) {
      final first = events[start];
      if (first.actual == first.normal || first.customDuration != null) {
        start++;
        continue;
      }
      var end = start + 1;
      while (end < events.length && end - start < first.actual) {
        final next = events[end];
        if (next.actual != first.actual ||
            next.normal != first.normal ||
            next.writtenDuration != first.writtenDuration ||
            next.customDuration != null) {
          break;
        }
        end++;
      }
      _drawRatio(canvas, ink, start, end, first);
      start = end;
    }
  }

  double _head(int index) => slots[index].left + slots[index].width / 2 - 4.5;

  void _drawRatio(
    Canvas canvas,
    Paint ink,
    int start,
    int end,
    RhythmDraftEvent event,
  ) {
    final from = _head(start) - 12;
    final to = _head(end - 1) + 12;
    final label = TextPainter(
      text: TextSpan(
        text: '${event.actual}:${event.normal}',
        style: ratioStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final x = (from + to - label.width) / 2;
    label.paint(canvas, Offset(x, 13 - label.height / 2));
    if (end - start == event.actual && x - 4 > from) {
      canvas.drawPath(
        Path()
          ..moveTo(from, 18)
          ..lineTo(from, 13)
          ..lineTo(x - 4, 13)
          ..moveTo(x + label.width + 4, 13)
          ..lineTo(to, 13)
          ..lineTo(to, 18),
        ink,
      );
    }
    label.dispose();
  }

  @override
  bool shouldRepaint(_StaffPainter oldDelegate) =>
      left != oldDelegate.left ||
      right != oldDelegate.right ||
      y != oldDelegate.y ||
      lineColor != oldDelegate.lineColor ||
      accent != oldDelegate.accent ||
      ratioStyle != oldDelegate.ratioStyle ||
      markers != oldDelegate.markers ||
      slots != oldDelegate.slots ||
      events != oldDelegate.events ||
      tiesToNext != oldDelegate.tiesToNext;
}
