import 'metronome_settings.dart';
import 'onset_event.dart';
import 'rhythm_score.dart';

typedef PracticeBeatPosition = ({int bar, double beat});

class PracticeScoringEvent {
  const PracticeScoringEvent({
    required this.targetMs,
    required this.offsetMs,
    required this.kind,
    required this.onTime,
    required this.combo,
    this.scorePosition,
  });

  factory PracticeScoringEvent.fromOnset(
    OnsetEvent event, {
    PracticeBeatPosition? scorePosition,
  }) => PracticeScoringEvent(
    targetMs: event.targetTimestampMs,
    offsetMs: event.kind == OnsetKind.attack ? event.deltaMs : null,
    kind: event.kind,
    onTime: event.isOnTime,
    combo: event.combo,
    scorePosition: scorePosition,
  );

  final double targetMs;
  final double? offsetMs;
  final OnsetKind kind;
  final bool onTime;
  final int combo;
  final PracticeBeatPosition? scorePosition;

  PracticeBeatPosition position(MetronomeSettings settings) {
    if (scorePosition case final position?) return position;
    // The first measure on the transport is the count-in.
    final beat = settings.beatAt(targetMs) - settings.beatsPerBar;
    final rounded = (beat * 1000000).round() / 1000000;
    final bar = (rounded / settings.beatsPerBar).floor();
    return (bar: bar + 1, beat: rounded - bar * settings.beatsPerBar + 1);
  }

  Map<String, dynamic> toJson() => {
    'targetMs': targetMs,
    if (offsetMs != null) 'offsetMs': offsetMs,
    'kind': kind.name,
    'onTime': onTime,
    'combo': combo,
    if (scorePosition case final position?)
      'scorePosition': [position.bar, position.beat],
  };

  factory PracticeScoringEvent.fromJson(Map<String, dynamic> json) =>
      PracticeScoringEvent(
        targetMs: (json['targetMs'] as num).toDouble(),
        offsetMs: (json['offsetMs'] as num?)?.toDouble(),
        kind: OnsetKind.values.byName(json['kind'] as String),
        onTime: json['onTime'] as bool,
        combo: json['combo'] as int,
        scorePosition: switch (json['scorePosition']) {
          [final int bar, final num beat] => (bar: bar, beat: beat.toDouble()),
          _ => null,
        },
      );
}

class PracticeScoringTrace {
  const PracticeScoringTrace({
    required this.scoreMode,
    required this.events,
    this.clickBeats = const [],
    this.scoreRevision,
    this.inputConfiguration,
    this.assessmentGoal,
  });

  final bool scoreMode;
  final List<PracticeScoringEvent> events;
  final List<int> clickBeats;
  final String? scoreRevision, inputConfiguration;
  final int? assessmentGoal;

  Map<String, dynamic> toJson() => {
    'version': 1,
    'scoreMode': scoreMode,
    if (scoreRevision != null) 'scoreRevision': scoreRevision,
    if (inputConfiguration != null) 'inputConfiguration': inputConfiguration,
    if (assessmentGoal != null) 'assessmentGoal': assessmentGoal,
    if (clickBeats.isNotEmpty) 'clickBeats': clickBeats,
    'events': [for (final event in events) event.toJson()],
  };

  static PracticeScoringTrace? read(Map<String, dynamic>? json) {
    if (json == null || json['version'] != 1) return null;
    return PracticeScoringTrace(
      scoreMode: json['scoreMode'] as bool,
      scoreRevision: json['scoreRevision'] as String?,
      inputConfiguration: json['inputConfiguration'] as String?,
      assessmentGoal: json['assessmentGoal'] as int?,
      clickBeats:
          (json['clickBeats'] as List<dynamic>?)?.cast<int>() ?? const [],
      events: [
        for (final event in json['events'] as List<dynamic>)
          PracticeScoringEvent.fromJson(event as Map<String, dynamic>),
      ],
    );
  }
}

PracticeBeatPosition? locateScoreBeat(
  RhythmScore? score,
  MetronomeSettings settings,
  double targetMs, {
  int firstBar = 1,
}) {
  if (score == null || score.measures.isEmpty) return null;
  final quarter =
      (settings.beatAt(targetMs) - settings.beatsPerBar) *
      4 /
      settings.beatUnit;
  if (quarter < -1e-7) return null;
  final span = score.duration.asDouble;
  final local = (quarter + 1e-8) % span;
  var low = 0;
  var high = score.measures.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (score.measures[middle].start.asDouble <= local) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  if (low == 0) return null;
  final measure = score.measures[low - 1];
  final beat = (local - measure.start.asDouble) * measure.beatUnit / 4 + 1;
  return (bar: low + firstBar - 1, beat: (beat * 1000000).round() / 1000000);
}
