import 'dart:convert';
import 'dart:io';

import 'cloud_assets.dart';
import 'local_data.dart';
import '../models/metronome_settings.dart';
import '../models/rhythm_score.dart';
import '../models/subdivision.dart';
import 'recording_audio.dart';
import 'rhythm_analyzer.dart';
import 'score_loader.dart';

class RecordingEntry {
  const RecordingEntry(
    this.directory,
    this.recordedAt,
    this.durationMs,
    this.bpm,
    this.statistics, {
    RecordingFormat format = RecordingFormat.wav,
    this.practiceProjectId,
    this.practiceItemId,
    this.practiceLabel,
  }) : _format = format;

  final Directory directory;
  final DateTime recordedAt;
  final double durationMs;
  final double bpm;
  final TimingStatistics statistics;
  final RecordingFormat _format;
  final String? practiceProjectId, practiceItemId, practiceLabel;

  String get id =>
      directory.uri.pathSegments.where((part) => part.isNotEmpty).last;
  File _audioFile(RecordingFormat format) =>
      File.fromUri(directory.uri.resolve(format.namedRecording(recordedAt)));

  File get audio {
    final preferred = _audioFile(_format);
    if (preferred.existsSync()) return preferred;
    for (final format in RecordingFormat.values) {
      if (format == _format) continue;
      final cached = _audioFile(format);
      if (cached.existsSync()) return cached;
    }
    for (final format in RecordingFormat.values) {
      final legacy = File.fromUri(directory.uri.resolve(format.fileName));
      if (legacy.existsSync()) return legacy;
    }
    return preferred;
  }
}

class RecordingHistory {
  RecordingHistory(
    this.root, {
    required this.assets,
    LocalData? storage,
    String? bucket,
    RecordingTranscoder transcode = transcodeRecording,
    this.canUpload,
  }) : _storage = (storage ?? LocalData.memory()).bucket(
         bucket ?? root.absolute.path,
       ),
       _transcode = transcode;

  static const _engravingFileName = 'engraving.json';

  final Directory root;
  final CloudAssets assets;
  final LocalDataBucket _storage;
  final RecordingTranscoder _transcode;
  final bool Function()? canUpload;
  final _downloads = <String, Future<void>>{};
  final _uploads = <String, Future<void>>{};
  final _remote = <String, CloudAsset>{};

