import 'dart:convert';
import 'dart:io';

import 'package:file/file.dart' as filesystem;
import 'package:file/local.dart';

import 'cloud_assets.dart';

import 'alpha_tab_process.dart';
import 'score_loader.dart';

/// Cached engraving files produced when a Guitar Pro score is imported.
final class PreparedGuitarProScore {
  const PreparedGuitarProScore._(this._directory, this._tracks);

  static const _version = 2;
  final filesystem.Directory _directory;
  final List<({String id, String name, bool hasTab})> _tracks;

  static Future<PreparedGuitarProScore?> open(File source) async {
    if (!guitarProScoreExtensions.contains(scoreFileExtension(source.path))) {
      return null;
    }

    final system = source is filesystem.File
        ? source.fileSystem
        : const LocalFileSystem();
    final parent = system.directory(source.parent.path);
    final manifest = _manifest(parent);
    if (!await manifest.exists()) return null;
    final directory = parent.childDirectory('prepared');
    try {
      if (!await directory.exists()) {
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
    filesystem.Directory directory, {
    String? nodeExecutable,
    File? helper,
  }) async {
    if (await source.length() > CloudAssets.maxBytes) throw _invalid;
    final output =
        await AlphaTabProcess(
          nodeExecutable: nodeExecutable,
          helper: helper,
        ).runBytes(
          'render_score.mjs',
          await source.readAsBytes(),
          action: '准备 Guitar Pro 谱例',
          arguments: ['prepare'],
          outputLimit: CloudAssets.maxBytes + 1024 * 1024,
          timeout: const Duration(minutes: 3),
        );
    final decoded = jsonDecode(output);
    if (decoded case {
      'tracks': final List tracks,
      'files': final Map files,
    } when tracks.isNotEmpty) {
      final manifest = <Map<String, Object?>>[];
      for (final (index, track) in tracks.indexed) {
        if (track case {
          'index': final int renderedIndex,
          'name': final String name,
          'hasTab': final bool hasTab,
        } when renderedIndex == index) {
          manifest.add({'id': '$index', 'name': name, 'hasTab': hasTab});
        } else {
          throw _invalid;
        }
      }
      final pattern = RegExp(
        r'^track-\d+-(standard|tablature|combined)(-written)?\.json$',
      );
      for (final entry in files.entries) {
        final key = entry.key;
        final data = entry.value;
        if (key is! String || !pattern.hasMatch(key) || data is! String) {
          throw _invalid;
        }
        await directory.childFile(key).writeAsString(data);
      }
      await _manifest(directory.parent).writeAsString(
        jsonEncode({
          'version': _version,
          'source': source.uri.pathSegments.last,
          'tracks': manifest,
        }),
      );
      return (await open(source))!;
    }
    throw _invalid;
  }

  File engraving(
    int index,
    ScoreNotation notation, {
    required bool writtenTempo,
  }) {
    final mode = _trackAt(index).hasTab ? notation : ScoreNotation.standard;
    final suffix = writtenTempo ? '-written' : '';
    return _directory.childFile('track-$index-${mode.name}$suffix.json');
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

  static File _manifest(filesystem.Directory directory) =>
      directory.childFile('prepared-guitar-pro.json');

  static const _invalid = FormatException('已保存的 Guitar Pro 谱例数据不完整，请重新导入。');
}
