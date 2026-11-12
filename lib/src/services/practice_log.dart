import 'dart:convert';
import 'dart:io';

import '../models/metronome_settings.dart';
import '../models/generated_practice_plan.dart';
import '../models/practice_plan.dart';
import '../models/practice_scoring_trace.dart';
import '../models/practice_timing.dart';
import '../models/subdivision.dart';
import 'rhythm_analyzer.dart';
import 'score_loader.dart';

enum PracticeLocation { active, archive, trash }

const quickStartProject = PracticeProject(
  'project-system-quick-start',
  '快速开始',
  80,
  100,
);
const standalonePractice = PracticeProject('standalone-practice', '', 80, 100);
const quickStartItem = PracticeItem('item-system-quick-start', '快速开始');

enum PracticeItemStatus {
  underway('进行中'),
  upcoming('已计划'),
  unplanned('未计划'),
  archived('已归档');

  const PracticeItemStatus(this.label);
  final String label;
}

class PracticeEntryState {
  const PracticeEntryState({
    this.archived = false,
    this.deleted = false,
    this.pinned = false,
  });

  final bool archived, deleted, pinned;

  PracticeLocation get location => deleted
      ? PracticeLocation.trash
      : archived
      ? PracticeLocation.archive
      : PracticeLocation.active;
  bool get active => location == PracticeLocation.active;

  PracticeEntryState copyWith({bool? archived, bool? deleted, bool? pinned}) =>
      PracticeEntryState(
        archived: archived ?? this.archived,
        deleted: deleted ?? this.deleted,
        pinned: pinned ?? this.pinned,
      );

  Map<String, bool> toJson() => {
    'archived': archived,
    'deleted': deleted,
    'pinned': pinned,
  };

  factory PracticeEntryState.fromJson(Map<String, dynamic> data) =>
      PracticeEntryState(
        archived: data['archived'] == true,
        deleted: data['deleted'] == true,
        pinned: data['pinned'] == true,
      );
}

class PracticeProject {
  const PracticeProject(
    this.id,
    this.name,
    this.currentBpm,
    this.targetBpm, [
    this.state = const PracticeEntryState(),
  ]);

  final String id, name;
  final int currentBpm, targetBpm;
  final PracticeEntryState state;

  bool get isQuickStart => id == quickStartProject.id;
  bool get hasProjectLabel => !isQuickStart && id != standalonePractice.id;

  String scopeName(PracticeItem? item) {
    if (item == null) return name;
    return hasProjectLabel ? '$name / ${item.name}' : item.name;
  }
}

class PracticeItem {
  const PracticeItem(
    this.id,
    this.name, [
    this.state = const PracticeEntryState(),
  ]);

  final String id, name;
  final PracticeEntryState state;
}

class PracticeSession {
  const PracticeSession({
    required this.endedAt,
    required this.durationMs,
    required this.settings,
    required this.currentBpm,
    required this.targetBpm,
    required this.timing,
    this.itemId,
    this.method,
    this.timingByBpm = const {},
    this.scoringTrace,
    this.id,
    this.planSnapshot,
    this.recordingId,
  });

  final DateTime endedAt;
  final double durationMs;
  final MetronomeSettings settings;
  final int currentBpm, targetBpm;
  final TimingStatistics? timing;
  final String? itemId;
  final PracticeMethod? method;
  final Map<double, PracticeTimingBreakdown> timingByBpm;
  final PracticeScoringTrace? scoringTrace;
  final String? id;
  final PracticePlan? planSnapshot;
  final String? recordingId;

  Map<double, PracticeTimingBreakdown> get comparableTiming {
    if (timingByBpm.isNotEmpty) return timingByBpm;
    final summary = timing;
    // Older sessions only have take-wide totals, so these cannot be split.
    if (summary == null ||
        summary.total == 0 ||
        settings.tempoChanges.isNotEmpty ||
        method == PracticeMethod.ramp) {
      return const {};
    }
    return {
      settings.bpm: PracticeTimingBreakdown(
        total: summary.total,
        onTime: summary.onTime,
      ),
    };
  }

  double get _practiceStartMs => settings.beatDurationMs * settings.beatsPerBar;
  double get endBpm => settings.bpmAt(_practiceStartMs + durationMs - 1e-6);
  int get bars =>
      (settings.beatAt(_practiceStartMs + durationMs) / settings.beatsPerBar -
              1 +
              1e-9)
          .floor();

  Map<String, dynamic> toJson() => {
    'endedAt': endedAt.toUtc().toIso8601String(),
    'durationMs': durationMs,
    'bpm': settings.bpm,
    'subdivision': settings.subdivision.name,
    'toleranceMs': settings.toleranceMs,
    'calibrationMs': settings.calibrationMs,
    'beatsPerBar': settings.beatsPerBar,
    'beatUnit': settings.beatUnit,
    'currentBpm': currentBpm,
    'targetBpm': targetBpm,
    'itemId': itemId,
    'method': method?.name,
    if (scoringTrace case final trace?) 'scoringTrace': trace.toJson(),
    if (planSnapshot case final plan?) 'planSnapshot': plan.toJson(),
    if (recordingId != null) 'recordingId': recordingId,
    if (timingByBpm.isNotEmpty)
      'timingByBpm': timingByBpm.map(
        (bpm, result) => MapEntry('$bpm', result.toJson()),
      ),
    if (settings.tempoChanges.isNotEmpty)
      'tempoChanges': [
        for (final change in settings.tempoChanges)
          {'timeMs': change.timeMs, 'beat': change.beat, 'bpm': change.bpm},
      ],
    if (timing case final result?)
      'timing': {
        'total': result.total,
        'onTime': result.onTime,
        'early': result.early,
        'late': result.late,
        if (result.missed != 0) 'missed': result.missed,
        if (result.extra != 0) 'extra': result.extra,
        'bestCombo': result.bestCombo,
      },
  };