  Future<List<RecordingEntry>> list({
    bool includeCloud = true,
    bool allowOffline = false,
  }) async {
    var remote = <CloudAsset>[];
    var listedCloud = false;
    if (includeCloud) {
      try {
        remote = await assets.list('recording', 'all');
        listedCloud = true;
      } on Exception {
        if (!allowOffline) rethrow;
      }
    }
    _remote
      ..clear()
      ..addEntries(remote.map((entry) => MapEntry(entry.id, entry)));

    for (final entry in remote) {
      final summary = entry.summary;
      if (!_validId(entry.id) || summary == null) continue;
      final key = '${entry.id}/summary.json';
      if (!_storage.contains(key)) {
        try {
          jsonDecode(summary) as Map<String, dynamic>;
          _storage.writeText(key, summary);
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    }

    final entries = <RecordingEntry>[];
    for (final name in _storage.names()) {
      final parts = name.split('/');
      if (parts.length != 2 ||
          parts.last != 'summary.json' ||
          !_validId(parts.first)) {
        continue;
      }
      final id = parts.first;
      final directory = Directory('${root.path}/$id');
      try {
        final data = _read(id, 'summary');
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
          format: _storedFormat(data),
          practiceProjectId: data['practiceProjectId'] as String?,
          practiceItemId: data['practiceItemId'] as String?,
          practiceLabel: data['practiceLabel'] as String?,
        );
        if (_recoverAudio(entry)) {
          entries.add(entry);
          if (listedCloud &&
              (canUpload?.call() ?? true) &&
              !_remote.containsKey(entry.id)) {
            try {
              await sync(entry);
            } on Exception {
              // A queued recording remains playable locally while upload is unavailable.
            }
          }
        } else if (_remote.containsKey(entry.id)) {
          entries.add(entry);
        }
      } on Exception {
        // An unreadable entry should not hide the rest of the library.
      } on TypeError {
        continue;
      }
    }
    return entries..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
  }

  static bool _validId(String id) =>
      RegExp(r'^take-(?:\.pending-)?[a-zA-Z0-9-]{1,80}$').hasMatch(id);

  static RecordingFormat _storedFormat(Map<String, dynamic> summary) =>
      RecordingFormat.fromName(summary['audioFormat']) ?? RecordingFormat.wav;

  Future<void> sync(RecordingEntry entry) => _uploads.putIfAbsent(
    entry.id,
    () => _sync(entry).whenComplete(() {
      _uploads.remove(entry.id);
    }),
  );

  Future<void> _sync(RecordingEntry entry) async {
    if (_remote.containsKey(entry.id)) return;
    await _upload(entry, entry.audio, _storage.readAll('${entry.id}/'));
  }

  Future<void> _upload(
    RecordingEntry entry,
    File audio,
    Map<String, List<int>> files, {
    RecordingFormat? format,
  }) async {
    if (canUpload?.call() == false) return;
    final localFormat = RecordingFormat.fromPath(audio.path)!;
    final cloudFormat = (format ?? localFormat).cloudFormat;
    final summary = jsonEncode({
      ...(jsonDecode(utf8.decode(files['summary.json']!))
          as Map<String, dynamic>),
      'audioFormat': cloudFormat.name,
    });
    Directory? staging;
    try {
      var uploadAudio = audio;
      if (cloudFormat != localFormat) {
        staging = await Directory.systemTemp.createTemp('beatpeck-sync-');
        uploadAudio = await _transcode(
          audio,
          File.fromUri(staging.uri.resolve(cloudFormat.fileName)),
          cloudFormat,
        );
      }
      if (await uploadAudio.length() > CloudAssets.maxBytes) {
        throw const FormatException('压缩后的录音文件超过云端大小限制。');
      }
      files['summary.json'] = utf8.encode(summary);
      files[cloudFormat.fileName] = await uploadAudio.readAsBytes();
      if (canUpload?.call() == false) return;
      _remote[entry.id] = await assets.upload(
        'recording',
        'all',
        entry.id,
        CloudAssets.pack(files),
        summary: summary,
      );
    } finally {
      await staging?.delete(recursive: true);
    }
  }

  Future<void> ensureAudio(
    RecordingEntry entry, {
    bool allowDownload = true,
  }) async {
    if (_recoverAudio(entry)) return;
    if (!allowDownload) throw const FileSystemException('没有下载云端录音的权限。');
    final existing = _downloads[entry.id];
    if (existing != null) return existing;
    final pending = _downloadAudio(entry);
    _downloads[entry.id] = pending;
    try {
      await pending;
    } finally {
      _downloads.remove(entry.id);
    }
  }

  Future<void> _downloadAudio(RecordingEntry entry) async {
    if (_recoverAudio(entry)) return;
    final remote = _remote[entry.id];
    if (remote == null) throw const FileSystemException('找不到录音文件。');
    final files = CloudAssets.unpack(
      await assets.download('recording', 'all', remote),
    );
    final formats = RecordingFormat.values
        .where((format) => files.containsKey(format.fileName))
        .toList();
    if (formats.length != 1 || !files.containsKey('snapshot.json')) {
      throw const FormatException('云端录音包的音频或练习参数无效。');
    }
    final format = formats.single;
    final audio = files.remove(format.fileName)!;
    if (audio.isEmpty) throw const FormatException('云端录音文件为空。');
    await _commit(entry, format, {
      ...files,
      'summary.json': utf8.encode(
        jsonEncode({..._read(entry.id, 'summary'), 'audioFormat': format.name}),
      ),
    }, (pending) => pending.writeAsBytes(audio, flush: true));
  }

  File _pendingAudio(RecordingEntry entry, RecordingFormat format) =>
      File.fromUri(
        entry.directory.uri.resolve('recording.pending.${format.extension}'),
      );

  bool _recoverAudio(RecordingEntry entry) {
    if (entry.audio.existsSync()) return true;
    if (!_storage.contains('${entry.id}/snapshot.json')) return false;
    final format = _storedFormat(_read(entry.id, 'summary'));
    final pending = _pendingAudio(entry, format);
    if (!pending.existsSync()) return false;
    pending.renameSync(entry._audioFile(format).path);
    return true;
  }

  Future<void> _commit(
    RecordingEntry entry,
    RecordingFormat format,
    Map<String, List<int>> metadata,
    Future<File> Function(File) writeAudio,
  ) async {
    await entry.directory.create(recursive: true);
    final pending = _pendingAudio(entry, format);
    final staging = await entry.directory.createTemp('.audio-');
    try {
      final audio = await writeAudio(
        File.fromUri(staging.uri.resolve(format.fileName)),
      );
      audio.renameSync(pending.path);
      try {
        _storage.update({
          for (final file in metadata.entries)
            '${entry.id}/${file.key}': file.value,
        });
      } catch (_) {
        await pending.delete();
        rethrow;
      }
      pending.renameSync(entry._audioFile(format).path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<RecordingEntry> save({
    required File audio,
    required DateTime recordedAt,
    required double durationMs,
    required MetronomeSettings settings,
    required double practiceStartMs,
    required TimingStatistics statistics,
    RecordingFormat format = RecordingFormat.wav,
    bool cloudOnly = false,
    RhythmScore? score,
    bool loopScore = false,
    PlaybackScoreSource? notation,
    String? practiceProjectId,
    String? practiceItemId,
    String? practiceLabel,
  }) async {
    final summary = {
      'recordedAt': recordedAt.toUtc().toIso8601String(),
      'durationMs': durationMs,
      'bpm': settings.bpm,
      'audioFormat': format.name,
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
    };
    final snapshot = {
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
    };
    final entry = RecordingEntry(
      Directory('${root.path}/take-${newLocalId()}'),
      recordedAt,
      durationMs,
      settings.bpm,
      statistics,
      format: format,
      practiceProjectId: practiceProjectId,
      practiceItemId: practiceItemId,
      practiceLabel: practiceLabel,
    );
    final files = <String, List<int>>{
      'summary.json': utf8.encode(jsonEncode(summary)),
      'snapshot.json': utf8.encode(jsonEncode(snapshot)),
      if (notation != null) 'score.${notation.extension}': notation.bytes,
      if (notation?.engraving case final engraving?
          when engraving.isNotEmpty &&
              engraving.length <= maxScoreEngravingBytes)
        _engravingFileName: engraving,
    };
    if (cloudOnly) {
      await _upload(entry, audio, files, format: format);
      if (!_remote.containsKey(entry.id)) {
        throw const FileSystemException('录音同步已关闭。');
      }
      return entry;
    }
    await _commit(
      entry,
      format,
      files,
      (pending) => RecordingFormat.fromPath(audio.path) == format
          ? audio.copy(pending.path)
          : _transcode(audio, pending, format),
    );
    return entry;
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
    final data = _read(entry.id, 'snapshot');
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
      final bytes = _storage.read('${entry.id}/score.$extension');
      if (bytes != null &&
          bytes.isNotEmpty &&
          bytes.length <= CloudAssets.maxBytes) {
        final prepared = data['preparedEngraving'] == true;
        final engraving = prepared
            ? _storage.read('${entry.id}/$_engravingFileName')
            : null;
        notation = (
          extension: extension,
          trackIndex: trackIndex,
          bytes: bytes,
          notation: ScoreNotation.fromStoredName(options.firstOrNull),
          preparedEngraving: prepared,
          engraving:
              engraving != null &&
                  engraving.isNotEmpty &&
                  engraving.length <= maxScoreEngravingBytes
              ? engraving
              : null,
        );
      }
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

  Map<String, dynamic> _read(String id, String name) {
    final text = _storage.text('$id/$name.json');
    if (text == null) throw const FormatException('历史录音参数不存在。');
    return jsonDecode(text) as Map<String, dynamic>;
  }
}
