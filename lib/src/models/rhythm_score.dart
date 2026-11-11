import 'dart:collection';
import 'dart:math' as math;

import 'metronome_settings.dart';

/// A position or duration measured in quarter notes.
typedef RhythmPosition = ({int numerator, int denominator});

extension RhythmPositionMath on RhythmPosition {
  double get asDouble => numerator / denominator;

  int compareTo(RhythmPosition other) {
    _checkDenominators(denominator, other.denominator);
    final left = BigInt.from(numerator) * BigInt.from(other.denominator);
    final right = BigInt.from(other.numerator) * BigInt.from(denominator);
    return left.compareTo(right);
  }

  RhythmPosition operator +(RhythmPosition other) =>
      _combine(other, subtract: false);

  RhythmPosition operator -(RhythmPosition other) =>
      _combine(other, subtract: true);

  RhythmPosition scale(int numerator, [int denominator = 1]) {
    _checkDenominators(this.denominator, denominator);
    return _reduced(
      BigInt.from(this.numerator) * BigInt.from(numerator),
      BigInt.from(this.denominator) * BigInt.from(denominator),
    );
  }

  RhythmPosition _combine(RhythmPosition other, {required bool subtract}) {
    _checkDenominators(denominator, other.denominator);
    final leftDenominator = BigInt.from(denominator);
    final rightDenominator = BigInt.from(other.denominator);
    final left = BigInt.from(numerator) * rightDenominator;
    final right = BigInt.from(other.numerator) * leftDenominator;
    return _reduced(
      subtract ? left - right : left + right,
      leftDenominator * rightDenominator,
    );
  }

  static void _checkDenominators(int first, int second) {
    if (first <= 0 || second <= 0) {
      throw ArgumentError('Rhythm positions require positive denominators');
    }
  }

  static RhythmPosition _reduced(BigInt numerator, BigInt denominator) {
    final divisor = numerator.gcd(denominator);
    return (
      numerator: _exactInt(numerator ~/ divisor),
      denominator: _exactInt(denominator ~/ divisor),
    );
  }

  static int _exactInt(BigInt value) {
    final result = value.toInt();
    if (BigInt.from(result) != value) {
      throw ArgumentError(
        'Rhythm position exceeds the supported integer range',
      );
    }
    return result;
  }
}

/// A measure in performance order. A pickup can be shorter than its meter.
final class RhythmMeasure {
  RhythmMeasure({
    required this.start,
    required this.duration,
    required this.beats,
    required this.beatUnit,
    required this.number,
    List<int> groups = const [],
  }) : groups = List.unmodifiable(groups) {
    if (beats <= 0 || beatUnit <= 0) {
      throw ArgumentError('A rhythm measure requires a positive meter');
    }
    if (duration.numerator <= 0 ||
        duration.denominator <= 0 ||
        start.numerator < 0 ||
        start.denominator <= 0) {
      throw ArgumentError(
        'A rhythm measure requires a valid start and duration',
      );
    }
    if (this.groups.isNotEmpty) {
      var remaining = beats;
      for (final group in this.groups) {
        if (group <= 0 || group > remaining) {
          throw ArgumentError('Measure beat groups must add up to its meter');
        }
        remaining -= group;
      }
      if (remaining != 0) {
        throw ArgumentError('Measure beat groups must add up to its meter');
      }
    }
  }

  final RhythmPosition start;
  final RhythmPosition duration;
  final int beats;
  final int beatUnit;
  final String number;
  final List<int> groups;

  static RhythmMeasure _fromJson(Object? data) {
    if (data case {
      'start': final start,
      'duration': final duration,
      'beats': final int beats,
      'beatUnit': final int beatUnit,
      'number': final String number,
    }) {
      final groups = (data as Map)['groups'];
      return RhythmMeasure(
        start: _readPosition(start),
        duration: _readPosition(duration),
        beats: beats,
        beatUnit: beatUnit,
        number: number,
        groups: _readList(groups).map((value) {
          if (value is int) return value;
          throw const FormatException('Measure groups must contain integers');
        }).toList(),
      );
    }
    throw const FormatException('Invalid rhythm measure');
  }

