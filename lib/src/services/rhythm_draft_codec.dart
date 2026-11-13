import 'package:xml/xml.dart';

import '../models/rhythm_draft.dart';
import '../models/rhythm_score.dart';

const RhythmPosition _zero = (numerator: 0, denominator: 1);
const _software = 'BeatPeck Rhythm Editor';
const _customNoteId = 'beatpeck-custom-';

/// Saves editor drafts as MusicXML and reopens scores authored by the editor.
final class RhythmDraftCodec {
  const RhythmDraftCodec();

  String encode(RhythmDraft draft) {
    final prepared = _prepare(draft);
    final xml = XmlBuilder()
      ..processing('xml', 'version="1.0" encoding="UTF-8"');
    xml.element(
      'score-partwise',
      attributes: {'version': '4.0'},
      nest: () {
        xml.element(
          'work',
          nest: () {
            xml.element('work-title', nest: draft.title.trim());
          },
        );
        xml.element(
          'identification',
          nest: () {
            xml.element(
              'encoding',
              nest: () {
                xml.element('software', nest: _software);
              },
            );
          },
        );
        xml.element(
          'part-list',
          nest: () {
            xml.element(
              'score-part',
              attributes: {'id': 'P1'},
              nest: () {
                xml.element('part-name', nest: '节奏');
              },
            );
          },
        );
        xml.element(
          'part',
          attributes: {'id': 'P1'},
          nest: () {
            for (final (index, measure) in prepared.indexed) {
              final next = prepared.elementAtOrNull(index + 1)?.bar;
              _writeBar(xml, measure, index, next);
            }
          },
        );
      },
    );
    return xml.buildDocument().toXmlString(pretty: true);
  }

  RhythmDraft? tryDecode(String musicXml) {
    if (!musicXml.contains(_software)) {
      return null;
    }
    final XmlElement? root;
    try {
      root = XmlDocument.parse(musicXml).childElements.firstOrNull;
    } on XmlException {
      throw const FormatException('无法读取节奏编辑器保存的 MusicXML。');
    }
    if (root == null) return null;
    final software = root
        .getElement('identification')
        ?.getElement('encoding')
        ?.findElements('software');
    if (software?.any((element) => element.innerText.trim() == _software) !=
        true) {
      return null;
    }
    final parts = root.findElements('part').toList();
    if (root.name.local != 'score-partwise' || parts.length != 1) {
      throw const FormatException('节奏编辑器谱例需要一个有效的节奏轨道。');
    }
    final draft = RhythmDraft(
      title: _text(root.getElement('work'), 'work-title') ?? '',
      bars: parts.single.findElements('measure').map(_readBar).toList(),
    );
    _prepare(draft);
    return draft;
  }
}

final class _PreparedBar {
  const _PreparedBar(this.bar, this.duration, this.divisions, this.voiceEnds);

  final RhythmDraftBar bar;
  final RhythmPosition duration;
  final int divisions;
  final List<RhythmPosition> voiceEnds;
}

