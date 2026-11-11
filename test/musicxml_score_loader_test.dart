import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/services/musicxml_score_loader.dart';

const _loader = MusicXmlScoreLoader();
const _compiler = MusicXmlScoreCompiler();

RhythmPosition _beat(int numerator, [int denominator = 1]) =>
    (numerator: numerator, denominator: denominator);

const _pitch = '<pitch><step>C</step><octave>4</octave></pitch>';

String _note(int duration) =>
    '<note>$_pitch<duration>$duration</duration></note>';

String _partwise(String measures) =>
    '''
  <score-partwise version="4.0">
    <part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
    <part id="P1">$measures</part>
  </score-partwise>
''';

void main() {
  test('compiles pickup, mixed subdivisions, grouped meter and voices', () {
    const musicXml =
        '''
      <score-partwise version="4.0">
        <work><work-title>Rhythm Study</work-title></work>
        <part-list>
          <score-part id="P1"><part-name>Guitar</part-name></score-part>
          <score-part id="P2"><part-name>Bass</part-name></score-part>
        </part-list>
        <part id="P1">
          <measure number="0" implicit="yes">
            <attributes><divisions>3</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
            <direction><direction-type><words>Moderato</words></direction-type><sound tempo="100"/></direction>
            <forward><duration>1</duration></forward>
            <note>$_pitch<duration>2</duration><tie type="start"/></note>
          </measure>
          <measure number="1">
            <attributes><divisions>6</divisions><time><beats>2+3</beats><beat-type>8</beat-type></time></attributes>
            <note>$_pitch<duration>2</duration><tie type="stop"/><voice>1</voice></note>
            <note><chord/><pitch><step>E</step><octave>4</octave></pitch><duration>2</duration><voice>1</voice></note>
            <note>$_pitch<duration>2</duration><voice>1</voice><time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification></note>
            <forward><duration>1</duration></forward>
            <sound tempo="135"><offset>1</offset></sound>
            <backup><duration>5</duration></backup>
            <note>$_pitch<duration>2</duration><voice>2</voice></note>
            <forward><duration>13</duration></forward>
          </measure>
        </part>
        <part id="P2">
          <measure number="0" implicit="yes">
            <attributes><divisions>2</divisions></attributes>
            <note><rest measure="yes"/><duration>2</duration></note>
          </measure>
          <measure number="1">
            <forward><duration>1</duration></forward>
            <note>$_pitch<duration>1</duration></note>
          </measure>
        </part>
      </score-partwise>
    ''';
    final document = _compiler.parse(musicXml);
    expect(document.musicXml, musicXml);
    expect(document.title, 'Rhythm Study');
    expect(document.tracks.map((track) => track.name), ['Guitar', 'Bass']);
    final guitar = document.track('P1').score;
    final bass = document.track('P2').score;
    expect(guitar.attacks, [_beat(1, 3), _beat(1), _beat(4, 3)]);
    expect(bass.attacks, [_beat(3, 2)]);
    expect(guitar.duration, _beat(7, 2));
    expect(bass.duration, guitar.duration);
    expect(guitar.measures.map((bar) => bar.duration), [_beat(1), _beat(5, 2)]);
    expect(guitar.measures.last.groups, [2, 3]);
    expect(guitar.measures.last.beatUnit, 8);
    expect(guitar.tempos.map((tempo) => tempo.position), [_beat(0), _beat(2)]);
    expect(guitar.tempos.map((tempo) => tempo.bpm), [100, 135]);
    expect(bass.tempos.map((tempo) => tempo.bpm), [100, 135]);
  });

  test('unfolds first and second endings in playing order', () {
    final document = _compiler.parse(
      _partwise('''
      <measure number="1">
        <attributes><divisions>2</divisions></attributes>
        <barline location="left"><repeat direction="forward"/></barline>
        ${_note(8)}
      </measure>
      <measure number="2">
        <barline location="left"><ending number="1" type="start"/></barline>
        <forward><duration>1</duration></forward>${_note(1)}
        <barline location="right"><ending number="1" type="stop"/><repeat direction="backward"/></barline>
      </measure>
      <measure number="3">
        <barline location="left"><ending number="2" type="start"/></barline>
        <forward><duration>4</duration></forward>${_note(1)}
        <barline location="right"><ending number="2" type="discontinue"/></barline>
      </measure>
    '''),
    );
    final score = document.track(null).score;
    expect(score.measures.map((bar) => bar.number), ['1', '2', '1', '3']);
    expect(score.attacks, [_beat(0), _beat(9, 2), _beat(8), _beat(14)]);
    expect(score.duration, _beat(16));
  });

  test('restores the effective tempo when a repeat returns to its start', () {
    final document = _compiler.parse(
      _partwise('''
      <measure number="1"><sound tempo="90"/>${_note(4)}</measure>
      <measure number="2">
        <barline location="left"><repeat direction="forward"/></barline>
        ${_note(4)}
      </measure>
      <measure number="3">
        <sound tempo="120"/>${_note(4)}
        <barline location="right"><repeat direction="backward"/></barline>
      </measure>
    '''),
    );
    final tempos = document.track(null).score.tempos;
    expect(tempos.map((tempo) => tempo.position), [
      _beat(0),
      _beat(8),
      _beat(12),
      _beat(16),
    ]);
    expect(tempos.map((tempo) => tempo.bpm), [90, 120, 90, 120]);
  });

  test('reads timewise documents and converts dotted metronome units', () {
    final document = _compiler.parse('''
      <score-timewise version="4.0">
        <part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
        <measure number="1">
          <part id="P1">
            <attributes><divisions>2</divisions><time><beats>6</beats><beat-type>8</beat-type></time></attributes>
            <direction><direction-type><metronome><beat-unit>quarter</beat-unit><beat-unit-dot/><per-minute>80</per-minute></metronome></direction-type></direction>
            ${_note(6)}
          </part>
        </measure>
      </score-timewise>
    ''');
    final score = document.track(null).score;
    expect(score.attacks, [_beat(0)]);
    expect(score.duration, _beat(3));
    expect(score.tempos.single.bpm, 120);
  });

  test(
    'applies exact swing ratios to nominal pairs and honors straight reset',
    () {
      String note(String type, int duration) =>
          '<note>$_pitch<duration>$duration</duration><type>$type</type></note>';
      final document = _compiler.parse(
        _partwise('''
      <measure number="1">
        <attributes><divisions>4</divisions><time><beats>1</beats><beat-type>4</beat-type></time></attributes>
        <sound><swing><first>2</first><second>1</second></swing></sound>
        <note><rest/><duration>2</duration><type>eighth</type></note>
        ${note('eighth', 2)}
      </measure>
      <measure number="2">
        <sound><swing><straight/></swing></sound>
        ${note('eighth', 2)}${note('eighth', 2)}
      </measure>
      <measure number="3">
        <sound><swing><first>3</first><second>1</second><swing-type>16th</swing-type></swing></sound>
        ${note('16th', 1)}${note('16th', 1)}${note('16th', 1)}${note('16th', 1)}
      </measure>
      <measure number="4">
        <sound><swing><first>2</first><second>1</second></swing></sound>
        ${_note(2)}${note('eighth', 2)}
      </measure>
    '''),
      );
      final score = document.track(null).score;
      expect(score.attacks, [
        _beat(2, 3),
        _beat(1),
        _beat(3, 2),
        _beat(2),
        _beat(19, 8),
        _beat(5, 2),
        _beat(23, 8),
        _beat(3),
        _beat(7, 2),
      ]);
      expect(score.duration, _beat(4));
    },
  );

  test('loads a compressed MusicXML score by its container path', () async {
    final directory = await Directory.systemTemp.createTemp('rhythm-mxl-');
    addTearDown(() => directory.delete(recursive: true));
    final xml = _partwise('<measure number="1">${_note(1)}</measure>');
    const container = '''
      <container><rootfiles><rootfile full-path="scores/study.musicxml"/></rootfiles></container>
    ''';
    final archive = Archive();
    for (final (path, content) in [
      ('META-INF/container.xml', container),
      ('scores/study.musicxml', xml),
    ]) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }
    final file = File('${directory.path}/study.mxl');
    await file.writeAsBytes(ZipEncoder().encode(archive)!);
    final document = _compiler.parse(await _loader.loadMusicXml(file));
    expect(document.track(null).score.attacks, [_beat(0)]);
    expect(document.musicXml, xml);
  });

  test('rejects unresolved jumps and malformed swing directions', () {
    for (final direction in [
      '<sound dalsegno="S"/>',
      '<sound><swing><first>2</first><second>0</second></swing></sound>',
    ]) {
      final xml = _partwise(
        '<measure number="1">$direction${_note(1)}</measure>',
      );
      expect(() => _compiler.parse(xml), throwsFormatException);
    }
  });
}