  Map<String, dynamic> _toJson() => {
    'start': _writePosition(start),
    'duration': _writePosition(duration),
    'beats': beats,
    'beatUnit': beatUnit,
    'number': number,
    if (groups.isNotEmpty) 'groups': groups,
  };
}

/// A step change in tempo, expressed in quarter notes per minute.
final class RhythmTempo {
  const RhythmTempo({required this.position, required this.bpm});

  final RhythmPosition position;
  final double bpm;

  static RhythmTempo _fromJson(Object? data) {
    if (data case {'position': final position, 'bpm': final num bpm}) {
      return RhythmTempo(
        position: _readPosition(position),
        bpm: bpm.toDouble(),
      );
    }
    throw const FormatException('Invalid rhythm tempo');
  }

  Map<String, dynamic> _toJson() => {
    'position': _writePosition(position),
    'bpm': bpm,
  };
}

/// The attacks and full duration of a passage, including any trailing rests.
///
/// The same value can be constructed by an editor or restored from JSON.
final class RhythmScore {
  RhythmScore({
    required Iterable<RhythmPosition> attacks,
    required this.duration,
    this.repeats = 1,
    Iterable<RhythmMeasure> measures = const [],
    Iterable<RhythmTempo> tempos = const [],
  }) : attacks = List.unmodifiable(attacks.take(_maxAttacks + 1)),
       measures = List.unmodifiable(measures.take(_maxTimelineEvents + 1)),
       tempos = List.unmodifiable(tempos.take(_maxTimelineEvents + 1)) {
    if (duration.numerator <= 0 || duration.denominator <= 0) {
      throw ArgumentError.value(duration, 'duration', 'Must be positive');
    }
    if (repeats <= 0) {
      throw ArgumentError.value(repeats, 'repeats', 'Must be positive');
    }
    if (this.attacks.length > _maxAttacks ~/ repeats) {
      throw ArgumentError('A score can contain at most $_maxAttacks attacks');
    }
    RhythmPosition? previous;
    for (final attack in this.attacks) {
      if (attack.numerator < 0 ||
          attack.denominator <= 0 ||
          attack.compareTo(duration) >= 0 ||
          (previous != null && previous.compareTo(attack) >= 0)) {
        throw ArgumentError.value(
          attack,
          'attacks',
          'Positions must be distinct, increasing, and within the passage',
        );
      }
      previous = attack;
    }
    if (this.measures.length > _maxTimelineEvents ||
        this.tempos.length > _maxTimelineEvents) {
      throw ArgumentError('The score has too many measures or tempo changes');
    }
    var expectedStart = (numerator: 0, denominator: 1);
    for (final measure in this.measures) {
      if (measure.start.compareTo(expectedStart) != 0) {
        throw ArgumentError('Score measures must form a contiguous passage');
      }
      expectedStart = measure.start + measure.duration;
    }
    if (this.measures.isNotEmpty && expectedStart.compareTo(duration) != 0) {
      throw ArgumentError('Score measures must cover the full passage');
    }
    previous = null;
    for (final tempo in this.tempos) {
      final position = tempo.position;
      if (!tempo.bpm.isFinite ||
          tempo.bpm <= 0 ||
          position.numerator < 0 ||
          position.denominator <= 0 ||
          position.compareTo(duration) >= 0 ||
          (previous != null && previous.compareTo(position) >= 0)) {
        throw ArgumentError(
          'Tempo positions must be distinct, increasing, '
          'and within the passage, with positive finite BPM',
        );
      }
      previous = position;
    }
  }

  static const _maxAttacks = 100000;
  static const _maxTimelineEvents = 100000;
  static const _version = 2;

