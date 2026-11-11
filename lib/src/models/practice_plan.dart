enum PracticeMethod {
  steady('稳速练'),
  ramp('提速练'),
  silent('空拍练');

  const PracticeMethod(this.label);
  final String label;
}

enum PracticePeriod {
  day('单日计划'),
  week('周计划'),
  month('月计划');

  const PracticePeriod(this.label);
  final String label;

  DateTime startOf(DateTime date) => switch (this) {
    day => DateTime(date.year, date.month, date.day),
    week => DateTime(date.year, date.month, date.day - date.weekday + 1),
    month => DateTime(date.year, date.month),
  };
}

String practiceDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

class PracticePlan {
  PracticePlan({
    required this.period,
    required DateTime date,
    required this.dailyMinutes,
    required this.bpm,
    required this.method,
    required this.accuracyGoal,
    this.targetBpm = 220,
  }) : start = period.startOf(date);

  final PracticePeriod period;
  final DateTime start;
  final int dailyMinutes, bpm, accuracyGoal, targetBpm;
  final PracticeMethod method;

  bool covers(DateTime date) => period.startOf(date) == start;

  Map<String, dynamic> toJson() => {
    'period': period.name,
    'start': practiceDateKey(start),
    'dailyMinutes': dailyMinutes,
    'bpm': bpm,
    'targetBpm': targetBpm,
    'method': method.name,
    'accuracyGoal': accuracyGoal,
  };

  factory PracticePlan.fromJson(Map<String, dynamic> json) => PracticePlan(
    period: PracticePeriod.values.byName(json['period'] as String),
    date: DateTime.parse(json['start'] as String),
    dailyMinutes: json['dailyMinutes'] as int,
    bpm: json['bpm'] as int,
    targetBpm: json['targetBpm'] as int? ?? 220,
    method: PracticeMethod.values.byName(json['method'] as String),
    accuracyGoal: json['accuracyGoal'] as int,
  );
}