  factory PracticeSession.fromJson(Map<String, dynamic> data, {String? id}) {
    final timing = data['timing'] as Map<String, dynamic>?;
    final timingByBpm =
        data['timingByBpm'] as Map<String, dynamic>? ?? const {};
    return PracticeSession(
      id: id,
      recordingId: data['recordingId'] as String?,
      endedAt: DateTime.parse(data['endedAt'] as String),
      planSnapshot: switch (data['planSnapshot']) {
        final Map<String, dynamic> plan => PracticePlan.fromJson(plan),
        _ => null,
      },
      durationMs: (data['durationMs'] as num).toDouble(),
      settings: MetronomeSettings(
        bpm: (data['bpm'] as num).toDouble(),
        subdivision: Subdivision.values.byName(data['subdivision'] as String),
        toleranceMs: (data['toleranceMs'] as num).toDouble(),
        calibrationMs: (data['calibrationMs'] as num).toDouble(),
        beatsPerBar: data['beatsPerBar'] as int,
        beatUnit: data['beatUnit'] as int,
        tempoChanges: [
          for (final change in data['tempoChanges'] as List<dynamic>? ?? [])
            TempoChange(
              (change['timeMs'] as num).toDouble(),
              change['beat'] as num,
              (change['bpm'] as num).toDouble(),
            ),
        ],
      ),
      currentBpm: data['currentBpm'] as int,
      targetBpm: data['targetBpm'] as int,
      itemId: data['itemId'] as String?,
      scoringTrace: PracticeScoringTrace.read(
        data['scoringTrace'] as Map<String, dynamic>?,
      ),
      timingByBpm: timingByBpm.map(
        (bpm, result) => MapEntry(
          double.parse(bpm),
          PracticeTimingBreakdown.fromJson(result as Map<String, dynamic>),
        ),
      ),
      method: PracticeMethod.values
          .where((method) => method.name == data['method'])
          .firstOrNull,
      timing: timing == null
          ? null
          : TimingStatistics(
              total: timing['total'] as int,
              onTime: timing['onTime'] as int,
              early: timing['early'] as int,
              late: timing['late'] as int,
              missed: timing['missed'] as int? ?? 0,
              extra: timing['extra'] as int? ?? 0,
              bestCombo: timing['bestCombo'] as int,
            ),
    );
  }
}

class PracticeDayReport {
  PracticeDayReport(this.sessions, this.plan);

  factory PracticeDayReport.forDay(
    Iterable<PracticeSession> sessions,
    DateTime date,
    PracticePlan plan, {
    String? itemId,
  }) {
    final key = practiceDateKey(date);
    return PracticeDayReport([
      for (final session in sessions)
        if ((itemId == null || session.itemId == itemId) &&
            practiceDateKey(session.endedAt.toLocal()) == key)
          session,
    ], plan);
  }

  final List<PracticeSession> sessions;
  final PracticePlan? plan;

  double get durationMs => sessions.fold(0.0, (sum, s) => sum + s.durationMs);
  int get bars => sessions.fold(0, (sum, s) => sum + s.bars);
  int get hits => sessions.fold(0, (sum, s) => sum + (s.timing?.total ?? 0));
  int get onTime => sessions.fold(0, (sum, s) => sum + (s.timing?.onTime ?? 0));
  int get early => sessions.fold(0, (sum, s) => sum + (s.timing?.early ?? 0));
  int get late => sessions.fold(0, (sum, s) => sum + (s.timing?.late ?? 0));
  double? get accuracy {
    final total = hits;
    return total == 0 ? null : onTime * 100 / total;
  }

  bool get volumeMet =>
      plan != null && durationMs >= plan!.dailyMinutes * 60000;
  bool get qualityMet => switch ((plan, accuracy)) {
    (final plan?, final accuracy?) => accuracy >= plan.accuracyGoal,
    _ => false,
  };
  bool get canCheckIn => volumeMet && qualityMet;
}

class PracticeAgenda {
  const PracticeAgenda(
    this.plans,
    this.checkIns, {
    this.enabled = true,
    this.revisions = const {},
    this.skips = const {},
  });

  final List<PracticePlan> plans;
  final Set<String> checkIns, skips;
  final Map<(PracticePeriod, DateTime), List<PracticePlanRevision>> revisions;
  final bool enabled;

  PracticePlan? planFor(DateTime date) {
    for (final period in PracticePeriod.values) {
      final plan = plans
          .where((p) => p.period == period && p.covers(date))
          .firstOrNull;
      if (plan == null) continue;
      final versions = revisions[(plan.period, plan.start)];
      if (versions == null) return plan;
      final day = DateTime(date.year, date.month, date.day);
      final effective = versions.reversed
          .where((version) => !version.effectiveOn.isAfter(day))
          .firstOrNull;
      if (effective != null) return effective.plan;
    }
    return null;
  }

  PracticeItemStatus statusOn(DateTime date) {
    if (!enabled) return PracticeItemStatus.unplanned;
    if (planFor(date) != null) return PracticeItemStatus.underway;
    if (plans.any((plan) => plan.start.isAfter(date))) {
      return PracticeItemStatus.upcoming;
    }
    return PracticeItemStatus.unplanned;
  }
}

typedef PracticeStatusEntry = ({
  PracticeProject project,
  PracticeItem item,
  PracticeItemStatus status,
});

