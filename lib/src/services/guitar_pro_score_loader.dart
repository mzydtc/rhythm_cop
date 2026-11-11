import 'dart:io';

import 'alpha_tab_process.dart';
import 'score_loader.dart';

/// Converts GP3–8 to the same MusicXML used by other score imports.
final class GuitarProScoreLoader implements RhythmScoreLoader {
  const GuitarProScoreLoader({this.nodeExecutable, this.helper});

  final String? nodeExecutable;
  final File? helper;

  @override
  Set<String> get extensions => guitarProScoreExtensions;

  @override
  Future<String> loadMusicXml(File file) => AlphaTabProcess(
    nodeExecutable: nodeExecutable,
    helper: helper,
  ).run('guitar_pro.mjs', file, action: '解析 Guitar Pro 谱例');
}
