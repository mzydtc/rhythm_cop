import 'dart:convert';
import 'dart:io';

import '../models/metronome_settings.dart';
import '../models/subdivision.dart';
import 'rhythm_analyzer.dart';

class RecordingEntry {
  const RecordingEntry(
    this.directory,
    this.recordedAt,
    this.durationMs,
    this.bpm,
    this.statistics,
  );

  final Directory directory;
  final DateTime recordedAt;
  final double durationMs;
  final double bpm;
  final TimingStatistics statistics;

  File get audio => File.fromUri(directory.uri.resolve('recording.wav'));
}

class RecordingHistory {
  RecordingHistory(this.root);

  final Directory root;

  Future<List<RecordingEntry>> list() async {
    if (!await root.exists()) return [];
    final entries = <RecordingEntry>[];
    await for (final directory in root.list(followLinks: false)) {
      if (directory is! Directory ||
          !directory.uri.pathSegments.reversed
              .skip(1)
              .first
              .startsWith('take-')) {
        continue;
      }
      try {
        final data = await _read(directory, 'summary');
        final stats = data['statistics'] as Map<String, dynamic>;
        final entry = RecordingEntry(
          directory,
          DateTime.parse(data['recordedAt'] as String),
          (data['durationMs'] as num).toDouble(),
          (data['bpm'] as num).toDouble(),
          TimingStatistics(
            total: stats['total'] as int,
            onTime: stats['onTime'] as int,
            early: stats['early'] as int,
            late: stats['late'] as int,
            lastCombo: stats['lastCombo'] as int? ?? 0,
            bestCombo: stats['bestCombo'] as int? ?? 0,
          ),
        );
        if (await entry.audio.exists()) entries.add(entry);
      } on Exception {
        // An unreadable entry should not hide the rest of the library.
      } on TypeError {
        continue;
      }
    }
    return entries..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
  }

  Future<RecordingEntry> save({
    required File audio,
    required DateTime recordedAt,
    required double durationMs,
    required MetronomeSettings settings,
    required double practiceStartMs,
    required TimingStatistics statistics,
  }) async {
    await root.create(recursive: true);
    final staging = await root.createTemp('.pending-');
    try {
      await audio.copy('${staging.path}/recording.wav');
      await _write(staging, 'summary', {
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        'durationMs': durationMs,
        'bpm': settings.bpm,
        'statistics': {
          'total': statistics.total,
          'onTime': statistics.onTime,
          'early': statistics.early,
          'late': statistics.late,
          'lastCombo': statistics.lastCombo,
          'bestCombo': statistics.bestCombo,
        },
      });
      await _write(staging, 'snapshot', {
        'settings': {
          'bpm': settings.bpm,
          'subdivision': settings.subdivision.name,
          'toleranceMs': settings.toleranceMs,
          'calibrationMs': settings.calibrationMs,
          'beatsPerBar': settings.beatsPerBar,
          'beatUnit': settings.beatUnit,
        },
        'practiceStartMs': practiceStartMs,
      });
      final suffix = staging.uri.pathSegments.reversed.skip(1).first;
      final committed = await staging.rename('${root.path}/take-$suffix');
      return RecordingEntry(
        committed,
        recordedAt,
        durationMs,
        settings.bpm,
        statistics,
      );
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<({MetronomeSettings settings, double practiceStartMs})> loadParameters(
    RecordingEntry entry,
  ) async {
    if (!await entry.audio.exists()) {
      throw const FormatException('历史录音文件不存在');
    }
    final data = await _read(entry.directory, 'snapshot');
    final settings = data['settings'] as Map<String, dynamic>;
    return (
      settings: MetronomeSettings(
        bpm: (settings['bpm'] as num).toDouble(),
        subdivision: Subdivision.values.byName(
          settings['subdivision'] as String,
        ),
        toleranceMs: (settings['toleranceMs'] as num).toDouble(),
        calibrationMs: (settings['calibrationMs'] as num).toDouble(),
        beatsPerBar: settings['beatsPerBar'] as int,
        beatUnit: settings['beatUnit'] as int,
      ),
      practiceStartMs: (data['practiceStartMs'] as num).toDouble(),
    );
  }

  Future<Map<String, dynamic>> _read(Directory directory, String name) async =>
      jsonDecode(await File('${directory.path}/$name.json').readAsString())
          as Map<String, dynamic>;

  Future<void> _write(
    Directory directory,
    String name,
    Map<String, dynamic> data,
  ) async {
    await File(
      '${directory.path}/$name.json',
    ).writeAsString(jsonEncode(data), flush: true);
  }
}