  final List<RhythmPosition> attacks;
  final RhythmPosition duration;
  final int repeats;
  final List<RhythmMeasure> measures;
  final List<RhythmTempo> tempos;

  RhythmScore repeatAtFixedTempo(
    MetronomeSettings settings, {
    required int minutes,
    int? firstBar,
    int? lastBar,
  }) {
    const zero = (numerator: 0, denominator: 1);
    var selected = measures;
    if (firstBar != null && lastBar != null) {
      if (firstBar < 1 || lastBar < firstBar || lastBar > measures.length) {
        throw RangeError('谱面小节范围已变更');
      }
      selected = measures.sublist(firstBar - 1, lastBar);
    }
    final start = selected.firstOrNull?.start ?? zero;
    final last = selected.lastOrNull;
    final end = last == null ? duration : last.start + last.duration;
    final length = end - start;
    final notes = attacks
        .where(
          (attack) => attack.compareTo(start) >= 0 && attack.compareTo(end) < 0,
        )
        .toList();
    if (notes.isEmpty) throw ArgumentError('所选谱面范围没有可测评音符');
    final passageMs = length.asDouble * 60000 / settings.bpm;
    final count = (minutes * 60000 / passageMs).ceil().clamp(
      1,
      _maxAttacks ~/ notes.length,
    );
    return RhythmScore(
      attacks: notes.map((attack) => attack - start),
      duration: length,
      repeats: count,
      measures: [
        for (final measure in selected)
          RhythmMeasure(
            start: measure.start - start,
            duration: measure.duration,
            beats: measure.beats,
            beatUnit: measure.beatUnit,
            number: measure.number,
            groups: measure.groups,
          ),
      ],
    );
  }

  factory RhythmScore.fromJson(Map<String, dynamic> data) {
    final attacks = data['attacks'];
    final repeats = data['repeats'];
    final version = data['version'];
    if ((version != 1 && version != _version) ||
        attacks is! List ||
        repeats is! int) {
      throw const FormatException('Invalid or unsupported rhythm score');
    }
    try {
      return RhythmScore(
        attacks: attacks.map(_readPosition),
        duration: _readPosition(data['duration']),
        repeats: repeats,
        measures: version == _version
            ? _readList(data['measures']).map(RhythmMeasure._fromJson)
            : const [],
        tempos: version == _version
            ? _readList(data['tempos']).map(RhythmTempo._fromJson)
            : const [],
      );
    } on ArgumentError catch (error) {
      throw FormatException('Invalid rhythm score: ${error.message}');
    }
  }

  Map<String, dynamic> toJson() => {
    'version': measures.isEmpty && tempos.isEmpty ? 1 : _version,
    'attacks': [for (final attack in attacks) _writePosition(attack)],
    'duration': _writePosition(duration),
    'repeats': repeats,
    if (measures.isNotEmpty)
      'measures': [for (final measure in measures) measure._toJson()],
    if (tempos.isNotEmpty)
      'tempos': [for (final tempo in tempos) tempo._toJson()],
  };

  /// Builds the capture-time tempo map for this passage at the practice BPM.
  /// An explicit practice timeline takes precedence over the score's tempo.
  List<TempoChange> tempoChangesFor(
    MetronomeSettings settings,
    double practiceStartMs,
  ) => _tempoChangesFor(settings, practiceStartMs, repeats);

  /// Uses the score's written tempo changes once per pass, unless practice
  /// already supplied an explicit tempo timeline.
  MetronomeSettings loopSettings(MetronomeSettings settings, double startMs) {
    if (settings.tempoChanges.isNotEmpty || tempos.isEmpty) return settings;
    final changes = _tempoChangesFor(settings, startMs, 1);
    if (changes.isEmpty) return settings;
    final firstPass = settings.copyWith(tempoChanges: changes);
    final startBeat = settings.beatAt(startMs);
    final beats = duration.asDouble * settings.beatUnit / 4;
    final lengthMs = firstPass.timeAtBeat(startBeat + beats) - startMs;
    if (!lengthMs.isFinite || lengthMs <= 0 || !beats.isFinite || beats <= 0) {
      throw ArgumentError(
        'The score loop falls outside the supported time range',
      );
    }
    return firstPass.copyWith(
      tempoLoop: TempoLoop(startMs, startBeat, lengthMs, beats),
    );
  }

