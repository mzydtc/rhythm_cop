import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/rhythm_score.dart';
import '../services/cloud_score.dart';
import '../services/rhythm_analyzer.dart';
import '../services/score_loader.dart';
import '../services/score_renderer.dart';
import 'rhythm_theme.dart';
import 'timing_mark_color.dart';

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
    this.recording = false,
    this.expanded = false,
    this.displayedRepeats,
    this.scale,
    this.onSeek,
    this.cloud,
  });

  final RhythmScore score;
  final PlaybackScoreSource? source;
  final CloudScore? cloud;
  final ({List<double> targetsMs, double endMs}) timeline;
  final MetronomeSettings settings;
  final List<OnsetEvent> onsets;
  final double? positionMs;
  final double durationMs;
  final bool recording, expanded;
  final int? displayedRepeats;
  final double? scale;
  final ValueChanged<double>? onSeek;

  @override
  State<SessionScore> createState() => _SessionScoreState();
}

class _SessionScoreState extends State<SessionScore> {
  static final _renderedScores = Expando<Future<_ScoreSheet>>();
  late final _renderer = AlphaTabScoreRenderer(cloud: widget.cloud);
  late final _rhythmSheet = _ScoreSheet.rhythm(widget.score, widget.settings);
  late final _prepared = _preparedNotation();
  late final _notation = _notationForTake();
  List<OnsetEvent>? _onsets;
  final _marks = <double, OnsetEvent>{};

  _ScoreSheet? _preparedNotation() {
    final source = widget.source;
    if (source == null) return null;
    final rendered = _renderer.preparedPlayback(
      source,
      widget.score,
    );
    return rendered == null
        ? null
        : _ScoreSheet.engraved(rendered, widget.score.attacks.length);
  }

  Future<_ScoreSheet>? _notationForTake() {
    final source = widget.source;
    if (source == null || _prepared != null) return null;
    if (widget.cloud != null) return _renderNotation(source, widget.score);
    return _renderedScores[source.bytes] ??= _renderNotation(
      source,
      widget.score,
    );
  }

  Future<_ScoreSheet> _renderNotation(
    PlaybackScoreSource source,
    RhythmScore score,
  ) async {
    final rendered = await _renderer.renderForPlayback(
      source,
      score,
      usePracticeTempo: true,
    );
    return _ScoreSheet.engraved(rendered, score.attacks.length);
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
    _updateMarks();
    final time =
        (widget.positionMs ?? double.negativeInfinity) -
        widget.settings.calibrationMs;
    final target = _targetAt(time);
    return FutureBuilder<_ScoreSheet>(
      future: _notation,
      initialData: _prepared,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final sheet = snapshot.data ?? _rhythmSheet;
        if (sheet.pages.isEmpty) {
          return Center(child: Text(loading ? '正在加载谱例…' : '此谱例没有需要评分的音符'));
        }
        final repeats = math.max(
          1,
          widget.displayedRepeats ?? widget.score.repeats,
        );
        final notesPerPass = sheet.anchors.length;
        final pass = notesPerPass == 0
            ? 1
            : math.min(repeats, math.max(0, target) ~/ notesPerPass + 1);
        final bpm = widget.settings.bpmAt(widget.positionMs ?? 0);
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
                  Text(
                    '节拍器 ${bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : 1)} BPM · '
                    '${widget.settings.beatsPerBar}/${widget.settings.beatUnit}',
                  ),
                  if (snapshot.error case final error?)
                    Tooltip(
                      message: error is FormatException
                          ? error.message
                          : '无法读取原谱',
                      child: const Text('原谱加载失败 · 节奏谱'),
                    )
                  else if (loading)
                    const Text('正在加载原谱…')
                  else if (snapshot.data == null)
                    const Text('节奏谱'),
                  if (sheet.unmapped > 0)
                    Text(
                      sheet.unmapped == sheet.anchors.length
                          ? '原谱暂无法定位音符'
                          : '${sheet.unmapped} 个音符无法定位',
                    ),
                  if (repeats > 1)
                    Text(
                      widget.recording
                          ? '第 $pass 轮'
                          : '第 $pass 轮 / 共 $repeats 轮',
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
                toleranceMs: widget.settings.toleranceMs,
                durationMs: widget.durationMs,
                recording: widget.recording,
                expanded: widget.expanded,
                scale: widget.scale,
                repeats: repeats,
                onSeek: widget.onSeek,
              ),
            ),
          ],
        );
      },
    );
  }

  void _updateMarks() {
    final events = widget.onsets;
    final previous = _onsets;
    if (identical(events, previous)) return;
    // Capture appends events; switching to a reanalysis replaces the sequence.
    final priorCount = previous?.length ?? 0;
    final appending =
        priorCount > 0 &&
        events.length >= priorCount &&
        identical(events.first, previous!.first) &&
        identical(events[priorCount - 1], previous.last);
    if (!appending) _marks.clear();
    for (
      var index = appending ? priorCount : 0;
      index < events.length;
      index++
    ) {
      final event = events[index];
      if (!event.isMerged && event.kind != OnsetKind.extra) {
        _marks[event.targetTimestampMs] = event;
      }
    }
    _onsets = events;
  }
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
    required this.toleranceMs,
    required this.durationMs,
    required this.recording,
    required this.expanded,
    required this.scale,
    required this.repeats,
    required this.onSeek,
  });

  final _ScoreSheet sheet;
  final int currentTarget, cursor;
  final List<double> targetsMs;
  final Map<double, OnsetEvent> marks;
  final double calibrationMs, toleranceMs, durationMs;
  final bool recording, expanded;
  final double? scale;
  final int repeats;
  final ValueChanged<double>? onSeek;

  @override
  State<_ScoreViewport> createState() => _ScoreViewportState();
}

