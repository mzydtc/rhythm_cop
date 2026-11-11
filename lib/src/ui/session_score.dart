import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/rhythm_score.dart';
import '../services/score_loader.dart';
import '../services/score_renderer.dart';
import 'rhythm_theme.dart';

class SessionScore extends StatefulWidget {
  const SessionScore({
    super.key,
    required this.score,
    required this.source,
    required this.timeline,
    required this.settings,
    required this.onsets,
    required this.positionMs,
    required this.durationMs,
    this.onSeek,
  });

  final RhythmScore score;
  final PlaybackScoreSource? source;
  final ({List<double> targetsMs, double endMs}) timeline;
  final MetronomeSettings settings;
  final List<OnsetEvent> onsets;
  final double? positionMs;
  final double durationMs;
  final ValueChanged<double>? onSeek;

  @override
  State<SessionScore> createState() => _SessionScoreState();
}

class _SessionScoreState extends State<SessionScore> {
  late final _rhythmSheet = _ScoreSheet.rhythm(widget.score, widget.settings);
  late final _notation = widget.source == null ? null : _renderNotation();
  List<OnsetEvent>? _onsets;
  Map<double, OnsetEvent> _marks = {};

  Future<_ScoreSheet?> _renderNotation() async {
    try {
      final rendered = await const AlphaTabScoreRenderer().renderForPlayback(
        widget.source!,
        widget.score,
      );
      return _ScoreSheet.engraved(rendered);
    } on Exception {
      return null;
    }
  }

  int _targetAt(double timeMs) {
    final targets = widget.timeline.targetsMs;
    int low = 0, high = targets.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (targets[middle] <= timeMs + 1e-7) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(_onsets, widget.onsets)) {
      _onsets = widget.onsets;
      _marks = {
        for (final event in widget.onsets)
          if (!event.isMerged && event.kind != OnsetKind.extra)
            event.targetTimestampMs: event,
      };
    }
    final time =
        (widget.positionMs ?? double.negativeInfinity) -
        widget.settings.calibrationMs;
    final target = _targetAt(time);
    return FutureBuilder<_ScoreSheet?>(
      future: _notation,
      builder: (context, snapshot) {
        final sheet = snapshot.data ?? _rhythmSheet;
        if (sheet.pages.isEmpty) {
          return Center(
            child: Text(
              snapshot.connectionState == ConnectionState.waiting
                  ? '正在加载谱例…'
                  : '此谱例没有需要评分的音符',
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
              child: Wrap(
                spacing: 14,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (snapshot.data == null) const Text('节奏谱'),
                  const _ScoreLegend(RhythmColors.success, '准时'),
                  const _ScoreLegend(RhythmColors.danger, '偏差或漏弹'),
                  if (widget.score.repeats > 1 && sheet.anchors.isNotEmpty)
                    Text(
                      '第 ${math.max(0, target) ~/ sheet.anchors.length + 1} 轮',
                    ),
                ],
              ),
            ),
            Expanded(
              child: _ScoreViewport(
                key: ObjectKey(sheet),
                sheet: sheet,
                currentTarget: target,
                cursor: time < widget.timeline.endMs ? target : -1,
                targetsMs: widget.timeline.targetsMs,
                marks: _marks,
                calibrationMs: widget.settings.calibrationMs,
                durationMs: widget.durationMs,
                onSeek: widget.onSeek,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ScoreLegend extends StatelessWidget {
  const _ScoreLegend(this.color, this.label);

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 8, color: color),
      const SizedBox(width: 5),
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: RhythmColors.muted),
      ),
    ],
  );
}

class _ScoreViewport extends StatefulWidget {
  const _ScoreViewport({
    super.key,
    required this.sheet,
    required this.currentTarget,
    required this.cursor,
    required this.targetsMs,
    required this.marks,
    required this.calibrationMs,
    required this.durationMs,
    required this.onSeek,
  });

  final _ScoreSheet sheet;
  final int currentTarget, cursor;
  final List<double> targetsMs;
  final Map<double, OnsetEvent> marks;
  final double calibrationMs, durationMs;
  final ValueChanged<double>? onSeek;

  @override
  State<_ScoreViewport> createState() => _ScoreViewportState();
}

class _ScoreViewportState extends State<_ScoreViewport> {
  final _scroll = ScrollController();
  (int, double, double)? _followed;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final sheet = widget.sheet;
      final count = sheet.anchors.length;
      final cursor = widget.cursor < 0
          ? null
          : sheet.anchors[widget.cursor % count];
      final current = math.max(widget.currentTarget, 0);
      final repeatOffset = count == 0 ? 0 : (current ~/ count) * count;
      final pass = count == 0 ? 0 : sheet.passes[current % count];
      final width = constraints.maxWidth;
      double pageHeight(int index) {
        final page = sheet.pages[index];
        return page.height * width / page.width;
      }

