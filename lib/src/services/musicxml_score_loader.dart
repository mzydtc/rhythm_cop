import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/rhythm_score.dart';
import 'score_loader.dart';

/// Compiles standard MusicXML notation into the score used for detection.
final class MusicXmlScoreCompiler {
  const MusicXmlScoreCompiler();

  RhythmScoreDocument parse(String musicXml) {
    if (musicXml.length > _maxFileBytes) {
      throw const FormatException('MusicXML 文件过大');
    }
    final root = _parseXml(musicXml).rootElement;
    final parts = _readParts(root);
    if (parts.isEmpty || parts.values.any((part) => part.isEmpty)) {
      throw const FormatException('MusicXML 没有可练习的声部');
    }
    final count = parts.values.first.length;
    if (count > _maxMeasures ||
        parts.values.any((part) => part.length != count)) {
      throw const FormatException('MusicXML 各声部的小节无法对齐或数量超限');
    }

    final parsed = parts.map(
      (id, measures) => MapEntry(id, _readMeasures(measures)),
    );
    final layout = _measureLayout(parsed.values, count);
    final order = _playbackOrder(layout);
    final measures = <RhythmMeasure>[];
    final tempos = <RhythmTempo>[];
    final priorTempos = <double?>[];
    final priorSwings = <_Swing?>[];
    double? writtenTempo;
    _Swing? writtenSwing;
    for (final bar in layout) {
      priorTempos.add(writtenTempo);
      writtenTempo = bar.tempos.values.lastOrNull ?? writtenTempo;
      priorSwings.add(writtenSwing);
      if (bar.swings.isNotEmpty) writtenSwing = bar.swings.last.value;
    }
    void setTempo(RhythmPosition position, double bpm) {
      if (tempos.lastOrNull?.position.compareTo(position) == 0) {
        tempos.removeLast();
      }
      if (tempos.lastOrNull?.bpm != bpm) {
        tempos.add(RhythmTempo(position: position, bpm: bpm));
      }
    }

    final attacks = {for (final id in parsed.keys) id: <RhythmPosition>[]};
    var start = _zero;
    var previousIndex = -1;
    _Swing? swing;
    for (final index in order) {
      final bar = layout[index];
      measures.add(
        RhythmMeasure(
          start: start,
          duration: bar.duration,
          beats: bar.meter.beats,
          beatUnit: bar.meter.unit,
          number: bar.number,
          groups: bar.meter.groups,
        ),
      );
      // Going back to a repeat restores the tempo in effect at its written start.
      if (priorTempos[index] case final tempo? when index <= previousIndex) {
        setTempo(start, tempo);
      }
      if (index <= previousIndex) swing = priorSwings[index];
      for (final mark in bar.tempos.entries) {
        setTempo(start + mark.key, mark.value);
      }
      final nominal = _meterDuration(bar.meter);
      final phase = index == 0 && bar.duration.compareTo(nominal) < 0
          ? nominal - bar.duration
          : _zero;
      for (final entry in parsed.entries) {
        final trackAttacks = attacks[entry.key]!;
        for (final attack in entry.value[index].playedAttacks(
          bar,
          swing,
          phase,
        )) {
          trackAttacks.add(start + attack);
        }
        if (trackAttacks.length > 100000) {
          throw const FormatException('展开反复后的 MusicXML 音头数量超限');
        }
      }
      if (bar.swings.isNotEmpty) swing = bar.swings.last.value;
      start += bar.duration;
      previousIndex = index;
    }
    if (tempos.lastOrNull?.position.compareTo(start) == 0) tempos.removeLast();

    final names = {
      for (final part
          in root.getElement('part-list')?.findElements('score-part') ??
              const <XmlElement>[])
        part.getAttribute('id'): _text(part, 'part-name'),
    };
    final notationTrackIndices = {
      for (final (index, id) in names.keys.indexed) id: index,
    };
    return RhythmScoreDocument(
      title:
          _text(root, 'movement-title') ??
          _text(root.getElement('work'), 'work-title'),
      musicXml: musicXml,
      tracks: [
        for (final entry in attacks.entries)
          RhythmScoreTrack(
            id: entry.key,
            name: names[entry.key] ?? entry.key,
            notationTrackIndex: notationTrackIndices[entry.key],
            score: RhythmScore(
              attacks: entry.value,
              duration: start,
              measures: measures,
              tempos: tempos,
            ),
          ),
      ],
    );
  }
}