class _ScoreViewportState extends State<_ScoreViewport> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _horizontal = ScrollController(keepScrollOffset: false);
  double? _recordedWidth;
  ({int item, double system, double width, double viewport, bool recording})?
  _followed;

  @override
  void dispose() {
    _scroll.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final sheet = widget.sheet;
      final count = sheet.anchors.length;
      final active = widget.cursor;
      final cursor = active < 0 ? null : sheet.anchors[active % count];
      final pageCount = sheet.pages.length;
      final cursorRepeat = active < 0 ? -1 : active ~/ count;
      final cursorItem = cursor == null
          ? -1
          : cursorRepeat * pageCount + cursor.page;
      final current = math.max(widget.currentTarget, 0);
      final currentRepeat = count == 0 ? 0 : current ~/ count;
      final fittedWidth = widget.scale != null
          ? sheet.pages.first.width * widget.scale!
          : widget.expanded
          ? constraints.maxWidth
          : sheet.recordingWidth(constraints.biggest);
      if (widget.recording && fittedWidth > 0) _recordedWidth ??= fittedWidth;
      final width = _recordedWidth ?? fittedWidth;
      final heights = [
        for (final page in sheet.pages) page.height * width / page.width,
      ];
      final gap = widget.expanded ? 12.0 : 6.0;
      final headingHeight = widget.repeats > 1 ? 32.0 : 0.0;
      final offsets = <double>[headingHeight];
      for (final height in heights) {
        offsets.add(offsets.last + height + gap);
      }
      final repeatHeight = offsets.last;
      final systemTop = cursor == null
          ? 0.0
          : sheet.pages[cursor.page].systemTop(cursor);
      final follow = (
        item: cursorItem,
        system: systemTop,
        width: width,
        viewport: constraints.maxHeight,
        recording: widget.recording,
      );
      final previous = _followed;

      if (previous != follow) {
        _followed = follow;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients || _followed != follow) return;
          if (previous?.recording == true && !widget.recording) return;
          if (cursor == null) {
            if (widget.currentTarget < 0 && _scroll.offset != 0) {
              _scroll.jumpTo(0);
            }
            return;
          }
          final scale = width / sheet.pages[cursor.page].width;
          if (_horizontal.hasClients) {
            final x = cursor.x * scale;
            final offset = _horizontal.offset;
            if (x < offset + 8 || x > offset + constraints.maxWidth - 8) {
              _horizontal.jumpTo(
                (x - constraints.maxWidth / 2).clamp(
                  0.0,
                  _horizontal.position.maxScrollExtent,
                ),
              );
            }
          }
          final pageTop = cursorRepeat * repeatHeight + offsets[cursor.page];
          final top = pageTop + systemTop * scale;
          final bottom = pageTop + cursor.bottom * scale + 12;
          final viewport = _scroll.position.viewportDimension;
          final currentOffset = _scroll.offset;
          if (!widget.recording &&
              top >= currentOffset &&
              bottom <= currentOffset + viewport) {
            return;
          }
          final offset = widget.recording || bottom - top > viewport
              ? top
              : (top + bottom - viewport) / 2;
          final next = offset.clamp(0.0, _scroll.position.maxScrollExtent);
          if ((next - currentOffset).abs() < 1) return;
          if (widget.recording &&
              previous?.recording == true &&
              next > currentOffset &&
              next - currentOffset < viewport &&
              !MediaQuery.disableAnimationsOf(context)) {
            _scroll.animateTo(
              next,
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
            );
          } else {
            _scroll.jumpTo(next);
          }
        });
      }

      final pages = Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          key: const Key('session-score-pages'),
          controller: _scroll,
          padding: EdgeInsets.only(
            bottom: widget.expanded ? 0 : constraints.maxHeight,
          ),
          itemCount: pageCount * widget.repeats,
          itemExtentBuilder: (index, _) =>
              heights[index % pageCount] +
              gap +
              (index % pageCount == 0 ? headingHeight : 0),
          itemBuilder: (context, index) {
            final pageIndex = index % pageCount;
            final repeat = index ~/ pageCount;
            final page = sheet.pages[pageIndex];
            final height = heights[pageIndex];
            final scale = width / page.width;
            final pass = count == 0 || repeat > currentRepeat
                ? 0
                : sheet.passes[repeat == currentRepeat
                      ? current % count
                      : count - 1];
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: math.max(0, (constraints.maxWidth - width) / 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pageIndex == 0 && headingHeight > 0)
                    SizedBox(
                      height: headingHeight,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '第 ${repeat + 1} 轮',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    key: ValueKey('score-page-$repeat-$pageIndex'),
                    height: height,
                    child: ColoredBox(
                      color: Colors.white,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (page.image case final bytes?)
                            Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                            )
                          else
                            CustomPaint(
                              painter: _RhythmStaffPainter(page, scale),
                            ),
                          if (cursorItem == index)
                            Positioned(
                              key: ValueKey('score-cursor-$active'),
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
                              repeat * count +
                                  indices.lastWhere(
                                    (index) => sheet.passes[index] <= pass,
                                    orElse: () => indices.first,
                                  ),
                              scale,
                              height,
                              (page.noteWidths[anchor]! * scale).clamp(
                                0.0,
                                32.0,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: width <= constraints.maxWidth
            ? pages
            : SingleChildScrollView(
                controller: _horizontal,
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: width, child: pages),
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
    if (index >= widget.targetsMs.length) return const SizedBox.shrink();
    final target = widget.targetsMs[index];
    final mark = widget.marks[target];
    final seekTime = math.max(0.0, target + widget.calibrationMs);
    final seek = seekTime <= widget.durationMs ? widget.onSeek : null;
    if (mark == null && seek == null) return const SizedBox.shrink();
    final top = anchor.top * scale;
    final dotY = math.min(anchor.bottom * scale + 7, height - 5);
    final label = mark == null ? '点击定位到此音符' : _markLabel(mark);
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
                    alignment: Alignment(_markPosition(mark), 1),
                    child: Icon(
                      Icons.circle,
                      key: ValueKey('score-mark-$index'),
                      size: math.min(8, width / 2),
                      color: timingMarkColor(mark, widget.toleranceMs),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  String _markLabel(OnsetEvent mark) {
    if (mark.kind == OnsetKind.missed) return '漏弹';
    final delta = mark.deltaMs;
    final label = mark.isOnTime
        ? '准时'
        : delta < 0
        ? '偏早'
        : '偏晚';
    return '$label · ${delta > 0 ? '+' : ''}${delta.toStringAsFixed(1)} ms';
  }

  double _markPosition(OnsetEvent mark) {
    if (mark.kind == OnsetKind.missed) return 0;
    final window = widget.toleranceMs + RhythmAnalyzer.offTimeMarginMs;
    return (mark.deltaMs / window).clamp(-1.0, 1.0);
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
      if (anchor == null) {
        unmapped++;
        passes.add(pass);
        continue;
      }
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
        final left = before?.top == anchor.top
            ? anchor.x - before!.x
            : 2 * anchor.x;
        final right = after?.top == anchor.top
            ? after!.x - anchor.x
            : 2 * (page.width - anchor.x);
        page.noteWidths[anchor] = math.min(left, right);
      }
    }
  }

  factory _ScoreSheet.engraved(RenderedScore score, int attackCount) =>
      _ScoreSheet(
        [
          for (final page in score.pages)
            _ScorePage(
              page.width,
              page.height,
              image: page.bytes,
              systems: page.systems,
            ),
        ],
        score.anchors.length == attackCount
            ? score.anchors
            : List<ScoreRenderAnchor?>.filled(attackCount, null),
      );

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
  final List<ScoreRenderAnchor?> anchors;
  final List<int> passes = [];
  int unmapped = 0;

  late final double? _systemAspect = _medianSystemAspect();

  double? _medianSystemAspect() {
    final aspects = [
      for (final page in pages)
        for (final system in page.systems)
          (system.bottom - system.top) / page.width,
    ]..sort();
    return aspects.isEmpty ? null : aspects[aspects.length ~/ 2];
  }

  double recordingWidth(Size viewport) {
    final aspect = _systemAspect;
    if (aspect == null) return viewport.width;
    // Keep the current system and following lines in view on wide, short windows.
    final widthForSeveralSystems = viewport.height / (2.6 * aspect);
    final readableWidth = pages.first.width * .4;
    return math.min(
      viewport.width,
      math.max(readableWidth, widthForSeveralSystems),
    );
  }
}

class _ScorePage {
  _ScorePage(this.width, this.height, {this.image, this.systems = const []});

  final double width;
  double height;
  final Uint8List? image;
  final List<({double top, double bottom})> systems;
  final rows = <String>[];
  final notes = <ScoreRenderAnchor, List<int>>{};
  final noteWidths = <ScoreRenderAnchor, double>{};

  double systemTop(ScoreRenderAnchor anchor) {
    for (final system in systems) {
      if (anchor.top >= system.top && anchor.top < system.bottom) {
        return system.top;
      }
    }
    return math.max(0, anchor.top - 12);
  }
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
