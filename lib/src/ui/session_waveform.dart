import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:flutter/services.dart';
import 'package:waveform_pro/waveform_pro.dart';

import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../services/waveform_history.dart';

import 'rhythm_theme.dart';

class SessionWaveform extends StatefulWidget {
  const SessionWaveform({
    super.key,
    required this.history,
    required this.settings,
    required this.onsets,
    this.recording = false,
    this.practiceStartMs = 0,
    this.playbackPositionMs,
    this.onSeek,
    this.toolbarActions = const [],
  });
  final bool recording;
  final double practiceStartMs;
  final double? playbackPositionMs;
  final ValueChanged<double>? onSeek;
  final List<Widget> toolbarActions;
  final WaveformHistory history;
  final ValueListenable<MetronomeSettings> settings;
  final ValueListenable<List<OnsetEvent>> onsets;
  @override
  State<SessionWaveform> createState() => _SessionWaveformState();
}

class _SessionWaveformState extends State<SessionWaveform> {
  final viewport = WaveformController(
    minPixelsPerSample: 0.000001,
    maxPixelsPerSample: 20,
  );
  bool fit = true;
  int generation = -1;
  double gestureZoom = 1, gestureOffset = 0, gestureAnchor = 0;

  @override
  void initState() {
    super.initState();
    generation = widget.history.generation;
    widget.history.addListener(_changed);
    widget.settings.addListener(_changed);
    widget.onsets.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant SessionWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recording && !widget.recording) {
      fit = true;
    }
  }

  void _changed() {
    if (generation != widget.history.generation) {
      generation = widget.history.generation;
      fit = true;
      viewport.scrollOffset = 0;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.history.removeListener(_changed);
    widget.settings.removeListener(_changed);
    widget.onsets.removeListener(_changed);
    super.dispose();
  }

  double get maxScroll => math.max(
    0,
    widget.history.binCount * viewport.pixelsPerSample - viewport.viewportWidth,
  );
  void zoom(double factor, [double? anchor]) {
    if (widget.recording) return;
    final point = anchor ?? viewport.viewportWidth / 2;
    final old = viewport.pixelsPerSample;
    viewport.zoomIn(factor);
    viewport.scrollOffset =
        ((viewport.scrollOffset + point) * viewport.pixelsPerSample / old -
                point)
            .clamp(0, maxScroll);
    setState(() {
      fit = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        viewport.viewportWidth = constraints.maxWidth;
        viewport.attach(widget.history.binCount, 1000);
        if (widget.recording && widget.history.binCount > 0) {
          viewport.pixelsPerSample =
              constraints.maxWidth / math.min(5000, widget.history.binCount);
          viewport.scrollOffset = maxScroll;
          fit = false;
        } else if (fit && widget.history.binCount > 0) {
          viewport.resetZoom();
        }
        viewport.scrollOffset = viewport.scrollOffset.clamp(0, maxScroll);
        final seconds =
            viewport.viewportWidth / viewport.pixelsPerSample / 1000;
        final position = widget.playbackPositionMs;
        double? playheadX;
        if (position != null) {
          final x =
              (position - widget.settings.value.calibrationMs) *
                  viewport.pixelsPerSample -
              viewport.scrollOffset;
          // Calibration shifts the audio against the grid. At the ends of
          // the timeline, keep the playhead visible at the canvas edge.
          playheadX = x.clamp(
            viewport.scrollOffset == 0 ? 0.0 : double.negativeInfinity,
            viewport.scrollOffset == maxScroll
                ? viewport.viewportWidth
                : double.infinity,
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ...widget.toolbarActions,
                      ShadBadge.secondary(
                        child: Text(
                          widget.history.binCount == 0
                              ? '0.00 秒'
                              : '${widget.history.durationSeconds.toStringAsFixed(2)} 秒 · 视窗 ${seconds.toStringAsFixed(2)} 秒',
                          key: const Key('wave-duration'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                ShadTooltip(
                  builder: (_) => const Text('缩小'),
                  child: ShadIconButton.ghost(
                    key: const Key('wave-zoom-out'),
                    enabled: !widget.recording && widget.history.binCount > 0,
                    onPressed: () => zoom(0.5),
                    icon: const Icon(LucideIcons.zoomOut, size: 17),
                  ),
                ),
                ShadTooltip(
                  builder: (_) => const Text('放大'),
                  child: ShadIconButton.ghost(
                    key: const Key('wave-zoom-in'),
                    enabled: !widget.recording && widget.history.binCount > 0,
                    onPressed: () => zoom(2),
                    icon: const Icon(LucideIcons.zoomIn, size: 17),
                  ),
                ),
              ],
            ),
            Expanded(
              child: Listener(
                onPointerSignal: (event) {
                  if (widget.recording || event is! PointerScrollEvent) return;
                  if (HardwareKeyboard.instance.isControlPressed) {
                    zoom(
                      math.exp(-event.scrollDelta.dy * 0.003),
                      event.localPosition.dx,
                    );
                  } else {
                    setState(() {
                      fit = false;
                      viewport.scrollOffset =
                          (viewport.scrollOffset +
                                  event.scrollDelta.dy +
                                  event.scrollDelta.dx)
                              .clamp(0, maxScroll);
                    });
                  }
                },
                child: GestureDetector(
                  key: const Key('wave-canvas'),
                  onTapUp: widget.onSeek == null || widget.history.binCount == 0
                      ? null
                      : (details) => widget.onSeek!(
                          (details.localPosition.dx + viewport.scrollOffset) /
                                  viewport.pixelsPerSample +
                              widget.settings.value.calibrationMs,
                        ),
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: widget.recording
                      ? null
                      : (details) {
                          gestureZoom = viewport.pixelsPerSample;
                          gestureOffset = viewport.scrollOffset;
                          gestureAnchor = details.localFocalPoint.dx;
                        },
                  onScaleUpdate: widget.recording
                      ? null
                      : (details) => setState(() {
                          fit = false;
                          viewport.pixelsPerSample =
                              (gestureZoom * details.scale).clamp(
                                viewport.minPixelsPerSample,
                                viewport.maxPixelsPerSample,
                              );
                          viewport.attach(widget.history.binCount, 1000);
                          viewport.scrollOffset =
                              ((gestureOffset + gestureAnchor) *
                                          viewport.pixelsPerSample /
                                          gestureZoom -
                                      details.localFocalPoint.dx)
                                  .clamp(0, maxScroll);
                        }),
                  child: ClipRect(
                    child: widget.history.binCount == 0
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ShadBadge.secondary(
                                  child: Icon(
                                    LucideIcons.audioWaveform,
                                    size: 25,
                                  ),
                                ),
                                SizedBox(height: 10),
                                Text(
                                  '等待音频',
                                  style: TextStyle(color: RhythmColors.muted),
                                ),
                              ],
                            ),
                          )
                        : Column(
                            children: List.generate(
                              widget.history.channelCount,
                              (channel) => Expanded(
                                child: LayoutBuilder(
                                  builder: (context, size) {
                                    final settings = widget.settings.value;
                                    // Keep the grid anchored at zero; shift waveform and events together.
                                    final offset =
                                        viewport.scrollOffset +
                                        settings.calibrationMs *
                                            viewport.pixelsPerSample;
                                    return CustomPaint(
                                      size: Size(size.maxWidth, size.maxHeight),
                                      painter: WaveformPainter(
                                        data: widget.history.data(
                                          channel,
                                          pixelsPerBin:
                                              viewport.pixelsPerSample,
                                        ),
                                        style: WaveformStyle(
                                          waveColor: channel == 0
                                              ? RhythmColors.wave
                                              : RhythmColors.waveSecondary,
                                          minBarHeight: 0,
                                          fillWaveform: true,
                                        ),
                                        pixelsPerSample:
                                            viewport.pixelsPerSample,
                                        scrollOffset: offset,
                                        viewportWidth: size.maxWidth,
                                        cuePoints: const [],
                                      ),
                                      foregroundPainter: _Grid(
                                        settings,
                                        viewport.pixelsPerSample,
                                        viewport.scrollOffset,
                                        widget.onsets.value,
                                        channel,
                                        widget.practiceStartMs,
                                        widget.history.durationSeconds * 1000,
                                        playheadX,
                                        DefaultTextStyle.of(
                                          context,
                                        ).style.fontFamily,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            if (!widget.recording && maxScroll > 0)
              RhythmSlider(
                key: const Key('wave-scroll'),
                max: math.max(1, maxScroll),
                value: viewport.scrollOffset,
                onChanged: (value) => setState(() {
                  fit = false;
                  viewport.scrollOffset = value;
                }),
              ),
          ],
        );
      },
    );
  }
}

class _Grid extends CustomPainter {
  _Grid(
    this.settings,
    this.scale,
    this.offset,
    this.onsets,
    this.channel,
    this.practiceStartMs,
    this.durationMs,
    this.playheadX,
    this.fontFamily,
  );
  final MetronomeSettings settings;
  final double scale, offset;
  final List<OnsetEvent> onsets;
  final int channel;
  final double practiceStartMs, durationMs;
  final double? playheadX;
  final String? fontFamily;
  @override
  void paint(Canvas canvas, Size size) {
    if (practiceStartMs > 0) {
      final end = (practiceStartMs - settings.calibrationMs) * scale - offset;
      canvas.drawRect(
        Rect.fromLTRB(0, 0, end.clamp(0, size.width), size.height),
        Paint()..color = RhythmColors.warning.withValues(alpha: .07),
      );
      if (end >= 0 && end < size.width) {
        canvas.drawLine(
          Offset(end, 0),
          Offset(end, size.height),
          Paint()
            ..color = RhythmColors.wave
            ..strokeWidth = 2,
        );
        final label = TextPainter(
          text: const TextSpan(
            text: '正式开始 · 预备拍不计分',
            style: TextStyle(fontSize: 10, color: RhythmColors.accent),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        label.paint(canvas, Offset(end + 3, 34));
      }
    }
    void lines(double beats, Color color, double width) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = width;
      final changes = settings.tempoChanges;
      for (var i = 0; i <= changes.length; i++) {
        final start = i == 0 ? practiceStartMs : changes[i - 1].timeMs;
        final end = i == changes.length ? double.infinity : changes[i].timeMs;
        if (end <= offset / scale ||
            (i > 0 && start * scale - offset >= size.width)) {
          continue;
        }
        final bpm = i == 0 ? settings.bpm : changes[i - 1].bpm;
        final interval = beats * settings.beatDurationAt(bpm);
        if (interval * scale < 8) continue;
        final first = ((offset / scale - start) / interval).ceil();
        for (var n = i == 0 ? first : math.max(0, first); ; n++) {
          final time = start + n * interval;
          final x = time * scale - offset;
          if (x >= size.width || time >= end - 1e-7) break;
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
      }
    }

    lines(
      settings.subdivision.factor,
      RhythmColors.muted.withValues(alpha: .14),
      1,
    );
    lines(1, RhythmColors.waveSecondary.withValues(alpha: .26), 1);
    lines(
      settings.beatsPerBar.toDouble(),
      RhythmColors.waveSecondary.withValues(alpha: .42),
      2,
    );
    final tickMs = math
        .pow(10, (math.log(90 / scale) / math.ln10).ceil())
        .toDouble();
    for (
      var time = (offset / scale / tickMs).ceil() * tickMs;
      time * scale - offset < size.width;
      time += tickMs
    ) {
      final label = TextPainter(
        text: TextSpan(
          text: '${(time / 1000).toStringAsFixed(2)} s',
          style: TextStyle(
            fontSize: 10,
            color: RhythmColors.muted,
            fontFamily: fontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(time * scale - offset + 2, size.height - 14));
    }
    int lo = 0, hi = onsets.length;
    final startMs = offset / scale;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (onsets[mid].timestampMs < startMs) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var index = lo; index < onsets.length; index++) {
      final onset = onsets[index];
      if (onset.timestampMs > startMs + size.width / scale) break;
      final x = onset.timestampMs * scale - offset;
      if (x < 0 || x > size.width) continue;
      final paint = Paint()
        ..color = onset.isMerged
            ? RhythmColors.muted
            : onset.isOnTime
            ? RhythmColors.success
            : onset.deltaMs < 0
            ? RhythmColors.warning
            : RhythmColors.danger;
      canvas.drawLine(Offset(x, 15), Offset(x, size.height), paint);
      canvas.drawCircle(Offset(x, size.height / 2), 4, paint);
    }
    final label = TextPainter(
      text: TextSpan(
        text:
            '声道 ${channel + 1}  ·  ${(offset / scale / 1000).toStringAsFixed(2)} s',
        style: TextStyle(
          fontSize: 11,
          color: RhythmColors.muted,
          fontFamily: fontFamily,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, const Offset(4, 1));
    if (channel == 0) _paintTempos(canvas, size);
    final x = playheadX;
    if (x == null || x < 0 || x > size.width || size.width < 2) return;
    final lineX = x.clamp(1.0, size.width - 1);
    final playhead = Paint()
      ..color = RhythmColors.danger
      ..strokeWidth = 2;
    canvas.drawLine(Offset(lineX, 0), Offset(lineX, size.height), playhead);
    if (channel == 0) {
      canvas.drawPath(
        Path()
          ..moveTo(lineX - 5, 0)
          ..lineTo(lineX + 5, 0)
          ..lineTo(lineX, 7)
          ..close(),
        playhead,
      );
    }
  }

  void _paintTempos(Canvas canvas, Size size) {
    final changes = settings.tempoChanges;
    final separator = Paint()
      ..color = RhythmColors.accent.withValues(alpha: .7)
      ..strokeWidth = 1.5;
    final background = Paint()..color = RhythmColors.surface;
    for (var i = 0; i <= changes.length; i++) {
      final startMs = i == 0 ? practiceStartMs : changes[i - 1].timeMs;
      final endMs = i == changes.length
          ? durationMs
          : math.min(durationMs, changes[i].timeMs);
      if (startMs >= endMs) break;
      final start = startMs * scale - offset;
      final end = endMs * scale - offset;
      if (end <= 0 || start >= size.width) continue;
      if (i > 0 && start >= 0) {
        canvas.drawLine(
          Offset(start, 0),
          Offset(start, size.height),
          separator,
        );
      }
      final bpm = i == 0 ? settings.bpm : changes[i - 1].bpm;
      final label = TextPainter(
        text: TextSpan(
          text: '${bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : 1)} BPM',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: RhythmColors.accent,
            fontFamily: fontFamily,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final left = math.max(0.0, start) + 4;
      if (left + label.width + 8 <= math.min(end, size.width)) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, 16, label.width + 8, label.height + 4),
            const Radius.circular(3),
          ),
          background,
        );
        label.paint(canvas, Offset(left + 4, 18));
      }
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _Grid oldDelegate) => true;
}
