// Checks the actual generated assets through the native decoder/detector and
// production scoring logic. It never opens capture or writes user settings.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/native_bridge.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';

void main() {
  test(
    'promo WAV files produce the advertised synthetic timing contrast',
    () async {
      final dll = Platform.environment['RHYTHM_COP_FILE_DLL'];
      expect(
        dll,
        isNotNull,
        reason: 'Point RHYTHM_COP_FILE_DLL at a built audio_core.dll',
      );
      final report = <String, Object?>{
        'notice':
            'Native file detection + current Dart analyzer; synthetic audio only.',
        'library': dll,
        'files': <Object?>[],
      };
      for (final name in ['demo_before', 'demo_after']) {
        final analyzer = RhythmAnalyzer(
          settings: const MetronomeSettings(
            bpm: 100,
            subdivision: Subdivision.quarter,
            toleranceMs: 20,
            calibrationMs: 0,
            beatsPerBar: 4,
            beatUnit: 4,
          ),
        );
        final bridge = NativeBridge(libraryPath: dll)..detectionGateDb = -40;
        final subscription = bridge.onsetStream().listen(
          (event) => analyzer.addOnset(event.timestampMs),
        );
        try {
          final done = bridge.completionStream().first;
          await bridge.startFileAnalysis('docs/promo/assets/audio/$name.wav');
          await done.timeout(const Duration(seconds: 30));
          final stats = analyzer.statistics;
          expect(stats.total, 24, reason: name);
          expect(stats.onTime, name == 'demo_before' ? 12 : 24, reason: name);
          expect(stats.early, name == 'demo_before' ? 6 : 0, reason: name);
          expect(stats.late, name == 'demo_before' ? 6 : 0, reason: name);
          (report['files'] as List).add({
            'file': '$name.wav',
            'total': stats.total,
            'on_time': stats.onTime,
            'early': stats.early,
            'late': stats.late,
            'accuracy_percent': stats.accuracyPercent,
            'detected_onsets_ms': analyzer.allOnsets
                .map((e) => e.rawTimestampMs)
                .toList(),
          });
        } finally {
          await subscription.cancel();
          await bridge.stopCapture();
        }
      }
      File(
        'docs/promo/assets/audio/verification.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
    },
  );
}