class PracticeScheduleEntry {
  const PracticeScheduleEntry(
    this.project,
    this.item,
    this.plan,
    this.report,
    this.checkedIn, {
    this.skipped = false,
    this.generatedTask,
  });

  final PracticeProject project;
  final PracticeItem? item;
  final PracticePlan plan;
  final PracticeDayReport report;
  final bool checkedIn, skipped;
  final PlannedPracticeTask? generatedTask;

  bool get achieved =>
      checkedIn ||
      (report.canCheckIn &&
          (generatedTask?.plan.assessment != true ||
              report.sessions.any(
                (round) => (round.timing?.total ?? 0) >= 32,
              )));

  String get status => checkedIn
      ? '已打卡'
      : achieved
      ? '已达标'
      : skipped
      ? '已跳过'
      : report.sessions.isEmpty
      ? '待练习'
      : '进行中';
}

final class PracticeScoreSelection {
  const PracticeScoreSelection({
    required this.file,
    required this.trackIndex,
    this.trackName,
    this.notation = ScoreNotation.combined,
  });

  final File file;
  final int trackIndex;
  final String? trackName;
  final ScoreNotation notation;
}

typedef ScoreViewSettings = ({double scale, bool tilePages});

class PracticeLog {
  PracticeLog(this.root);

  final Directory root;
  static final _generatedSaves = <String, Future<void>>{};
  final _scoreViews = <String, ScoreViewSettings?>{};
  final _scoreViewWrites = <String, Future<void>>{};

  Directory scoreDirectory(PracticeProject project, PracticeItem? item) =>
      Directory('${_agendaDirectory(project, item).path}/score');

  ScoreViewSettings? scoreView(PracticeProject project, PracticeItem? item) {
    final path = scoreDirectory(project, item).path;
    return _scoreViews.putIfAbsent(path, () {
      try {
        final data = jsonDecode(File('$path/view.json').readAsStringSync());
        if (data case {
          'scale': final num scale,
        } when scale.isFinite && scale > 0 && scale <= 100) {
          return (
            scale: scale.toDouble(),
            tilePages: data['tilePages'] == true,
          );
        }
      } on Exception {
        // A missing or unreadable preference uses the default fit.
      }
      return null;
    });
  }

  Future<void> saveScoreView(
    PracticeProject project,
    PracticeItem? item,
    ScoreViewSettings view,
  ) {
    final directory = scoreDirectory(project, item);
    final path = directory.path;
    _scoreViews[path] = view;
    final pending = (_scoreViewWrites[path] ?? Future<void>.value()).then((
      _,
    ) async {
      await directory.create(recursive: true);
      await _write(directory, {
        'scale': view.scale,
        'tilePages': view.tilePages,
      }, name: 'view.json');
    });
    _scoreViewWrites[path] = pending.catchError((Object _) {});
    return pending;
  }

  Future<void> flushScoreViews() async => Future.wait(_scoreViewWrites.values);