/// Loads XML text from MusicXML files and compressed MusicXML containers.
final class MusicXmlScoreLoader implements RhythmScoreLoader {
  const MusicXmlScoreLoader();

  @override
  Set<String> get extensions => musicXmlScoreExtensions;

  @override
  Future<String> loadMusicXml(File file) async {
    if (await file.length() > _maxFileBytes) {
      throw const FormatException('MusicXML 文件过大');
    }
    final bytes = await file.readAsBytes();
    if (file.path.toLowerCase().endsWith('.mxl')) {
      return _readCompressed(bytes);
    }
    return _decodeXml(bytes);
  }

  String _readCompressed(List<int> bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('无效的 MusicXML 压缩包');
    }
    final container = _parseXml(_entryText(archive, 'META-INF/container.xml'));
    final roots = container.rootElement
        .getElement('rootfiles')
        ?.findElements('rootfile');
    final path = roots?.firstOrNull?.getAttribute('full-path');
    if (path == null || path.isEmpty) {
      throw const FormatException('MusicXML 压缩包缺少主谱路径');
    }
    return _entryText(archive, path);
  }

  String _entryText(Archive archive, String path) {
    final entry = archive.findFile(path);
    if (entry == null || !entry.isFile || entry.size > _maxFileBytes) {
      throw FormatException('MusicXML 压缩包中找不到可读取的 $path');
    }
    final List<int> content;
    try {
      content = entry.content as List<int>;
    } catch (_) {
      throw FormatException('无法解压 MusicXML 中的 $path');
    }
    if (content.length > _maxFileBytes) {
      throw const FormatException('MusicXML 解压文件过大');
    }
    return _decodeXml(content);
  }
}

typedef _Meter = ({int beats, int unit, List<int> groups});
typedef _InputBar = ({XmlElement measure, List<XmlElement> contents});
typedef _Swing = ({int division, int first, int second});
typedef _SwingChange = ({RhythmPosition position, _Swing? value});

const _maxFileBytes = 32 * 1024 * 1024;
const _maxMeasures = 10000;
const RhythmPosition _zero = (numerator: 0, denominator: 1);

XmlDocument _parseXml(String source) {
  try {
    return XmlDocument.parse(source);
  } on XmlException catch (error) {
    throw FormatException('无效的 MusicXML：${error.message}');
  }
}

String _decodeXml(List<int> bytes) {
  if (bytes.length >= 2) {
    final little = bytes[0] == 0xff && bytes[1] == 0xfe;
    final big = bytes[0] == 0xfe && bytes[1] == 0xff;
    if (little || big) {
      if (bytes.length.isOdd) {
        throw const FormatException('MusicXML 的 UTF-16 内容不完整');
      }
      return String.fromCharCodes([
        for (var i = 2; i < bytes.length; i += 2)
          little
              ? bytes[i] | (bytes[i + 1] << 8)
              : (bytes[i] << 8) | bytes[i + 1],
      ]);
    }
  }
  return utf8.decode(bytes);
}

Map<String, List<_InputBar>> _readParts(XmlElement root) {
  final parts = <String, List<_InputBar>>{};
  switch (root.name.local) {
    case 'score-partwise':
      for (final part in root.findElements('part')) {
        final id = _partId(part);
        if (parts.containsKey(id)) throw FormatException('MusicXML 声部 $id 重复');
        parts[id] = [
          for (final measure in part.findElements('measure'))
            (measure: measure, contents: measure.childElements.toList()),
        ];
      }
    case 'score-timewise':
      final measures = root.findElements('measure').toList();
      final ids = {
        for (final measure in measures)
          for (final part in measure.findElements('part')) _partId(part),
      };
      for (final id in ids) {
        parts[id] = [
          for (final measure in measures)
            (
              measure: measure,
              contents:
                  measure
                      .findElements('part')
                      .where((part) => _partId(part) == id)
                      .firstOrNull
                      ?.childElements
                      .toList() ??
                  const [],
            ),
        ];
      }
    default:
      throw const FormatException(
        'MusicXML 根节点必须是 score-partwise 或 score-timewise',
      );
  }
  return parts;
}

