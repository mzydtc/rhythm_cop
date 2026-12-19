import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file/file.dart' as filesystem;

import 'package:flutter/foundation.dart' show compute, listEquals;

import '../models/rhythm_score.dart';
import 'alpha_tab_process.dart';
import 'cloud_score.dart';
import 'prepared_guitar_pro_score.dart';
import 'score_loader.dart';

export 'score_loader.dart' show ScoreNotation;

final class ScoreRenderTrack {
  const ScoreRenderTrack({
    required this.index,
    required this.name,
    required this.hasTab,
  });

  final int index;
  final String name;
  final bool hasTab;
}

final class ScoreRenderPage {
  const ScoreRenderPage({
    required this.svg,
    required this.width,
    required this.height,
    this.systems = const [],
  });

  final String svg;
  final double width;
  final double height;
  final List<ScoreRenderSystem> systems;
}

typedef ScoreRenderSystem = ({double top, double bottom});
typedef ScoreRenderAnchor = ({int page, double x, double top, double bottom});
typedef _LocatedAnchor = ({double position, ScoreRenderAnchor anchor});

final class RenderedScore {
  const RenderedScore({
    required this.title,
    required this.tracks,
    required this.pages,
    required this.notation,
    this.anchors = const [],
  }) : _locatedAnchors = const [];

  const RenderedScore._engraving({
    required this.title,
    required this.tracks,
    required this.pages,
    required this.notation,
    required List<_LocatedAnchor> locatedAnchors,
  }) : anchors = const [],
       _locatedAnchors = locatedAnchors;

  final String title;
  final List<ScoreRenderTrack> tracks;
  final List<ScoreRenderPage> pages;
  final ScoreNotation notation;

  /// One entry per scoring target when rendered for playback.
  final List<ScoreRenderAnchor?> anchors;
  final List<_LocatedAnchor> _locatedAnchors;

  RenderedScore _forPlayback(RhythmScore score) {
    const tolerance = 1e-7;
    final matched = List<ScoreRenderAnchor?>.filled(score.attacks.length, null);
    var attack = 0;
    for (final (:position, :anchor) in _locatedAnchors) {
      while (attack < score.attacks.length &&
          score.attacks[attack].asDouble < position - tolerance) {
        attack++;
      }
      if (attack == score.attacks.length) break;
      if ((position - score.attacks[attack].asDouble).abs() <= tolerance) {
        matched[attack++] = anchor;
      }
    }
    return RenderedScore(
      title: title,
      tracks: tracks,
      pages: pages,
      notation: notation,
      anchors: List.unmodifiable(matched),
    );
  }
}

class _PracticeEngraving {
  _PracticeEngraving(this.source);

  final PlaybackScoreSource source;
  late final Future<RenderedScore> pending;
  RenderedScore? ready;

  bool matches(PlaybackScoreSource other) =>
      source.trackIndex == other.trackIndex &&
      source.notation == other.notation &&
      source.extension == other.extension &&
      listEquals(source.bytes, other.bytes);
}

abstract interface class ScoreRenderer {
  Future<RenderedScore> render(
    File file, {
    int trackIndex = 0,
    ScoreNotation notation = ScoreNotation.combined,
  });
}

/// Engraves the original score with alphaTab and its SMuFL music font.
final class AlphaTabScoreRenderer implements ScoreRenderer {
  const AlphaTabScoreRenderer({
    this.nodeExecutable,
    this.helper,
    this.usePracticeTempo = false,
    this.cloud,
  });

  final String? nodeExecutable;
  final File? helper;
  final bool usePracticeTempo;
  final CloudScore? cloud;
  static _PracticeEngraving? _recentPractice;
  bool get _canShare =>
      cloud == null && nodeExecutable == null && helper == null;

  Future<RenderedScore> prepareGuitarPro(
    File source,
    filesystem.Directory directory, {
    required ScoreNotation notation,
  }) async {
    final prepared = await PreparedGuitarProScore.prepare(
      source,
      directory,
      nodeExecutable: nodeExecutable,
      helper: helper,
    );
    return _readPrepared(prepared, 0, notation);
  }

