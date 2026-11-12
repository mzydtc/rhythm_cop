import 'dart:convert';
import 'dart:io';

import '../models/metronome_settings.dart';
import '../models/rhythm_score.dart';
import '../models/subdivision.dart';
import 'rhythm_analyzer.dart';
import 'score_loader.dart';

class RecordingEntry {
  const RecordingEntry(
    this.directory,
    this.recordedAt,
    this.durationMs,
    this.bpm,
    this.statistics, {
    this.practiceProjectId,
    this.practiceItemId,
    this.practiceLabel,
  });

  final Directory directory;
  final DateTime recordedAt;
  final double durationMs;
  final double bpm;
  final TimingStatistics statistics;
  final String? practiceProjectId, practiceItemId, practiceLabel;

  String get id =>
      directory.uri.pathSegments.where((part) => part.isNotEmpty).last;
  File get audio => File.fromUri(directory.uri.resolve('recording.wav'));
}

class RecordingHistory {
  RecordingHistory(this.root);

  static const _engravingFileName = 'engraving.json';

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
            missed: stats['missed'] as int? ?? 0,
            extra: stats['extra'] as int? ?? 0,
            lastCombo: stats['lastCombo'] as int? ?? 0,
            bestCombo: stats['bestCombo'] as int? ?? 0,
          ),
          practiceProjectId: data['practiceProjectId'] as String?,
          practiceItemId: data['practiceItemId'] as String?,
          practiceLabel: data['practiceLabel'] as String?,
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
    RhythmScore? score,
    bool loopScore = false,
    PlaybackScoreSource? notation,
    String? practiceProjectId,
    String? practiceItemId,
    String? practiceLabel,
  }) async {
    await root.create(recursive: true);
    final staging = await root.createTemp('.pending-');
    try {
      await audio.copy('${staging.path}/recording.wav');
      if (notation != null) {
        await File.fromUri(
          staging.uri.resolve('score.${notation.extension}'),
        ).writeAsBytes(notation.bytes, flush: true);
      }
      if (notation?.engraving case final engraving?
          when engraving.isNotEmpty &&
              engraving.length <= maxScoreEngravingBytes) {
        await File.fromUri(
          staging.uri.resolve(_engravingFileName),
        ).writeAsBytes(engraving, flush: true);
      }
      await _write(staging, 'summary', {
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        'durationMs': durationMs,
        'bpm': settings.bpm,
        'practiceProjectId': ?practiceProjectId,
        'practiceItemId': ?practiceItemId,
        'practiceLabel': ?practiceLabel,
        'statistics': {
          'total': statistics.total,
          'onTime': statistics.onTime,
          'early': statistics.early,
          'late': statistics.late,
          if (statistics.missed != 0) 'missed': statistics.missed,
          if (statistics.extra != 0) 'extra': statistics.extra,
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
          if (settings.tempoChanges.isNotEmpty)
            'tempoChanges': [
              for (final change in settings.tempoChanges)
                [change.timeMs, change.beat, change.bpm],
            ],
          if (settings.tempoLoop case final loop?)
            'tempoLoop': [
              loop.startMs,
              loop.startBeat,
              loop.durationMs,
              loop.durationBeats,
            ],
        },
        'practiceStartMs': practiceStartMs,
        if (score != null) 'score': score.toJson(),
        if (loopScore) 'loopScore': true,
        if (notation?.preparedEngraving == true) 'preparedEngraving': true,
        if (notation != null)
          'notation': [
            notation.extension,
            notation.trackIndex,
            notation.notation.name,
          ],
      });
      final suffix = staging.uri.pathSegments.reversed.skip(1).first;
      final committed = await staging.rename('${root.path}/take-$suffix');
      return RecordingEntry(
        committed,
        recordedAt,
        durationMs,
        settings.bpm,
        statistics,
        practiceProjectId: practiceProjectId,
        practiceItemId: practiceItemId,
        practiceLabel: practiceLabel,
      );
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<
    ({
      MetronomeSettings settings,
      double practiceStartMs,
      RhythmScore? score,
      bool loopScore,
      PlaybackScoreSource? notation,
    })
  >
  loadParameters(RecordingEntry entry) async {
    if (!await entry.audio.exists()) {
      throw const FormatException('历史录音文件不存在');
    }
    final data = await _read(entry.directory, 'snapshot');
    final settings = data['settings'] as Map<String, dynamic>;
    final score = data['score'] as Map<String, dynamic>?;
    TempoLoop? tempoLoop;
    if (settings['tempoLoop']
        case [
          final num startMs,
          final num startBeat,
          final num durationMs,
          final num durationBeats,
        ]
        when startMs.isFinite &&
            startMs >= 0 &&
            startBeat.isFinite &&
            startBeat >= 0 &&
            durationMs.isFinite &&
            durationMs > 0 &&
            durationBeats.isFinite &&
            durationBeats > 0) {
      tempoLoop = TempoLoop(
        startMs.toDouble(),
        startBeat.toDouble(),
        durationMs.toDouble(),
        durationBeats.toDouble(),
      );
    }
    PlaybackScoreSource? notation;
    if (data['notation'] case [
      final String extension,
      final int trackIndex,
      ...final options,
    ] when notationScoreExtensions.contains(extension) && trackIndex >= 0) {
      notation = await readPlaybackScoreSource(
        File.fromUri(entry.directory.uri.resolve('score.$extension')),
        trackIndex,
        notation: ScoreNotation.fromStoredName(options.firstOrNull),
        engraving: data['preparedEngraving'] == true
            ? File.fromUri(entry.directory.uri.resolve(_engravingFileName))
            : null,
      );
    }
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
        tempoChanges: List.unmodifiable([
          for (final change in (settings['tempoChanges'] as List? ?? const []))
            TempoChange(
              (change[0] as num).toDouble(),
              change[1] as num,
              (change[2] as num).toDouble(),
            ),
        ]),
        tempoLoop: tempoLoop,
      ),
      practiceStartMs: (data['practiceStartMs'] as num).toDouble(),
      score: score == null ? null : RhythmScore.fromJson(score),
      loopScore: score != null && data['loopScore'] == true,
      notation: notation,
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