String _partId(XmlElement part) {
  final id = part.getAttribute('id');
  if (id == null || id.isEmpty) throw const FormatException('MusicXML 声部缺少 ID');
  return id;
}

List<_ReadBar> _readMeasures(List<_InputBar> measures) {
  var divisions = (numerator: 1, denominator: 1);
  final output = <_ReadBar>[];
  for (final input in measures) {
    final bar = _ReadBar(
      number: input.measure.getAttribute('number') ?? '${output.length + 1}',
      implicit: input.measure.getAttribute('implicit') == 'yes',
    );
    var cursor = _zero;
    _NoteSlot? chordHead;
    RhythmPosition length(
      XmlElement element,
      String child, {
      bool signed = false,
    }) {
      final value = _decimal(_text(element, child), child);
      if (!signed && value.numerator <= 0) {
        throw FormatException('MusicXML 小节 ${bar.number} 的 $child 必须大于零');
      }
      return value.scale(divisions.denominator, divisions.numerator);
    }

    for (final item in input.contents) {
      switch (item.name.local) {
        case 'attributes':
          final value = _text(item, 'divisions');
          if (value != null) {
            divisions = _decimal(value, 'divisions');
            if (divisions.numerator <= 0) {
              throw const FormatException('MusicXML divisions 必须大于零');
            }
          }
          for (final time in item.findElements('time')) {
            if (cursor.compareTo(_zero) != 0) {
              throw FormatException('MusicXML 小节 ${bar.number} 中途切换了拍号');
            }
            bar.setMeter(_readMeter(time));
          }
        case 'note':
          if (item.getElement('grace') != null) {
            throw FormatException('MusicXML 小节 ${bar.number} 的倚音需要指定评分时值');
          }
          if (item.findAllElements('tremolo').isNotEmpty ||
              item
                  .findElements('beam')
                  .any((beam) => beam.getAttribute('repeater') == 'yes')) {
            throw FormatException('MusicXML 小节 ${bar.number} 含未展开的震音');
          }
          final duration = length(item, 'duration');
          final chord = item.getElement('chord') != null;
          if (chord && chordHead == null) {
            throw FormatException('MusicXML 小节 ${bar.number} 的和弦缺少首音');
          }
          final slot = chord
              ? chordHead!
              : _NoteSlot(cursor, duration, _text(item, 'type'));
          final onset = slot.position;
          final end = onset + duration;
          if (!chord) {
            final lane = (
              _text(item, 'voice') ?? '1',
              _text(item, 'staff') ?? '1',
            );
            (bar.voices[lane] ??= []).add(slot);
            chordHead = slot;
            cursor = end;
          }
          if (end.compareTo(bar.extent) > 0) bar.extent = end;
          if (item.getElement('rest') == null &&
              item.getElement('cue') == null) {
            final ties = item.findElements('tie').toList();
            final tieMarks = ties.isNotEmpty
                ? ties
                : item.getElement('notations')?.findElements('tied') ??
                      const <XmlElement>[];
            if (item.getAttribute('time-only') != null ||
                tieMarks.any((tie) => tie.getAttribute('time-only') != null)) {
              throw FormatException('MusicXML 小节 ${bar.number} 含指定反复轮次的音符或延音');
            }
            final continuation = tieMarks.any(
              (tie) =>
                  const {'stop', 'continue'}.contains(tie.getAttribute('type')),
            );
            if (!continuation) {
              final displacement = item.getAttribute('attack');
              final attack = displacement == null
                  ? onset
                  : onset +
                        _decimal(
                          displacement,
                          'attack',
                        ).scale(divisions.denominator, divisions.numerator);
              if (attack.compareTo(_zero) < 0) {
                throw FormatException('MusicXML 小节 ${bar.number} 的音头位移超出小节');
              }
              slot.attacks.add(attack);
            }
          }
        case 'backup':
          cursor -= length(item, 'duration');
          if (cursor.compareTo(_zero) < 0) {
            throw FormatException('MusicXML 小节 ${bar.number} 的声部回退超出小节');
          }
          chordHead = null;
        case 'forward':
          cursor += length(item, 'duration');
          if (cursor.compareTo(bar.extent) > 0) bar.extent = cursor;
          chordHead = null;
        case 'direction':
        case 'sound':
          final sound = item.name.local == 'sound'
              ? item
              : item.getElement('sound');
          final tempo = _readTempo(item, sound, bar.number);
          final swing = _readSwing(sound, bar.number);
          if (tempo != null || swing != null) {
            final directionOffset = item.getElement('offset');
            final offset = sound?.getElement('offset') != null
                ? length(sound!, 'offset', signed: true)
                : directionOffset != null &&
                      (sound == null ||
                          directionOffset.getAttribute('sound') == 'yes')
                ? length(item, 'offset', signed: true)
                : _zero;
            final position = cursor + offset;
            if (position.compareTo(_zero) < 0) {
              throw FormatException('MusicXML 小节 ${bar.number} 的播放标记位置超出小节');
            }
            if (tempo != null) bar.tempos.add((position: position, bpm: tempo));
            if (swing != null) {
              bar.swings.add((position: position, value: swing.value));
            }
          }
        case 'barline':
          bar.markers.add(item);
      }
    }
    for (final slots in bar.voices.values) {
      slots.sort((a, b) => a.position.compareTo(b.position));
    }
    output.add(bar);
  }
  return output;
}

