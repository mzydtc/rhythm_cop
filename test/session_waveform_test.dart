import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:waveform_pro/waveform_pro.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/audio_backend.dart';
import 'package:rhythm_cop/src/services/waveform_history.dart';
import 'package:rhythm_cop/src/ui/session_waveform.dart';
import 'package:rhythm_cop/src/ui/rhythm_theme.dart';

void main() {
  testWidgets(
    'package renderer zooms, scrolls and keeps the viewport during streaming',
    (tester) async {
      final output = Platform.environment['RHYTHM_COP_WAVE_PREVIEW'];
      if (output != null) {
        await tester.runAsync(() async {
          final font = FontLoader('WavePreview')
            ..addFont(
              File(
                'C:/Windows/Fonts/msyh.ttc',
              ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
            );
          await font.load();
          final icons = FontLoader('MaterialIcons')
            ..addFont(
              File(
                'C:/Software/develop/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
              ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
            );
          await icons.load();
        });
      }
      final history = WaveformHistory();
      final settings = ValueNotifier(
        const MetronomeSettings(
          bpm: 120,
          subdivision: Subdivision.eighth,
          toleranceMs: 10,
          calibrationMs: 0,
          beatsPerBar: 4,
          beatUnit: 4,
          tempoChanges: [TempoChange(4000, 8, 150)],
        ),
      );
      final recording = ValueNotifier(false);
      double? seekMs;
      final onsets = ValueNotifier<List<OnsetEvent>>([]);
      addTearDown(() {
        recording.dispose();
        history.dispose();
        settings.dispose();
        onsets.dispose();
      });
      void append(int second) => history.add(
        AudioChunk(
          List.generate(
            48000,
            (i) =>
                0.6 *
                math.exp(-(i % 12000) / 1600) *
                math.sin(i * 2 * math.pi * 220 / 48000),
          ),
          1,
          48000,
          (second + 1) * 1000 - 1000 / 48000,
        ),
      );
      await tester.pumpWidget(
        ShadApp.custom(
          theme: rhythmComponentTheme,
          appBuilder: (_) => MaterialApp(
            theme: ThemeData(
              fontFamily: output == null ? null : 'WavePreview',
              scaffoldBackgroundColor: Colors.white,
            ),
            home: Scaffold(
              body: RepaintBoundary(
                key: const Key('preview'),
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: recording,
                      builder: (_, value, _) => SessionWaveform(
                        history: history,
                        settings: settings,
                        onsets: onsets,
                        recording: value,
                        onSeek: value ? null : (ms) => seekMs = ms,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final canvas = find.byKey(const Key('wave-canvas'));
      final track = find.descendant(
        of: canvas,
        matching: find.byType(CustomPaint),
      );
      expect(track, findsOneWidget);
      expect(tester.widget<CustomPaint>(track).foregroundPainter, isNotNull);
      expect(tester.widget<CustomPaint>(track).painter, isNull);
      for (var second = 0; second < 10; second++) {
        append(second);
      }
      await tester.pump();
      WaveformPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<WaveformPainter>()
          .first;
      final fitScale = painter().pixelsPerSample;
      await tester.tap(find.byKey(const Key('wave-zoom-in')));
      await tester.pump();
      expect(painter().pixelsPerSample, greaterThan(fitScale));
      await tester.drag(
        find.byKey(const Key('wave-canvas')),
        const Offset(-150, 0),
      );
      await tester.pump();
      final offset = painter().scrollOffset;
      expect(offset, greaterThan(0));
      append(10);
      await tester.pump();
      expect(painter().scrollOffset, closeTo(offset, 0.001));
      settings.value = settings.value.copyWith(calibrationMs: 25);
      await tester.pump();
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(100, 40));
      expect(
        seekMs,
        closeTo((100 + offset) / painter().pixelsPerSample + 25, .001),
      );
      settings.value = settings.value.copyWith(calibrationMs: 0);
      await tester.pump();

      expect(history.binCount, 11000);

      final zoom = painter().pixelsPerSample;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(const Key('wave-canvas'))),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(painter().pixelsPerSample, greaterThan(zoom));
      expect(find.text('显示全部'), findsNothing);
      expect(find.text('跟随最新'), findsNothing);
      recording.value = true;
      await tester.pump();
      expect(
        painter().pixelsPerSample * 5000,
        closeTo(painter().viewportWidth, .01),
      );
      final liveOffset = painter().scrollOffset;
      expect(liveOffset, greaterThan(0));
      await tester.drag(
        find.byKey(const Key('wave-canvas')),
        const Offset(120, 0),
      );
      await tester.pump();
      expect(painter().scrollOffset, closeTo(liveOffset, .01));
      append(11);
      await tester.pump();
      expect(painter().scrollOffset, greaterThan(liveOffset));

      final endOffset = painter().scrollOffset;
      final endScale = painter().pixelsPerSample;
      recording.value = false;
      await tester.pump();
      expect(painter().scrollOffset, endOffset);
      expect(painter().pixelsPerSample, endScale);
      expect(tester.takeException(), isNull);

      if (output != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('preview')),
        );
        await tester.runAsync(() async {
          final picture = await boundary.toImage(pixelRatio: 1);
          final bytes = await picture.toByteData(
            format: ui.ImageByteFormat.png,
          );
          await File(output).writeAsBytes(bytes!.buffer.asUint8List());
          picture.dispose();
        });
      }
    },
  );
}
