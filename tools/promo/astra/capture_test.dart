// Reproducible promotional captures of production widgets with synthetic data.
// Run: flutter test --no-pub tools/promo/astra/capture_test.dart
// No physical audio device or user profile is read or written.
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:beatpeck/src/models/generated_practice_plan.dart';
import 'package:beatpeck/src/models/metronome_settings.dart';
import 'package:beatpeck/src/models/onset_event.dart';
import 'package:beatpeck/src/models/practice_plan.dart';
import 'package:beatpeck/src/models/rhythm_draft.dart';
import 'package:beatpeck/src/models/subdivision.dart';
import 'package:beatpeck/src/services/audio_backend.dart';
import 'package:beatpeck/src/services/audio_controller.dart';
import 'package:beatpeck/src/services/practice_log.dart';
import 'package:beatpeck/src/services/rhythm_analyzer.dart';
import 'package:beatpeck/src/ui/home_page.dart';
import 'package:beatpeck/src/ui/practice_tree.dart';
import 'package:beatpeck/src/ui/rhythm_editor.dart';
import 'package:beatpeck/src/ui/rhythm_theme.dart';

import '../../../test/support/fake_cloud.dart';
import '../../../test/take_session_test.dart' show FakeDuplex;

const _project = PracticeProject('demo-project', '右手节奏训练', 100, 120);
const _eighths = PracticeItem('demo-eighths', '八分音符稳拍');
const _syncopation = PracticeItem('demo-syncopation', '切分节奏');
const _triplets = PracticeItem('demo-triplets', '三连音转换');

class _DemoLog extends PracticeLog {
  _DemoLog(super.root) : super(cloudLibrary: fakeCloud()) {
    final api = cloudLibrary.client as FakeCloudApi;
    api.snapshot['projects'] = [
      {'id': _project.id, 'name': _project.name, 'currentBpm': 100, 'targetBpm': 120},
    ];
    api.snapshot['items'] = [
      for (final item in [_eighths, _syncopation, _triplets])
        {'id': item.id, 'projectId': _project.id, 'name': item.name},
    ];
    for (final item in [_eighths, _syncopation, _triplets]) {
      final plan = PracticePlan(
        period: PracticePeriod.week,
        date: DateTime.now(),
        dailyMinutes: 10,
        bpm: item == _triplets ? 80 : 100,
        method: item == _syncopation ? PracticeMethod.silent : PracticeMethod.steady,
        accuracyGoal: 90,
      );
      (api.snapshot['documents'] as Map<String, dynamic>)['${item.id}/plan-test.json'] = plan.toJson();
    }
  }
  @override
  Future<List<PracticeProject>> projects() async => [
    quickStartProject,
    _project,
  ];
  @override
  Future<List<PracticeItem>> items(PracticeProject project) async =>
      project.isQuickStart
      ? [quickStartItem]
      : [_eighths, _syncopation, _triplets];
  @override
  Future<List<GeneratedPracticePlan>> generatedPlans() async => [];
  @override
  Future<({List<GeneratedPracticePlan> bundles, Set<String> skipped})>
  generatedPracticeHistory() async =>
      (bundles: <GeneratedPracticePlan>[], skipped: <String>{});
  @override
  Future<PracticeAgenda> agenda(
    PracticeProject project,
    PracticeItem? item,
  ) async => PracticeAgenda([
    if (!project.isQuickStart && item != null)
      PracticePlan(
        period: PracticePeriod.week,
        date: DateTime.now(),
        dailyMinutes: 10,
        bpm: item == _triplets ? 80 : 100,
        method: item == _syncopation
            ? PracticeMethod.silent
            : PracticeMethod.steady,
        accuracyGoal: 90,
      ),
  ], {});
  @override
  Future<List<PracticeSession>> sessions(PracticeProject project) async {
    if (project.isQuickStart) return [];
    final now = DateTime.now();
    return [
      for (var day = 6; day >= 0; day--)
        for (final item in [_eighths, _syncopation, _triplets])
          PracticeSession(
            endedAt: DateTime(now.year, now.month, now.day - day, 10).toUtc(),
            durationMs: (8 + day % 3) * 60000.0,
            settings: MetronomeSettings(
              bpm: item == _triplets ? 80 : 100,
              subdivision: Subdivision.eighth,
              toleranceMs: 20,
              calibrationMs: 0,
              beatsPerBar: 4,
              beatUnit: 4,
            ),
            currentBpm: 100,
            targetBpm: 120,
            timing: TimingStatistics(
              total: 100,
              onTime: 94 - day * 2,
              early: 3 + day,
              late: 3 + day,
              bestCombo: 20 + (6 - day) * 3,
            ),
            itemId: item.id,
          ),
    ];
  }
}

class _DemoController extends AudioController {
  _DemoController(FakeDuplex backend, Directory root)
    : _demoLog = _DemoLog(Directory('${root.path}/practice')),
      super(
        cloudLibrary: fakeCloud(),
        cloudScore: fakeScore(),
        backend: backend,
        storageRoot: root,
      );
  @override
  Future<void> pickAudioFile(
    Future<MetronomeSettings?> Function(MetronomeSettings) configure,
  ) async {
    // Stop at the production tempo dialog. All file data below is synthetic.
    await configure(metronome.value);
  }