      final follow = (widget.cursor, width, constraints.maxHeight);
      if (_followed != follow) {
        _followed = follow;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients || _followed != follow) return;
          if (cursor == null) {
            if (widget.currentTarget < 0) _scroll.jumpTo(0);
            return;
          }
          final scale = width / sheet.pages[cursor.page].width;
          var pageTop = 0.0;
          for (var i = 0; i < cursor.page; i++) {
            pageTop += pageHeight(i);
          }
          final top = pageTop + cursor.top * scale;
          final bottom = pageTop + cursor.bottom * scale + 12;
          final viewport = _scroll.position.viewportDimension;
          if (top >= _scroll.offset && bottom <= _scroll.offset + viewport) {
            return;
          }
          final offset = bottom - top > viewport
              ? top
              : (top + bottom - viewport) / 2;
          _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
        });
      }

      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            key: const Key('session-score-pages'),
            controller: _scroll,
            padding: EdgeInsets.zero,
            itemCount: sheet.pages.length,
            itemExtentBuilder: (index, _) => pageHeight(index),
            itemBuilder: (context, index) {
              final page = sheet.pages[index];
              final height = pageHeight(index);
              final scale = width / page.width;
              return ColoredBox(
                color: Colors.white,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (page.image case final bytes?)
                      Image.memory(bytes, fit: BoxFit.fill)
                    else
                      CustomPaint(painter: _RhythmStaffPainter(page, scale)),
                    if (cursor?.page == index)
                      Positioned(
                        key: ValueKey('score-cursor-${widget.cursor}'),
                        left: cursor!.x * scale - 4,
                        top: cursor.top * scale,
                        width: 8,
                        height: (cursor.bottom - cursor.top) * scale,
                        child: const IgnorePointer(child: _ScoreCursor()),
                      ),
                    for (final MapEntry(key: anchor, value: indices)
                        in page.notes.entries)
                      _noteMarker(
                        anchor,
                        repeatOffset +
                            indices.lastWhere(
                              (index) => sheet.passes[index] <= pass,
                              orElse: () => indices.first,
                            ),
                        scale,
                        height,
                        (page.noteWidths[anchor]! * scale).clamp(0.0, 16.0),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    },
  );

  Widget _noteMarker(
    ScoreRenderAnchor anchor,
    int index,
    double scale,
    double height,
    double width,
  ) {
    final target = widget.targetsMs[index];
    final mark = widget.marks[target];
    final seekTime = math.max(0.0, target + widget.calibrationMs);
    final seek = seekTime <= widget.durationMs ? widget.onSeek : null;
    if (mark == null && seek == null) return const SizedBox.shrink();
    final top = anchor.top * scale;
    final dotY = math.min(anchor.bottom * scale + 7, height - 5);
    final label = switch (mark) {
      null => '点击定位到此音符',
      OnsetEvent(kind: OnsetKind.missed) => '漏弹',
      OnsetEvent(:final isOnTime, :final deltaMs) =>
        '${isOnTime
                ? '准时'
                : deltaMs < 0
                ? '偏早'
                : '偏晚'} · '
            '${deltaMs.abs().toStringAsFixed(1)} ms',
    };
    return Positioned(
      left: anchor.x * scale - width / 2,
      top: top,
      width: width,
      height: math.max(8, dotY - top + 4),
      child: Tooltip(
        message: label,
        child: MouseRegion(
          cursor: seek == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: seek == null ? null : () => seek(seekTime),
            child: mark == null
                ? const SizedBox.expand()
                : Align(
                    alignment: Alignment.bottomCenter,
                    child: Icon(
                      Icons.circle,
                      key: ValueKey('score-mark-$index'),
                      size: math.min(8, width),
                      color: mark.isOnTime
                          ? RhythmColors.success
                          : RhythmColors.danger,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _ScoreCursor extends StatelessWidget {
  const _ScoreCursor();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: RhythmColors.accent.withValues(alpha: .25),
      border: const Border(
        left: BorderSide(color: RhythmColors.accent, width: 2),
      ),
    ),
  );
}

class _ScoreSheet {
  _ScoreSheet(this.pages, this.anchors) {
    ScoreRenderAnchor? previous;
    var pass = 0;
    for (final (index, anchor) in anchors.indexed) {
      if (previous != null &&
          (anchor.page < previous.page ||
              (anchor.page == previous.page &&
                  (anchor.top < previous.top ||
                      (anchor.top == previous.top &&
                          anchor.x <= previous.x))))) {
        pass++;
      }
      passes.add(pass);
      (pages[anchor.page].notes[anchor] ??= []).add(index);
      previous = anchor;
    }
    for (final page in pages) {
      final notes = page.notes.keys.toList()
        ..sort((a, b) {
          final byRow = a.top.compareTo(b.top);
          return byRow == 0 ? a.x.compareTo(b.x) : byRow;
        });
      for (final (index, anchor) in notes.indexed) {
        final before = index == 0 ? null : notes[index - 1];
        final after = notes.elementAtOrNull(index + 1);
        page.noteWidths[anchor] = math.min(
          before?.top == anchor.top ? anchor.x - before!.x : double.infinity,
          after?.top == anchor.top ? after!.x - anchor.x : double.infinity,
        );
      }
    }
  }

  factory _ScoreSheet.engraved(RenderedScore score) => _ScoreSheet([
    for (final page in score.pages)
      _ScorePage(page.width, page.height, image: page.bytes),
  ], score.anchors);

  /// Reconstructs a single-line rhythm staff from the archived attack positions.
  factory _ScoreSheet.rhythm(RhythmScore score, MetronomeSettings settings) {
    final pages = <_ScorePage>[];
    final anchors = <ScoreRenderAnchor>[];
    const width = 800.0, rowHeight = 110.0;
    const rowsPerPage = 8, notesPerRow = 14;
    final nominalBar = settings.beatsPerBar * 4 / settings.beatUnit;
    var measure = 0;
    var note = 0;
    while (note < score.attacks.length) {
      final first = score.attacks[note].asDouble;
      while (measure + 1 < score.measures.length &&
          score.measures[measure + 1].start.asDouble <= first) {
        measure++;
      }
      final bar = score.measures.elementAtOrNull(measure);
      final start =
          bar?.start.asDouble ?? (first / nominalBar).floor() * nominalBar;
      final end = start + (bar?.duration.asDouble ?? nominalBar);
      final number = bar?.number ?? '${(first / nominalBar).floor() + 1}';
      final rowStart = note;
      do {
        note++;
      } while (note < score.attacks.length &&
          note - rowStart < notesPerRow &&
          score.attacks[note].asDouble < end - 1e-9);
      final next = score.attacks.elementAtOrNull(note)?.asDouble ?? end;
      final span = math.max(1e-9, math.min(end, next) - first);
      if (pages.isEmpty || pages.last.rows.length == rowsPerPage) {
        pages.add(_ScorePage(width, 0));
      }
      final page = pages.last;
      final y = page.height;
      page.rows.add(number);
      page.height += rowHeight;
      final notes = note - rowStart;
      for (var i = 0; i < notes; i++) {
        final position = score.attacks[rowStart + i].asDouble;
        final phase = (position - first) / span;
        anchors.add((
          page: pages.length - 1,
          x: 58 + i * 34 + phase * (width - 90 - (notes - 1) * 34),
          top: y + 28,
          bottom: y + 75,
        ));
      }
    }
    return _ScoreSheet(pages, anchors);
  }

  final List<_ScorePage> pages;
  final List<ScoreRenderAnchor> anchors;
  final List<int> passes = [];
}

class _ScorePage {
  _ScorePage(this.width, this.height, {this.image});

  final double width;
  double height;
  final Uint8List? image;
  final rows = <String>[];
  final notes = <ScoreRenderAnchor, List<int>>{};
  final noteWidths = <ScoreRenderAnchor, double>{};
}

class _RhythmStaffPainter extends CustomPainter {
  const _RhythmStaffPainter(this.page, this.scale);

  final _ScorePage page;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(scale);
    final ink = Paint()..color = RhythmColors.ink;
    for (final (index, number) in page.rows.indexed) {
      final y = index * 110.0 + 56;
      canvas.drawLine(Offset(28, y), Offset(page.width - 24, y), ink);
      canvas.drawLine(Offset(28, y - 10), Offset(28, y + 10), ink);
      canvas.drawLine(
        Offset(page.width - 24, y - 10),
        Offset(page.width - 24, y + 10),
        ink,
      );
      final label = TextPainter(
        text: TextSpan(
          text: number,
          style: const TextStyle(fontSize: 16, color: RhythmColors.muted),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(28, y - 38));
      label.dispose();
    }
    for (final anchor in page.notes.keys) {
      final y = anchor.top + 28;
      canvas.drawOval(
        Rect.fromCenter(center: Offset(anchor.x, y), width: 16, height: 11),
        ink,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RhythmStaffPainter oldDelegate) =>
      oldDelegate.page != page || oldDelegate.scale != scale;
}