  List<TempoChange> _tempoChangesFor(
    MetronomeSettings settings,
    double practiceStartMs,
    int passCount,
  ) {
    if (settings.tempoChanges.isNotEmpty || tempos.isEmpty) {
      return settings.tempoChanges;
    }
    final initialBpm = settings.bpm;
    if (!initialBpm.isFinite ||
        initialBpm <= 0 ||
        !practiceStartMs.isFinite ||
        practiceStartMs < 0 ||
        settings.beatUnit <= 0) {
      throw ArgumentError('A score requires a valid practice tempo and start');
    }
    final scoreBpm = tempos.first.position.numerator == 0
        ? tempos.first.bpm
        : initialBpm;
    final scaledTempos = <RhythmTempo>[];
    var endingBpm = initialBpm;
    for (final tempo in tempos) {
      final bpm = tempo.bpm == scoreBpm
          ? initialBpm
          : initialBpm * (tempo.bpm / scoreBpm);
      if (!bpm.isFinite || bpm <= 0) {
        throw ArgumentError('The score tempo exceeds the supported range');
      }
      if (bpm != endingBpm) {
        scaledTempos.add(RhythmTempo(position: tempo.position, bpm: bpm));
        endingBpm = bpm;
      }
    }
    if (scaledTempos.isEmpty) return const [];
    final resetCount = endingBpm == initialBpm ? 0 : 1;
    if (passCount >
        (_maxTimelineEvents + resetCount) ~/
            (scaledTempos.length + resetCount)) {
      throw ArgumentError('The repeated score has too many tempo changes');
    }

    final changes = <TempoChange>[];
    final startBeat = settings.beatAt(practiceStartMs);
    final beatsPerQuarter = settings.beatUnit / 4;
    var previousPosition = (numerator: 0, denominator: 1);
    var previousTimeMs = practiceStartMs;
    var previousBpm = initialBpm;

    void addChange(RhythmPosition position, double bpm) {
      if (bpm == previousBpm) return;
      final timeMs =
          previousTimeMs +
          (position - previousPosition).asDouble * 60000 / previousBpm;
      final beat = startBeat + position.asDouble * beatsPerQuarter;
      if (!beat.isFinite ||
          !timeMs.isFinite ||
          timeMs <= previousTimeMs ||
          beat <= (changes.lastOrNull?.beat ?? startBeat)) {
        throw ArgumentError('The score tempo exceeds the supported time range');
      }
      changes.add(TempoChange(timeMs, beat, bpm));
      previousPosition = position;
      previousTimeMs = timeMs;
      previousBpm = bpm;
    }

    for (var repeat = 0; repeat < passCount; repeat++) {
      final start = duration.scale(repeat);
      addChange(start, initialBpm);
      for (final tempo in scaledTempos) {
        addChange(start + tempo.position, tempo.bpm);
      }
    }
    return List.unmodifiable(changes);
  }

