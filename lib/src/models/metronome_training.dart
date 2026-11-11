import 'dart:math' as math;

import 'metronome_settings.dart';

enum TrainingMode {
  free('自由练习'),
  stop('自动停止'),
  ramp('自动提速');

  const TrainingMode(this.label);
  final String label;
}

enum TrainingUnit {
  time('时间', '秒'),
  bars('小节', '小节');

  const TrainingUnit(this.label, this.suffix);
  final String label;
  final String suffix;
}

class MetronomeTraining {
  const MetronomeTraining({
    this.mode = TrainingMode.free,
    this.unit = TrainingUnit.bars,
    this.seconds = 30,
    this.bars = 4,
    this.step = 5,
    this.target = 120,
  });

  final TrainingMode mode;
  final TrainingUnit unit;
  final int seconds, bars, step, target;
  int get amount => unit == TrainingUnit.time ? seconds : bars;

  MetronomeTraining copyWith({
    TrainingMode? mode,
    TrainingUnit? unit,
    int? amount,
    int? step,
    int? target,
  }) => MetronomeTraining(
    mode: mode ?? this.mode,
    unit: unit ?? this.unit,
    seconds: (unit ?? this.unit) == TrainingUnit.time
        ? amount ?? seconds
        : seconds,
    bars: (unit ?? this.unit) == TrainingUnit.bars ? amount ?? bars : bars,
    step: step ?? this.step,
    target: target ?? this.target,
  );

  String? validationError(double bpm) {
    if (mode == TrainingMode.free) return null;
    if (amount < 1 || amount > (unit == TrainingUnit.time ? 3600 : 999)) {
      return '请输入有效的练习量';
    }
    if (mode != TrainingMode.ramp) return null;
    if (step < 1 || step > 180 || target < 40 || target > 220) {
      return '请输入有效的提速步长和目标 BPM';
    }
    return target < bpm ? '目标速度不能低于起始 BPM' : null;
  }

  TrainingPlan? plan(MetronomeSettings settings, double practiceStartMs) {
    if (mode == TrainingMode.free || validationError(settings.bpm) != null) {
      return null;
    }
    final changes = <TempoChange>[];
    var bpm = settings.bpm;
    var time = practiceStartMs;
    var beat = settings.beatsPerBar;
    int stageBars(double barMs) => unit == TrainingUnit.bars
        ? bars
        : (seconds * 1000 / barMs - 1e-9).ceil();

    while (mode == TrainingMode.ramp && bpm < target) {
      final barMs = settings.beatDurationAt(bpm) * settings.beatsPerBar;
      final count = stageBars(barMs);
      time += count * barMs;
      beat += count * settings.beatsPerBar;
      bpm = math.min(bpm + step, target.toDouble());
      changes.add(TempoChange(time, beat, bpm));
    }
    final finalBarMs = settings.beatDurationAt(bpm) * settings.beatsPerBar;
    return TrainingPlan(
      this,
      settings.copyWith(tempoChanges: List.unmodifiable(changes)),
      practiceStartMs,
      time + stageBars(finalBarMs) * finalBarMs,
    );
  }
}

class TrainingPlan {
  const TrainingPlan(this.rule, this.settings, this.startMs, this.endMs);

  final MetronomeTraining rule;
  final MetronomeSettings settings;
  final double startMs, endMs;

  String get completion => rule.mode == TrainingMode.ramp
      ? '已完成 ${rule.target} BPM 目标档'
      : '已练满 ${rule.amount} ${rule.unit.suffix}';

  String progress(double timeMs) {
    if (timeMs < startMs) return '预备拍 · 正式开始后计量';
    final next = settings.tempoChanges
        .where((change) => change.timeMs > timeMs)
        .firstOrNull;
    final previous = settings.tempoChanges.reversed
        .where((change) => change.timeMs <= timeMs)
        .firstOrNull;
    final stageStart = previous?.timeMs ?? startMs;
    final bpm = previous?.bpm ?? settings.bpm;
    final speed = rule.mode == TrainingMode.ramp
        ? '${bpm.toStringAsFixed(bpm % 1 == 0 ? 0 : 1)} BPM · '
        : '';
    final action = next == null
        ? '结束'
        : '提速至 ${next.bpm.toStringAsFixed(0)} BPM';
    if (rule.unit == TrainingUnit.bars) {
      final barMs = settings.beatDurationAt(bpm) * settings.beatsPerBar;
      final bar = ((timeMs - stageStart) / barMs).floor() + 1;
      final label = rule.mode == TrainingMode.ramp ? '本档第' : '第';
      return '$speed$label ${bar.clamp(1, rule.bars)} / ${rule.bars} 小节 · $action';
    }
    final remaining = stageStart + rule.seconds * 1000 - timeMs;
    if (remaining <= 0) {
      return '$speed完成当前小节后${next == null ? '停止' : action}';
    }
    return '$speed剩余 ${(remaining / 1000).ceil()} 秒 · $action';
  }
}
