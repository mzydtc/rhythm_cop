import 'dart:convert';
import 'dart:io';

import 'package:rhythm_cop/src/services/guitar_pro_score_loader.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/score_loader.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    exitCode = 64;
    return;
  }
  try {
    final document = await RhythmScoreLoaders(
      [
        const MusicXmlScoreLoader(),
        GuitarProScoreLoader(
          helper: File.fromUri(Directory.current.uri.resolve('guitar_pro.mjs')),
        ),
      ],
      compile: const MusicXmlScoreCompiler().parse,
    ).load(File(arguments.single));
    final bytes = utf8.encode(
      jsonEncode({
        'title': document.title,
        'tracks': [
          for (final (index, track) in document.tracks.indexed)
            {
              'id': track.id,
              'name': track.name,
              'notationTrackIndex': track.notationTrackIndex ?? index,
              'score': track.score.toJson(),
            },
        ],
      }),
    );
    if (bytes.length > 8 * 1024 * 1024) {
      exitCode = 66;
      return;
    }
    stdout.add(bytes);
  } on FormatException {
    exitCode = 65;
  } catch (_) {
    exitCode = 70;
  }
}