List<_PreparedBar> _prepare(RhythmDraft draft) {
  final title = draft.title.trim();
  if (title.isEmpty || title.length > 120) {
    throw const FormatException('节奏名称须为 1 到 120 个字符。');
  }
  if (draft.bars.isEmpty || draft.bars.length > RhythmDraft.maxBars) {
    throw const FormatException('谱例须包含 1 到 ${RhythmDraft.maxBars} 个小节。');
  }

  final prepared = <_PreparedBar>[];
  final canTie = List.filled(RhythmDraftBar.maxVoices, false);
  for (final (index, bar) in draft.bars.indexed) {
    final label = '第 ${index + 1} 小节';
    if (bar.groups.isEmpty ||
        bar.groups.any(
          (group) => group <= 0 || group > RhythmDraftBar.maxBeats,
        ) ||
        bar.beats > RhythmDraftBar.maxBeats ||
        bar.beatUnit < 1 ||
        bar.beatUnit > RhythmDraftBar.maxBeatUnit) {
      throw FormatException('$label 的拍号无效。');
    }
    if (bar.bpm case final bpm?
        when !bpm.isFinite || bpm < 1 || bpm > RhythmDraftBar.maxBpm) {
      throw FormatException(
        '$label 的速度须为 1 到 ${RhythmDraftBar.maxBpm.toInt()} BPM。',
      );
    }
    final duration = _positivePosition(bar.duration, '$label 的长度');
    if (duration.compareTo(bar.nominalDuration) > 0) {
      throw FormatException('$label 的长度超过拍号规定的时值。');
    }
    if (bar.voices.isEmpty || bar.voices.length > RhythmDraftBar.maxVoices) {
      throw FormatException('$label 须包含 1 到 ${RhythmDraftBar.maxVoices} 个声部。');
    }

    var divisions = duration.denominator;
    final voiceEnds = <RhythmPosition>[];
    for (final (voiceIndex, voice) in bar.voices.indexed) {
      final voiceLabel = '$label 声部 ${voiceIndex + 1}';
      if (voice.length > RhythmDraftBar.maxEventsPerVoice) {
        throw FormatException('$voiceLabel 的节奏符号数量超限。');
      }
      var end = _zero;
      for (final (eventIndex, event) in voice.indexed) {
        final eventLabel = '$voiceLabel 的第 ${eventIndex + 1} 个符号';
        if (event.dots < 0 ||
            event.dots > RhythmDraftEvent.maxDots ||
            event.actual < 1 ||
            event.actual > RhythmDraftEvent.maxTupletCount ||
            event.normal < 1 ||
            event.normal > RhythmDraftEvent.maxTupletCount) {
          throw FormatException('$eventLabel 的附点或连音比例无效。');
        }
        final eventDuration = _positivePosition(
          event.duration,
          '$eventLabel 的时值',
        );
        if (eventDuration.compareTo(duration - end) > 0) {
          throw FormatException('$voiceLabel 的时值超过小节长度。');
        }
        divisions = _commonDivisions(
          divisions,
          eventDuration.denominator,
          label,
        );
        if (event.kind == RhythmEventKind.tie && !canTie[voiceIndex]) {
          throw FormatException('$eventLabel 须延续前一个相接的音符。');
        }
        canTie[voiceIndex] = event.kind != RhythmEventKind.rest;
        end += eventDuration;
      }
      final compare = end.compareTo(duration);
      if (voice.isEmpty || compare < 0) canTie[voiceIndex] = false;
      voiceEnds.add(end);
    }
    for (var index = bar.voices.length; index < canTie.length; index++) {
      canTie[index] = false;
    }
    prepared.add(_PreparedBar(bar, duration, divisions, voiceEnds));
  }
  return prepared;
}

RhythmPosition _positivePosition(RhythmPosition position, String label) {
  if (position.numerator <= 0 ||
      position.numerator > 256000000 ||
      position.denominator <= 0 ||
      position.denominator > 1000000) {
    throw FormatException('$label 须为有效的正分数，分母最多为 1000000。');
  }
  return position.scale(1);
}

int _commonDivisions(int left, int right, String label) {
  // Each duration must remain an integer in MusicXML's divisions per quarter.
  final next = (left ~/ left.gcd(right)) * right;
  if (next > 999999999999) {
    throw FormatException('$label 的组合分母过大，请简化分数时值。');
  }
  return next;
}

void _writeBar(
  XmlBuilder xml,
  _PreparedBar prepared,
  int index,
  RhythmDraftBar? next,
) {
  final bar = prepared.bar;
  final divisions = prepared.divisions;
  final ticks = _ticks(prepared.duration, divisions);
  xml.element(
    'measure',
    attributes: {
      'number': '${index + 1}',
      if (bar.length != null) 'implicit': 'yes',
    },
    nest: () {
      xml.element(
        'attributes',
        nest: () {
          xml.element('divisions', nest: '$divisions');
          xml.element(
            'time',
            nest: () {
              xml.element('beats', nest: bar.groups.join('+'));
              xml.element('beat-type', nest: '${bar.beatUnit}');
            },
          );
          if (index == 0) {
            xml.element(
              'clef',
              nest: () {
                xml.element('sign', nest: 'G');
                xml.element('line', nest: '2');
              },
            );
          }
        },
      );
      if (bar.bpm case final bpm?) {
        xml.element(
          'direction',
          nest: () {
            xml.element(
              'direction-type',
              nest: () {
                xml.element(
                  'metronome',
                  nest: () {
                    xml.element('beat-unit', nest: 'quarter');
                    xml.element('per-minute', nest: '$bpm');
                  },
                );
              },
            );
            xml.element('sound', attributes: {'tempo': '$bpm'});
          },
        );
      }
      for (final (voiceIndex, voice) in bar.voices.indexed) {
        final voiceNumber = voiceIndex + 1;
        if (voiceIndex != 0) {
          xml.element(
            'backup',
            nest: () {
              xml.element('duration', nest: '$ticks');
            },
          );
        }
        final end = prepared.voiceEnds[voiceIndex];
        final padding = prepared.duration - end;
        final nextVoice = next?.voices.elementAtOrNull(voiceIndex);
        final tiesAcrossBar =
            padding.numerator == 0 &&
            nextVoice?.firstOrNull?.kind == RhythmEventKind.tie;
        var tupletEnd = -1;
        for (final (eventIndex, event) in voice.indexed) {
          final startsTie = eventIndex + 1 < voice.length
              ? voice[eventIndex + 1].kind == RhythmEventKind.tie
              : tiesAcrossBar;
          final startsTuplet =
              eventIndex > tupletEnd && _startsTuplet(voice, eventIndex);
          if (startsTuplet) tupletEnd = eventIndex + event.actual - 1;
          _writeEvent(
            xml,
            event,
            ticks: _ticks(event.duration, divisions),
            voice: voiceNumber,
            customId:
                '$_customNoteId${index + 1}-$voiceNumber-${eventIndex + 1}',
            startsTie: startsTie,
            startsTuplet: startsTuplet,
            endsTuplet: eventIndex == tupletEnd,
          );
        }
        if (voice.isEmpty) {
          xml.element(
            'note',
            nest: () {
              xml.element('rest', attributes: {'measure': 'yes'});
              xml.element('duration', nest: '$ticks');
              xml.element('voice', nest: '$voiceNumber');
            },
          );
        } else if (padding.numerator > 0) {
          xml.element(
            'forward',
            nest: () {
              xml.element('duration', nest: '${_ticks(padding, divisions)}');
              xml.element('voice', nest: '$voiceNumber');
            },
          );
        }
      }
    },
  );
}