  final _DemoLog _demoLog;
  @override
  PracticeLog get practiceLog => _demoLog;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('export production UI with clearly synthetic demo fixtures', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    late Directory temporary;
    late FakeDuplex backend;
    late _DemoController controller;
    await tester.runAsync(() async {
      final fonts =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final font in fonts) {
        final loader = FontLoader(font['family'] as String);
        for (final asset in font['fonts'] as List) {
          loader.addFont(
            rootBundle.load(Uri.decodeFull(asset['asset'] as String)),
          );
        }
        await loader.load();
      }
      temporary = await Directory.systemTemp.createTemp(
        'rhythm-promo-capture-',
      );
      backend = FakeDuplex()
        ..deviceNames = ['演示输入（合成数据）']
        ..fileSupported = true;
      controller = _DemoController(backend, temporary)
        ..setHistoryEnabled(false)
        ..updateMetronome(bpm: 100, subdivision: Subdivision.quarter);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: ShadApp(
          theme: rhythmComponentTheme,
          materialThemeBuilder: rhythmMaterialTheme,
          home: HomePage(controller: controller),
        ),
      ),
    );
    Future<void> settle() async {
      // Some production widgets animate continuously. Capture after bounded
      // layout/data frames instead of waiting for an idle that never occurs.
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> capture(String name) async {
      await settle();
      expect(tester.takeException(), isNull);
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/astra/ui/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await capture('01_workspace');
    await tester.tap(find.text('导入音频'));
    await capture('09_import');
    await tester.tap(find.text('取消').last);
    await settle();
    await tester.tap(find.byKey(const ValueKey('metronome-settings')));
    await capture('10_metronome');
    await tester.tap(find.text('完成').last);
    await settle();
    await tester.tap(find.byTooltip('设置'));
    await settle();
    await tester.tap(find.byKey(const ValueKey('timing-settings')));
    await capture('11_timing');
    Navigator.of(tester.element(find.text('时序设置'))).pop();
    await settle();
    if (find.text('系统设置').evaluate().isNotEmpty) {
      Navigator.of(tester.element(find.text('系统设置').first)).pop();
      await settle();
    }
    await tester.tap(find.byTooltip('练习'));
    await settle();
    await capture('02_practice_library');
    await tester.tap(find.byTooltip('今日练习'));
    await settle();
    await capture('03_daily_plan');
    await tester.tap(find.byTooltip('统计分析'));
    await settle();
    await capture('04_statistics');
    await tester.tap(find.text('近 7 天'));
    await settle();
    await capture('12_week');
    await tester.tap(find.widgetWithText(Tab, '精度'));
    await settle();
    await capture('13_precision');
    await tester.tap(find.byTooltip('快速开始').first);
    await settle();
    await tester.tap(find.byTooltip('波形').first);
    await settle();
    Future<void> loadSample(String name) async {
      await tester.runAsync(() async {
        final path = 'docs/promo/assets/audio/$name.wav';
        const settings = MetronomeSettings(
          bpm: 100,
          subdivision: Subdivision.quarter,
          toleranceMs: 20,
          calibrationMs: 0,
          beatsPerBar: 4,
          beatUnit: 4,
        );
        controller.updateMetronome(
          bpm: 100,
          subdivision: Subdivision.quarter,
          toleranceMs: 20,
          calibrationMs: 0,
          beatsPerBar: 4,
          beatUnit: 4,
        );
        await controller.importAudio(path, settings: settings);
        final raw = await File(path).readAsBytes();
        final data = ByteData.sublistView(raw);
        final samples = List<double>.generate(
          (raw.length - 44) ~/ 2,
          (i) => data.getInt16(44 + i * 2, Endian.little) / 32768,
        );
        final manifest = jsonDecode(
          await File(
            'docs/promo/assets/audio/demo-manifest.json',
          ).readAsString(),
        );
        final item = (manifest['files'] as List).firstWhere(
          (f) => f['name'] == '$name.wav',
        );
        backend.audioChunk.value = AudioChunk(
          samples,
          1,
          48000,
          16000 - 1000 / 48000,
        );
        for (final attack in item['attacks'] as List) {
          backend.events.add(
            DetectedOnset(timestampMs: (attack['onset_ms'] as num).toDouble()),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
        backend.completion.add(null);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
    }

    await loadSample('demo_before');
    await capture('05_waveform_review');
    expect(controller.statistics.value.total, 24);
    expect(controller.statistics.value.onTime, 12);
    await loadSample('demo_after');
    await capture('08_waveform_steady');
    expect(controller.statistics.value.onTime, 24);
    await tester.tap(find.byTooltip('练习'));
    await settle();
    final tree = find.byType(PracticeTree);
    await tester.tap(find.descendant(of: tree, matching: find.text('右手节奏训练')));
    await settle();
    final entry = find.descendant(of: tree, matching: find.text('八分音符稳拍'));
    if (entry.evaluate().isNotEmpty) {
      await tester.tap(entry);
      await settle();
    }
    await capture('06_entry_detail');
    final context = tester.element(find.byType(HomePage));
    final draft = RhythmDraft(
      title: '切分节奏 · 演示谱例',
      bars: [
        RhythmDraftBar(
          voices: [
            [
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.eighth,
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.rest,
                value: RhythmNoteValue.eighth,
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.quarter,
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.eighth,
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.eighth,
              ),
              const RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.quarter,
              ),
            ],
          ],
        ),
        RhythmDraftBar(
          voices: [
            [
              for (var i = 0; i < 8; i++)
                const RhythmDraftEvent(
                  kind: RhythmEventKind.attack,
                  value: RhythmNoteValue.eighth,
                ),
            ],
          ],
        ),
      ],
    );
    showRhythmEditor(context, initial: draft);
    await settle();
    await capture('07_rhythm_editor');
    await tester.tap(find.text('取消').last);
    await settle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await controller.shutdown();
      controller.dispose();
      await backend.dispose();
      // This directory was created above with a task-specific random suffix.
      await temporary.delete(recursive: true);
    });
  });
}
