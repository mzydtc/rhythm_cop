import 'rhythm_score.dart';

enum RhythmEventKind { attack, rest, tie }

enum RhythmNoteValue {
  whole(1, 'whole'),
  half(2, 'half'),
  quarter(4, 'quarter'),
  eighth(8, 'eighth'),
  sixteenth(16, '16th'),
  thirtySecond(32, '32nd'),
  sixtyFourth(64, '64th'),
  hundredTwentyEighth(128, '128th');

  const RhythmNoteValue(this.denominator, this.musicXmlType);

  final int denominator;
  final String musicXmlType;
}

/// A written symbol and its exact duration in quarter-note units.
final class RhythmDraftEvent {
  const RhythmDraftEvent({
    required this.kind,
    this.value = RhythmNoteValue.quarter,
    this.dots = 0,
    this.actual = 1,
    this.normal = 1,
    this.customDuration,
  });

  static const maxDots = 3;
  static const maxTupletCount = 128;

  final RhythmEventKind kind;
  final RhythmNoteValue value;
  final int dots;
  final int actual;
  final int normal;
  final RhythmPosition? customDuration;

  RhythmPosition get writtenDuration {
    RangeError.checkValueInInterval(dots, 0, maxDots, 'dots');
    final divisor = 1 << dots;
    return (
      numerator: 4,
      denominator: value.denominator,
    ).scale(2 * divisor - 1, divisor);
  }

  RhythmPosition get duration =>
      customDuration ?? writtenDuration.scale(normal, actual);
}

/// All voices start at the barline. Unfilled portions are silent.
final class RhythmDraftBar {
  RhythmDraftBar({
    List<int> groups = const [4],
    this.beatUnit = 4,
    List<List<RhythmDraftEvent>> voices = const [[]],
    this.bpm,
    this.length,
  }) : groups = List.unmodifiable(groups),
       voices = List.unmodifiable(
         voices.map(List<RhythmDraftEvent>.unmodifiable),
       );

  static const maxVoices = 4;
  static const maxEventsPerVoice = 256;
  static const maxBeats = 64;
  static const maxBeatUnit = 128;
  static const maxBpm = 999.0;

  final List<int> groups;
  final int beatUnit;
  final List<List<RhythmDraftEvent>> voices;
  final double? bpm;
  final RhythmPosition? length;

  int get beats => groups.fold(0, (total, group) => total + group);

  RhythmPosition get nominalDuration =>
      (numerator: 4, denominator: beatUnit).scale(beats);

  RhythmPosition get duration => length ?? nominalDuration;
}

/// Editable rhythmic material. MusicXML stores the authored score.
final class RhythmDraft {
  RhythmDraft({required this.title, required List<RhythmDraftBar> bars})
    : bars = List.unmodifiable(bars);

  factory RhythmDraft.empty() =>
      RhythmDraft(title: '自定义节奏', bars: [RhythmDraftBar()]);

  static const maxBars = 256;

  final String title;
  final List<RhythmDraftBar> bars;
}