  Future<List<File>> scorePages(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    final directory = scoreDirectory(project, item);
    if (await _entityType(directory.path) != FileSystemEntityType.directory) {
      return [];
    }
    final image = (await _scoreSelectionData(directory))?['image'];
    if (image != null) {
      if (image is! String || !_isNotationImport(image)) {
        throw const FormatException('练习谱图的选择记录无效。');
      }
      final imported = Directory('${directory.path}/$image');
      final page = File('${imported.path}/page.score');
      if (await _entityType(imported.path) != FileSystemEntityType.directory ||
          await _entityType(page.path) != FileSystemEntityType.file) {
        throw const FileSystemException('找不到已选择的练习谱图。');
      }
      return [page];
    }
    final files = await directory
        .list(followLinks: false)
        .where((entity) => entity is File && entity.path.endsWith('.score'))
        .cast<File>()
        .toList();
    return files..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<File> saveImageScore(
    PracticeProject project,
    PracticeItem? item,
    List<int> bytes,
  ) async {
    final directory = scoreDirectory(project, item);
    await _createScoreDirectory(directory);
    final page = await _stageScoreFile(
      directory,
      'page.score',
      (staged) => staged.writeAsBytes(bytes, flush: true),
    );
    await _write(directory, {
      'image': _name(page.parent),
    }, name: 'selection.json');
    return page;
  }

  Future<List<File>> notationScores(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    final score = scoreDirectory(project, item);
    final notation = _notationDirectory(project, item);
    if (await _entityType(score.path) != FileSystemEntityType.directory ||
        await _entityType(notation.path) != FileSystemEntityType.directory) {
      return [];
    }
    final files = <File>[];
    await for (final directory in notation.list(followLinks: false)) {
      if (directory is! Directory || !_isNotationImport(_name(directory))) {
        continue;
      }
      await for (final file in directory.list(followLinks: false)) {
        if (file is File && _isNotationFile(_name(file))) files.add(file);
      }
    }
    return files..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<File> addNotationScore(
    PracticeProject project,
    PracticeItem? item,
    File source,
  ) => _importNotationScore(project, item, source);

  /// Publishes the source and its prepared data together after preparation.
  Future<File> addPreparedNotationScore(
    PracticeProject project,
    PracticeItem? item,
    File source,
    Future<void> Function(File staged, Directory prepared) prepare,
  ) => _importNotationScore(project, item, source, prepare: prepare);

  Future<File> _importNotationScore(
    PracticeProject project,
    PracticeItem? item,
    File source, {
    Future<void> Function(File staged, Directory prepared)? prepare,
  }) async {
    final name = _name(source);
    if (!_isNotationFile(name)) throw FormatException('不支持的谱例文件：$name');
    return _addNotationFile(project, item, name, (staged) async {
      final copy = await source.copy(staged.path);
      if (prepare != null) {
        final prepared = await Directory(
          '${copy.parent.path}/prepared',
        ).create();
        await prepare(copy, prepared);
      }
      return copy;
    });
  }

  /// Saves a new MusicXML score or replaces an owned score at its existing path.
  Future<File> saveNotationScore(
    PracticeProject project,
    PracticeItem? item, {
    required String fileName,
    required String musicXml,
    File? replace,
  }) async {
    if (!_isNotationFile(fileName) ||
        scoreFileExtension(fileName) != 'musicxml' ||
        _isDeviceName(fileName)) {
      throw FormatException('无效的 MusicXML 文件名：$fileName');
    }
    Future<File> write(File staged) =>
        staged.writeAsString(musicXml, flush: true);
    if (replace == null) {
      return _addNotationFile(project, item, fileName, write);
    }

    final owned = await _ownedNotationFile(project, item, replace);
    if (owned == null || scoreFileExtension(_name(owned)) != 'musicxml') {
      throw ArgumentError('请选择此练习中的 MusicXML 谱例。');
    }
    return _stageScoreFile(owned.parent, _name(owned), write, replace: owned);
  }

  Future<File> _addNotationFile(
    PracticeProject project,
    PracticeItem? item,
    String name,
    Future<File> Function(File) write,
  ) async {
    final score = scoreDirectory(project, item);
    final notation = _notationDirectory(project, item);
    await _createScoreDirectory(score);
    await _createScoreDirectory(notation);
    return _stageScoreFile(notation, name, write);
  }

  Future<File> _stageScoreFile(
    Directory directory,
    String name,
    Future<File> Function(File) write, {
    File? replace,
  }) async {
    final staging = await directory.createTemp('.pending-');
    final stagedFile = File('${staging.path}/$name');
    try {
      await write(stagedFile);
      if (replace != null) {
        if (await _entityType(replace.path) != FileSystemEntityType.file) {
          throw const FileSystemException('找不到要保存的练习谱例。');
        }
        return await stagedFile.rename(replace.path);
      }
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final suffix = _name(staging).substring('.pending-'.length);
      final saved = await staging.rename(
        '${directory.path}/import-$stamp-$suffix',
      );
      return File('${saved.path}/$name');
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  Future<PracticeScoreSelection?> scoreSelection(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    final data = await _scoreSelectionData(scoreDirectory(project, item));
    final path = data?['file'];
    if (path == null) return null;
    final trackIndex = data!['trackIndex'];
    final trackName = data['trackName'];
    if (path is! String ||
        trackIndex is! int ||
        trackIndex < 0 ||
        (trackName != null && trackName is! String)) {
      throw const FormatException('练习谱例的选择记录无效。');
    }
    final segments = path.split('/');
    if (segments.length != 2 ||
        !_isNotationImport(segments[0]) ||
        !_isNotationFile(segments[1])) {
      throw const FormatException('练习谱例的选择记录无效。');
    }
    final notation = _notationDirectory(project, item);
    final imported = Directory('${notation.path}/${segments[0]}');
    final file = File('${imported.path}/${segments[1]}');
    if (await _entityType(notation.path) != FileSystemEntityType.directory ||
        await _entityType(imported.path) != FileSystemEntityType.directory ||
        await _entityType(file.path) != FileSystemEntityType.file) {
      throw const FileSystemException('找不到已选择的练习谱例。');
    }
    return PracticeScoreSelection(
      file: file,
      trackIndex: trackIndex,
      trackName: trackName as String?,
      notation: ScoreNotation.fromStoredName(data['notation']),
    );
  }

  Future<Map<String, dynamic>?> _scoreSelectionData(Directory score) async {
    final selection = File('${score.path}/selection.json');
    if (await _entityType(score.path) != FileSystemEntityType.directory ||
        await _entityType(selection.path) != FileSystemEntityType.file) {
      return null;
    }
    return _read(selection);
  }

  Future<void> selectNotationScore(
    PracticeProject project,
    PracticeItem? item, {
    required File? file,
    int trackIndex = 0,
    String? trackName,
    ScoreNotation notation = ScoreNotation.combined,
  }) async {
    if (trackIndex < 0) throw ArgumentError.value(trackIndex, 'trackIndex');
    final directory = scoreDirectory(project, item);
    final type = await _entityType(directory.path);
    if (type == FileSystemEntityType.notFound && file == null) return;
    if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('练习谱例目录无效。');
    }
    String? path;
    if (file != null) {
      final owned = await _ownedNotationFile(project, item, file);
      if (owned == null) throw ArgumentError('请选择此练习中已导入的谱例。');
      path = '${_name(owned.parent)}/${_name(owned)}';
    }
    await _write(directory, {
      'file': path,
      if (path != null) 'trackIndex': trackIndex,
      if (path != null && trackName != null) 'trackName': trackName,
      if (path != null && notation != ScoreNotation.combined)
        'notation': notation.name,
    }, name: 'selection.json');
  }

  Future<File?> _ownedNotationFile(
    PracticeProject project,
    PracticeItem? item,
    File file,
  ) async {
    final uri = file.absolute.uri.normalizePath();
    return (await notationScores(project, item))
        .where((candidate) => candidate.absolute.uri.normalizePath() == uri)
        .firstOrNull;
  }

  Directory _notationDirectory(PracticeProject project, PracticeItem? item) =>
      Directory('${scoreDirectory(project, item).path}/notation');

  static String _name(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);

  static bool _isNotationImport(String name) =>
      RegExp(r'^import-[0-9]+-[a-zA-Z0-9]+$').hasMatch(name);

  static bool _isNotationFile(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 &&
        !RegExp(r'[\\/<>:"|?*\x00-\x1f]').hasMatch(name) &&
        notationScoreExtensions.contains(scoreFileExtension(name));
  }

  static bool _isDeviceName(String name) => RegExp(
    r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])$',
    caseSensitive: false,
  ).hasMatch(name.split('.').first.trimRight());

  static Future<FileSystemEntityType> _entityType(String path) =>
      FileSystemEntity.type(path, followLinks: false);

  static Future<void> _createScoreDirectory(Directory directory) async {
    final type = await _entityType(directory.path);
    if (type == FileSystemEntityType.notFound) {
      await directory.create(recursive: true);
    } else if (type != FileSystemEntityType.directory) {
      throw const FileSystemException('练习谱例目录无效。');
    }
  }

  Directory _projectDirectory(String id) => Directory('${root.path}/$id');

  Future<List<PracticeProject>> projects() async {
    if (!await root.exists()) return [quickStartProject];
    final projects = <PracticeProject>[
      quickStartProject,
      if (await _projectDirectory(standalonePractice.id).exists())
        standalonePractice,
    ];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.uri.pathSegments.reversed.skip(1).first;
      if (id == quickStartProject.id) continue;
      if (!id.startsWith('project-')) continue;
      final file = File('${entity.path}/project.json');
      if (!await file.exists()) continue;
      final data = await _read(file);
      projects.add(
        PracticeProject(
          id,
          data['name'] as String,
          data['currentBpm'] as int,
          data['targetBpm'] as int,
          PracticeEntryState.fromJson(data),
        ),
      );
    }
    return projects..sort((a, b) => _compare(a.state, a.name, b.state, b.name));
  }

