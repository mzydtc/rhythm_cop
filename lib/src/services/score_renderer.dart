import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/rhythm_score.dart';
import 'alpha_tab_process.dart';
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
    required this.bytes,
    required this.width,
    required this.height,
    this.systems = const [],
  });

  final Uint8List bytes;
  final double width;
  final double height;
  final List<ScoreRenderSystem> systems;
}

typedef ScoreRenderSystem = ({double top, double bottom});
typedef ScoreRenderAnchor = ({int page, double x, double top, double bottom});

final class RenderedScore {
  const RenderedScore({
    required this.title,
    required this.tracks,
    required this.pages,
    required this.notation,
    this.anchors = const [],
  });

  final String title;
  final List<ScoreRenderTrack> tracks;
  final List<ScoreRenderPage> pages;
  final ScoreNotation notation;

  /// One entry per scoring target when rendered for playback.
  final List<ScoreRenderAnchor?> anchors;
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
  });

  final String? nodeExecutable;
  final File? helper;
  final bool usePracticeTempo;

  @override
  Future<RenderedScore> render(
    File file, {
    int trackIndex = 0,
    ScoreNotation notation = ScoreNotation.combined,
  }) => _render(file, trackIndex, notation, usePracticeTempo: usePracticeTempo);

  Future<RenderedScore> renderForPlayback(
    PlaybackScoreSource source,
    RhythmScore score, {
    bool usePracticeTempo = false,
  }) async {
    final directory = await Directory.systemTemp.createTemp('rhythm-score-');
    final file = File.fromUri(
      directory.uri.resolve('score.${source.extension}'),
    );
    try {
      await file.writeAsBytes(source.bytes);
      return await _render(
        file,
        source.trackIndex,
        source.notation,
        score: score,
        usePracticeTempo: usePracticeTempo,
      );
    } finally {
      if (await file.exists()) await file.delete();
      await directory.delete();
    }
  }

  Future<RenderedScore> _render(
    File file,
    int trackIndex,
    ScoreNotation notation, {
    RhythmScore? score,
    bool usePracticeTempo = false,
  }) async {
    final process = AlphaTabProcess(
      nodeExecutable: nodeExecutable,
      helper: helper,
    );
    final output = await process.run(
      'render_score.mjs',
      file,
      action: '渲染谱例',
      arguments: [
        '$trackIndex',
        notation.name,
        if (score != null) usePracticeTempo ? 'practice' : 'playback',
        if (score == null && usePracticeTempo) 'practice-preview',
      ],
      outputLimit: 64 * 1024 * 1024,
    );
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
        return RenderedScore(
          title: scoreDisplayText(title),
          tracks: List.unmodifiable(renderedTracks),
          pages: renderedPages,
          notation: mode,
          anchors: score == null
              ? const []
              : _readAnchors(decoded['anchors'], renderedPages, score),
        );
      }
    }
    throw const FormatException('谱例渲染结果不完整。');
  }

  static List<ScoreRenderAnchor?> _readAnchors(
    Object? value,
    List<ScoreRenderPage> pages,
    RhythmScore score,
  ) {
    final anchors = List<ScoreRenderAnchor?>.filled(score.attacks.length, null);
    if (value is List) {
      const tolerance = 1e-7;
      var attack = 0;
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
          while (attack < score.attacks.length &&
              score.attacks[attack].asDouble < position - tolerance) {
            attack++;
          }
          if (attack == score.attacks.length) break;
          if ((position - score.attacks[attack].asDouble).abs() > tolerance) {
            continue;
          }
          anchors[attack++] = (
            page: page,
            x: x.toDouble(),
            top: top.toDouble(),
            bottom: bottom.toDouble(),
          );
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
    if (value case {
      'width': final num width,
      'height': final num height,
      'png': final String png,
    } when width.isFinite && height.isFinite && width > 0 && height > 0) {
      return ScoreRenderPage(
        bytes: base64Decode(png),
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
