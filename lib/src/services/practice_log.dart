import 'dart:convert';
import 'dart:io';

import '../models/metronome_settings.dart';
import '../models/subdivision.dart';
import 'rhythm_analyzer.dart';

class PracticeProject {
  const PracticeProject(this.id, this.name, this.currentBpm, this.targetBpm);

  final String id, name;
  final int currentBpm, targetBpm;
}

class PracticeSession {
  const PracticeSession({
    required this.endedAt,
    required this.durationMs,
    required this.settings,
    required this.currentBpm,
    required this.targetBpm,
    required this.timing,
  });

  final DateTime endedAt;
  final double durationMs;
  final MetronomeSettings settings;
  final int currentBpm, targetBpm;
  final TimingStatistics? timing;

  int get bars =>
      (durationMs / (settings.beatDurationMs * settings.beatsPerBar)).floor();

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
    if (timing case final result?)
      'timing': {
        'total': result.total,
        'onTime': result.onTime,
        'early': result.early,
        'late': result.late,
        'bestCombo': result.bestCombo,
      },
  };

  factory PracticeSession.fromJson(Map<String, dynamic> data) {
    final timing = data['timing'] as Map<String, dynamic>?;
    return PracticeSession(
      endedAt: DateTime.parse(data['endedAt'] as String),
      durationMs: (data['durationMs'] as num).toDouble(),
      settings: MetronomeSettings(
        bpm: (data['bpm'] as num).toDouble(),
        subdivision: Subdivision.values.byName(data['subdivision'] as String),
        toleranceMs: (data['toleranceMs'] as num).toDouble(),
        calibrationMs: (data['calibrationMs'] as num).toDouble(),
        beatsPerBar: data['beatsPerBar'] as int,
        beatUnit: data['beatUnit'] as int,
      ),
      currentBpm: data['currentBpm'] as int,
      targetBpm: data['targetBpm'] as int,
      timing: timing == null
          ? null
          : TimingStatistics(
              total: timing['total'] as int,
              onTime: timing['onTime'] as int,
              early: timing['early'] as int,
              late: timing['late'] as int,
              bestCombo: timing['bestCombo'] as int,
            ),
    );
  }
}

class PracticeLog {
  PracticeLog(this.root);

  final Directory root;

  Directory _projectDirectory(String id) => Directory('${root.path}/$id');

  Future<List<PracticeProject>> projects() async {
    if (!await root.exists()) return [];
    final projects = <PracticeProject>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.uri.pathSegments.reversed.skip(1).first;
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
        ),
      );
    }
    return projects..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<PracticeProject> saveProject({
    PracticeProject? project,
    required String name,
    required int currentBpm,
    required int targetBpm,
  }) async {
    name = name.trim();
    if (name.isEmpty || currentBpm <= 0 || targetBpm <= 0) {
      throw ArgumentError('请填写项目名称和有效的速度。');
    }
    await root.create(recursive: true);
    final directory = project == null
        ? await root.createTemp('project-')
        : _projectDirectory(project.id);
    await _write(directory, {
      'name': name,
      'currentBpm': currentBpm,
      'targetBpm': targetBpm,
    }, name: 'project.json');
    return PracticeProject(
      directory.uri.pathSegments.reversed.skip(1).first,
      name,
      currentBpm,
      targetBpm,
    );
  }

  Future<void> record(PracticeProject project, PracticeSession session) =>
      _write(_projectDirectory(project.id), session.toJson());

  Future<List<PracticeSession>> sessions(PracticeProject project) async {
    final sessions = <PracticeSession>[];
    await for (final entity in _projectDirectory(
      project.id,
    ).list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith('session-') || !name.endsWith('.json')) continue;
      sessions.add(PracticeSession.fromJson(await _read(entity)));
    }
    return sessions..sort((a, b) => a.endedAt.compareTo(b.endedAt));
  }

  Future<Map<String, dynamic>> _read(File file) async =>
      jsonDecode(await file.readAsString()) as Map<String, dynamic>;

  Future<void> _write(
    Directory directory,
    Map<String, dynamic> data, {
    String? name,
  }) async {
    final staging = await directory.createTemp('.pending-');
    try {
      final suffix = staging.uri.pathSegments.reversed.skip(1).first;
      final pending = await File(
        '${staging.path}/data.json',
      ).writeAsString(jsonEncode(data), flush: true);
      await pending.rename(
        '${directory.path}/${name ?? 'session-$suffix.json'}',
      );
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