  Future<PracticeProject> saveProject({
    PracticeProject? project,
    required String name,
    required int currentBpm,
    required int targetBpm,
    PracticeEntryState? state,
  }) async {
    if (project?.hasProjectLabel == false) throw StateError('此练习范围不可修改。');
    name = name.trim();
    if (name.isEmpty || currentBpm <= 0 || targetBpm <= 0) {
      throw ArgumentError('请填写项目名称和有效的速度。');
    }
    await root.create(recursive: true);
    final directory = project == null
        ? await root.createTemp('project-')
        : _projectDirectory(project.id);
    final savedState = state ?? project?.state ?? const PracticeEntryState();
    await _write(directory, {
      'name': name,
      'currentBpm': currentBpm,
      'targetBpm': targetBpm,
      ...savedState.toJson(),
    }, name: 'project.json');
    return PracticeProject(
      directory.uri.pathSegments.reversed.skip(1).first,
      name,
      currentBpm,
      targetBpm,
      savedState,
    );
  }

  Future<void> record(PracticeProject project, PracticeSession session) async {
    final directory = _projectDirectory(project.id);
    await directory.create(recursive: true);
    await _write(directory, session.toJson(), prefix: 'session-');
  }

  Future<List<PracticeItem>> items(PracticeProject project) async {
    if (project.isQuickStart) return [quickStartItem];
    final items = <PracticeItem>[];
    await for (final entity in _files(_projectDirectory(project.id), 'item-')) {
      final data = await _read(entity);
      items.add(
        PracticeItem(
          entity.uri.pathSegments.last,
          data['name'] as String,
          PracticeEntryState.fromJson(data),
        ),
      );
    }
    return items..sort((a, b) => _compare(a.state, a.name, b.state, b.name));
  }

  Future<Map<PracticeProject, List<PracticeItem>>> tree() async => {
    for (final project in await projects()) project: await items(project),
  };

  Future<PracticeItem> saveItem(
    PracticeProject project,
    String name, {
    PracticeItem? item,
    PracticeEntryState? state,
  }) async {
    if (project.isQuickStart) throw StateError('快速开始不可修改或添加条目。');
    name = name.trim();
    if (name.isEmpty) throw ArgumentError('请输入练习条目名称。');
    final savedState = state ?? item?.state ?? const PracticeEntryState();
    if (project.id == standalonePractice.id) {
      await _projectDirectory(project.id).create(recursive: true);
    }
    final id = await _write(
      _projectDirectory(project.id),
      {'name': name, ...savedState.toJson()},
      name: item?.id,
      prefix: 'item-',
    );
    return PracticeItem(id, name, savedState);
  }

  int _compare(
    PracticeEntryState a,
    String aName,
    PracticeEntryState b,
    String bName,
  ) => a.pinned == b.pinned
      ? aName.compareTo(bName)
      : a.pinned
      ? -1
      : 1;

  Future<void> moveItems(
    List<({PracticeProject project, PracticeItem item})> entries,
    PracticeProject destination,
  ) async {
    if (!destination.state.active || destination.isQuickStart) {
      throw StateError('请选择可用的目标项目。');
    }
    final directory = _projectDirectory(destination.id);
    final moves = <(FileSystemEntity, String)>[];
    final destinations = <String>{};
    for (final (:project, :item) in entries) {
      if (project.id == destination.id) continue;
      if (!project.state.active || project.isQuickStart || !item.state.active) {
        throw StateError('此条目不能移动。');
      }
      final source = _projectDirectory(project.id);
      final metadata = File('${source.path}/${item.id}');
      final state = PracticeEntryState.fromJson(await _read(metadata));
      if (!state.active) throw StateError('此条目不能移动。');
      moves.add((metadata, '${directory.path}/${item.id}'));
      final agenda = _agendaDirectory(project, item);
      if (await agenda.exists()) {
        moves.add((agenda, _agendaDirectory(destination, item).path));
      }
      await for (final record in _files(source, 'session-')) {
        if ((await _read(record))['itemId'] == item.id) {
          moves.add((
            record,
            '${directory.path}/${record.uri.pathSegments.last}',
          ));
        }
      }
    }
    for (final (_, path) in moves) {
      if (!destinations.add(path) ||
          await FileSystemEntity.type(path) != FileSystemEntityType.notFound) {
        throw StateError('目标位置已有同名练习数据。');
      }
    }
    if (moves.isEmpty) return;
    await directory.create(recursive: true);
    final completed = <(FileSystemEntity, String)>[];
    try {
      for (final (entity, path) in moves) {
        completed.add((await entity.rename(path), entity.path));
      }
    } catch (_) {
      for (final (entity, path) in completed.reversed) {
        await entity.rename(path);
      }
      rethrow;
    }
  }