bool _startsTuplet(List<RhythmDraftEvent> voice, int index) {
  final first = voice[index];
  if (first.customDuration != null ||
      first.actual < 2 ||
      first.actual == first.normal ||
      index + first.actual > voice.length) {
    return false;
  }
  for (var offset = 1; offset < first.actual; offset++) {
    final event = voice[index + offset];
    if (event.customDuration != null ||
        event.actual != first.actual ||
        event.normal != first.normal ||
        event.value != first.value ||
        event.dots != first.dots) {
      return false;
    }
  }
  return true;
}

void _writeEvent(
  XmlBuilder xml,
  RhythmDraftEvent event, {
  required int ticks,
  required int voice,
  required String customId,
  required bool startsTie,
  required bool startsTuplet,
  required bool endsTuplet,
}) {
  final stopsTie = event.kind == RhythmEventKind.tie;
  final custom = event.customDuration;
  final ratio = custom != null
      ? event.writtenDuration.scale(custom.denominator, custom.numerator)
      : (numerator: event.actual, denominator: event.normal);
  xml.element(
    'note',
    attributes: {if (custom != null) 'id': customId},
    nest: () {
      if (event.kind == RhythmEventKind.rest) {
        xml.element('rest');
      } else {
        xml.element(
          'pitch',
          nest: () {
            xml.element('step', nest: 'B');
            xml.element('octave', nest: '4');
          },
        );
      }
      xml.element('duration', nest: '$ticks');
      if (stopsTie) xml.element('tie', attributes: {'type': 'stop'});
      if (startsTie) xml.element('tie', attributes: {'type': 'start'});
      xml.element('voice', nest: '$voice');
      xml.element('type', nest: event.value.musicXmlType);
      for (var dot = 0; dot < event.dots; dot++) {
        xml.element('dot');
      }
      if (ratio.numerator != 1 || ratio.denominator != 1) {
        xml.element(
          'time-modification',
          nest: () {
            xml.element('actual-notes', nest: '${ratio.numerator}');
            xml.element('normal-notes', nest: '${ratio.denominator}');
          },
        );
      }
      if (stopsTie || startsTie || startsTuplet || endsTuplet) {
        xml.element(
          'notations',
          nest: () {
            if (stopsTie) xml.element('tied', attributes: {'type': 'stop'});
            if (startsTie) xml.element('tied', attributes: {'type': 'start'});
            if (startsTuplet) {
              xml.element(
                'tuplet',
                attributes: {'type': 'start', 'bracket': 'yes'},
              );
            }
            if (endsTuplet) xml.element('tuplet', attributes: {'type': 'stop'});
          },
        );
      }
    },
  );
}