  /// Projects score positions onto the capture timeline used by the metronome.
  ({List<double> targetsMs, double endMs}) compile(
    MetronomeSettings settings,
    double practiceStartMs,
  ) {
    if (tempos.isNotEmpty && settings.tempoChanges.isEmpty) {
      settings = settings.copyWith(
        tempoChanges: tempoChangesFor(settings, practiceStartMs),
      );
    }
    final startBeat = settings.beatAt(practiceStartMs);
    final beatsPerQuarter = settings.beatUnit / 4;
    final durationInBeats = duration.asDouble * beatsPerQuarter;
    final endMs = settings.timeAtBeat(startBeat + repeats * durationInBeats);
    if (!practiceStartMs.isFinite ||
        practiceStartMs < 0 ||
        !endMs.isFinite ||
        endMs <= practiceStartMs) {
      throw ArgumentError('The score falls outside the supported time range');
    }

    final targetsMs = <double>[];
    if (attacks.isNotEmpty) {
      final attackBeats = [
        for (final attack in attacks) attack.asDouble * beatsPerQuarter,
      ];
      for (var repeat = 0; repeat < repeats; repeat++) {
        for (final beat in attackBeats) {
          final offset = repeat * durationInBeats + beat;
          final time = offset == 0
              ? practiceStartMs
              : settings.timeAtBeat(startBeat + offset);
          if (!time.isFinite ||
              (offset > 0 && time <= practiceStartMs) ||
              time >= endMs ||
              (targetsMs.isNotEmpty && time <= targetsMs.last)) {
            throw ArgumentError(
              'The score contains attacks outside the supported time range',
            );
          }
          targetsMs.add(time);
        }
      }
    }
    return (targetsMs: List.unmodifiable(targetsMs), endMs: endMs);
  }
}

/// Projects an arbitrary number of repeats without duplicating the score or
/// allocating a second copy of all their target timestamps.
final class RhythmScoreLoop {
  RhythmScoreLoop(this.score, this.settings, this.startMs)
    : _startBeat = settings.beatAt(startMs),
      _beatsPerQuarter = settings.beatUnit / 4,
      _beatsPerPass = score.duration.asDouble * settings.beatUnit / 4 {
    if (!startMs.isFinite ||
        startMs < 0 ||
        !_startBeat.isFinite ||
        !_beatsPerPass.isFinite ||
        _beatsPerPass <= 0 ||
        !_timeAtOffset(_beatsPerPass).isFinite ||
        _timeAtOffset(_beatsPerPass) <= startMs) {
      throw ArgumentError(
        'The score loop falls outside the supported time range',
      );
    }
  }

  final RhythmScore score;
  final MetronomeSettings settings;
  final double startMs, _startBeat, _beatsPerQuarter, _beatsPerPass;

  int passAt(double timeMs) => math.max(
    0,
    ((settings.beatAt(timeMs) - _startBeat) / _beatsPerPass).floor(),
  );

  double _timeAtOffset(double beatOffset) =>
      beatOffset == 0 ? startMs : settings.timeAtBeat(_startBeat + beatOffset);

  double _targetAt(int index) {
    final attacks = score.attacks;
    final pass = index ~/ attacks.length;
    final position = attacks[index % attacks.length].asDouble;
    return _timeAtOffset(pass * _beatsPerPass + position * _beatsPerQuarter);
  }

  ({List<double> targetsMs, double endMs}) through(int repeats) => (
    targetsMs: _LoopTargets(this, score.attacks.length * repeats),
    endMs: _timeAtOffset(repeats * _beatsPerPass),
  );
}

final class _LoopTargets extends ListBase<double> {
  _LoopTargets(this._loop, this.length);

  final RhythmScoreLoop _loop;
  @override
  final int length;

  @override
  set length(int value) =>
      throw UnsupportedError('Score targets are read-only');

  @override
  double operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return _loop._targetAt(index);
  }

  @override
  void operator []=(int index, double value) =>
      throw UnsupportedError('Score targets are read-only');
}

List<Object?> _readList(Object? data) {
  if (data == null) return const [];
  if (data is List<Object?>) return data;
  throw const FormatException('Expected a list in rhythm score');
}

RhythmPosition _readPosition(Object? data) {
  if (data case [final int numerator, final int denominator]) {
    return (numerator: numerator, denominator: denominator);
  }
  throw const FormatException('A rhythm position must be an integer pair');
}

List<int> _writePosition(RhythmPosition position) => [
  position.numerator,
  position.denominator,
];