  Future<void> purge(PracticeProject project, PracticeItem? item) async {
    if (project.isQuickStart || (!project.hasProjectLabel && item == null)) {
      throw StateError('此练习范围不可删除。');
    }
    final directory = _projectDirectory(project.id);
    final metadata = File('${directory.path}/${item?.id ?? 'project.json'}');
    final state = PracticeEntryState.fromJson(await _read(metadata));
    if (!state.deleted) throw StateError('只能彻底删除回收站中的项目或条目。');
    await _pruneGeneratedPlans(project, item);
    if (item == null) {
      await directory.delete(recursive: true);
      return;
    }
    await for (final file in _files(directory, 'session-')) {
      if ((await _read(file))['itemId'] == item.id) await file.delete();
    }
    final agenda = _agendaDirectory(project, item);
    if (await agenda.exists()) await agenda.delete(recursive: true);
    await metadata.delete();
  }

  Directory _agendaDirectory(PracticeProject project, PracticeItem? item) =>
      Directory(
        '${_projectDirectory(project.id).path}/agenda-${item?.id ?? 'project'}',
      );

  Future<PracticeAgenda> agenda(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    if (project.isQuickStart) return PracticeAgenda([], {}, enabled: false);
    final directory = _agendaDirectory(project, item);
    final plans = <PracticePlan>[];
    final checkIns = <String>{};
    final skips = <String>{};
    final revisions =
        <(PracticePeriod, DateTime), List<PracticePlanRevision>>{};
    await for (final file in _files(directory, 'plan-')) {
      final data = await _read(file);
      final plan = PracticePlan.fromJson(data);
      plans.add(plan);
      if (data['versions'] case final List<dynamic> versions) {
        revisions[(plan.period, plan.start)] = [
          for (final version in versions)
            PracticePlanRevision.fromJson(version as Map<String, dynamic>),
        ];
      }
    }
    await for (final file in _files(directory, 'check-in-')) {
      checkIns.add((await _read(file))['date'] as String);
    }
    await for (final file in _files(directory, 'skip-')) {
      final data = await _read(file);
      if (data['skipped'] == true) skips.add(data['date'] as String);
    }
    final settings = File('${directory.path}/settings.json');
    return PracticeAgenda(
      plans,
      checkIns,
      revisions: revisions,
      skips: skips,
      enabled:
          !await settings.exists() ||
          (await _read(settings))['enabled'] != false,
    );
  }

  Future<void> setPlanEnabled(
    PracticeProject project,
    PracticeItem? item,
    bool enabled,
  ) async {
    if (project.isQuickStart) throw StateError('快速开始不使用练习计划。');
    final directory = _agendaDirectory(project, item);
    await directory.create(recursive: true);
    await _write(directory, {'enabled': enabled}, name: 'settings.json');
  }

  Future<void> savePlan(
    PracticeProject project,
    PracticeItem? item,
    PracticePlan plan,
  ) async {
    if (project.isQuickStart) throw StateError('快速开始不使用练习计划。');
    if (plan.dailyMinutes < 1 ||
        plan.dailyMinutes > 1440 ||
        plan.bpm < 40 ||
        plan.bpm > 220 ||
        (plan.method == PracticeMethod.ramp &&
            (plan.targetBpm <= plan.bpm || plan.targetBpm > 220)) ||
        plan.accuracyGoal < 1 ||
        plan.accuracyGoal > 100) {
      throw ArgumentError('练习计划参数超出范围。');
    }
    final directory = _agendaDirectory(project, item);
    await directory.create(recursive: true);
    final name = 'plan-${plan.period.name}-${practiceDateKey(plan.start)}.json';
    final file = File('${directory.path}/$name');
    final existing = await file.exists() ? await _read(file) : null;
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    final previous = switch (existing?['versions']) {
      final List<dynamic> versions => [
        for (final version in versions)
          PracticePlanRevision.fromJson(version as Map<String, dynamic>),
      ],
      _ when existing != null => [
        PracticePlanRevision(plan.start, PracticePlan.fromJson(existing)),
      ],
      _ => <PracticePlanRevision>[],
    };
    final effective = previous.isEmpty || day.isBefore(plan.start)
        ? plan.start
        : day;
    final versions = [...previous, PracticePlanRevision(effective, plan)];
    await _write(directory, {
      ...plan.toJson(),
      'versions': [for (final version in versions) version.toJson()],
    }, name: name);
  }

  Future<void> setPlanSkipped(
    PracticeProject project,
    PracticeItem? item,
    DateTime date,
    bool skipped,
  ) async {
    final schedule = await agenda(project, item);
    final key = practiceDateKey(date);
    if (!schedule.enabled ||
        schedule.planFor(date) == null ||
        schedule.checkIns.contains(key)) {
      throw StateError('此日期没有可跳过的练习计划。');
    }
    final directory = _agendaDirectory(project, item);
    await _write(directory, {
      'date': key,
      'skipped': skipped,
    }, name: 'skip-$key.json');
  }