_Meter _readMeter(XmlElement time) {
  final groups = <({int beats, int unit})>[];
  List<int>? pending;
  for (final child in time.childElements) {
    if (child.name.local == 'beats') {
      pending = child.innerText
          .split('+')
          .map((x) => _positiveInt(x, 'beats'))
          .toList();
    } else if (child.name.local == 'beat-type' && pending != null) {
      final unit = _positiveInt(child.innerText, 'beat-type');
      groups.addAll(pending.map((beats) => (beats: beats, unit: unit)));
      pending = null;
    }
  }
  if (groups.isEmpty || pending != null) {
    throw const FormatException('MusicXML 无法确定自由拍小节的时值');
  }
  var commonUnit = 1;
  for (final group in groups) {
    commonUnit = (commonUnit ~/ commonUnit.gcd(group.unit)) * group.unit;
    if (commonUnit > 1000000) {
      throw const FormatException('MusicXML 拍号分母超出支持范围');
    }
  }
  final counts = [
    for (final group in groups) group.beats * (commonUnit ~/ group.unit),
  ];
  return (
    beats: counts.reduce((a, b) => a + b),
    unit: commonUnit,
    groups: counts.length == 1 ? const [] : counts,
  );
}

double? _readTempo(XmlElement element, XmlElement? sound, String bar) {
  if (sound != null) {
    const jumps = {'dacapo', 'dalsegno', 'tocoda', 'fine', 'forward-repeat'};
    if (sound.attributes.any(
      (attribute) =>
          jumps.contains(attribute.name.local) && attribute.value != 'no',
    )) {
      throw FormatException('MusicXML 小节 $bar 使用了跳转或结束指令');
    }
  }
  final value = sound?.getAttribute('tempo');
  final metro = element.getElement('direction-type')?.getElement('metronome');
  if (value == null && metro == null) return null;
  if (sound?.getAttribute('time-only') != null) {
    throw FormatException('MusicXML 小节 $bar 含指定反复轮次的速度');
  }
  double bpm;
  if (value != null) {
    bpm = double.tryParse(value) ?? double.nan;
  } else {
    const units = {
      'maxima': 32.0,
      'long': 16.0,
      'breve': 8.0,
      'whole': 4.0,
      'half': 2.0,
      'quarter': 1.0,
      'eighth': .5,
      '16th': .25,
      '32nd': .125,
      '64th': .0625,
      '128th': .03125,
      '256th': .015625,
      '512th': .0078125,
      '1024th': .00390625,
    };
    final unit = units[_text(metro, 'beat-unit')];
    final rate = double.tryParse(_text(metro, 'per-minute') ?? '');
    if (unit == null || rate == null) {
      throw FormatException('MusicXML 小节 $bar 含无法换算的节拍器速度');
    }
    final dots = metro!.findElements('beat-unit-dot').length;
    bpm = rate * unit * (2 - math.pow(.5, dots));
  }
  if (!bpm.isFinite || bpm <= 0) {
    throw FormatException('MusicXML 小节 $bar 的速度必须大于零');
  }
  return bpm;
}

