class PracticeStreak {
  const PracticeStreak._({required this.current, required this.longest});

  final int current;
  final int longest;

  /// Counts consecutive local dates within [days] up to [through].
  ///
  /// When [allowPendingDay] is true, a run through the previous day also counts
  /// as current.
  factory PracticeStreak.fromDays(
    Iterable<DateTime> days, {
    required DateTime through,
    bool allowPendingDay = true,
  }) {
    final lastDay = _calendarDay(through);
    final dates = days.map(_calendarDay).where((day) => day <= lastDay).toSet();
    final sortedDates = dates.toList()..sort();

    int? previous;
    var run = 0;
    var longest = 0;
    for (final day in sortedDates) {
      run = previous == day - 1 ? run + 1 : 1;
      if (run > longest) longest = run;
      previous = day;
    }
    final isCurrent =
        previous == lastDay || (allowPendingDay && previous == lastDay - 1);
    return PracticeStreak._(current: isCurrent ? run : 0, longest: longest);
  }
}

int _calendarDay(DateTime date) {
  final local = date.toLocal();
  // UTC midnight keeps adjacent calendar dates one day apart through DST.
  return DateTime.utc(
        local.year,
        local.month,
        local.day,
      ).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}
