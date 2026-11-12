import 'dart:io';
import 'dart:typed_data';

import '../models/rhythm_score.dart';

const guitarProScoreExtensions = {'gp', 'gpx', 'gp3', 'gp4', 'gp5'};
const musicXmlScoreExtensions = {'musicxml', 'xml', 'mxl'};
const notationScoreExtensions = {
  ...guitarProScoreExtensions,
  ...musicXmlScoreExtensions,
};

String scoreFileExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

String scoreDisplayText(String value) => value.replaceAll('\u00a0', ' ').trim();

enum ScoreNotation {
  standard,
  tablature,
  combined;

  static ScoreNotation fromStoredName(Object? name) =>
      values.asNameMap()[name] ?? combined;
}

const maxScoreEngravingBytes = 64 * 1024 * 1024;

typedef PlaybackScoreSource = ({
  String extension,
  int trackIndex,
  Uint8List bytes,
  ScoreNotation notation,
  bool preparedEngraving,
  Uint8List? engraving,
});

Future<PlaybackScoreSource?> readPlaybackScoreSource(
  File file,
  int trackIndex, {
  ScoreNotation notation = ScoreNotation.combined,
  File? engraving,
}) async {
  final extension = scoreFileExtension(file.path);
  if (!notationScoreExtensions.contains(extension)) return null;
  const maxBytes = 32 * 1024 * 1024;
  try {
    if (await file.length() > maxBytes) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxBytes) return null;
    return (
      extension: extension,
      trackIndex: trackIndex,
      bytes: bytes,
      notation: notation,
      preparedEngraving: engraving != null,
      engraving: engraving == null
          ? null
          : await _readScoreEngraving(engraving),
    );
  } on FileSystemException {
    return null;
  }
}

Future<Uint8List?> _readScoreEngraving(File file) async {
  try {
    final reader = await file.open();
    try {
      final length = await reader.length();
      if (length <= 0 || length > maxScoreEngravingBytes) return null;
      final bytes = await reader.read(length + 1);
      return bytes.length == length ? bytes : null;
    } finally {
      await reader.close();
    }
  } on FileSystemException {
    return null;
  }
}

/// Decodes a score file into MusicXML notation.
abstract interface class RhythmScoreLoader {
  /// Lower-case file extensions without a leading dot.
  Set<String> get extensions;

  Future<String> loadMusicXml(File file);
}

final class RhythmScoreDocument {
  RhythmScoreDocument({
    required this.musicXml,
    required Iterable<RhythmScoreTrack> tracks,
    this.title,
  }) : tracks = List.unmodifiable(tracks) {
    final ids = this.tracks.map((track) => track.id).toSet();
    if (ids.isEmpty || ids.contains('') || ids.length != this.tracks.length) {
      throw const FormatException('谱例需要至少一个声部，且声部标识必须唯一。');
    }
  }

  /// The score used for compilation, in MusicXML notation format.
  final String musicXml;
  final String? title;
  final List<RhythmScoreTrack> tracks;

  RhythmScoreTrack track(String? id) {
    if (id == null) {
      if (tracks.length == 1) return tracks.single;
      throw const FormatException('谱例包含多个声部，请指定练习声部。');
    }
    for (final track in tracks) {
      if (track.id == id) return track;
    }
    throw FormatException('谱例中没有声部 $id。');
  }
}

final class RhythmScoreTrack {
  const RhythmScoreTrack({
    required this.id,
    required this.name,
    required this.score,
    this.notationTrackIndex,
  });

  final String id;
  final String name;
  final RhythmScore score;
  final int? notationTrackIndex;
}

final class RhythmScoreLoaders {
  RhythmScoreLoaders(
    Iterable<RhythmScoreLoader> loaders, {
    required RhythmScoreDocument Function(String) compile,
  }) : _compile = compile {
    for (final loader in loaders) {
      for (final extension in loader.extensions) {
        if (_byExtension.containsKey(extension)) {
          throw ArgumentError('Multiple score loaders for .$extension');
        }
        _byExtension[extension] = loader;
      }
    }
  }

  final _byExtension = <String, RhythmScoreLoader>{};
  final RhythmScoreDocument Function(String) _compile;

  Future<RhythmScoreDocument> load(File file) async {
    final name = file.uri.pathSegments.last;
    final loader = _byExtension[scoreFileExtension(name)];
    if (loader == null) {
      throw FormatException('不支持此谱例文件格式：$name');
    }
    return _compile(await loader.loadMusicXml(file));
  }
}