({_Swing? value})? _readSwing(XmlElement? sound, String bar) {
  final swing = sound?.getElement('swing');
  if (swing == null) return null;
  if (sound!.getAttribute('time-only') != null) {
    throw FormatException('MusicXML 小节 $bar 含指定反复轮次的摇摆节奏');
  }
  if (swing.getElement('straight') != null) return (value: null);
  final type = _text(swing, 'swing-type') ?? 'eighth';
  final division = switch (type) {
    'eighth' => 2,
    '16th' => 4,
    _ => throw FormatException('MusicXML 小节 $bar 的摇摆音符类型无效'),
  };
  return (
    value: (
      division: division,
      first: _positiveInt(_text(swing, 'first') ?? '', 'swing first'),
      second: _positiveInt(_text(swing, 'second') ?? '', 'swing second'),
    ),
  );
}

final class _NoteSlot {
  _NoteSlot(this.position, this.duration, this.type);

  final RhythmPosition position;
  final RhythmPosition duration;
  final String? type;
  final attacks = <RhythmPosition>[];

  bool isNominal(_Swing swing, RhythmPosition unit) =>
      type == (swing.division == 2 ? 'eighth' : '16th') &&
      duration.compareTo(unit) == 0;
}

class _ReadBar {
  _ReadBar({required this.number, required this.implicit});

  final String number;
  final bool implicit;
  RhythmPosition extent = _zero;
  _Meter? meter;
  final voices = <(String, String), List<_NoteSlot>>{};
  final tempos = <({RhythmPosition position, double bpm})>[];
  final swings = <_SwingChange>[];
  final markers = <XmlElement>[];

  void setMeter(_Meter value) {
    if (meter case final previous? when !_sameMeter(previous, value)) {
      throw FormatException('MusicXML 小节 $number 的拍号冲突');
    }
    meter = value;
  }

  List<RhythmPosition> playedAttacks(
    _BarLayout layout,
    _Swing? startSwing,
    RhythmPosition phase,
  ) {
    final attacks = <RhythmPosition>[];
    for (final slots in voices.values) {
      var swing = startSwing;
      var change = 0;
      for (var i = 0; i < slots.length; i++) {
        final first = slots[i];
        while (change < layout.swings.length &&
            layout.swings[change].position.compareTo(first.position) <= 0) {
          swing = layout.swings[change++].value;
        }
        attacks.addAll(first.attacks);
        if (swing == null || i + 1 == slots.length) continue;
        final second = slots[i + 1];
        final unit = (numerator: 1, denominator: swing.division);
        final aligned = (first.position + phase).scale(swing.division ~/ 2);
        if (aligned.numerator % aligned.denominator != 0 ||
            !first.isNominal(swing, unit) ||
            !second.isNominal(swing, unit) ||
            second.position.compareTo(first.position + unit) != 0) {
          continue;
        }
        if (change < layout.swings.length &&
            layout.swings[change].position.compareTo(second.position) <= 0) {
          throw FormatException('MusicXML 小节 $number 在摇摆音符对中间切换了摇摆方式');
        }
        final delay =
            unit.scale(2 * swing.first, swing.first + swing.second) - unit;
        attacks.addAll(second.attacks.map((attack) => attack + delay));
        i++;
      }
    }
    attacks.sort((a, b) => a.compareTo(b));
    if ((attacks.firstOrNull?.compareTo(_zero) ?? 0) < 0 ||
        (attacks.lastOrNull?.compareTo(layout.duration) ?? -1) >= 0) {
      throw FormatException('MusicXML 小节 $number 的音头位移超出小节');
    }
    // Coincident attacks in different voices share a single detection target.
    var unique = 0;
    for (final attack in attacks) {
      if (unique == 0 || attacks[unique - 1].compareTo(attack) != 0) {
        attacks[unique++] = attack;
      }
    }
    attacks.length = unique;
    return attacks;
  }
}

bool _sameMeter(_Meter a, _Meter b) =>
    a.beats == b.beats &&
    a.unit == b.unit &&
    a.groups.join(',') == b.groups.join(',');

class _BarLayout {
  _BarLayout({
    required this.number,
    required this.duration,
    required this.meter,
    required this.tempos,
    required this.swings,
  });

  final String number;
  final RhythmPosition duration;
  final _Meter meter;
  final Map<RhythmPosition, double> tempos;
  final List<_SwingChange> swings;
  Set<int>? endingStart;
  bool endingStop = false;
  bool forward = false;
  int? backward;
}

