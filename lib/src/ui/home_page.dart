import 'dart:async';
import 'dart:io' show Directory;
import 'dart:math' as math;
import 'dart:ui' show FontFeature, AppExitResponse;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:multi_split_view/multi_split_view.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';
import '../models/input_source.dart';
import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/subdivision.dart';
import '../services/account_client.dart';
import '../services/audio_backend.dart';
import '../services/cloud_practice.dart';
import '../services/cloud_score.dart';
import '../services/cloud_library.dart';
import 'cloud_practice_dialog.dart';
import '../services/audio_controller.dart';
import '../services/local_data.dart';
import '../services/calibration.dart';
import '../services/recording_history.dart';
import '../services/rhythm_analyzer.dart';
import '../services/score_renderer.dart';
import 'audio_status_bar.dart';
import 'app_update_dialog.dart';
import 'combo_celebration.dart';
import 'practice_page.dart';
import 'practice_sidebar.dart';
import 'practice_tree.dart';
import '../services/practice_log.dart';
import 'rhythm_number_field.dart';
import 'rhythm_select.dart';
import 'rhythm_theme.dart';
import 'practice_score.dart';
import 'practice_history.dart';
import 'session_score.dart';
import 'session_waveform.dart';
import 'app_logo.dart';

enum _WorkspacePage {
  live('', Icons.bolt),
  practice('练习', Icons.music_note),
  calendar('日历', Icons.calendar_month_outlined),
  board('看板', Icons.view_kanban_outlined),
  statistics('统计分析', Icons.insights),
  history('历史', Icons.history);

  const _WorkspacePage(this.tooltip, this.icon);
  final String tooltip;
  final IconData icon;
}

typedef _RecordingScope = (String?, String?);

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.controller,
    this.storage,
    this.storageRoot,
    this.customWindowFrame = false,
    this.audioBackend,
    this.permissions = const {
      WorkspaceFeature.history,
      WorkspaceFeature.statistics,
      WorkspaceFeature.score,
    },
    this.onLogout,
    this.accountId,
    this.accountContact,
    this.cloud,
    this.cloudScore,
    this.cloudLibrary,
    this.offline = false,
  });
  final AudioController? controller;
  final LocalData? storage;
  final Directory? storageRoot;
  final bool customWindowFrame;
  final AudioBackend? audioBackend;
  final Set<WorkspaceFeature> permissions;
  final VoidCallback? onLogout;
  final String? accountId;
  final String? accountContact;
  final CloudPractice? cloud;
  final CloudScore? cloudScore;
  final CloudLibrary? cloudLibrary;
  final bool offline;
  @override
  State<HomePage> createState() => _HomePageState();
}

enum _PracticeDisplay { waveform, score }

class _HomePageState extends State<HomePage> {
  static const _simulatedInputWindow = MethodChannel(
    'beatpeck/simulated_input_window',
  );
  late final AudioController c;
  late final AppLifecycleListener lifecycle;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _historyEntries = ValueNotifier<Future<List<RecordingEntry>>?>(null);
  final _practiceKey = GlobalKey<PracticePageState>();
  final _page = ValueNotifier(_WorkspacePage.live);
  final _leftChanges = ValueNotifier(0);
  final _queueChanges = ValueNotifier(0);
  final _permissionChanges = ValueNotifier(0);
  bool _allows(WorkspaceFeature feature) =>
      widget.permissions.contains(feature);
  bool _canOpen(_WorkspacePage page) => widget.offline
      ? page == _WorkspacePage.live || page == _WorkspacePage.history
      : switch (page) {
          _WorkspacePage.statistics => _allows(WorkspaceFeature.statistics),
          _ => true,
        };
  late final _audioStatusBar = AudioStatusBar(
    controller: c,
    onCalibrate: _calibrate,
  );
  late final _livePanel = _buildLivePanel();
  Widget get _managementPanel => PracticePage(
    key: _practiceKey,
    controller: c,
    onStart: _beginPractice,
    onLibraryChanged: _refreshLeft,
    onSelection: _selectScope,
    onItemsMoved: _updateMovedQueue,
    onOpenSchedule: _showSchedule,
    allowHistory: _allows(WorkspaceFeature.history),
    allowStatistics: _allows(WorkspaceFeature.statistics),
    allowScore: _allows(WorkspaceFeature.score),
    cloudScore: c.cloudScore,
    onCloudStatistics: widget.cloud == null
        ? null
        : () => _showCloud(statistics: true),
    onOpenRecording: !_allows(WorkspaceFeature.history)
        ? null
        : (entry) {
            if (c.settingsLocked || !_allows(WorkspaceFeature.history)) return;
            _page.value = _WorkspacePage.live;
            _previewPracticeScore = false;
            unawaited(c.loadHistory(entry));
          },
    onOpenRecordingAt: !_allows(WorkspaceFeature.history)
        ? null
        : (entry, position) {
            if (c.settingsLocked || !_allows(WorkspaceFeature.history)) return;
            _page.value = _WorkspacePage.live;
            _previewPracticeScore = false;
            unawaited(c.loadHistoryAt(entry, position));
          },
    onHistory: _showPracticeHistory,
  );
  PracticeProject? _viewedProject;
  PracticeItem? _viewedItem;
  List<PracticeLaunch> _queue = const [];
  int _queueIndex = 0;
  bool _leftOpen = false;
  static const _dividerWidth = 10.0;
  static const _minSidebarWidth = 200.0;
  final _panes = MultiSplitViewController();
  double _leftWidth = 216;
  late final _centerArea = Area(
    id: 'center',
    builder: (context, area) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: RhythmGlass(
            child: Material(
              type: MaterialType.transparency,
              child: AnimatedBuilder(
                animation: Listenable.merge([_page, _permissionChanges]),
                builder: (context, _) => IndexedStack(
                  index: switch (_page.value) {
                    _WorkspacePage.live => 0,
                    _WorkspacePage.board => 2,
                    _WorkspacePage.history => 3,
                    _ => 1,
                  },
                  sizing: StackFit.expand,
                  children: [
                    _livePanel,
                    if (widget.offline)
                      const SizedBox.shrink()
                    else
                      _managementPanel,
                    if (_page.value == _WorkspacePage.board)
                      _buildBoardPanel()
                    else
                      const SizedBox.shrink(),
                    if (_page.value == _WorkspacePage.history)
                      _historyPanel()
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: Listenable.merge([c, c.isBusy, c.isCapturing]),
          builder: (context, _) => AudioStatusBar(
            key: const ValueKey('workspace-status-bar'),
            controller: c,
            onCalibrate: _calibrate,
          ),
        ),
      ],
    ),
  );
  Future<Map<PracticeProject, List<PracticeItem>>>? _practiceTree;
  PracticeLocation? _practiceLocation;
  PracticeProject? _statisticsProject;
  PracticeItem? _statisticsItem;
  PracticeItemStatus? _boardStatus;
  DateTime? _historyDate;
  bool _showPracticeRecords = false;
  PracticeProject _historyProject = quickStartProject;
  PracticeItem? _historyItem = quickStartItem;
  _RecordingScope? _historyScope;
  DateTime _practiceDate = DateUtils.dateOnly(DateTime.now());
  Future<List<PracticeStatusEntry>>? _practiceStatuses;
  bool _handlingExit = false;
  bool _resetting = false;
  bool _previewPracticeScore = false;
  final _previewScales = <(String, String?), double>{};
  Object? _zoomSession;
  double? _takeScoreScale;
  final _practiceDisplay = ValueNotifier(_PracticeDisplay.waveform);
  bool _openedScorePanel = false;
  final _quickScoreKey = GlobalKey<PracticeScoreState>();
  static const _scoreDropChannel = MethodChannel('beatpeck/score_drop');
  @override
  void initState() {
    super.initState();
    c =
        widget.controller ??
        AudioController(
          backend: widget.audioBackend,
          storage: widget.storage,
          storageRoot: widget.storageRoot,
          allows: (feature) => mounted && _allows(feature),
          cloud: widget.cloud,
          offline: widget.offline,
          cloudScore:
              widget.cloudScore ??
              (throw const AccountApiException(401, 'SESSION_INVALID')),
          cloudLibrary:
              widget.cloudLibrary ??
              (throw const AccountApiException(401, 'SESSION_INVALID')),
        );
    if (!widget.offline &&
        !c.settingsLocked &&
        !c.hasTake &&
        (widget.controller == null || c.practiceProject == null)) {
      _previewPracticeScore = true;
      c.selectPracticeProject(
        quickStartProject,
        item: quickStartItem,
        persist: false,
      );
    }
    c.confirmReplacement = _confirmReplacement;
    unawaited(
      checkForUpdatesOnStartup(context, canRestart: () => !c.deviceLocked),
    );
    c.historyRevision.addListener(_refreshHistory);
    c.isCapturing.addListener(_showTakeScore);
    _showTakeScore();
    if (defaultTargetPlatform == TargetPlatform.windows) {
      _scoreDropChannel.setMethodCallHandler(_onScoreDrop);
      _simulatedInputWindow.setMethodCallHandler((call) async {
        if (call.method == 'hit') c.simulateHit();
      });
      c.selectedDevice.addListener(_syncSimulatedInputWindow);
      _syncSimulatedInputWindow();
    }
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        if (_handlingExit) return AppExitResponse.cancel;
        _handlingExit = true;
        try {
          await c.prepareExit();
          if (!await c.protectTake()) return AppExitResponse.cancel;
          await c.shutdown();
          return AppExitResponse.exit;
        } finally {
          _handlingExit = false;
        }
      },
    );
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (setEquals(oldWidget.permissions, widget.permissions)) return;
    _permissionChanges.value++;
    if (!_canOpen(_page.value)) _page.value = _WorkspacePage.live;
    if (!_allows(WorkspaceFeature.score)) {
      _setPracticeDisplay(_PracticeDisplay.waveform);
    }
    if (!_allows(WorkspaceFeature.history)) {
      _showPracticeRecords = false;
    }
    if (_historyEntries.value != null) _historyEntries.value = c.listHistory();
    if (!widget.permissions.containsAll(oldWidget.permissions)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPanes();
  }

  @override
  void dispose() {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      c.selectedDevice.removeListener(_syncSimulatedInputWindow);
      _simulatedInputWindow.setMethodCallHandler(null);
      _scoreDropChannel.setMethodCallHandler(null);
      if (c.usesSimulatedInput) unawaited(_showSimulatedInputWindow(false));
    }
    lifecycle.dispose();
    c.historyRevision.removeListener(_refreshHistory);
    c.isCapturing.removeListener(_showTakeScore);
    _historyEntries.dispose();
    _page.dispose();
    _leftChanges.dispose();
    _queueChanges.dispose();
    _permissionChanges.dispose();
    _panes.dispose();
    _practiceDisplay.dispose();
    c.confirmReplacement = null;
    if (widget.controller == null) c.dispose();
    super.dispose();
  }