RhythmDraftBar _readBar(XmlElement measure) {
  final attributes = measure.getElement('attributes');
  final divisions = _integer(_text(attributes, 'divisions'), '时值单位');
  final time = attributes?.getElement('time');
  final groups = (_text(time, 'beats') ?? '')
      .split('+')
      .map((group) => _integer(group, '拍号分组'))
      .toList();
  final beatUnit = _integer(_text(time, 'beat-type'), '拍号分母');
  final voices = <List<RhythmDraftEvent>>[[]];
  var cursor = 0;
  int? barTicks;
  var padded = false;
  double? bpm;
  for (final element in measure.childElements) {
    switch (element.name.local) {
      case 'attributes':
        if (element != attributes) throw const FormatException('节奏小节含多个拍号。');
      case 'direction':
        final tempo = element.getElement('sound')?.getAttribute('tempo');
        if (tempo == null || bpm != null || cursor != 0 || voices.length != 1) {
          throw const FormatException('节奏小节的速度标记无效。');
        }
        bpm = double.tryParse(tempo);
        if (bpm == null) throw const FormatException('节奏小节的速度标记无效。');
      case 'note':
      case 'forward':
        final voice = _integer(_text(element, 'voice'), '声部编号');
        if (voice != voices.length || padded) {
          throw const FormatException('节奏小节的声部顺序无效。');
        }
        final ticks = _integer(_text(element, 'duration'), '时值');
        final next = cursor + ticks;
        if (next < cursor) throw const FormatException('节奏小节的时值过大。');
        final fullRest =
            element.getElement('rest')?.getAttribute('measure') == 'yes';
        if (fullRest && cursor != 0) {
          throw const FormatException('整小节休止须位于声部开头。');
        }
        padded = fullRest || element.name.local == 'forward';
        if (!padded) {
          voices.last.add(
            _readEvent(element, _positionFromTicks(ticks, divisions)),
          );
        }
        cursor = next;
      case 'backup':
        final duration = _integer(_text(element, 'duration'), '声部间距');
        barTicks ??= cursor;
        if (cursor != barTicks || duration != cursor) {
          throw const FormatException('节奏小节的声部长度不一致。');
        }
        voices.add([]);
        cursor = 0;
        padded = false;
      default:
        throw FormatException('节奏编辑器无法还原 ${element.name.local}。');
    }
  }
  if (barTicks != null && barTicks != cursor || cursor == 0) {
    throw const FormatException('节奏小节的声部长度不一致。');
  }
  final duration = _positionFromTicks(cursor, divisions);
  final bar = RhythmDraftBar(
    groups: groups,
    beatUnit: beatUnit,
    voices: voices,
    bpm: bpm,
    length: measure.getAttribute('implicit') == 'yes' ? duration : null,
  );
  if (bar.duration.compareTo(duration) != 0) {
    throw const FormatException('谱面小节长度与所记录的拍号不一致。');
  }
  return bar;
}

RhythmDraftEvent _readEvent(XmlElement note, RhythmPosition duration) {
  final pitch = note.getElement('pitch');
  final isRest = note.getElement('rest') != null;
  if ((!isRest &&
          (_text(pitch, 'step') != 'B' || _text(pitch, 'octave') != '4')) ||
      note.getElement('chord') != null ||
      note.getElement('grace') != null) {
    throw const FormatException('节奏编辑器只能还原节奏音符、休止和延音。');
  }
  final value = RhythmNoteValue.values
      .where((value) => value.musicXmlType == _text(note, 'type'))
      .firstOrNull;
  if (value == null) throw const FormatException('节奏音符的记谱时值无效。');
  final ties = note.findElements('tie');
  final tie = ties.any((element) => element.getAttribute('type') == 'stop');
  if (isRest && ties.isNotEmpty) throw const FormatException('休止不能延音。');
  final isCustom = note.getAttribute('id')?.startsWith(_customNoteId) == true;
  final ratio = isCustom ? null : note.getElement('time-modification');
  final event = RhythmDraftEvent(
    kind: isRest
        ? RhythmEventKind.rest
        : tie
        ? RhythmEventKind.tie
        : RhythmEventKind.attack,
    value: value,
    dots: note.findElements('dot').length,
    actual: ratio == null ? 1 : _integer(_text(ratio, 'actual-notes'), '连音实际数'),
    normal: ratio == null ? 1 : _integer(_text(ratio, 'normal-notes'), '连音标准数'),
    customDuration: isCustom ? duration : null,
  );
  if (event.dots > RhythmDraftEvent.maxDots ||
      event.actual > RhythmDraftEvent.maxTupletCount ||
      event.normal > RhythmDraftEvent.maxTupletCount ||
      event.duration.compareTo(duration) != 0) {
    throw const FormatException('节奏音符的实际时值与记谱不一致。');
  }
  return event;
}

RhythmPosition _positionFromTicks(int ticks, int divisions) =>
    (numerator: ticks, denominator: divisions).scale(1);

int _ticks(RhythmPosition value, int divisions) =>
    (BigInt.from(value.numerator) *
            BigInt.from(divisions) ~/
            BigInt.from(value.denominator))
        .toInt();

String? _text(XmlElement? element, String name) =>
    element?.getElement(name)?.innerText.trim();

int _integer(String? value, String label) {
  final number = value == null ? null : int.tryParse(value);
  if (number == null || number < 1 || number > 999999999999999) {
    throw FormatException('节奏谱例字段无效（$label）。');
  }
  return number;
}