RhythmPosition _meterDuration(_Meter meter) =>
    (numerator: 4, denominator: 1).scale(meter.beats, meter.unit);

List<_BarLayout> _measureLayout(Iterable<List<_ReadBar>> parts, int count) {
  var meter = (beats: 4, unit: 4, groups: const <int>[]);
  final output = <_BarLayout>[];
  for (var index = 0; index < count; index++) {
    final bars = [for (final part in parts) part[index]];
    final number = bars.first.number;
    _Meter? change;
    var extent = _zero;
    final tempos = <({RhythmPosition position, double bpm})>[];
    final swings = <_SwingChange>[];
    for (final bar in bars) {
      if (bar.meter case final value?) {
        if (change != null && !_sameMeter(change, value)) {
          throw FormatException('MusicXML 小节 $number 的各声部拍号冲突');
        }
        change = value;
      }
      if (bar.extent.compareTo(extent) > 0) extent = bar.extent;
      tempos.addAll(bar.tempos);
      swings.addAll(bar.swings);
    }
    meter = change ?? meter;
    final nominal = _meterDuration(meter);
    final pickup = index == 0 && number == '0';
    final implicit = bars.any((bar) => bar.implicit);
    final duration =
        (extent.numerator > 0 && (implicit || pickup)) ||
            extent.compareTo(nominal) > 0
        ? extent
        : nominal;
    tempos.sort((a, b) => a.position.compareTo(b.position));
    final tempoMap = <RhythmPosition, double>{};
    RhythmPosition? previous;
    for (final mark in tempos) {
      if (mark.position.compareTo(duration) > 0) {
        throw FormatException('MusicXML 小节 $number 的速度位置超出小节');
      }
      if (previous != null && previous.compareTo(mark.position) == 0) {
        if ((tempoMap[previous]! - mark.bpm).abs() > 1e-6) {
          throw FormatException('MusicXML 小节 $number 同一位置有不同速度');
        }
        continue;
      }
      tempoMap[mark.position] = mark.bpm;
      previous = mark.position;
    }
    swings.sort((a, b) => a.position.compareTo(b.position));
    final swingChanges = <_SwingChange>[];
    for (final mark in swings) {
      if (mark.position.compareTo(duration) > 0) {
        throw FormatException('MusicXML 小节 $number 的摇摆位置超出小节');
      }
      if (swingChanges.lastOrNull case final last?
          when last.position.compareTo(mark.position) == 0) {
        if (last.value != mark.value) {
          throw FormatException('MusicXML 小节 $number 同一位置有不同摇摆方式');
        }
      } else {
        swingChanges.add(mark);
      }
    }
    output.add(
      _BarLayout(
        number: number,
        duration: duration,
        meter: meter,
        tempos: tempoMap,
        swings: swingChanges,
      ),
    );
  }
  for (var index = 0; index < count; index++) {
    for (final part in parts) {
      for (final barline in part[index].markers) {
        _applyBarline(output, index, barline);
      }
    }
  }
  return output;
}

void _applyBarline(List<_BarLayout> bars, int index, XmlElement barline) {
  final location = barline.getAttribute('location') ?? 'right';
  final repeat = barline.getElement('repeat');
  final ending = barline.getElement('ending');
  if (repeat == null && ending == null) return;
  if (location == 'middle') {
    throw const FormatException('MusicXML 小节内的反复位置无法展开');
  }
  final boundary = location == 'left' ? index : index + 1;
  if (repeat != null) {
    switch (repeat.getAttribute('direction')) {
      case 'forward' when boundary < bars.length:
        bars[boundary].forward = true;
      case 'backward' when boundary > 0:
        final count = _positiveInt(
          repeat.getAttribute('times') ?? '2',
          'repeat times',
        );
        final bar = bars[boundary - 1];
        if (bar.backward != null && bar.backward != count) {
          throw const FormatException('MusicXML 的反复次数冲突');
        }
        bar.backward = count;
      default:
        throw const FormatException('MusicXML 反复标记位置无效');
    }
  }
  if (ending != null) {
    switch (ending.getAttribute('type')) {
      case 'start' when boundary < bars.length:
        final passes = <int>{};
        for (final range in (ending.getAttribute('number') ?? '').split(',')) {
          final limits = range.trim().split('-');
          final first = _positiveInt(limits.first, 'ending number');
          final last = _positiveInt(limits.last, 'ending number');
          if (limits.length > 2 || last < first || last > 1000) {
            throw const FormatException('MusicXML 反复结尾的轮次无效');
          }
          for (var pass = first; pass <= last; pass++) {
            passes.add(pass);
          }
        }
        final old = bars[boundary].endingStart;
        if (old != null &&
            (old.length != passes.length || !old.containsAll(passes))) {
          throw const FormatException('MusicXML 各声部反复结尾冲突');
        }
        bars[boundary].endingStart = passes;
      case 'stop' || 'discontinue' when boundary > 0:
        bars[boundary - 1].endingStop = true;
      default:
        throw const FormatException('MusicXML 反复结尾位置无效');
    }
  }
}