  void _showTakeScore() {
    if (!c.isCapturing.value) return;
    _previewPracticeScore = false;
  }

  Future<void> _onScoreDrop(MethodCall call) async {
    if (call.method != 'drop' ||
        !_allows(WorkspaceFeature.score) ||
        _page.value != _WorkspacePage.live ||
        c.settingsLocked) {
      return;
    }
    final arguments = call.arguments;
    if (arguments case [final String path, final num x, final num y]) {
      if (_practiceDisplay.value == _PracticeDisplay.waveform) return;
      final score = _quickScoreKey.currentState;
      final scoreContext = score?.context;
      final box = scoreContext?.findRenderObject();
      if (score == null ||
          scoreContext == null ||
          box is! RenderBox ||
          !box.hasSize) {
        return;
      }
      final ratio = MediaQuery.devicePixelRatioOf(scoreContext);
      final point = box.globalToLocal(Offset(x / ratio, y / ratio));
      if ((Offset.zero & box.size).contains(point)) {
        await score.importDroppedFile(path);
      }
    }
  }

  void _syncSimulatedInputWindow() =>
      unawaited(_showSimulatedInputWindow(c.usesSimulatedInput));

  Future<void> _showSimulatedInputWindow(bool show) async {
    try {
      await _simulatedInputWindow.invokeMethod<void>('show', show);
    } on MissingPluginException {
      if (show && mounted) {
        c.errorMessage.value = '无法打开模拟敲击窗口，请重新构建 Windows 程序。';
      }
    } on PlatformException catch (error) {
      if (show && mounted) {
        c.errorMessage.value = error.message ?? '无法打开模拟敲击窗口。';
      }
    }
  }

