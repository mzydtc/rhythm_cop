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
      expect(tester.widget<Icon>(marker(1)).color, isNot(RhythmColors.success));

      await show(2050);
      expect(cursor(0), findsOneWidget);
      await tester.tap(marker(1));
      expect(seek, 3050);
      await show(seek!);
      expect(cursor(1), findsOneWidget);

      await show(7050);
      expect(cursor(3), findsOneWidget);
      expect(find.byKey(const Key('score-page-0-0')), findsOneWidget);
      expect(find.byKey(const Key('score-page-1-0')), findsOneWidget);
      expect(tester.widget<Icon>(marker(0)).color, RhythmColors.success);
      expect(tester.widget<Icon>(marker(2)).color, const Color(0xFF761B32));
      expect(tester.widget<Icon>(marker(3)).color, RhythmColors.success);

      await show(
        7050,
        onsets: const [
          OnsetEvent(timestampMs: 7040, deltaMs: 40, isOnTime: false),
        ],
      );
      expect(cursor(3), findsOneWidget);
      expect(tester.widget<Icon>(marker(3)).color, isNot(RhythmColors.success));
    },
  );

  testWidgets(
    'score dots show signed timing and darker shades for larger errors',
    (tester) async {
      const deltas = [-45.0, -30.0, -5.0, 0.0, 5.0, 30.0, 45.0, 0.0];
      final score = RhythmScore(
        attacks: [
          for (var i = 0; i < deltas.length; i++)
            (numerator: i, denominator: 2),
        ],
        duration: (numerator: 4, denominator: 1),
      );
      final timeline = score.compile(settings, 2000);
      Future<void> show({required bool deviations}) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SessionScore(
              score: score,
              source: null,
              timeline: timeline,
              settings: settings,
              onsets: [
                for (final (index, target) in timeline.targetsMs.indexed)
                  OnsetEvent(
                    targetTimestampMs: target,
                    timestampMs: target + (deviations ? deltas[index] : 0),
                    deltaMs: deviations ? deltas[index] : 0,
                    isOnTime:
                        !deviations ||
                        index != deltas.length - 1 &&
                            deltas[index].abs() <= settings.toleranceMs,
                    kind: deviations && index == deltas.length - 1
                        ? OnsetKind.missed
                        : OnsetKind.attack,
                  ),
              ],
              positionMs: timeline.targetsMs.last + settings.calibrationMs,
              durationMs: timeline.endMs,
            ),
          ),
        ),
      );
      Finder marker(int index) => find.byKey(ValueKey('score-mark-$index'));
      Color color(int index) => tester.widget<Icon>(marker(index)).color!;
      double x(int index) => tester.getCenter(marker(index)).dx;

      await show(deviations: false);
      final centers = List.generate(deltas.length, x);
      await show(deviations: true);

      final early = x(0) - centers[0];
      final late = x(6) - centers[6];
      expect(early, lessThan(0));
      expect(late, closeTo(-early, 1e-6));
      expect(x(1) - centers[1], closeTo(early * 2 / 3, 1e-6));
      expect(x(5) - centers[5], closeTo(late * 2 / 3, 1e-6));
      expect(x(2) - centers[2], closeTo(early / 9, 1e-6));
      expect(x(4) - centers[4], closeTo(late / 9, 1e-6));
      expect(x(3), centers[3]);
      expect(x(7), centers[7]);
      expect(color(1), color(5));
      expect(
        color(0).computeLuminance(),
        lessThan(color(1).computeLuminance()),
      );
      expect(
        color(7).computeLuminance(),
        lessThan(color(0).computeLuminance()),
      );
      expect(color(3), RhythmColors.success);
      expect(color(2), color(4));
      expect(
        color(2).computeLuminance(),
        lessThan(color(3).computeLuminance()),
      );
      expect(color(7), const Color(0xFF761B32));
      expect(
        tester.getCenter(marker(7)).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(const Key('score-cursor-7'))).dy,
        ),
      );
      expect(find.byTooltip('偏早 · -30.0 ms'), findsOneWidget);
      expect(find.byTooltip('偏晚 · +30.0 ms'), findsOneWidget);
      expect(find.byTooltip('漏弹'), findsOneWidget);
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

  testWidgets(
    'keeps the current system above upcoming systems and advances to the next copy',
    (tester) async {
      final score = RhythmScore(
        attacks: [
          for (var i = 0; i < 4; i++) (numerator: i * 4, denominator: 1),
        ],
        duration: (numerator: 16, denominator: 1),
      );
      final repeated = RhythmScore(
        attacks: score.attacks,
        duration: score.duration,
        repeats: 3,
      );
      final timeline = repeated.compile(settings, 2000);
      final marks = [
        for (final time in timeline.targetsMs)
          OnsetEvent(timestampMs: time, deltaMs: 0, isOnTime: true),
      ];
      Future<void> show(int index) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 640,
                height: 260,
                child: SessionScore(
                  score: score,
                  source: null,
                  timeline: timeline,
                  settings: settings,
                  onsets: marks,
                  positionMs: timeline.targetsMs[index] + 50,
                  durationMs: timeline.endMs,
                  recording: true,
                  displayedRepeats: 3,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final pages = find.byKey(const Key('session-score-pages'));
      await show(0);
      final scroll = tester.widget<ListView>(pages).controller!;
      final firstOffset = scroll.offset;

      await show(2);
      final viewport = tester.getRect(pages);
      final cursor = find.byKey(const Key('score-cursor-2'));
      expect(
        tester.getTopLeft(cursor).dy - viewport.top,
        inInclusiveRange(0.0, 20.0),
      );
      expect(
        viewport.contains(
          tester.getCenter(find.byKey(const Key('score-mark-3'))),
        ),
        isTrue,
      );
      expect(scroll.offset, greaterThan(firstOffset));
      final firstPassOffset = scroll.offset;

      await show(4);
      final repeatedCursor = find.byKey(const Key('score-cursor-4'));
      expect(
        tester.getTopLeft(repeatedCursor).dy - viewport.top,
        inInclusiveRange(0.0, 20.0),
      );
      expect(scroll.offset, greaterThan(firstPassOffset));
      expect(
        find.ancestor(
          of: repeatedCursor,
          matching: find.byKey(const Key('score-page-1-0')),
        ),
        findsOneWidget,
      );
    },
  );
}
