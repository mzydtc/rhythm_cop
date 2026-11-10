import 'dart:math' as math;

import 'package:flutter/material.dart';

class ComboCelebration extends StatefulWidget {
  const ComboCelebration({super.key, required this.combo, required this.child});

  final int combo;
  final Widget child;

  @override
  State<ComboCelebration> createState() => _ComboCelebrationState();
}

class _ComboCelebrationState extends State<ComboCelebration>
    with SingleTickerProviderStateMixin {
  static const _threshold = 10;
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 760),
  );

  @override
  void didUpdateWidget(ComboCelebration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.combo == oldWidget.combo) return;
    if (widget.combo <= _threshold) {
      _animation.reset();
    } else if (widget.combo > oldWidget.combo) {
      _animation.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(
          child: ExcludeSemantics(
            child: AnimatedBuilder(
              animation: _animation,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${widget.combo} 连击',
                    style: const TextStyle(
                      color: Color(0xFFF4FCFF),
                      fontSize: 84,
                      fontWeight: FontWeight.w900,
                      height: 1.15,
                      shadows: [
                        Shadow(color: Color(0xFF15143E), offset: Offset(3, 5)),
                        Shadow(color: Color(0xFF15143E), blurRadius: 8),
                        Shadow(color: Color(0xFF22C9FF), blurRadius: 20),
                        Shadow(color: Color(0xFF9560FF), blurRadius: 34),
                      ],
                    ),
                  ),
                ),
              ),
              builder: (context, label) {
                if (!_animation.isAnimating) return const SizedBox.shrink();
                final progress = _animation.value;
                final fade = 1 - const Interval(.55, 1).transform(progress);
                final pop = Curves.easeOutBack.transform(
                  const Interval(0, .28).transform(progress),
                );
                return RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (!reduceMotion)
                        CustomPaint(
                          painter: _ComboLightning(
                            progress,
                            fade,
                            widget.combo,
                          ),
                        ),
                      Center(
                        child: Opacity(
                          opacity: reduceMotion ? 1 : fade,
                          child: Transform.rotate(
                            angle: reduceMotion ? 0 : -.10,
                            child: Transform.scale(
                              scale: reduceMotion ? 1 : .78 + .22 * pop,
                              child: label,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ComboLightning extends CustomPainter {
  const _ComboLightning(this.progress, this.fade, this.combo);

  final double progress;
  final double fade;
  final int combo;
  static const _cyan = Color(0xFF27DDFF);
  static const _violet = Color(0xFF8D55FF);
  static const _gold = Color(0xFFFFCC78);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final center = bounds.center;
    final unit = size.shortestSide;
    final impact = 1 - Curves.easeOut.transform(progress);
    final paint = Paint();
    canvas.drawRect(
      bounds,
      paint
        ..shader = RadialGradient(
          radius: .75,
          colors: [
            const Color(0xFF182252).withValues(alpha: .54 * fade),
            const Color(0xFF101333).withValues(alpha: .28 * fade),
          ],
        ).createShader(bounds),
    );
    final bloom = Rect.fromCircle(center: center, radius: unit * .46);
    canvas.drawCircle(
      center,
      unit * .46,
      paint
        ..shader = RadialGradient(
          colors: [
            _cyan.withValues(alpha: .29 * impact),
            _violet.withValues(alpha: .15 * impact),
            _violet.withValues(alpha: 0),
          ],
          stops: const [0, .5, 1],
        ).createShader(bloom),
    );
    paint.shader = null;

    final random = math.Random(combo);
    final spread = Curves.easeOutCubic.transform(progress);
    final ring = Rect.fromCenter(
      center: center,
      width: unit * (.28 + 1.55 * spread),
      height: unit * (.12 + .85 * spread),
    );
    canvas.drawOval(
      ring,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 + 3 * impact
        ..shader = SweepGradient(
          colors: [
            _cyan.withValues(alpha: .85 * impact),
            _violet.withValues(alpha: .25 * impact),
            _gold.withValues(alpha: .68 * impact),
            _violet.withValues(alpha: .25 * impact),
            _cyan.withValues(alpha: .85 * impact),
          ],
        ).createShader(ring),
    );
    paint.shader = null;

    final direction = combo.isEven ? 1 : -1;
    final left = Offset(
      -size.width * .06,
      size.height * (.5 + .34 * direction),
    );
    final right = Offset(
      size.width * 1.06,
      size.height * (.5 - .34 * direction),
    );
    final reach =
        .22 +
        .78 *
            Curves.easeOut.transform(
              const Interval(0, .22).transform(progress),
            );
    final points = _jaggedPoints(
      Offset.lerp(center, left, reach)!,
      Offset.lerp(center, right, reach)!,
      random,
      segments: 20,
      roughness: unit * .075,
    );
    final arcAlpha = fade * (.34 + .66 * impact);
    for (var i = 2; i < points.length - 2; i += 3) {
      final origin = points[i];
      final sign = i.isEven ? 1 : -1;
      final end =
          origin +
          Offset(
            direction * sign * unit * (.07 + .26 * random.nextDouble()),
            sign * unit * (.15 + .28 * random.nextDouble()),
          );
      _drawArc(
        canvas,
        _jaggedPoints(origin, end, random, segments: 6, roughness: unit * .042),
        color: i.isEven ? _cyan : _violet,
        width: 1.4,
        alpha: arcAlpha * .72,
      );
    }
    _drawArc(canvas, points, color: _cyan, width: 3.2, alpha: arcAlpha);

    paint.strokeCap = StrokeCap.round;
    for (var i = 0; i < 40; i++) {
      final angle = i * 2.39996;
      final velocity = Offset(math.cos(angle) * 1.55, math.sin(angle));
      final distance =
          unit * (.06 + (.18 + random.nextDouble() * .48) * spread);
      final head = center + velocity * distance;
      final tail = head - velocity * ((4 + random.nextDouble() * 19) * fade);
      final color = i % 3 == 0 ? _gold : _cyan;
      canvas.drawLine(
        head,
        tail,
        paint
          ..strokeWidth = 1.4 + 2.2 * impact
          ..color = color.withValues(alpha: .86 * fade),
      );
    }
  }

  List<Offset> _jaggedPoints(
    Offset start,
    Offset end,
    math.Random random, {
    required int segments,
    required double roughness,
  }) {
    final delta = end - start;
    final normal = Offset(-delta.dy, delta.dx) / delta.distance;
    return [
      start,
      for (var i = 1; i < segments; i++)
        start +
            delta * (i / segments) +
            normal * ((random.nextDouble() - .5) * roughness),
      end,
    ];
  }

  void _drawArc(
    Canvas canvas,
    List<Offset> points, {
    required Color color,
    required double width,
    required double alpha,
  }) {
    final path = Path()..addPolygon(points, false);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = width * 6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8)
        ..color = color.withValues(alpha: alpha * .75),
    );
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = width * 2.2
        ..maskFilter = null
        ..color = color.withValues(alpha: alpha * .7),
    );
    canvas.drawPath(
      path,
      paint
        ..strokeWidth = width
        ..color = const Color(0xFFF0FCFF).withValues(alpha: alpha),
    );
  }

  @override
  bool shouldRepaint(_ComboLightning oldDelegate) =>
      progress != oldDelegate.progress || combo != oldDelegate.combo;
}