  Future<UnsavedChoice> _confirmReplacement() async =>
      await showRhythmDialog<UnsavedChoice>(
        context: context,
        builder: (context) => ShadDialog(
          title: const Text('保留当前未保存片段？'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context, UnsavedChoice.cancel),
              child: const Text('取消'),
            ),
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context, UnsavedChoice.discard),
              child: const Text('丢弃'),
            ),
            ShadButton(
              onPressed: () => Navigator.pop(context, UnsavedChoice.save),
              child: const Text('保存'),
            ),
          ],
        ),
      ) ??
      UnsavedChoice.cancel;

  Future<void> _resetTake() async {
    if (_resetting || c.settingsLocked) return;
    _resetting = true;
    try {
      final confirmed =
          !c.unsaved ||
          await showRhythmDialog<bool>(
                context: context,
                builder: (context) => ShadDialog(
                  title: const Text('丢弃当前未保存片段？'),
                  actions: [
                    ShadButton.ghost(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    ShadButton.destructive(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('确认'),
                    ),
                  ],
                ),
              ) ==
              true;
      if (confirmed && mounted && !c.settingsLocked) c.discard();
    } finally {
      _resetting = false;
    }
  }

  bool get _wide => MediaQuery.sizeOf(context).width >= 1050;

  static const _navigationWidth = 38.0;
  static const _navigationGap = 6.0;
  static const _headerHeight = 24.0;

  void _syncPanes() {
    final showLeft = _wide && _leftOpen;
    final width = MediaQuery.sizeOf(context).width;
    final limit =
        (width - 20 - _navigationWidth - _navigationGap - _dividerWidth - 480)
            .clamp(_minSidebarWidth, 420.0);
    _panes.areas = [
      if (showLeft)
        Area(
          id: 'left',
          size: _leftWidth.clamp(_minSidebarWidth, limit),
          min: _minSidebarWidth,
          max: limit,
          builder: (context, area) => RhythmGlass(
            key: const ValueKey('project-pane'),
            child: _practiceSidebar(),
          ),
        ),
      _centerArea,
    ];
  }

  void _rememberPaneWidths(int divider) {
    if (_leftOpen) _leftWidth = _panes.areas.first.size ?? _leftWidth;
  }

  Future<Map<PracticeProject, List<PracticeItem>>> get _library =>
      _practiceTree ??= c.practiceLog.tree();

  void _refreshLeft() {
    if (_practiceTree != null) _practiceTree = c.practiceLog.tree();
    if (_practiceStatuses != null) _loadStatuses();
    if (_page.value == _WorkspacePage.practice && _viewedProject == null) {
      _practiceKey.currentState?.showOverview(_library, _practiceLocation);
    }
    _leftChanges.value++;
  }

  void _loadStatuses() {
    _practiceStatuses = c.practiceLog.itemStatuses(
      DateUtils.dateOnly(DateTime.now()),
    );
  }

  void _selectScope(PracticeProject? project, PracticeItem? item) {
    _viewedProject = project;
    _viewedItem = item;
    _practiceLocation = null;
    _page.value = _WorkspacePage.practice;
    if (project == null) _showPracticeOverview();
    _leftChanges.value++;
  }

  void _showDetails(PracticeProject project, PracticeItem? item) {
    if (!_wide) _scaffoldKey.currentState?.closeDrawer();
    _practiceKey.currentState?.showScope(project, item);
  }

  void _showPracticeOverview([PracticeLocation? location]) {
    _viewedProject = null;
    _viewedItem = null;
    _practiceLocation = location;
    _practiceKey.currentState?.showOverview(_library, location);
    _page.value = _WorkspacePage.practice;
    _leftChanges.value++;
  }

  void _showSchedule(DateTime date) {
    if (!_wide) _scaffoldKey.currentState?.closeDrawer();
    _practiceDate = date;
    _practiceKey.currentState?.showSchedule(date);
    _page.value = _WorkspacePage.calendar;
    _leftChanges.value++;
  }

  void _showStatistics(PracticeProject? project, PracticeItem? item) {
    if (!_allows(WorkspaceFeature.statistics)) return;
    if (!_wide) _scaffoldKey.currentState?.closeDrawer();
    _statisticsProject = project;
    _statisticsItem = item;
    _practiceKey.currentState?.showScopeStatistics(project, item);
    _page.value = _WorkspacePage.statistics;
    _leftChanges.value++;
  }

  void _openPage(_WorkspacePage page) {
    if (!_canOpen(page)) return;
    if (!widget.offline && _wide && !_leftOpen) {
      setState(() => _leftOpen = true);
      _syncPanes();
    }
    if (page == _page.value) return;
    switch (page) {
      case _WorkspacePage.live:
        _page.value = page;
      case _WorkspacePage.practice:
        if (_viewedProject case final project?) {
          _showDetails(project, _viewedItem);
        } else {
          _showPracticeOverview(_practiceLocation);
        }
      case _WorkspacePage.calendar:
        _showSchedule(_practiceDate);
      case _WorkspacePage.board:
        _loadStatuses();
        _page.value = page;
        _leftChanges.value++;
      case _WorkspacePage.statistics:
        _showStatistics(_statisticsProject, _statisticsItem);
      case _WorkspacePage.history:
        _historyEntries.value = c.listHistory();
        _page.value = page;
    }
  }

  void _showToday() {
    final today = DateUtils.dateOnly(DateTime.now());
    if (_page.value == _WorkspacePage.calendar) {
      _showSchedule(today);
      return;
    }
    _practiceDate = today;
    _openPage(_WorkspacePage.calendar);
  }

  void _manage(
    PracticeTreeAction action,
    PracticeProject? project,
    PracticeItem? item,
  ) {
    if (!_wide) _scaffoldKey.currentState?.closeDrawer();
    _openPage(_WorkspacePage.practice);
    unawaited(_practiceKey.currentState?.manage(action, project, item));
  }

  void _toggleLeft() {
    if (!_wide) {
      final scaffold = _scaffoldKey.currentState;
      if (scaffold?.isDrawerOpen == true) {
        scaffold?.closeDrawer();
      } else {
        scaffold?.openDrawer();
      }
      return;
    }
    setState(() => _leftOpen = !_leftOpen);
    _syncPanes();
  }

  void _refreshHistory() {
    if (_historyEntries.value != null) _historyEntries.value = c.listHistory();
  }

  void _updateMovedQueue(
    List<PracticeItemDrag> entries,
    PracticeProject destination,
  ) {
    if (_queue.isEmpty) return;
    final moved = {
      for (final entry in entries) (entry.project.id, entry.item.id),
    };
    _queue = [
      for (final entry in _queue)
        if (moved.contains((entry.project.id, entry.item?.id)))
          (project: destination, item: entry.item, plan: entry.plan)
        else
          entry,
    ];
    _queueChanges.value++;
  }

  void _beginPractice(List<PracticeLaunch> entries) {
    if (entries.isEmpty || c.settingsLocked) return;
    _queue = entries;
    _queueIndex = 0;
    _prepareCurrentPractice();
  }

  void _prepareCurrentPractice() {
    _previewPracticeScore = true;
    _setPracticeDisplay(_PracticeDisplay.score);
    _page.value = _WorkspacePage.live;
    _queueChanges.value++;
    final entry = _queue[_queueIndex];
    try {
      final plan = entry.plan;
      if (plan == null) {
        c.selectPracticeProject(entry.project, item: entry.item);
      } else {
        c.applyPracticePlan(entry.project, entry.item, plan);
      }
    } catch (error) {
      c.errorMessage.value = '无法载入练习：$error';
    }
  }

  void _advanceQueue() {
    if (c.settingsLocked) return;
    if (_queueIndex + 1 == _queue.length) {
      _queue = const [];
      _queueChanges.value++;
      _showToday();
      return;
    }
    _queueIndex++;
    _prepareCurrentPractice();
  }

  Widget _practiceSidebar() => AnimatedBuilder(
    animation: Listenable.merge([_page, _leftChanges, c.isBusy, c.isCapturing]),
    builder: (context, _) {
      final page = _page.value;
      final content = switch (page) {
        _WorkspacePage.calendar => PracticeSidebarCalendar(
          key: const ValueKey('schedule-date-filter'),
          date: _practiceDate,
          onDate: c.settingsLocked ? null : _showSchedule,
        ),
        _WorkspacePage.board => PracticeSidebarStatuses(
          entries: _practiceStatuses!,
          selected: _boardStatus,
          onSelect: (status) {
            _boardStatus = status;
            _leftChanges.value++;
            if (!_wide) _scaffoldKey.currentState?.closeDrawer();
          },
        ),
        _WorkspacePage.history => _historyFilters(),
        _ => _projectFilters(page),
      };
      return Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (page == _WorkspacePage.history)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Text(
                  '历史筛选',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            Expanded(child: content),
          ],
        ),
      );
    },
  );

  void _showPracticeHistory(PracticeProject project, PracticeItem? item) {
    if (!_allows(WorkspaceFeature.history)) return;
    _showPracticeRecords = true;
    _historyProject = project;
    _historyItem = item;
    _openPage(_WorkspacePage.history);
    _leftChanges.value++;
  }

  void _filterHistory(DateTime? date) {
    _historyDate = date;
    _applyHistoryFilters();
  }

  void _filterHistoryScope(_RecordingScope? scope) {
    _historyScope = scope;
    _applyHistoryFilters();
  }

  void _applyHistoryFilters() {
    _leftChanges.value++;
    if (!_wide) _scaffoldKey.currentState?.closeDrawer();
  }

  Map<_RecordingScope, List<RecordingEntry>> _recordingGroups(
    List<RecordingEntry> entries,
  ) {
    final groups = <_RecordingScope, List<RecordingEntry>>{};
    for (final entry in entries) {
      // An item keeps its ID when moved to another project.
      final projectId = entry.practiceProjectId;
      final itemId =
          entry.practiceItemId ??
          (projectId == null || projectId == quickStartProject.id
              ? quickStartItem.id
              : null);
      final scope = itemId == null ? (projectId, null) : (null, itemId);
      (groups[scope] ??= []).add(entry);
    }
    return groups;
  }

  String _recordingGroupLabel(_RecordingScope scope, RecordingEntry entry) {
    if (scope.$2 == quickStartItem.id) return quickStartItem.name;
    final label = entry.practiceLabel;
    if (scope.$2 != null) return label ?? '练习条目';
    return label == null ? '项目练习' : '$label · 项目练习';
  }

  Widget _historyFilters() => _showPracticeRecords
      ? FutureBuilder(
          future: _library,
          builder: (context, snapshot) => PracticeSidebarCalendar(
            date: _historyDate ?? DateUtils.dateOnly(DateTime.now()),
            onDate: _filterHistory,
            trailing: [
              const Divider(),
              if (snapshot.hasError) const Text('无法读取练习条目'),
              for (final MapEntry(key: project, value: items)
                  in (snapshot.data ??
                          const <PracticeProject, List<PracticeItem>>{})
                      .entries) ...[
                if (project.hasProjectLabel)
                  _practiceHistoryFilter(project, null),
                for (final item in items) _practiceHistoryFilter(project, item),
              ],
            ],
          ),
        )
      : ValueListenableBuilder(
          valueListenable: _historyEntries,
          builder: (context, entries, _) => FutureBuilder(
            future: entries,
            builder: (context, snapshot) {
              final groups = _recordingGroups(snapshot.data ?? const []);
              return PracticeSidebarCalendar(
                key: const ValueKey('recording-date-filter'),
                date: _historyDate,
                onDate: _filterHistory,
                onClear: () => _filterHistory(null),
                trailing: [
                  const Divider(),
                  ListTile(
                    dense: true,
                    title: const Text('全部条目'),
                    selected: _historyScope == null,
                    onTap: () => _filterHistoryScope(null),
                  ),
                  for (final MapEntry(key: scope, value: recordings)
                      in groups.entries)
                    ListTile(
                      dense: true,
                      title: Text(
                        _recordingGroupLabel(scope, recordings.first),
                      ),
                      selected: _historyScope == scope,
                      onTap: () => _filterHistoryScope(scope),
                    ),
                ],
              );
            },
          ),
        );

  Widget _practiceHistoryFilter(PracticeProject project, PracticeItem? item) =>
      ListTile(
        dense: true,
        title: Text(project.scopeName(item)),
        selected:
            _historyProject.id == project.id && _historyItem?.id == item?.id,
        onTap: () {
          _historyProject = project;
          _historyItem = item;
          _applyHistoryFilters();
        },
      );

  Widget _projectFilters(_WorkspacePage page) {
    final statistics = page == _WorkspacePage.statistics;
    final project = statistics ? _statisticsProject : _viewedProject;
    final item = statistics ? _statisticsItem : _viewedItem;
    final location =
        project?.state.deleted == true || item?.state.deleted == true
        ? PracticeLocation.trash
        : project?.state.archived == true || item?.state.archived == true
        ? PracticeLocation.archive
        : statistics
        ? PracticeLocation.active
        : _practiceLocation ?? PracticeLocation.active;
    return PracticeTree(
      key: ValueKey(statistics),
      data: _library,
      projectId: project?.id,
      itemId: item?.id,
      location: location,
      onSelectAll: c.settingsLocked
          ? null
          : () {
              if (statistics) {
                _showStatistics(null, null);
              } else {
                if (!_wide) _scaffoldKey.currentState?.closeDrawer();
                _showPracticeOverview();
              }
            },
      onSelect: c.settingsLocked
          ? null
          : statistics
          ? _showStatistics
          : _showDetails,
      onLocation: statistics || c.settingsLocked ? null : _showPracticeOverview,
      onAction: statistics || c.settingsLocked ? null : _manage,
      onDrop: statistics || c.settingsLocked ? null : _movePracticeItem,
    );
  }

  void _movePracticeItem(
    PracticeItemDrag source,
    PracticeProject destination,
    PracticeItem? target,
  ) {
    if (destination.hasProjectLabel && destination.id == source.project.id) {
      return;
    }
    _openPage(_WorkspacePage.practice);
    unawaited(_practiceKey.currentState?.moveItem(source, destination, target));
  }

  Widget _outsideProjectDropTarget(Widget child) =>
      DragTarget<PracticeItemDrag>(
        onWillAcceptWithDetails: (details) =>
            !c.settingsLocked && details.data.project.hasProjectLabel,
        onAcceptWithDetails: (details) =>
            _movePracticeItem(details.data, standalonePractice, null),
        builder: (context, candidates, rejected) => child,
      );

  Widget _buildBoardPanel() => AnimatedBuilder(
    animation: _leftChanges,
    builder: (context, _) => PracticeBoard(
      entries: _practiceStatuses!,
      status: _boardStatus,
      onSelect: _showDetails,
    ),
  );

  Widget _sidebarLogo({required bool expanded}) => AnimatedBuilder(
    animation: Listenable.merge([c.isBusy, c.isCapturing]),
    builder: (context, _) => SizedBox(
      width: _navigationWidth,
      height: _headerHeight,
      child: IconButton(
        tooltip: expanded ? '收起项目栏' : '展开项目栏',
        onPressed: widget.offline || c.settingsLocked ? null : _toggleLeft,
        padding: EdgeInsets.zero,
        icon: const AppLogo(key: ValueKey('workspace-logo'), size: 24),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final wide = _wide;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: RhythmColors.canvas,
      drawer: wide || widget.offline
          ? null
          : Drawer(
              backgroundColor: Colors.transparent,
              child: SafeArea(
                child: _outsideProjectDropTarget(
                  RhythmGlass(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 10, top: 4),
                          child: SizedBox(
                            height: _headerHeight,
                            child: _sidebarLogo(expanded: true),
                          ),
                        ),
                        Expanded(child: _practiceSidebar()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      drawerEnableOpenDragGesture: false,
      body: RhythmBackdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
            child: Column(
              children: [
                SizedBox(
                  key: const ValueKey('workspace-header'),
                  height: _headerHeight,
                  child: _workspaceHeader(),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: _outsideProjectDropTarget(
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: _navigationWidth,
                          child: _workspaceNavigation(),
                        ),
                        const SizedBox(width: _navigationGap),
                        Expanded(
                          child: MultiSplitViewTheme(
                            data: MultiSplitViewThemeData(
                              dividerThickness: _dividerWidth,
                              dividerPainter: DividerPainters.grooved2(
                                count: 3,
                                highlightedCount: 5,
                                color: RhythmColors.border,
                                highlightedColor: RhythmColors.accent,
                              ),
                            ),
                            child: MultiSplitView(
                              controller: _panes,
                              onDividerDragEnd: _rememberPaneWidths,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _workspaceHeader() => Padding(
    padding: EdgeInsets.zero,
    child: Row(
      children: [
        _sidebarLogo(expanded: _wide && _leftOpen),
        if (widget.offline) const Text('离线模式'),
        Expanded(
          child: widget.customWindowFrame
              ? const DragToMoveArea(
                  key: ValueKey('workspace-drag-area'),
                  child: ColoredBox(
                    color: Colors.transparent,
                    child: SizedBox.expand(),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (!widget.offline)
          IconButton(
            tooltip: '刷新云端练习库',
            onPressed: () {
              _refreshLeft();
              _refreshHistory();
              if (_page.value == _WorkspacePage.calendar) {
                _showSchedule(_practiceDate);
              } else if (_page.value == _WorkspacePage.practice) {
                _showPracticeOverview(_practiceLocation);
              }
            },
            icon: const Icon(Icons.refresh),
          ),
        if (widget.customWindowFrame)
          const SizedBox(
            width: 158,
            height: _headerHeight,
            child: WindowCaption(brightness: Brightness.light),
          ),
      ],
    ),
  );

  Future<void> _logout() async {
    await c.prepareExit();
    if (!mounted || !await c.protectTake() || !mounted) return;
    await c.shutdown();
    if (mounted) widget.onLogout?.call();
  }

  Widget _workspaceNavigation() => AnimatedBuilder(
    animation: Listenable.merge([
      _page,
      _queueChanges,
      c.isBusy,
      c.isCapturing,
      _permissionChanges,
    ]),
    builder: (context, _) => Column(
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('workspace-navigation'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            children: [
              _workspaceAction(
                tooltip: '快速开始',
                icon: Icons.bolt,
                selected:
                    _page.value == _WorkspacePage.live &&
                    (widget.offline || c.practiceProject?.isQuickStart == true),
                onPressed: c.settingsLocked ? null : _quickStart,
              ),
              if (!widget.offline)
                _workspaceAction(
                  tooltip: '今日练习',
                  icon: Icons.today_outlined,
                  onPressed: c.settingsLocked ? null : _showToday,
                ),
              if (_page.value == _WorkspacePage.live &&
                  c.practiceProject != null &&
                  !c.usesSimulatedInput)
                _workspaceAction(
                  tooltip: '标准测评',
                  icon: Icons.fact_check_outlined,
                  onPressed: c.settingsLocked ? null : _startAssessment,
                ),
              const Divider(height: 16, indent: 6, endIndent: 6),
              for (final page in _WorkspacePage.values.skip(1))
                if (!widget.offline || _canOpen(page))
                  _workspaceAction(
                    tooltip: page.tooltip,
                    icon: page.icon,
                    selected: _page.value == page,
                    onPressed: c.settingsLocked || !_canOpen(page)
                        ? null
                        : () => _openPage(page),
                  ),
            ],
          ),
        ),
        IconButton(
          tooltip: widget.offline ? '返回登录' : '用户信息',
          onPressed: widget.offline
              ? (c.settingsLocked ? null : _logout)
              : () => _showSettings(showAccount: true),
          icon: const CircleAvatar(
            radius: 14,
            backgroundColor: RhythmColors.mint,
            foregroundColor: RhythmColors.accent,
            child: Icon(Icons.person, size: 20),
          ),
        ),
        _workspaceAction(
          tooltip: '设置',
          icon: Icons.settings_outlined,
          onPressed: c.settingsLocked ? null : () => _showSettings(),
        ),
      ],
    ),
  );

  Future<void> _showSettings({bool showAccount = false}) =>
      _audioStatusBar.showSystemSettings(
        context,
        showAccount: showAccount,
        accountBuilder: (dialogContext) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: CircleAvatar(
                radius: 30,
                backgroundColor: RhythmColors.mint,
                foregroundColor: RhythmColors.accent,
                child: Icon(Icons.person, size: 36),
              ),
            ),
            const SizedBox(height: 20),
            Text('账号', style: Theme.of(dialogContext).textTheme.bodySmall),
            SelectableText(widget.accountContact ?? '未提供'),
            const SizedBox(height: 16),
            Text('用户 ID', style: Theme.of(dialogContext).textTheme.bodySmall),
            SelectableText(widget.accountId ?? '未提供'),
            const SizedBox(height: 16),
            Text(
              widget.offline
                  ? '当前状态：离线模式'
                  : widget.accountId == null
                  ? '尚未登录'
                  : '当前状态：已登录',
            ),
            if (widget.onLogout != null) ...[
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: ShadButton.destructive(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    unawaited(_logout());
                  },
                  child: Text(widget.offline ? '返回登录' : '退出登录'),
                ),
              ),
            ],
          ],
        ),
      );

  void _quickStart() {
    _previewPracticeScore = true;
    _setPracticeDisplay(_PracticeDisplay.waveform);
    if (!widget.offline) {
      c.selectPracticeProject(quickStartProject, item: quickStartItem);
    }
    _queue = const [];
    _queueIndex = 0;
    _queueChanges.value++;
    _page.value = _WorkspacePage.live;
  }

  void _setPracticeDisplay(_PracticeDisplay display) {
    if (display == _PracticeDisplay.score && !_allows(WorkspaceFeature.score)) {
      return;
    }
    if (display == _PracticeDisplay.score) _openedScorePanel = true;
    _practiceDisplay.value = display;
  }

  Widget _workspaceAction({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    bool selected = false,
  }) => IconButton(
    isSelected: selected,
    style: ButtonStyle(
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return RhythmColors.muted.withValues(alpha: .42);
        }
        if (selected || states.contains(WidgetState.pressed)) {
          return RhythmColors.ink;
        }
        return RhythmColors.muted.withValues(alpha: .72);
      }),
    ),
    tooltip: tooltip,
    icon: Icon(icon, size: 20),
    onPressed: onPressed,
  );

  Widget _buildLivePanel() => AnimatedBuilder(
    animation: Listenable.merge([
      c,
      c.isCapturing,
      c.isBusy,
      c.errorMessage,
      c.devices,
      c.selectedDevice,
      c.inputSource,
      c.analysisComplete,
      c.metronome,
      _queueChanges,
      _permissionChanges,
    ]),
    builder: (context, _) => ComboCelebration(
      combo:
          c.isCapturing.value && c.inputSource.value == InputSource.liveCapture
          ? c.combo
          : 0,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _toolbar(),
                  const SizedBox(height: 8),
                  if (_queue.length > 1) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '队列 ${_queueIndex + 1}/${_queue.length} · ${_queue[_queueIndex].item?.name ?? _queue[_queueIndex].project.name}',
                          ),
                        ),
                        TextButton(
                          onPressed: c.settingsLocked ? null : _advanceQueue,
                          child: Text(
                            _queueIndex + 1 == _queue.length ? '返回今日练习' : '下一项',
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (c.trainingStatus case final status?) ...[
                    Text(
                      status,
                      key: const ValueKey('training-status'),
                      style: const TextStyle(color: RhythmColors.accent),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (c.errorMessage.value case final error?) ...[
                    ShadAlert.destructive(
                      key: const Key('audio-error'),
                      icon: const Icon(LucideIcons.circleAlert),
                      description: Text(error),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Expanded(
                    child: c.isFileAnalyzing ? _fileProgress() : _workspace(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );

  void _showCloud({required bool statistics}) {
    final cloud = widget.cloud;
    if (cloud == null ||
        !_allows(
          statistics ? WorkspaceFeature.statistics : WorkspaceFeature.history,
        )) {
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => CloudPracticeDialog(cloud: cloud, statistics: statistics),
    );
  }

  Widget _historyPanel() => AnimatedBuilder(
    animation: Listenable.merge([
      _historyEntries,
      _leftChanges,
      c.isBusy,
      c.isCapturing,
      c.historyRevision,
    ]),
    builder: (context, _) => Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_allows(WorkspaceFeature.history))
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('录音历史')),
                    ButtonSegment(value: true, label: Text('练习历史与打卡')),
                  ],
                  selected: {_showPracticeRecords},
                  onSelectionChanged: (selection) {
                    _showPracticeRecords = selection.single;
                    _leftChanges.value++;
                  },
                ),
              ),
            ),
          if (widget.cloud != null && _allows(WorkspaceFeature.history))
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _showCloud(statistics: false),
                child: const Text('云端练习历史'),
              ),
            ),
          if (_showPracticeRecords)
            Expanded(
              child: ScopedPracticeHistory(
                key: ValueKey((_historyProject.id, _historyItem?.id)),
                log: c.practiceLog,
                project: _historyProject,
                item: _historyItem,
                day: _historyDate ?? DateUtils.dateOnly(DateTime.now()),
                onDay: _filterHistory,
                onCheckedIn: _refreshLeft,
                canEdit: !c.settingsLocked,
                onDetails: () => _showDetails(_historyProject, _historyItem),
              ),
            )
          else ...[
            ListTile(
              title: Text(
                _historyDate == null
                    ? (_historyScope == null ? '全部录音' : '全部日期')
                    : MaterialLocalizations.of(
                        context,
                      ).formatFullDate(_historyDate!),
              ),
            ),
            SwitchListTile(
              title: const Text('自动保存录音历史'),
              subtitle: const Text('录音结束后保存音频和节拍统计'),
              value: c.historyEnabled,
              onChanged: c.settingsLocked ? null : c.setHistoryEnabled,
            ),
            const Divider(),
            Expanded(
              child: FutureBuilder<List<RecordingEntry>>(
                future: _historyEntries.value,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return const Center(child: Text('无法读取录音历史'));
                  }
                  final groups = _recordingGroups(snapshot.data ?? const []);
                  final rows = <(String?, RecordingEntry)>[];
                  for (final MapEntry(key: scope, value: recordings)
                      in groups.entries) {
                    if (_historyScope != null && _historyScope != scope) {
                      continue;
                    }
                    String? heading = _recordingGroupLabel(
                      scope,
                      recordings.first,
                    );
                    for (final entry in recordings) {
                      if (_historyDate != null &&
                          !DateUtils.isSameDay(
                            entry.recordedAt.toLocal(),
                            _historyDate,
                          )) {
                        continue;
                      }
                      rows.add((heading, entry));
                      heading = null;
                    }
                  }
                  if (rows.isEmpty) {
                    return Center(
                      child: Text(
                        _historyScope != null
                            ? '当前条目在所选范围内暂无录音'
                            : _historyDate == null
                            ? '暂无录音历史'
                            : '当天暂无录音',
                      ),
                    );
                  }
                  return ListView.builder(
                    key: const ValueKey('recording-history-list'),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final (heading, entry) = rows[index];
                      final tile = _recordingTile(context, entry);
                      if (heading == null) return tile;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                            child: Text(
                              heading,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          tile,
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _recordingTile(BuildContext context, RecordingEntry entry) {
    final date = entry.recordedAt.toLocal();
    final locale = MaterialLocalizations.of(context);
    final stats = entry.statistics;
    final accuracy = stats.total == 0
        ? '—'
        : '${stats.accuracyPercent.toStringAsFixed(1)}%';
    return ListTile(
      selected: c.takePath == entry.audio.path,
      enabled: !c.settingsLocked,
      title: Text(
        '${locale.formatShortDate(date)} '
        '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
      ),
      subtitle: Text(
        '${entry.bpm.toStringAsFixed(0)} BPM · '
        '${_time(entry.durationMs)} · 准确率 $accuracy',
      ),
      onTap: c.settingsLocked
          ? null
          : () {
              _page.value = _WorkspacePage.live;
              _previewPracticeScore = false;
              unawaited(c.loadHistory(entry));
            },
    );
  }

  Future<void> _startAssessment() async {
    final goal = await showDialog<int>(
      context: context,
      builder: (context) {
        final form = GlobalKey<FormState>();
        var value = 90;
        return AlertDialog(
          title: const Text('标准测评'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: '90',
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '目标准时率（%）',
                helperText: '沿用当前定速、拍号、谱面和评分设置。每轮至少 32 个评分事件。',
              ),
              validator: (text) {
                final number = int.tryParse(text ?? '');
                return number == null || number < 1 || number > 100
                    ? '请输入 1–100 的整数'
                    : null;
              },
              onSaved: (text) => value = int.parse(text!),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                Navigator.pop(context, value);
              },
              child: const Text('开始测评'),
            ),
          ],
        );
      },
    );
    if (goal != null && mounted) {
      await c.start(
        source: InputSource.liveCapture,
        assessmentGoal: goal,
        allowScoreLoop: _practiceDisplay.value == _PracticeDisplay.score,
      );
    }
  }

  String get _recordingLabel => c.isBusy.value
      ? '正在处理…'
      : !c.isCapturing.value
      ? '开始练习'
      : c.isFileAnalyzing
      ? '停止分析'
      : c.recordingIncomplete
      ? '停止练习'
      : '停止录制';

  IconData get _recordingIcon =>
      c.isCapturing.value ? Icons.stop : Icons.fiber_manual_record;

  VoidCallback? get _recordingAction =>
      c.isBusy.value || c.state == SessionState.calibration
      ? null
      : _toggleRecording;

  Future<void> _toggleRecording() async {
    if (c.isCapturing.value) {
      await c.stop();
    } else {
      await c.start(
        source: InputSource.liveCapture,
        allowScoreLoop: _practiceDisplay.value == _PracticeDisplay.score,
      );
    }
  }

  Widget _toolbar() {
    final status = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if ((c.practiceProject, c.practiceItem) case (
          final project?,
          final item,
        ))
          ShadBadge.secondary(
            child: Text(
              project.scopeName(item),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (c.hasTake && !c.isCapturing.value && !c.isFileAnalyzing) ...[
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: c.settingsLocked ? null : _resetTake,
            child: const Text('重置'),
          ),
          ShadButton.outline(
            size: ShadButtonSize.sm,
            onPressed: c.settingsLocked || !c.hasTakeAudio ? null : c.save,
            child: const Text('保存'),
          ),
        ],
        if (!c.isFileAnalyzing && c.unsaved)
          const ShadBadge.outline(
            foregroundColor: RhythmColors.warning,
            child: Text('未保存片段'),
          ),
        if (!c.isFileAnalyzing && c.savedPath != null)
          ShadTooltip(
            builder: (_) => Text(c.savedPath!),
            child: const ShadBadge.secondary(child: Text('音频已保存')),
          ),
      ],
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ShadButton(
          onPressed: _recordingAction,
          enabled: _recordingAction != null,
          backgroundColor: c.isCapturing.value ? RhythmColors.danger : null,
          hoverBackgroundColor: c.isCapturing.value
              ? const Color(0xFF961C34)
              : null,
          leading: Icon(_recordingIcon),
          child: Text(_recordingLabel),
        ),
        ShadButton.outline(
          size: ShadButtonSize.sm,
          enabled: !c.settingsLocked,
          onPressed: c.settingsLocked
              ? null
              : () => c.pickAudioFile(_configureImport),
          leading: const Icon(LucideIcons.fileAudio, size: 15),
          child: const Text('导入音频'),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 400) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (status.children.isNotEmpty) ...[
                status,
                const SizedBox(height: 8),
              ],
              actions,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: status),
            const SizedBox(width: 12),
            actions,
          ],
        );
      },
    );
  }

  Widget _fileProgress() {
    final progress = c.fileAnalysisProgress;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: ShadCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('分析进度'),
                  if (progress != null) Text('${(progress * 100).floor()}%'),
                ],
              ),
              const SizedBox(height: 8),
              ShadProgress(value: progress),
            ],
          ),
        ),
      ),
    );
  }

  Future<MetronomeSettings?> _configureImport(MetronomeSettings initial) {
    if (!mounted) return Future.value();
    final form = GlobalKey<ShadFormState>();
    var settings = initial;
    return showRhythmDialog<MetronomeSettings>(
      context: context,
      builder: (context) {
        void apply() {
          final fields = form.currentState!;
          if (!fields.validate()) return;
          fields.save();
          Navigator.pop(context, settings);
        }

        return ShadDialog(
          title: const Text('导入音频的节拍设置'),
          actions: [
            ShadButton.ghost(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ShadButton(onPressed: apply, child: const Text('开始分析')),
          ],
          child: SizedBox(
            width: 320,
            child: ShadForm(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  RhythmNumberField(
                    label: 'BPM',
                    value: initial.bpm,
                    min: 40,
                    max: 220,
                    onSaved: (value) =>
                        settings = settings.copyWith(bpm: value),
                  ),
                  RhythmNumberField(
                    label: '每小节拍数',
                    value: initial.beatsPerBar.toDouble(),
                    min: 2,
                    max: 7,
                    allowedValues: const [2, 3, 4, 5, 6, 7],
                    onSaved: (value) => settings = settings.copyWith(
                      beatsPerBar: value.toInt(),
                    ),
                  ),
                  RhythmNumberField(
                    label: '拍号分母',
                    value: initial.beatUnit.toDouble(),
                    min: 2,
                    max: 8,
                    allowedValues: const [2, 4, 8],
                    onSaved: (value) =>
                        settings = settings.copyWith(beatUnit: value.toInt()),
                  ),
                  const Text('分割'),
                  RhythmSelect<Subdivision>(
                    value: initial.subdivision,
                    options: Subdivision.values,
                    label: (item) => item.label,
                    onChanged: (value) =>
                        settings = settings.copyWith(subdivision: value),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _workspace() => LayoutBuilder(
    builder: (context, constraints) {
      final reviewing = c.hasTake && !c.isCapturing.value;
      return SingleChildScrollView(
        child: SizedBox(
          height: math.max(constraints.maxHeight, 430.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _practiceDashboard(reviewing),
              const SizedBox(height: 10),
              Expanded(child: _waveformPanel(reviewing)),
            ],
          ),
        ),
      );
    },
  );

  Widget _practiceDashboard(bool reviewing) {
    final running = c.isCapturing.value;
    final beats = c.clockSettings.beatsPerBar;
    final stateText = c.state == SessionState.countIn
        ? '预备拍 · 第 ${c.beatIndex + 1} / $beats 拍'
        : running
        ? (c.inputSource.value == InputSource.fileImport
              ? '文件分析中'
              : c.recordingIncomplete
              ? '检测中'
              : '录制中')
        : c.isPlayback
        ? '回放'
        : reviewing && c.takeImported
        ? (c.analysisComplete.value ? '分析完成' : '分析已停止')
        : c.hasTake
        ? (c.recordingIncomplete ? '练习结果' : '完整录音')
        : '练习';
    final latest = reviewing ? null : c.recentOnsets.value.lastOrNull;
    final comboColor = latest != null && !latest.isOnTime
        ? RhythmColors.danger
        : RhythmColors.accent;
    return ShadCard(
      key: const ValueKey('practice-dashboard'),
      padding: EdgeInsets.zero,
      rowMainAxisSize: MainAxisSize.max,
      columnCrossAxisAlignment: CrossAxisAlignment.stretch,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  Icon(
                    running ? Icons.fiber_manual_record : Icons.graphic_eq,
                    size: 16,
                    color: running ? RhythmColors.danger : RhythmColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      stateText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text(
                    _time(c.isPlayback ? c.playbackMs : c.elapsedMs),
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (reviewing) ...[
                    IconButton(
                      tooltip: c.analysisDirty ? '待重新分析' : '重新分析',
                      icon: const Icon(Icons.refresh, size: 17),
                      onPressed: c.settingsLocked ? null : c.reanalyze,
                    ),
                    if (c.analysisStatistics.value != null)
                      IconButton(
                        tooltip: '显示重算标记',
                        isSelected: c.showAnalysis,
                        icon: const Icon(Icons.compare_arrows, size: 17),
                        onPressed: () => c.selectAnalysis(!c.showAnalysis),
                      ),
                    if (_allows(WorkspaceFeature.score) &&
                        c.takeScoreSession != null)
                      IconButton(
                        key: const Key('open-score-review'),
                        tooltip: '展开谱面',
                        icon: const Icon(Icons.open_in_full, size: 16),
                        onPressed: c.settingsLocked ? null : _showScoreReview,
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(52),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: 24,
                        children: [
                          if (!reviewing)
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '连击',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: RhythmColors.muted,
                                  ),
                                ),
                                AnimatedSwitcher(
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 140),
                                  child: Text(
                                    '${c.combo}',
                                    key: ValueKey(c.combo),
                                    style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: comboColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          if (latest != null)
                            _metric(
                              switch (latest.kind) {
                                OnsetKind.missed => '漏弹',
                                OnsetKind.extra => '多弹',
                                OnsetKind.attack when latest.isMerged => '合并',
                                OnsetKind.attack when latest.isOnTime => '准时',
                                OnsetKind.attack when latest.deltaMs < 0 =>
                                  '偏早',
                                OnsetKind.attack => '偏晚',
                              },
                              latest.kind == OnsetKind.attack
                                  ? '${latest.deltaMs >= 0 ? '+' : ''}${latest.deltaMs.toStringAsFixed(1)} ms'
                                  : '—',
                              latest.isOnTime
                                  ? RhythmColors.success
                                  : latest.deltaMs < 0
                                  ? RhythmColors.warning
                                  : RhythmColors.danger,
                            ),
                          ValueListenableBuilder<TimingStatistics>(
                            valueListenable: c.statistics,
                            builder: (context, stats, _) => _timingMetrics(
                              reviewing
                                  ? (c.showAnalysis
                                        ? c.analysisStatistics.value ??
                                              c.originalStatistics
                                        : c.originalStatistics)
                                  : stats,
                              scoreDetails:
                                  reviewing &&
                                  _allows(WorkspaceFeature.score) &&
                                  c.takeScore != null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  Icons.circle,
                  key: const ValueKey('beat-indicator'),
                  semanticLabel: '节拍灯',
                  size: 10,
                  color: c.beatLit ? RhythmColors.accent : RhythmColors.border,
                ),
              ],
            ),
            if (c.detectionIncomplete)
              const Text(
                '检测结果不完整',
                style: TextStyle(color: RhythmColors.danger),
              ),
            if (c.recordingIncomplete)
              const Text(
                '录音文件不可用',
                style: TextStyle(color: RhythmColors.warning),
              ),
            if (c.previewIncomplete)
              const Text(
                '波形预览不完整',
                style: TextStyle(color: RhythmColors.warning),
              ),
          ],
        ),
      ),
    );
  }

  Widget _timingMetrics(TimingStatistics stats, {bool scoreDetails = false}) =>
      Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          _metric(
            '准确率',
            stats.total == 0
                ? '—'
                : '${stats.accuracyPercent.toStringAsFixed(1)}%',
          ),
          _metric('准时', '${stats.onTime}', RhythmColors.success),
          _metric('偏早', '${stats.early}', RhythmColors.warning),
          _metric('偏晚', '${stats.late}', RhythmColors.danger),
          if (scoreDetails) ...[
            _metric('漏弹', '${stats.missed}', RhythmColors.danger),
            _metric('多弹', '${stats.extra}', RhythmColors.danger),
          ] else ...[
            _metric('上次连击', '${stats.lastCombo}'),
            _metric('最大连击', '${stats.bestCombo}'),
          ],
        ],
      );

  Widget _metric(
    String label,
    String value, [
    Color color = RhythmColors.ink,
  ]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: RhythmColors.muted),
      ),
      Text(
        value,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  Widget _waveformPanel(bool reviewing) {
    final allowScore = _allows(WorkspaceFeature.score);
    final running = c.isCapturing.value;
    final playbackAvailable = reviewing && c.hasTakeAudio;
    final project = c.practiceProject;
    final item = c.practiceItem;
    final showTakeScore = !_previewPracticeScore && c.takeScoreSession != null;
    return ShadCard(
      key: const ValueKey('waveform-panel'),
      padding: EdgeInsets.zero,
      rowMainAxisSize: MainAxisSize.max,
      columnCrossAxisAlignment: CrossAxisAlignment.stretch,
      backgroundColor: RhythmColors.waveSurface,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: ValueListenableBuilder(
          valueListenable: _practiceDisplay,
          builder: (context, display, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    spacing: 4,
                    children: [
                      _displayButton(
                        _PracticeDisplay.waveform,
                        display,
                        LucideIcons.audioWaveform,
                        '波形',
                      ),
                      if (!widget.offline)
                        _displayButton(
                          _PracticeDisplay.score,
                          display,
                          Icons.music_note_outlined,
                          '谱面',
                        ),
                    ],
                  ),
                ),
                if (display == _PracticeDisplay.score)
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ..._playbackControls(available: playbackAvailable),
                      Tooltip(
                        message: '循环练习',
                        child: ShadToggle.outline(
                          key: const Key('score-loop-toggle'),
                          value: c.scoreLoopEnabled,
                          enabled: !c.settingsLocked,
                          size: ShadButtonSize.sm,
                          onChanged: c.setScoreLoopEnabled,
                          child: const Icon(Icons.repeat, size: 16),
                        ),
                      ),
                    ],
                  ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Offstage(
                        offstage: display == _PracticeDisplay.score,
                        child: SessionWaveform(
                          history: c.waveform,
                          toolbarActions: _playbackControls(
                            available: playbackAvailable,
                          ),
                          settings: c.displaySettings,
                          onsets: c.allOnsets,
                          recording:
                              running &&
                              c.inputSource.value == InputSource.liveCapture,
                          practiceStartMs: c.practiceStartMs,
                          playbackPositionMs: playbackAvailable
                              ? c.playbackMs
                              : null,
                          onSeek: playbackAvailable && !c.settingsLocked
                              ? c.seek
                              : null,
                        ),
                      ),
                      if (allowScore && _openedScorePanel)
                        Offstage(
                          offstage: display == _PracticeDisplay.waveform,
                          child: showTakeScore
                              ? _sessionScore(recording: running)
                              : project == null
                              ? const Center(child: Text('暂无谱面'))
                              : PracticeScore(
                                  cloudScore: c.cloudScore,
                                  key: project.isQuickStart
                                      ? _quickScoreKey
                                      : ValueKey((project.id, item?.id)),
                                  log: c.practiceLog,
                                  renderer: AlphaTabScoreRenderer(
                                    usePracticeTempo: true,
                                    cloud: CloudScore.useCloudRendering
                                        ? c.cloudScore
                                        : null,
                                  ),
                                  practiceSettings: c.metronome.value,
                                  recording: c.isCapturing,
                                  project: project,
                                  item: item,
                                  onScaleChanged: (scale) =>
                                      _previewScales[(project.id, item?.id)] =
                                          scale,
                                  editable:
                                      project.isQuickStart && !c.settingsLocked,
                                  showDropHint:
                                      project.isQuickStart &&
                                      defaultTargetPlatform ==
                                          TargetPlatform.windows,
                                ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _displayButton(
    _PracticeDisplay value,
    _PracticeDisplay current,
    IconData icon,
    String label,
  ) => Tooltip(
    message: label,
    child: IconButton(
      isSelected: value == current,
      style:
          IconButton.styleFrom(
            fixedSize: const Size(36, 30),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? RhythmColors.mint
                  : Colors.transparent,
            ),
          ),
      icon: Icon(
        icon,
        size: 17,
        color: value == current ? RhythmColors.accent : RhythmColors.muted,
      ),
      onPressed:
          value == _PracticeDisplay.score && !_allows(WorkspaceFeature.score)
          ? null
          : () => _setPracticeDisplay(value),
    ),
  );

  Widget _sessionScore({bool recording = false, bool expanded = false}) {
    final score = c.takeScore;
    final timeline = c.takeScoreTimeline;
    if (score == null || timeline == null) return const SizedBox.shrink();
    final playbackAvailable = !recording && c.hasTakeAudio;
    if (_zoomSession != c.takeScoreSession) {
      _zoomSession = c.takeScoreSession;
      final project = c.practiceProject;
      final item = c.practiceItem;
      _takeScoreScale = project == null
          ? null
          : c.practiceLog.scoreView(project, item)?.scale ??
                _previewScales[(project.id, item?.id)];
    }
    return SessionScore(
      key: ObjectKey(c.takeScoreSession),
      score: score,
      source: c.takeNotation,
      cloud: CloudScore.useCloudRendering ? c.cloudScore : null,
      timeline: timeline,
      settings: c.displaySettings.value,
      onsets: c.allOnsets.value,
      positionMs: recording
          ? c.elapsedMs
          : playbackAvailable
          ? c.playbackMs
          : null,
      durationMs: c.elapsedMs,
      onSeek: playbackAvailable && !c.settingsLocked ? c.seek : null,
      recording: recording,
      expanded: expanded,
      scale: expanded ? null : _takeScoreScale,
      displayedRepeats: c.takeLoopsScore ? c.takeScoreRepeats : null,
    );
  }

  Future<void> _showScoreReview() async {
    if (!_allows(WorkspaceFeature.score)) return;
    await showRhythmDialog<void>(
      context: context,
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        return ShadDialog(
          key: const Key('score-review-dialog'),
          constraints: BoxConstraints.tightFor(
            width: math.min(size.width * .94, 1320),
            height: size.height * .92,
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          title: const Text('完整谱面'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          scrollable: false,
          closeIcon: IconButton(
            tooltip: '关闭完整谱面',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, size: 18),
          ),
          child: AnimatedBuilder(
            animation: c,
            builder: (context, _) {
              final analysis = c.analysisStatistics.value;
              final stats = c.showAnalysis
                  ? analysis ?? c.originalStatistics
                  : c.originalStatistics;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _timingMetrics(stats, scoreDetails: true),
                      if (analysis != null)
                        ShadToggle.outline(
                          size: ShadButtonSize.sm,
                          value: c.showAnalysis,
                          onChanged: c.selectAnalysis,
                          child: const Text('显示重算标记'),
                        ),
                    ],
                  ),
                  if (c.hasTakeAudio)
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: _playbackControls(scoreReview: true),
                    ),
                  const SizedBox(height: 8),
                  Expanded(child: _sessionScore(expanded: true)),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _playButton(bool available) {
    final playing = c.state == SessionState.playback;
    final enabled = available && c.transport != null && !c.settingsLocked;
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: ShadIconButton.ghost(
        enabled: enabled,
        onPressed: !enabled ? null : (playing ? c.pause : c.play),
        icon: Icon(playing ? Icons.pause : Icons.play_arrow, size: 17),
      ),
    );
  }

  List<Widget> _playbackControls({
    bool scoreReview = false,
    bool available = true,
  }) {
    final canSeek = available && !c.settingsLocked;
    final enabled = canSeek && c.transport != null;
    return [
      _playButton(available),
      if (!scoreReview)
        Tooltip(
          message: _recordingLabel,
          child: ShadIconButton.ghost(
            key: const Key('timeline-record'),
            enabled: _recordingAction != null,
            onPressed: _recordingAction,
            icon: Icon(_recordingIcon, size: 17, color: RhythmColors.danger),
          ),
        ),
      Tooltip(
        message: '回到开头',
        child: ShadIconButton.ghost(
          enabled: canSeek,
          onPressed: canSeek ? () => c.seek(0) : null,
          icon: const Icon(LucideIcons.skipBack, size: 17),
        ),
      ),
      Tooltip(
        message: c.playbackClickOn ? '关闭回放节拍声' : '开启回放节拍声',
        child: ShadIconButton.ghost(
          enabled: enabled,
          onPressed: () => c.setClick(playback: !c.playbackClickOn),
          icon: Icon(
            Icons.timer_outlined,
            size: 18,
            color: c.playbackClickOn ? RhythmColors.accent : RhythmColors.muted,
          ),
        ),
      ),
      MenuAnchor(
        menuChildren: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: SizedBox(
              width: 180,
              height: 32,
              child: AnimatedBuilder(
                animation: c,
                builder: (context, _) => Row(
                  children: [
                    Expanded(
                      child: RhythmSlider(
                        key: Key(
                          scoreReview
                              ? 'score-volume-slider'
                              : 'wave-volume-slider',
                        ),
                        value: c.playbackVolume * 100,
                        max: 100,
                        onChanged: (value) => c.setPlaybackVolume(value / 100),
                        semanticFormatterCallback: (value) =>
                            '回放音量 ${value.round()}%',
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${(c.playbackVolume * 100).round()}%',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        builder: (context, menu, child) => Tooltip(
          message: '回放音量',
          child: ShadIconButton.ghost(
            key: Key(scoreReview ? 'score-volume' : 'wave-volume'),
            enabled: canSeek,
            onPressed: canSeek
                ? () => menu.isOpen ? menu.close() : menu.open()
                : null,
            icon: Icon(
              c.playbackVolume == 0 ? Icons.volume_off : Icons.volume_up,
              size: 18,
            ),
          ),
        ),
      ),
      Text('${_time(c.playbackMs)} / ${_time(c.elapsedMs)}'),
    ];
  }

  Future<void> _calibrate() async {
    await c.startCalibration();
    if (!mounted || c.state != SessionState.calibration) return;
    await showRhythmDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AnimatedBuilder(
          animation: c,
          builder: (context, _) {
            final r = c.calibrationResult;
            final progress = ((c.calibrationElapsedMs - 2400) / 600)
                .floor()
                .clamp(0, 32);
            final offset = r?.offsetMs;
            final value = offset == null
                ? '—'
                : '${offset >= 0 ? '+' : ''}${offset.toStringAsFixed(1)} ms';
            return ShadDialog(
              title: const Text('跟拍延迟校准'),
              actions: [
                ShadButton.ghost(
                  onPressed: () async {
                    await c.closeCalibration();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('取消'),
                ),
                if (r != null)
                  ShadButton.outline(
                    onPressed: () async {
                      await c.closeCalibration();
                      await c.startCalibration();
                    },
                    child: const Text('重新校准'),
                  ),
                ShadButton(
                  enabled: offset != null,
                  onPressed: offset == null
                      ? null
                      : () async {
                          await c.closeCalibration(apply: true);
                          if (context.mounted) Navigator.pop(context);
                        },
                  child: Text('${r?.stable == true ? '应用' : '仍然应用'} $value'),
                ),
              ],
              child: SizedBox(
                width: 620,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        r != null
                            ? '校准结果'
                            : c.calibrationElapsedMs < 2400
                            ? '预备拍'
                            : c.usesSimulatedInput
                            ? '每拍点击一次 · $progress / 32 拍'
                            : '每拍弹一个短音 · $progress / 32 拍',
                      ),
                      const SizedBox(height: 14),
                      ShadProgress(value: progress / 32),
                      const SizedBox(height: 14),
                      Text(
                        '估计整体偏移  $value',
                        style: TextStyle(
                          fontSize: 30,
                          color: r?.stable == true
                              ? RhythmColors.accent
                              : RhythmColors.warning,
                        ),
                      ),
                      Text(
                        '当前全局补偿 ${c.metronome.value.calibrationMs.toStringAsFixed(1)} ms',
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 130,
                        child: CustomPaint(
                          painter: _CalibrationPlot(c.calibrationOnsets, r),
                        ),
                      ),
                      if (r != null) ...[
                        Text(
                          '有效音头 ${r.valid} / 32 · 排除 ${r.rejected} · MAD ${r.madMs.toStringAsFixed(1)} ms',
                        ),
                        Text('稳定度 ${r.stable ? '良好' : '偏低'}'),
                        if (r.ambiguous)
                          const Text(
                            '检测到多个候选偏移',
                            style: TextStyle(color: RhythmColors.warning),
                          ),
                        if (r.atBoundary)
                          const Text(
                            '偏移接近搜索边界',
                            style: TextStyle(color: RhythmColors.warning),
                          ),
                        if (!r.stable)
                          Text(
                            offset == null ? '无法估计偏移' : '跟拍不稳定，可重新校准',
                            style: const TextStyle(color: RhythmColors.warning),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

String _time(double ms) {
  final seconds = ms / 1000;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toStringAsFixed(1).padLeft(4, '0')}';
}

class _CalibrationPlot extends CustomPainter {
  _CalibrationPlot(this.onsets, this.result);
  final List<double> onsets;
  final CalibrationResult? result;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.height / 2;
    canvas.drawLine(
      Offset(0, center),
      Offset(size.width, center),
      Paint()..color = RhythmColors.border,
    );
    for (int i = 0; i < 32; i++) {
      final x = (i + .5) * size.width / 32;
      canvas.drawLine(
        Offset(x, size.height - 8),
        Offset(x, size.height),
        Paint()..color = RhythmColors.accent,
      );
    }
    for (final t in onsets) {
      final beat = ((t - 2400) / 600).round();
      if (beat < 0 || beat >= 32) continue;
      final delta = t - 2400 - beat * 600;
      final accepted =
          result?.offsetMs != null &&
          (delta - result!.offsetMs!).abs() <= math.max(20, result!.madMs * 3);
      canvas.drawCircle(
        Offset(
          (beat + .5) * size.width / 32,
          (center - delta * size.height / 600).clamp(5, size.height - 12),
        ),
        3,
        Paint()..color = accepted ? RhythmColors.success : RhythmColors.warning,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CalibrationPlot old) => true;
}