  Future<void> checkIn(
    PracticeProject project,
    PracticeItem? item,
    DateTime date,
  ) async {
    final key = practiceDateKey(date);
    final plan = (await agenda(project, item)).planFor(date);
    if (plan == null ||
        !PracticeDayReport.forDay(
          await sessions(project),
          date,
          plan,
          itemId: item?.id,
        ).canCheckIn) {
      throw StateError('练习时长和准时率均达到计划后可以打卡。');
    }
    await _write(_agendaDirectory(project, item), {
      'date': key,
    }, name: 'check-in-$key.json');
  }

  Future<List<PracticeScheduleEntry>> schedule(DateTime date) async {
    final result = <PracticeScheduleEntry>[];
    final tree = await this.tree();
    final sessionCache = <String, List<PracticeSession>>{};
    for (final MapEntry(key: project, value: items) in tree.entries) {
      if (!project.state.active) continue;
      List<PracticeSession>? records;
      for (final item in [if (project.hasProjectLabel) null, ...items]) {
        if (item != null && !item.state.active) continue;
        final scopeAgenda = await agenda(project, item);
        if (!scopeAgenda.enabled) continue;
        final plan = scopeAgenda.planFor(date);
        if (plan == null) continue;
        records ??= await sessions(project);
        sessionCache[project.id] = records;
        result.add(
          PracticeScheduleEntry(
            project,
            item,
            plan,
            PracticeDayReport.forDay(records, date, plan, itemId: item?.id),
            scopeAgenda.checkIns.contains(practiceDateKey(date)),
            skipped: scopeAgenda.skips.contains(practiceDateKey(date)),
          ),
        );
      }
    }
    for (final bundle in await generatedPlans()) {
      for (final task in bundle.tasks.where((task) => task.plan.covers(date))) {
        final scope = _generatedScope(tree, task);
        if (scope == null) continue;
        final (:project, :item) = scope;
        final records = sessionCache[project.id] ??= await sessions(project);
        final rounds = records
            .where(
              (round) =>
                  round.itemId == item?.id &&
                  round.planSnapshot?.taskId == task.id,
            )
            .toList();
        final report = PracticeDayReport(rounds, task.plan);
        final skipped = await File(
          '${_generatedDirectory.path}/skip-${task.id}.json',
        ).exists();
        result.add(
          PracticeScheduleEntry(
            project,
            item,
            task.plan,
            report,
            false,
            skipped: skipped,
            generatedTask: task,
          ),
        );
      }
    }
    return result;
  }

  Directory get _generatedDirectory =>
      Directory('${root.path}/generated-plans');

  Future<List<GeneratedPracticePlan>> generatedPlans() async {
    final result = <GeneratedPracticePlan>[];
    await for (final file in _files(_generatedDirectory, 'bundle-')) {
      result.add(GeneratedPracticePlan.fromJson(await _read(file)));
    }
    return result..sort(
      (a, b) => a.tasks.first.plan.start.compareTo(b.tasks.first.plan.start),
    );
  }

  Future<({List<GeneratedPracticePlan> bundles, Set<String> skipped})>
  generatedPracticeHistory() async {
    final skipped = <String>{};
    await for (final file in _files(_generatedDirectory, 'skip-')) {
      final name = file.uri.pathSegments.last;
      skipped.add(name.substring(5, name.length - 5));
    }
    return (bundles: await generatedPlans(), skipped: skipped);
  }

  Future<void> saveGeneratedPlan(GeneratedPracticePlan bundle) =>
      _withGeneratedPlanLock(bundle.id, () => _saveGeneratedPlan(bundle));

