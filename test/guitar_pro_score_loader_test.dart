import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/services/guitar_pro_score_loader.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';
import 'package:rhythm_cop/src/services/score_loader.dart';

void main() {
  final tools = Directory('tools/score_import').absolute;
  final dependency = Directory.fromUri(
    tools.uri.resolve('node_modules/@coderline/alphatab/'),
  );

  test(
    'bundled GP reader feeds the shared compiler with exact playback positions',
    () async {
      final directory = await Directory.systemTemp.createTemp('rhythm-cop-gp-');
      addTearDown(() => directory.delete(recursive: true));
      final helper = File.fromUri(directory.uri.resolve('guitar_pro.mjs'));
      await File.fromUri(tools.uri.resolve('guitar_pro.mjs')).copy(helper.path);
      final bundledPackage = Directory.fromUri(
        directory.uri.resolve('node_modules/@coderline/alphatab/'),
      );
      await Directory.fromUri(
        bundledPackage.uri.resolve('dist/'),
      ).create(recursive: true);
      for (final path in [
        'package.json',
        'LICENSE',
        'dist/alphaTab.mjs',
        'dist/alphaTab.core.mjs',
      ]) {
        await File.fromUri(
          dependency.uri.resolve(path),
        ).copy(File.fromUri(bundledPackage.uri.resolve(path)).path);
      }

      final node = Platform.environment['RHYTHM_COP_NODE'] ?? 'node';
      final gp = File.fromUri(directory.uri.resolve('repeat septuplet.gp'));
      final fixture = await Process.run(node, [
        '--input-type=module',
        '--eval',
        r'''
import { writeFileSync } from 'node:fs';
import { exporter, importer } from '@coderline/alphatab';
const score = importer.ScoreLoader.loadAlphaTex(String.raw`
  \title "GP integration"
  \ro :4 {tu 7} 0.6 * 7 |
  \rc 2 \ts 3 4 :4 (0.6 2.5) r 3.6
`);
writeFileSync(process.argv[1], new exporter.Gp7Exporter().export(score));
''',
        gp.path,
      ], workingDirectory: tools.path);
      expect(fixture.exitCode, 0, reason: fixture.stderr.toString());

      final document = await RhythmScoreLoaders([
        GuitarProScoreLoader(nodeExecutable: node, helper: helper),
      ], compile: const MusicXmlScoreCompiler().parse).load(gp);

      expect(document.title, 'GP integration');
      expect(document.musicXml, contains('<score-partwise version="4.0">'));
      final score = document.track(null).score;
      expect(score.duration, (numerator: 14, denominator: 1));
      expect(score.measures.map((measure) => measure.beats), [4, 3, 4, 3]);
      expect(score.attacks.length, 18);
      expect(score.attacks[1], (numerator: 4, denominator: 7));
      expect(score.attacks[7], (numerator: 4, denominator: 1));
      expect(score.attacks[8], (numerator: 6, denominator: 1));
      expect(score.attacks[9], (numerator: 7, denominator: 1));
    },
    skip: !dependency.existsSync()
        ? 'Run npm ci --prefix tools/score_import to install the GP parser'
        : false,
  );
}
