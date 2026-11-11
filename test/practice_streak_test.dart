import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/practice_streak.dart';

void main() {
  test(
    'counts distinct consecutive local dates across calendar boundaries',
    () {
      final streak = PracticeStreak.fromDays([
        DateTime(2026, 1, 2),
        DateTime(2025, 12, 31),
        DateTime(2026, 1, 1, 23),
        DateTime(2026, 1, 1),
        DateTime(2026, 1, 4),
      ], through: DateTime(2026, 1, 3));

      expect(streak.current, 3);
      expect(streak.longest, 3);
    },
  );

  test('keeps the longest streak after the current streak ends', () {
    final days = [
      DateTime(2026, 11, 1),
      DateTime(2026, 11, 2),
      DateTime(2026, 11, 4),
    ];

    final current = PracticeStreak.fromDays(
      days,
      through: DateTime(2026, 11, 4),
    );
    expect(current.current, 1);
    expect(current.longest, 2);

    final broken = PracticeStreak.fromDays(
      days,
      through: DateTime(2026, 11, 6),
    );
    expect(broken.current, 0);
    expect(broken.longest, 2);
  });

  test('a past range ending on a missed day has no current streak', () {
    final streak = PracticeStreak.fromDays(
      [DateTime(2026, 11, 1), DateTime(2026, 11, 2)],
      through: DateTime(2026, 11, 3),
      allowPendingDay: false,
    );

    expect(streak.current, 0);
    expect(streak.longest, 2);
  });
}