  @override
  Future<RenderedScore> render(
    File file, {
    int trackIndex = 0,
    ScoreNotation notation = ScoreNotation.combined,
  }) async {
    final prepared = await PreparedGuitarProScore.open(file);
    if (prepared != null) return _readPrepared(prepared, trackIndex, notation);

    final source = await readPlaybackScoreSource(
      file,
      trackIndex,
      notation: notation,
    );
    if (source == null) throw const FormatException('无法读取练习谱例。');
    if (cloud case final service?) {
      return _renderCloud(
        service,
        source,
        usePracticeTempo ? 'practice-preview' : 'preview',
      );
    }
    return usePracticeTempo
        ? _practiceEngraving(source)
        : _render(source.bytes, trackIndex, notation);
  }

  RenderedScore? preparedPlayback(
    PlaybackScoreSource source,
    RhythmScore score,
  ) {
    if (source.preparedEngraving) return null;
    final recent = _recentPractice;
    if (!_canShare || recent == null || !recent.matches(source)) return null;
    return recent.ready?._forPlayback(score);
  }

  Future<RenderedScore> _practiceEngraving(PlaybackScoreSource source) {
    if (!_canShare) return _renderSnapshot(source, usePracticeTempo: true);
    final recent = _recentPractice;
    if (recent != null && recent.matches(source)) return recent.pending;
    final entry = _PracticeEngraving(source);
    _recentPractice = entry;
    return entry.pending = _renderSnapshot(source, usePracticeTempo: true).then(
      (score) => entry.ready = score,
      onError: (Object error, StackTrace stack) {
        if (identical(_recentPractice, entry)) _recentPractice = null;
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  Future<RenderedScore> renderForPlayback(
    PlaybackScoreSource source,
    RhythmScore score, {
    bool usePracticeTempo = false,
  }) async {
    if (source.preparedEngraving) {
      final bytes = source.engraving;
      if (bytes == null) throw _missingEngraving;
      final engraving = await compute(_decodeEngravingBytes, (
        bytes,
        source.trackIndex,
      ));
      return engraving._forPlayback(score);
    }
    final engraving = await (usePracticeTempo
        ? _practiceEngraving(source)
        : _renderSnapshot(source));
    return engraving._forPlayback(score);
  }

  Future<RenderedScore> _readPrepared(
    PreparedGuitarProScore prepared,
    int trackIndex,
    ScoreNotation notation,
  ) async {
    final file = prepared.engraving(
      trackIndex,
      notation,
      writtenTempo: !usePracticeTempo,
    );
    if (!await file.exists() || await file.length() > maxScoreEngravingBytes) {
      throw _missingEngraving;
    }
    return compute(_decodeEngravingBytes, (
      await file.readAsBytes(),
      trackIndex,
    ));
  }

  static const _missingEngraving = FormatException('找不到可用的谱面预览，请重新导入。');

  static RenderedScore _decodeEngravingBytes((Uint8List, int) input) =>
      _decodeEngraving((utf8.decode(input.$1), input.$2));

  Future<RenderedScore> _renderSnapshot(
    PlaybackScoreSource source, {
    bool usePracticeTempo = false,
  }) {
    if (cloud case final service?) {
      return _renderCloud(
        service,
        source,
        usePracticeTempo ? 'practice' : 'playback',
      );
    }
    return _render(
      source.bytes,
      source.trackIndex,
      source.notation,
      playback: true,
      usePracticeTempo: usePracticeTempo,
    );
  }

  Future<RenderedScore> _renderCloud(
    CloudScore service,
    PlaybackScoreSource source,
    String mode,
  ) async {
    final bytes = await service.render(
      source.extension,
      source.bytes,
      trackIndex: source.trackIndex,
      notation: source.notation,
      mode: mode,
    );
    return compute(_decodeEngravingBytes, (bytes, source.trackIndex));
  }

  Future<RenderedScore> _render(
    Uint8List bytes,
    int trackIndex,
    ScoreNotation notation, {
    bool playback = false,
    bool usePracticeTempo = false,
  }) async {
    final process = AlphaTabProcess(
      nodeExecutable: nodeExecutable,
      helper: helper,
    );
    final output = await process.runBytes(
      'render_score.mjs',
      bytes,
      action: '渲染谱例',
      arguments: [
        '$trackIndex',
        notation.name,
        if (playback) usePracticeTempo ? 'practice' : 'playback',
      ],
      outputLimit: maxScoreEngravingBytes,
    );
    return compute(_decodeEngraving, (output, trackIndex));
  }

  static RenderedScore _decodeEngraving((String, int) result) {
    final (output, trackIndex) = result;
    final decoded = jsonDecode(output);
    if (decoded case {
      'title': final String title,
      'tracks': final List tracks,
      'pages': final List pages,
      'actualMode': final String actualMode,
    }) {
      final mode = ScoreNotation.values.asNameMap()[actualMode];
      final renderedTracks = tracks.map(_readTrack).toList(growable: false);
      if (mode != null &&
          pages.isNotEmpty &&
          renderedTracks.any((track) => track.index == trackIndex)) {
        final renderedPages = List<ScoreRenderPage>.unmodifiable(
          pages.map(_readPage),
        );
        return RenderedScore._engraving(
          title: scoreDisplayText(title),
          tracks: List.unmodifiable(renderedTracks),
          pages: renderedPages,
          notation: mode,
          locatedAnchors: _readAnchors(decoded['anchors'], renderedPages),
        );
      }
    }
    throw const FormatException('谱例渲染结果不完整。');
  }

  static List<_LocatedAnchor> _readAnchors(
    Object? value,
    List<ScoreRenderPage> pages,
  ) {
    final anchors = <_LocatedAnchor>[];
    if (value is List) {
      for (final anchor in value) {
        if (anchor
            case {
              'position': final num position,
              'page': final int page,
              'x': final num x,
              'top': final num top,
              'bottom': final num bottom,
            }
            when position.isFinite &&
                page >= 0 &&
                page < pages.length &&
                x >= 0 &&
                x < pages[page].width &&
                top >= 0 &&
                top < bottom &&
                bottom <= pages[page].height) {
          anchors.add((
            position: position.toDouble(),
            anchor: (
              page: page,
              x: x.toDouble(),
              top: top.toDouble(),
              bottom: bottom.toDouble(),
            ),
          ));
        }
      }
    }
    return List.unmodifiable(anchors);
  }

  static ScoreRenderTrack _readTrack(Object? value) {
    if (value case {
      'index': final int index,
      'name': final String name,
      'hasTab': final bool hasTab,
    }) {
      return ScoreRenderTrack(
        index: index,
        name: scoreDisplayText(name),
        hasTab: hasTab,
      );
    }
    throw const FormatException('无法读取谱例轨道。');
  }

  static ScoreRenderPage _readPage(Object? value) {
    if (value
        case {
          'width': final num width,
          'height': final num height,
          'svg': final String svg,
        }
        when width.isFinite &&
            height.isFinite &&
            width > 0 &&
            height > 0 &&
            svg.isNotEmpty) {
      return ScoreRenderPage(
        svg: svg,
        width: width.toDouble(),
        height: height.toDouble(),
        systems: _readSystems((value as Map)['systems'], height),
      );
    }
    throw const FormatException('无法读取谱面页面。');
  }

  static List<ScoreRenderSystem> _readSystems(Object? value, num height) {
    if (value is! List) return const [];
    return List.unmodifiable([
      for (final system in value)
        if (system case {
          'top': final num top,
          'bottom': final num bottom,
        } when top >= 0 && top < bottom && bottom <= height)
          (top: top.toDouble(), bottom: bottom.toDouble()),
    ]);
  }
}
