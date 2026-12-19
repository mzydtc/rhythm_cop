import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/account_client.dart';
import 'package:beatpeck/src/services/cloud_assets.dart';
import 'package:beatpeck/src/services/cloud_library.dart';
import 'package:beatpeck/src/services/cloud_score.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/recording_audio.dart';
import 'package:beatpeck/src/services/recording_history.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';

import 'support/fake_cloud.dart';

const _settings = MetronomeSettings(
  bpm: 100,
  subdivision: Subdivision.quarter,
  toleranceMs: 20,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);

void main() {
  late Directory root;
  late FakeCloudApi api;
  late CloudLibrary cloud;
  late PracticeLog first;
  late PracticeLog second;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('cloud-only-');
    api = FakeCloudApi();
    cloud = CloudLibrary(api, 'account-a', () => 'token');
    first = PracticeLog(Directory('${root.path}/first'), cloudLibrary: cloud);
    second = PracticeLog(Directory('${root.path}/second'), cloudLibrary: cloud);
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'legacy project files are ignored and API failures never fall back',
    () async {
      final legacy = await Directory(
        '${first.root.path}/project-old',
      ).create(recursive: true);
      await File('${legacy.path}/project.json').writeAsString(
        jsonEncode({'name': 'Local only', 'currentBpm': 100, 'targetBpm': 120}),
      );
      expect((await first.projects()).map((project) => project.id), [
        quickStartProject.id,
      ]);
      api.offline = true;
      await expectLater(first.projects(), throwsA(isA<SocketException>()));
      await expectLater(
        first.saveProject(name: 'Offline', currentBpm: 80, targetBpm: 100),
        throwsA(isA<SocketException>()),
      );
      expect(api.snapshot['projects'], isEmpty);
      expect(await File('${legacy.path}/project.json').exists(), isTrue);
    },
  );

  test(
    'fresh device restores score and progress and follows item moves',
    () async {
      final project = await first.saveProject(
        name: 'Cloud',
        currentBpm: 100,
        targetBpm: 120,
      );
      final target = await first.saveProject(
        name: 'Target',
        currentBpm: 100,
        targetBpm: 120,
      );
      final item = await first.saveItem(project, 'Exercise');
      final score = await first.saveNotationScore(
        project,
        item,
        fileName: 'exercise.musicxml',
        musicXml: '<score-partwise/>',
      );
      await first.selectNotationScore(
        project,
        item,
        file: score,
        trackIndex: 2,
      );
      await first.record(
        project,
        PracticeSession(
          endedAt: DateTime.utc(2026, 11, 12),
          durationMs: 60000,
          timing: null,
          settings: _settings,
          currentBpm: 100,
          targetBpm: 120,
          itemId: item.id,
        ),
      );
      expect(await second.root.exists(), isFalse);
      final restored = (await second.scoreSelection(project, item))!;
      expect(await restored.file.readAsString(), '<score-partwise/>');
      expect(restored.trackIndex, 2);
      expect((await second.sessions(project)).single.durationMs, 60000);
      await first.moveItems([(project: project, item: item)], target);
      expect(await second.items(project), isEmpty);
      expect((await second.items(target)).single.id, item.id);
      expect(await second.sessions(project), isEmpty);
      expect((await second.sessions(target)).single.itemId, item.id);
      expect(
        (await second.scoreSelection(target, item))!.file.path,
        restored.file.path,
      );
    },
  );

  test(
    'progress queued after upload failure is retried through cloud',
    () async {
      final project = await first.saveProject(
        name: 'Cloud',
        currentBpm: 100,
        targetBpm: 120,
      );
      api.offline = true;
      await expectLater(
        first.record(
          project,
          PracticeSession(
            endedAt: DateTime.now(),
            durationMs: 10000,
            timing: null,
            settings: _settings,
            currentBpm: 100,
            targetBpm: 120,
          ),
        ),
        throwsA(isA<SocketException>()),
      );
      api.offline = false;
      expect(await second.sessions(project), isEmpty);
      expect(await first.sessions(project), hasLength(1));
      expect(await second.sessions(project), hasLength(1));
    },
  );

  test('local WAV syncs as AAC and downloads into a fresh cache', () async {
    final history = RecordingHistory(
      Directory('${root.path}/history-a'),
      assets: cloud.assets,
      transcode: (source, destination, format) async {
        expect(await source.readAsBytes(), [1, 2, 3, 4]);
        expect(format, RecordingFormat.aac);
        return destination.writeAsBytes([5, 6]);
      },
    );
    final other = RecordingHistory(
      Directory('${root.path}/history-b'),
      assets: cloud.assets,
    );
    final source = await File(
      '${root.path}/audio.wav',
    ).writeAsBytes([1, 2, 3, 4]);
    final saved = await history.save(
      audio: source,
      recordedAt: DateTime.now(),
      durationMs: 1000,
      settings: _settings,
      practiceStartMs: 0,
      statistics: const TimingStatistics(total: 4, onTime: 3),
    );
    await history.sync(saved);
    expect(await saved.audio.readAsBytes(), [1, 2, 3, 4]);
    final uploaded = (await cloud.assets.list('recording', 'all')).single;
    final files = CloudAssets.unpack(
      await cloud.assets.download('recording', 'all', uploaded),
    );
    expect(files['recording.m4a'], [5, 6]);
    expect(files.containsKey('recording.wav'), isFalse);
    expect(jsonDecode(uploaded.summary!)['audioFormat'], 'aac');
    final remote = (await other.list()).single;
    expect(
      remote.audio.path,
      endsWith(RecordingFormat.aac.namedRecording(saved.recordedAt)),
    );
    expect(await remote.audio.exists(), isFalse);
    await other.ensureAudio(remote);
    expect(await remote.audio.readAsBytes(), [5, 6]);
    expect((await other.loadParameters(remote)).settings.bpm, 100);
    api.offline = true;
    await expectLater(other.list(), throwsA(isA<SocketException>()));
  });

  test('MP3 syncs directly and older WAV archives still download', () async {
    final history = RecordingHistory(root, assets: cloud.assets);
    final source = await File('${root.path}/source.mp3').writeAsBytes([1, 2]);
    final saved = await history.save(
      audio: source,
      format: RecordingFormat.mp3,
      recordedAt: DateTime.now(),
      durationMs: 1000,
      settings: _settings,
      practiceStartMs: 0,
      statistics: const TimingStatistics.empty(),
    );
    await history.sync(saved);
    final uploaded = (await cloud.assets.list('recording', 'all')).single;
    final files = CloudAssets.unpack(
      await cloud.assets.download('recording', 'all', uploaded),
    );
    expect(files.remove('recording.mp3'), [1, 2]);
    final legacySummary = jsonDecode(uploaded.summary!) as Map<String, dynamic>;
    legacySummary.remove('audioFormat');
    final legacy = jsonEncode(legacySummary);
    await cloud.assets.upload(
      'recording',
      'all',
      'take-legacy',
      CloudAssets.pack({
        ...files,
        'summary.json': utf8.encode(legacy),
        'recording.wav': [3, 4],
      }),
      summary: legacy,
    );
    final other = RecordingHistory(
      Directory('${root.path}/another-device'),
      assets: cloud.assets,
    );
    final entry = (await other.list()).singleWhere(
      (e) => e.id == 'take-legacy',
    );
    await other.ensureAudio(entry);
    expect(
      entry.audio.path,
      endsWith(RecordingFormat.wav.namedRecording(saved.recordedAt)),
    );
    expect(await entry.audio.readAsBytes(), [3, 4]);
  });

  test(
    'local archives remain available while cloud upload is disabled',
    () async {
      var canUpload = false;
      final history = RecordingHistory(
        root,
        assets: cloud.assets,
        canUpload: () => canUpload,
      );
      final source = await File('${root.path}/source.m4a').writeAsBytes([1, 2]);
      final entry = await history.save(
        audio: source,
        format: RecordingFormat.aac,
        recordedAt: DateTime.utc(2026, 11, 18, 6, 30, 15, 42),
        durationMs: 1000,
        settings: _settings,
        practiceStartMs: 0,
        statistics: const TimingStatistics.empty(),
      );
      expect(
        entry.audio.path,
        endsWith('BeatPeck-2026-11-18_06-30-15-042Z.m4a'),
      );
      await history.sync(entry);
      expect(await history.list(), hasLength(1));
      expect(await cloud.assets.list('recording', 'all'), isEmpty);
      api.offline = true;
      expect(await history.list(allowOffline: true), hasLength(1));
      api.offline = false;
      canUpload = true;
      final cloudOnly = await history.save(
        audio: source,
        format: RecordingFormat.aac,
        cloudOnly: true,
        recordedAt: DateTime.now(),
        durationMs: 1000,
        settings: _settings,
        practiceStartMs: 0,
        statistics: const TimingStatistics.empty(),
      );
      expect(await cloudOnly.directory.exists(), isFalse);
      expect(await history.list(includeCloud: false), hasLength(1));
      expect(await history.list(), hasLength(2));
    },
  );

  test(
    'cloud score errors do not invoke a local parser and failures are retryable',
    () async {
      final file = await File(
        '${root.path}/score.musicxml',
      ).writeAsString('<score-partwise/>');
      final service = CloudScore(api, () => 'token');
      api.offline = true;
      await expectLater(service.load(file), throwsA(isA<SocketException>()));
      api.offline = false;
      // This invalid score reaches the API substitute after a failed request.
      await expectLater(service.load(file), throwsFormatException);
      final signedOut = CloudScore(api, () => null);
      await expectLater(
        signedOut.load(file),
        throwsA(isA<AccountApiException>()),
      );
    },
  );
}