  Future<void> _withGeneratedPlanLock(
    String id,
    Future<void> Function() write,
  ) {
    final key = '${_generatedDirectory.absolute.path}/$id';
    final previous = _generatedSaves[key];
    final operation = () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          // A failed confirmation can be retried without discarding the draft.
        }
      }
      await write();
    }();
    _generatedSaves[key] = operation;
    return operation.whenComplete(() {
      if (identical(_generatedSaves[key], operation)) {
        _generatedSaves.remove(key);
      }
    });
  }

  Future<void> updateGeneratedTask(
    PlannedPracticeTask original, {
    required int minutes,
    required int bpm,
  }) async {
    final id = original.id.split('-').first;
    if (!RegExp(r'^[a-f0-9]{24}$').hasMatch(id)) {
      throw StateError('无效的练习任务。');
    }
    await _withGeneratedPlanLock(id, () async {
      final name = 'bundle-$id.json';
      final file = File('${_generatedDirectory.path}/$name');
      final bundle = GeneratedPracticePlan.fromJson(await _read(file));
      final task = bundle.tasks
          .where((task) => task.id == original.id)
          .firstOrNull;
      if (task == null ||
          jsonEncode(task.toJson()) != jsonEncode(original.toJson())) {
        throw StateError('任务已变更，请重新打开日程。');
      }
      final scope = _generatedScope(await tree(), task);
      if (scope == null) throw StateError('找不到练习条目。');
      final records = await sessions(scope.project);
      if (records.any(
        (record) =>
            record.itemId == scope.item?.id &&
            record.planSnapshot?.taskId == task.id,
      )) {
        throw StateError('已开始任务保留原计划。');
      }
      if (task.plan.dailyMinutes == minutes && task.plan.bpm == bpm) return;
      final revised = bundle.edit([
        for (final candidate in bundle.tasks)
          candidate.id == task.id
              ? task.edit(minutes: minutes, bpm: bpm)
              : candidate,
      ], previousTask: task);
      revised.validate();
      await _write(_generatedDirectory, revised.toJson(), name: name);
    });
  }

  Future<void> _saveGeneratedPlan(GeneratedPracticePlan bundle) async {
    bundle.validate();
    final directory = await _generatedDirectory.create(recursive: true);
    final name = 'bundle-${bundle.id}.json';
    final file = File('${directory.path}/$name');
    if (await file.exists()) {
      final stored = await _read(file);
      if (jsonEncode(stored) == jsonEncode(bundle.toJson())) return;
      throw StateError('该草案已确认，请生成新的草案。');
    }
    final tree = await this.tree();
    if (bundle.tasks.any((task) => _generatedScope(tree, task) == null)) {
      throw StateError('草案中有无法安排的练习条目。');
    }
    await _write(directory, bundle.toJson(), name: name);
  }

  Future<void> _pruneGeneratedPlans(
    PracticeProject project,
    PracticeItem? item,
  ) async {
    if (!await _generatedDirectory.exists()) return;
    final itemIds = item == null
        ? (await items(project)).map((child) => child.id).toSet()
        : {item.id};
    bool removed(String projectId, String? itemId) => itemId == null
        ? item == null && projectId == project.id
        : itemIds.contains(itemId);
    for (final bundle in await generatedPlans()) {
      final remaining = bundle.tasks
          .where((task) => !removed(task.projectId, task.itemId))
          .toList();
      final proposed = bundle.proposed
          .where((task) => !removed(task.projectId, task.itemId))
          .toList();
      if (remaining.length == bundle.tasks.length &&
          proposed.length == bundle.proposed.length) {
        continue;
      }
      final name = 'bundle-${bundle.id}.json';
      if (remaining.isEmpty) {
        await File('${_generatedDirectory.path}/$name').delete();
      } else {
        final updated = GeneratedPracticePlan(
          id: bundle.id,
          dailyMinutes: bundle.dailyMinutes,
          tasks: remaining,
          aiArranged: bundle.aiArranged,
          proposed: proposed,
          revisions: bundle.revisions
              .where((task) => !removed(task.projectId, task.itemId))
              .toList(),
        );
        await _write(_generatedDirectory, updated.toJson(), name: name);
      }
      for (final task in bundle.tasks.where(
        (task) => removed(task.projectId, task.itemId),
      )) {
        final skip = File('${_generatedDirectory.path}/skip-${task.id}.json');
        if (await skip.exists()) await skip.delete();
      }
    }
  }

  Future<void> setGeneratedTaskSkipped(
    PlannedPracticeTask task,
    bool skipped,
  ) async {
    final plans = await generatedPlans();
    if (!plans.any(
      (plan) => plan.tasks.any((candidate) => candidate.id == task.id),
    )) {
      throw StateError('找不到此练习任务。');
    }
    final name = 'skip-${task.id}.json';
    final file = File('${_generatedDirectory.path}/$name');
    if (skipped) {
      await _write(_generatedDirectory, {'skipped': true}, name: name);
    } else if (await file.exists()) {
      await file.delete();
    }
  }

  ({PracticeProject project, PracticeItem? item})? _generatedScope(
    Map<PracticeProject, List<PracticeItem>> tree,
    PlannedPracticeTask task,
  ) {
    for (final MapEntry(key: project, value: items) in tree.entries) {
      if (!project.state.active || project.isQuickStart) continue;
      if (task.itemId == null) {
        if (project.id == task.projectId && project.hasProjectLabel) {
          return (project: project, item: null);
        }
        continue;
      }
      for (final item in items) {
        if (item.id == task.itemId && item.state.active) {
          return (project: project, item: item);
        }
      }
    }
    return null;
  }

  Future<List<PracticeStatusEntry>> itemStatuses(DateTime date) async => [
    for (final MapEntry(key: project, value: items) in (await tree()).entries)
      if (!project.state.deleted)
        for (final item in items)
          if (!item.state.deleted)
            (
              project: project,
              item: item,
              status: project.state.archived || item.state.archived
                  ? PracticeItemStatus.archived
                  : (await agenda(project, item)).statusOn(date),
            ),
  ];

  Future<List<PracticeSession>> sessions(PracticeProject project) async {
    final sessions = <PracticeSession>[];
    await for (final entity in _files(
      _projectDirectory(project.id),
      'session-',
    )) {
      sessions.add(
        PracticeSession.fromJson(
          await _read(entity),
          id: entity.uri.pathSegments.last,
        ),
      );
    }
    return sessions..sort((a, b) => a.endedAt.compareTo(b.endedAt));
  }

  Stream<File> _files(Directory directory, String prefix) async* {
    if (!await directory.exists()) return;
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.startsWith(prefix) && name.endsWith('.json')) yield entity;
    }
  }

  Future<Map<String, dynamic>> _read(File file) async =>
      jsonDecode(await file.readAsString()) as Map<String, dynamic>;

  Future<String> _write(
    Directory directory,
    Map<String, dynamic> data, {
    String? name,
    String prefix = 'session-',
  }) async {
    final staging = await directory.createTemp('.pending-');
    try {
      final suffix = staging.uri.pathSegments.reversed.skip(1).first;
      final pending = await File(
        '${staging.path}/data.json',
      ).writeAsString(jsonEncode(data), flush: true);
      final filename = name ?? '$prefix$suffix.json';
      await pending.rename('${directory.path}/$filename');
      return filename;
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
