import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:beatpeck/src/models/rhythm_draft.dart';
import 'package:beatpeck/src/models/rhythm_score.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/cloud_score.dart';
import 'package:beatpeck/src/services/musicxml_score_loader.dart';
import 'package:beatpeck/src/services/rhythm_draft_codec.dart';
import 'package:beatpeck/src/services/score_loader.dart';
import 'package:beatpeck/src/services/score_renderer.dart';

void main() {
  test(
    'cloud preview and playback render without a local score tool',
    () async {
      final directory = await Directory.systemTemp.createTemp('cloud-score-');
      addTearDown(() => directory.delete(recursive: true));
      final score = File.fromUri(directory.uri.resolve('score.gp'));
      await score.writeAsBytes([1, 2, 3]);
      final client = _CloudRenderClient();
      final renderer = AlphaTabScoreRenderer(
        cloud: CloudScore(client, () => 'test-token'),
        nodeExecutable: 'missing-local-node',
      );

      final preview = await renderer.render(score, trackIndex: 2);
      expect(preview.title, 'Cloud score');
      expect(preview.pages.single.svg, startsWith('<svg'));
      final source = (await readPlaybackScoreSource(score, 2))!;
      final playback = await renderer.renderForPlayback(
        source,
        RhythmScore(
          attacks: const [(numerator: 0, denominator: 1)],
          duration: (numerator: 1, denominator: 1),
        ),
        usePracticeTempo: true,
      );
      expect(playback.anchors.single?.page, 0);
      expect(client.modes, ['preview', 'practice']);
    },
  );

  final rendererSkip =
      !Directory(
        'tools/score_import/node_modules/@coderline/alphatab',
      ).existsSync()
      ? 'Run npm ci --prefix tools/score_import to install the renderer'
      : false;
  test(
    'alphaTab engraves a MusicXML track without frets as standard notation',
    () async {
      final directory = await Directory.systemTemp.createTemp('score-render-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File.fromUri(directory.uri.resolve('lead sheet.musicxml'));
      await file.writeAsString('''
<score-partwise version="4.0">
  <work><work-title>Lead sheet</work-title></work>
  <part-list><score-part id="P1"><part-name>Lead Voice</part-name></score-part></part-list>
  <part id="P1"><measure number="1">
    <attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time>
      <clef><sign>G</sign><line>2</line></clef></attributes>
    <note><pitch><step>C</step><octave>4</octave></pitch><duration>4</duration><type>whole</type></note>
  </measure></part>
</score-partwise>
''');

      final score = await const AlphaTabScoreRenderer().render(file);
      expect(score.title, 'Lead sheet');
      expect(score.tracks.single.name, 'Lead Voice');
      expect(score.tracks.single.hasTab, isFalse);
      expect(score.notation, ScoreNotation.standard);
      expect(score.pages.single.height, greaterThan(0));
      final page = score.pages.single;
      expect(page.svg, contains('<path id="glyph-'));
      Future<Uint8List> paint(String svg) async {
        final picture = await vg.loadPicture(SvgStringLoader(svg), null);
        expect(picture.size.width, page.width);
        expect(picture.size.height, page.height);
        final image = await picture.picture.toImage(
          page.width.toInt(),
          page.height.toInt(),
        );
        picture.picture.dispose();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!.buffer.asUint8List();
      }

      final svg = page.svg;
      final full = await paint(svg);
      final noGlyphs = await paint(svg.replaceAll(RegExp(r'<use [^>]+/>'), ''));
      final noText = await paint(
        svg.replaceAll(RegExp(r'<text\b[^>]*>[^<]*</text>'), ''),
      );
      expect(listEquals(full, noGlyphs), isFalse, reason: 'Music glyphs paint');
      expect(listEquals(full, noText), isFalse, reason: 'Title and text paint');
      final source = await readPlaybackScoreSource(file, 0);
      final rhythm = const MusicXmlScoreCompiler()
          .parse(await file.readAsString())
          .track(null)
          .score;
      final playback = await const AlphaTabScoreRenderer().renderForPlayback(
        source!,
        rhythm,
      );
      expect(playback.pages.single.svg, page.svg);
      final anchor = playback.anchors.single!;
      expect(anchor.page, 0);
      expect(anchor.x, greaterThan(0));
      expect(anchor.bottom, lessThan(playback.pages.single.height));
      final system = playback.pages.single.systems.single;
      expect(system.top, lessThanOrEqualTo(anchor.top));
      expect(system.bottom, greaterThanOrEqualTo(anchor.bottom));

      final partial = await const AlphaTabScoreRenderer().renderForPlayback(
        source,
        RhythmScore(
          attacks: [...rhythm.attacks, (numerator: 1, denominator: 1)],
          duration: rhythm.duration,
        ),
      );
      expect(partial.pages.single.svg, page.svg);
      expect(partial.anchors, [anchor, null]);

      final practice = await const AlphaTabScoreRenderer(
        usePracticeTempo: true,
      ).render(file);
      final recorded = await const AlphaTabScoreRenderer().renderForPlayback(
        source,
        rhythm,
        usePracticeTempo: true,
      );
      expect(recorded.pages, same(practice.pages));
      expect(recorded.anchors.single, isNotNull);
      expect(
        const AlphaTabScoreRenderer().preparedPlayback(source, rhythm)?.pages,
        same(practice.pages),
      );
      await file.writeAsString(
        (await file.readAsString()).replaceFirst('Lead sheet', 'Revised sheet'),
      );
      final revised = (await readPlaybackScoreSource(file, 0))!;
      expect(
        const AlphaTabScoreRenderer().preparedPlayback(revised, rhythm),
        isNull,
      );
    },
    skip: rendererSkip,
  );

  test(
    'an edited multivoice 7/8 pattern both compiles and engraves',
    () async {
      const triplet = RhythmDraftEvent(
        kind: RhythmEventKind.attack,
        value: RhythmNoteValue.eighth,
        actual: 3,
        normal: 2,
      );
      const quintuplet = RhythmDraftEvent(
        kind: RhythmEventKind.attack,
        value: RhythmNoteValue.sixteenth,
        actual: 5,
        normal: 4,
      );
      final draft = RhythmDraft(
        title: '七八拍组合',
        bars: [
          RhythmDraftBar(
            groups: [2, 2, 3],
            beatUnit: 8,
            voices: [
              [
                ...List.filled(3, triplet),
                ...List.filled(5, quintuplet),
                const RhythmDraftEvent(kind: RhythmEventKind.rest, dots: 1),
              ],
              const [
                RhythmDraftEvent(
                  kind: RhythmEventKind.attack,
                  value: RhythmNoteValue.half,
                ),
                RhythmDraftEvent(kind: RhythmEventKind.tie),
              ],
            ],
          ),
        ],
      );
      final xml = const RhythmDraftCodec().encode(draft);
      final score = const MusicXmlScoreCompiler().parse(xml).track(null).score;
      expect(score.duration, (numerator: 7, denominator: 2));
      expect(score.measures.single.groups, [2, 2, 3]);
      expect(score.attacks, hasLength(8));
      expect(score.attacks[1], (numerator: 1, denominator: 3));
      expect(score.attacks[4], (numerator: 6, denominator: 5));

      final directory = await Directory.systemTemp.createTemp('rhythm-render-');
      addTearDown(() => directory.delete(recursive: true));
      final file = await File.fromUri(
        directory.uri.resolve('pattern.musicxml'),
      ).writeAsString(xml);
      final rendered = await const AlphaTabScoreRenderer().render(file);
      expect(rendered.notation, ScoreNotation.standard);
      expect(rendered.pages.single.svg, isNotEmpty);
    },
    skip: rendererSkip,
  );
}

class _CloudRenderClient extends AccountClient {
  final modes = <String>[];

  @override
  Future<Uint8List> renderScore(
    String token,
    String format,
    int trackIndex,
    String notation,
    String mode,
    List<int> bytes,
  ) async {
    expect(token, 'test-token');
    expect(format, 'gp');
    expect(trackIndex, 2);
    expect(notation, 'combined');
    expect(bytes, [1, 2, 3]);
    modes.add(mode);
    final response = {
      'title': 'Cloud score',
      'tracks': [
        {'index': 2, 'name': 'Guitar', 'hasTab': true},
      ],
      'pages': [
        {
          'width': 20,
          'height': 20,
          'svg':
              '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20"/>',
        },
      ],
      'actualMode': 'combined',
      'anchors': [
        {'position': 0, 'page': 0, 'x': 1, 'top': 1, 'bottom': 2},
      ],
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(response)));
  }
}
