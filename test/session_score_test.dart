import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/ui/rhythm_theme.dart';
import 'package:rhythm_cop/src/ui/session_score.dart';

void main() {
  const settings = MetronomeSettings(
    bpm: 120,
    subdivision: Subdivision.quarter,
    toleranceMs: 15,
    calibrationMs: 50,
    beatsPerBar: 4,
    beatUnit: 4,
    tempoChanges: [TempoChange(3000, 6, 60)],
  );

  testWidgets(
    'playback and seeking use calibrated targets and per-pass scores',
    (tester) async {
      final score = RhythmScore(
        attacks: [
          (numerator: 0, denominator: 1),
          (numerator: 2, denominator: 1),
        ],
        duration: (numerator: 4, denominator: 1),
        repeats: 2,
      );
      final timeline = score.compile(settings, 2000);
      expect(timeline.targetsMs, [2000, 3000, 5000, 7000]);
      const events = [
        OnsetEvent(timestampMs: 2000, deltaMs: 0, isOnTime: true),
        OnsetEvent(timestampMs: 3030, deltaMs: 30, isOnTime: false),
        OnsetEvent(
          timestampMs: 5000,
          deltaMs: 0,
          isOnTime: false,
          kind: OnsetKind.missed,
        ),
        OnsetEvent(timestampMs: 7000, deltaMs: 0, isOnTime: true),
        OnsetEvent(
          timestampMs: 7000,
          deltaMs: 0,
          isOnTime: false,
          kind: OnsetKind.extra,
        ),
      ];
      double? seek;
      Future<void> show(double position, {List<OnsetEvent> onsets = events}) =>
          tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SessionScore(
                  score: score,
                  source: null,
                  timeline: timeline,
                  settings: settings,
                  onsets: onsets,
                  positionMs: position,
                  durationMs: 9100,
                  onSeek: (value) => seek = value,
                ),
              ),
            ),
          );
      Finder marker(int index) => find.byKey(ValueKey('score-mark-$index'));
      Finder cursor(int index) => find.byKey(ValueKey('score-cursor-$index'));

      await show(2049);
      expect(cursor(0), findsNothing);
      expect(tester.widget<Icon>(marker(0)).color, RhythmColors.success);
      expect(tester.widget<Icon>(marker(1)).color, RhythmColors.danger);

      await show(2050);
      expect(cursor(0), findsOneWidget);
      await tester.tap(marker(1));
      expect(seek, 3050);
      await show(seek!);
      expect(cursor(1), findsOneWidget);

      await show(7050);
      expect(cursor(3), findsOneWidget);
      expect(marker(0), findsNothing);
      expect(tester.widget<Icon>(marker(2)).color, RhythmColors.danger);
      expect(tester.widget<Icon>(marker(3)).color, RhythmColors.success);

      await show(
        7050,
        onsets: const [
          OnsetEvent(timestampMs: 7040, deltaMs: 40, isOnTime: false),
        ],
      );
      expect(cursor(3), findsOneWidget);
      expect(tester.widget<Icon>(marker(3)).color, RhythmColors.danger);
    },
  );

  testWidgets('follows the cursor to a later system and back to the count-in', (
    tester,
  ) async {
    final score = RhythmScore(
      attacks: [
        for (var i = 0; i < 16; i++) (numerator: i * 4, denominator: 1),
      ],
      duration: (numerator: 64, denominator: 1),
    );
    final timeline = score.compile(settings, 2000);
    Future<void> show(double position) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 240,
              width: 640,
              child: SessionScore(
                score: score,
                source: null,
                timeline: timeline,
                settings: settings,
                onsets: const [],
                positionMs: position,
                durationMs: timeline.endMs,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final pages = find.byKey(const Key('session-score-pages'));
    await show(0);
    final scroll = tester.widget<ListView>(pages).controller!;
    expect(scroll.offset, 0);

    await show(timeline.targetsMs[12] + 50);
    final cursor = find.byKey(const Key('score-cursor-12'));
    expect(cursor, findsOneWidget);
    expect(tester.getRect(pages).contains(tester.getCenter(cursor)), isTrue);
    expect(scroll.offset, greaterThan(0));

    await show(0);
    expect(scroll.offset, 0);
  });
}