typedef _Repeat = ({int start, int end, int count});

List<int> _playbackOrder(List<_BarLayout> bars) {
  final starts = <int, _Repeat>{};
  final pending = <int>[];
  final endings = <Set<int>?>[];
  Set<int>? ending;
  for (var index = 0; index < bars.length; index++) {
    final bar = bars[index];
    if (bar.forward) pending.add(index);
    if (bar.endingStart case final next?) {
      if (ending != null) throw const FormatException('MusicXML 反复结尾重叠');
      ending = next;
    }
    endings.add(ending);
    if (bar.endingStop) ending = null;
    if (bar.backward case final count?) {
      final start = pending.isEmpty ? 0 : pending.removeLast();
      if (starts.containsKey(start)) {
        throw const FormatException('MusicXML 反复区间共用起点');
      }
      starts[start] = (start: start, end: index, count: count);
    }
  }
  if (pending.isNotEmpty) throw const FormatException('MusicXML 反复缺少结束标记');

  final stack = <({_Repeat repeat, int pass})>[];
  final order = <int>[];
  int? completedPass;
  var index = 0;
  var visited = 0;
  while (index < bars.length) {
    if (visited++ >= _maxMeasures) {
      throw const FormatException('MusicXML 反复展开后小节数量超限');
    }
    if (starts[index] case final repeat?
        when stack.lastOrNull?.repeat != repeat) {
      stack.add((repeat: repeat, pass: 1));
    }
    final active = stack.lastOrNull;
    final allowed = endings[index];
    if (allowed == null) completedPass = null;
    final pass = completedPass ?? active?.pass;
    if (allowed != null && pass == null) {
      throw const FormatException('MusicXML 反复结尾缺少所属反复区间');
    }
    final play = allowed == null || allowed.contains(pass);
    if (play) order.add(index);
    if (active != null && active.repeat.end == index) {
      stack.removeLast();
      if (active.pass < active.repeat.count) {
        if (!play) throw const FormatException('MusicXML 反复结尾需要额外的跳转规则');
        stack.add((repeat: active.repeat, pass: active.pass + 1));
        completedPass = null;
        index = active.repeat.start;
        continue;
      }
      completedPass = active.pass;
    }
    index++;
  }
  return order;
}

String? _text(XmlElement? element, String child) {
  final value = element?.getElement(child)?.innerText.trim();
  return value == null || value.isEmpty ? null : value;
}

int _positiveInt(String source, String name) {
  final value = int.tryParse(source.trim());
  if (value == null || value <= 0 || value > 1000000) {
    throw FormatException('MusicXML 的 $name 无效');
  }
  return value;
}

RhythmPosition _decimal(String? source, String name) {
  final match = RegExp(
    r'^([+-]?)([0-9]*)(?:\.([0-9]*))?$',
  ).firstMatch(source ?? '');
  final digits = '${match?[2] ?? ''}${match?[3] ?? ''}';
  final fractionalDigits = match?[3]?.length ?? 0;
  if (match == null || digits.isEmpty || digits.length > 16) {
    throw FormatException('MusicXML 的 $name 无效');
  }
  final denominator = math.pow(10, fractionalDigits).toInt();
  final numerator = int.parse('${match[1]}$digits');
  final divisor = numerator.gcd(denominator);
  return (numerator: numerator ~/ divisor, denominator: denominator ~/ divisor);
}
