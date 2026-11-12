import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;

import '../models/rhythm_score.dart';
import 'alpha_tab_process.dart';
import 'musicxml_score_loader.dart';
import 'score_loader.dart';

/// The scoring and engraving files produced when a Guitar Pro score is imported.
final class PreparedGuitarProScore {
  const PreparedGuitarProScore._(this._directory, this._tracks, this._title);

  static const _version = 1;
  final Directory _directory;
  final List<({String id, String name, bool hasTab})> _tracks;
  final String? _title;

  static Future<PreparedGuitarProScore?> open(File source) async {
    if (!guitarProScoreExtensions.contains(scoreFileExtension(source.path))) {
      return null;
    }
    final manifest = _manifest(source.parent);
    final manifestType = await FileSystemEntity.type(
      manifest.path,
      followLinks: false,
    );
    if (manifestType == FileSystemEntityType.notFound) return null;
    if (manifestType != FileSystemEntityType.file) throw _invalid;
    final directory = Directory.fromUri(source.parent.uri.resolve('prepared/'));
    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw _invalid;
      }
      final data = jsonDecode(await manifest.readAsString());
      if (data case {
        'version': _version,
        'source': final String name,
        'tracks': final List tracks,
      } when name == source.uri.pathSegments.last && tracks.isNotEmpty) {
        return PreparedGuitarProScore._(
          directory,
          tracks.map(_readTrack).toList(growable: false),
          data['title'] as String?,
        );
      }
    } on Exception {
      throw _invalid;
    } on TypeError {
      throw _invalid;
    }
    throw _invalid;
  }

  static Future<PreparedGuitarProScore> prepare(
    File source,
    Directory directory, {
    String? nodeExecutable,
    File? helper,
  }) async {
    final metadata =
        await AlphaTabProcess(
          nodeExecutable: nodeExecutable,
          helper: helper,
        ).run(
          'render_score.mjs',
          source,
          action: '准备 Guitar Pro 谱例',
          arguments: ['prepare', directory.absolute.path],
          timeout: const Duration(minutes: 3),
        );
    await compute(_saveScoring, (
      source.uri.pathSegments.last,
      directory.path,
      metadata,
    ));
    return (await open(source))!;
  }

  static Future<void> _saveScoring((String, String, String) input) async {
    final (source, path, metadata) = input;
    final directory = Directory(path);
    final musicXml = await File.fromUri(
      directory.uri.resolve('rhythm.xml'),
    ).readAsString();
    final document = const MusicXmlScoreCompiler().parse(musicXml);
    final decoded = jsonDecode(metadata);
    if (decoded case {
      'tracks': final List tracks,
    } when tracks.length == document.tracks.length) {
      final manifest = <Map<String, Object?>>[];
      for (final (index, track) in document.tracks.indexed) {
        if (tracks[index] case {
          'index': final int renderedIndex,
          'hasTab': final bool hasTab,
        } when renderedIndex == index && track.notationTrackIndex == index) {
          manifest.add({'id': track.id, 'name': track.name, 'hasTab': hasTab});
          await File.fromUri(
            directory.uri.resolve('rhythm-$index.json'),
          ).writeAsString(jsonEncode(track.score.toJson()));
        } else {
          throw _invalid;
        }
      }
      await _manifest(directory.parent).writeAsString(
        jsonEncode({
          'version': _version,
          'source': source,
          'title': document.title,
          'tracks': manifest,
        }),
      );
      return;
    }
    throw _invalid;
  }

  Future<RhythmScoreTrack> track(int index) async {
    final metadata = _trackAt(index);
    final file = File.fromUri(_directory.uri.resolve('rhythm-$index.json'));
    try {
      return RhythmScoreTrack(
        id: metadata.id,
        name: metadata.name,
        notationTrackIndex: index,
        score: await compute(_readRhythm, file.path),
      );
    } on Exception {
      throw _invalid;
    } on TypeError {
      throw _invalid;
    }
  }

  Future<RhythmScoreDocument> document() async {
    return RhythmScoreDocument(
      title: _title,
      musicXml: await File.fromUri(
        _directory.uri.resolve('rhythm.xml'),
      ).readAsString(),
      tracks: [for (final (index, _) in _tracks.indexed) await track(index)],
    );
  }

  File engraving(
    int index,
    ScoreNotation notation, {
    required bool writtenTempo,
  }) {
    final mode = _trackAt(index).hasTab ? notation : ScoreNotation.standard;
    final suffix = writtenTempo ? '-written' : '';
    return File.fromUri(
      _directory.uri.resolve('track-$index-${mode.name}$suffix.json'),
    );
  }

  ({String id, String name, bool hasTab}) _trackAt(int index) {
    if (index < 0 || index >= _tracks.length) throw _invalid;
    return _tracks[index];
  }

  static ({String id, String name, bool hasTab}) _readTrack(Object? data) {
    if (data case {
      'id': final String id,
      'name': final String name,
      'hasTab': final bool hasTab,
    }) {
      return (id: id, name: name, hasTab: hasTab);
    }
    throw _invalid;
  }

  static Future<RhythmScore> _readRhythm(String path) async =>
      RhythmScore.fromJson(
        jsonDecode(await File(path).readAsString()) as Map<String, dynamic>,
      );

  static File _manifest(Directory sourceDirectory) =>
      File.fromUri(sourceDirectory.uri.resolve('.prepared-guitar-pro.json'));

  static const _invalid = FormatException('已保存的 Guitar Pro 谱例数据不完整，请重新导入。');
}
