import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/rhythm_draft.dart';
import '../models/metronome_settings.dart';
import '../services/practice_log.dart';
import '../services/rhythm_draft_codec.dart';
import '../services/score_loader.dart';
import '../services/cloud_score.dart';
import '../services/account_client.dart';
import 'account_page.dart';
import '../services/score_renderer.dart';
import 'rhythm_editor.dart';

class PracticeScore extends StatefulWidget {
  const PracticeScore({
    super.key,
    required this.log,
    required this.project,
    required this.item,
    required this.editable,
    this.showDropHint = false,
    this.onScaleChanged,
    this.practiceSettings,
    this.recording,
    this.renderer = const AlphaTabScoreRenderer(),
    required this.cloudScore,
  });

  final PracticeLog log;
  final PracticeProject project;
  final PracticeItem? item;
  final bool editable, showDropHint;
  final ScoreRenderer renderer;
  final CloudScore cloudScore;
  final ValueChanged<double>? onScaleChanged;
  final MetronomeSettings? practiceSettings;
  final ValueListenable<bool>? recording;

  @override
  State<PracticeScore> createState() => PracticeScoreState();
}

typedef _PreviewPage = ({ImageProvider<Object> image, Size size, String label});

typedef _PageAnchor = ({int index, double fraction});

enum _FitShortcut { page, width }

class PracticeScoreState extends State<PracticeScore> {
  static const _imageExtensions = ['png', 'jpg', 'jpeg', 'webp', 'bmp'];
  static const _draftCodec = RhythmDraftCodec();

  late final _loading = _load();
  List<_PreviewPage> _pages = [];
  File? _source;
  RenderedScore? _score;
  RhythmDraft? _draft;
  ScoreNotation _notation = ScoreNotation.combined;
  _ScoreLayout? _layout;
  Offset _scrollOffset = Offset.zero;
  double? _zoom;
  _FitShortcut? _fitShortcut;
  bool _tilePages = false;
  int _trackIndex = 0;
  bool _working = false;
  String? _error;

  bool get _hasContent => _source != null || _pages.isNotEmpty;
  bool get _zoomLocked => widget.recording?.value ?? false;

  Future<void> _load() async {
    final log = widget.log;
    final project = widget.project;
    final item = widget.item;
    final savedView = log.scoreView(project, item);
    _zoom = savedView?.scale;
    _tilePages = savedView?.tilePages ?? false;
    try {
      final selection = await log.scoreSelection(project, item);
      _source = selection?.file;
      _trackIndex = selection?.trackIndex ?? 0;
      _notation = selection?.notation ?? ScoreNotation.combined;
      if (selection == null) {
        final images = await log.scorePages(project, item);
        if (images.isEmpty) {
          _source = (await log.notationScores(project, item)).lastOrNull;
        } else {
          _pages = [
            for (final (index, file) in images.indexed)
              await _imagePage(file, index),
          ];
        }
      }
    } catch (error) {
      _error = '无法读取谱例选择：${_message(error)}';
    }
    if (!mounted) return;
    if (_source case final source?) {
      _draft = await _editableDraft(source);
      if (!mounted) return;
      try {
        _score = await widget.renderer.render(
          source,
          trackIndex: _trackIndex,
          notation: _draft == null ? _notation : ScoreNotation.standard,
        );
        _pages = _renderedPages(_score);
      } catch (error) {
        _error = '无法显示谱例：${_message(error)}';
      }
    }
  }

  String _message(Object error) =>
      error is FormatException ? error.message : error.toString();

  String _name(File file) => file.uri.pathSegments.last;

  Future<Size> _imageSize(Uint8List bytes) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final image = await ui.ImageDescriptor.encoded(buffer);
        try {
          return Size(image.width.toDouble(), image.height.toDouble());
        } finally {
          image.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } on Exception {
      return const Size(800, 1100);
    }
  }

  Future<_PreviewPage> _imagePage(File file, int index, {Size? size}) async {
    final bytes = await file.readAsBytes();
    return (
      image: MemoryImage(bytes),
      size: size ?? await _imageSize(bytes),
      label: '谱例图片 第 ${index + 1} 页',
    );
  }

  List<_PreviewPage> _renderedPages(RenderedScore? score) => [
    if (score != null)
      for (final (index, page) in score.pages.indexed)
        (
          image: MemoryImage(page.bytes),
          size: Size(page.width, page.height),
          label: '${score.title} 第 ${index + 1} 页',
        ),
  ];

  Future<RhythmDraft?> _editableDraft(File file) async {
    if (scoreFileExtension(_name(file)) != 'musicxml') return null;
    try {
      return _draftCodec.tryDecode(await file.readAsString());
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  String _rhythmFileName(String title) {
    final safe = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    return '节奏 - ${String.fromCharCodes(safe.runes.take(48))}.musicxml';
  }

  Future<void> _update(
    String failure,
    Future<void> Function() operation,
  ) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      _error =
          '$failure：${error is AccountApiException ? accountError(error) : _message(error)}';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _persist(
    File file, {
    int trackIndex = 0,
    String? trackName,
    ScoreNotation? notation,
  }) async {
    if (!widget.editable) return;
    await widget.log.selectNotationScore(
      widget.project,
      widget.item,
      file: file,
      trackIndex: trackIndex,
      trackName: trackName,
      notation: notation ?? _notation,
    );
  }

  String? _trackName(RenderedScore score, int trackIndex) {
    for (final track in score.tracks) {
      if (track.index == trackIndex) return track.name;
    }
    return null;
  }

  Future<void> _import() => _update('导入失败', () async {
    final input = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'Guitar Pro 和 MusicXML 谱例',
          extensions: notationScoreExtensions.toList(),
        ),
        const XTypeGroup(label: '谱例图片', extensions: _imageExtensions),
      ],
    );
    if (input != null && mounted) await _importFile(input);
  });

  Future<void> importDroppedFile(String path) => widget.editable
      ? _update('导入失败', () => _importFile(XFile(path)))
      : Future<void>.value();

  Future<void> _importFile(XFile input) async {
    final file = File(input.path);
    final extension = scoreFileExtension(_name(file));
    if (notationScoreExtensions.contains(extension)) {
      await widget.cloudScore.load(file);
      if (!mounted) return;
    }
    final renderer = widget.renderer;
    if (guitarProScoreExtensions.contains(extension) &&
        renderer is AlphaTabScoreRenderer &&
        renderer.cloud == null) {
      late final RenderedScore score;
      final stored = await widget.log.addPreparedNotationScore(
        widget.project,
        widget.item,
        file,
        (source, directory) async {
          score = await renderer.prepareGuitarPro(
            source,
            directory,
            notation: _notation,
          );
        },
      );
      if (!mounted) return;
      await _persist(stored, trackName: _trackName(score, 0));
      _show(stored, score, 0);
    } else if (notationScoreExtensions.contains(extension)) {
      final draft = await _editableDraft(file);
      final score = await widget.renderer.render(
        file,
        notation: draft == null ? _notation : ScoreNotation.standard,
      );
      if (!mounted) return;
      final stored = await widget.log.addNotationScore(
        widget.project,
        widget.item,
        file,
      );
      await _persist(
        stored,
        trackName: _trackName(score, 0),
        notation: draft == null ? _notation : ScoreNotation.standard,
      );
      _show(stored, score, 0, draft: draft);
    } else if (_imageExtensions.contains(extension)) {
      final bytes = await input.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final Size size;
      try {
        final frame = await codec.getNextFrame();
        size = Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      final page = await widget.log.saveImageScore(
        widget.project,
        widget.item,
        bytes,
      );
      _show(null, null, 0, image: await _imagePage(page, 0, size: size));
    } else {
      throw const FormatException('不支持的谱例格式');
    }
  }

  Future<void> _editRhythm({bool replace = false}) async {
    if (_working) return;
    final original = replace ? _source : null;
    final draft = await showRhythmEditor(
      context,
      initial: replace ? _draft : null,
    );
    if (draft == null || !mounted) return;

    await _update('无法保存节奏', () async {
      final file = await widget.log.saveNotationScore(
        widget.project,
        widget.item,
        fileName: original == null
            ? _rhythmFileName(draft.title)
            : _name(original),
        musicXml: _draftCodec.encode(draft),
        replace: original,
      );
      if (!mounted) return;
      await _persist(file, notation: ScoreNotation.standard);
      _show(file, null, 0, draft: draft);
      await _renderAuthoredScore(file, draft);
    });
  }

  Future<void> _renderAuthoredScore(File file, RhythmDraft draft) async {
    try {
      final score = await widget.renderer.render(
        file,
        notation: ScoreNotation.standard,
      );
      _show(file, score, 0, draft: draft);
    } catch (error) {
      if (mounted) _error = '无法预览节奏：${_message(error)}';
    }
  }

  Future<void> _selectTrack(int index) => _update('无法显示轨道', () async {
    final file = _source!;
    final score = await widget.renderer.render(
      file,
      trackIndex: index,
      notation: _draft == null ? _notation : ScoreNotation.standard,
    );
    if (!mounted) return;
    await _persist(
      file,
      trackIndex: index,
      trackName: _trackName(score, index),
    );
    _show(file, score, index, draft: _draft, preserveView: true);
  });

  Future<void> _selectNotation(ScoreNotation notation) =>
      _update('无法切换谱面', () async {
        final file = _source!;
        final score = await widget.renderer.render(
          file,
          trackIndex: _trackIndex,
          notation: notation,
        );
        if (!mounted) return;
        await _persist(
          file,
          trackIndex: _trackIndex,
          trackName: _trackName(score, _trackIndex),
          notation: notation,
        );
        _notation = notation;
        _show(file, score, _trackIndex, draft: _draft, preserveView: true);
      });

  void _show(
    File? source,
    RenderedScore? score,
    int trackIndex, {
    _PreviewPage? image,
    RhythmDraft? draft,
    bool preserveView = false,
  }) {
    if (!mounted) return;
    _source = source;
    _score = score;
    _draft = draft;
    _trackIndex = trackIndex;
    _pages = image == null ? _renderedPages(score) : [image];
    if (!preserveView) {
      _layout = null;
      final view = widget.log.scoreView(widget.project, widget.item);
      _zoom = view?.scale;
      _tilePages = view?.tilePages ?? false;
      _scrollOffset = Offset.zero;
      _fitShortcut = null;
    }
  }

  String _notationLabel(ScoreNotation notation) => switch (notation) {
    ScoreNotation.standard => '五线谱',
    ScoreNotation.tablature => '六线谱',
    ScoreNotation.combined => '五线谱 + 六线谱',
  };

  IconData _notationIcon(ScoreNotation notation) => switch (notation) {
    ScoreNotation.standard => Icons.music_note_outlined,
    ScoreNotation.tablature => Icons.view_headline_rounded,
    ScoreNotation.combined => Icons.library_music_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final recording = widget.recording;
    return recording == null
        ? _buildCard()
        : ValueListenableBuilder<bool>(
            valueListenable: recording,
            builder: (_, _, _) => _buildCard(),
          );
  }

  Widget _buildCard() => Card(
    clipBehavior: Clip.antiAlias,
    child: FutureBuilder<void>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const Center(child: Text('无法读取谱例'));
        }
        return Column(
          children: [
            if (_hasContent) _toolbar(context),
            if (widget.practiceSettings case final settings? when _hasContent)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    '节拍器 ${settings.bpm.toStringAsFixed(settings.bpm % 1 == 0 ? 0 : 1)} BPM · '
                    '${settings.beatsPerBar}/${settings.beatUnit}',
                  ),
                ),
              ),
            if (_error case final message?) _errorBanner(context, message),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (!_hasContent)
                    _empty()
                  else if (_pages.isEmpty)
                    Center(
                      child: _tool(
                        Icons.refresh,
                        '重新加载谱面',
                        _working ? null : () => _selectTrack(_trackIndex),
                      ),
                    )
                  else
                    _preview(),
                  if (_working)
                    const Align(
                      alignment: Alignment.topCenter,
                      child: LinearProgressIndicator(),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _empty() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.library_music_outlined, size: 44),
        const SizedBox(height: 12),
        Text(widget.editable ? '添加练习谱例' : '暂无谱面'),
        if (widget.editable && widget.showDropHint) const Text('也可将谱例文件拖到这里'),
        if (widget.editable && widget.project.isQuickStart)
          TextButton.icon(
            onPressed: _working ? null : _import,
            icon: const Icon(Icons.file_upload_outlined),
            label: const Text('上传谱面'),
          )
        else if (widget.editable)
          Wrap(spacing: 8, children: _entryActions()),
      ],
    ),
  );

  Widget _tool(
    IconData icon,
    String tooltip,
    VoidCallback? onPressed, {
    bool? selected,
  }) => IconButton(
    icon: Icon(icon),
    isSelected: selected,
    tooltip: tooltip,
    iconSize: 19,
    visualDensity: VisualDensity.compact,
    style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    onPressed: onPressed,
  );

  List<Widget> _entryActions() => [
    _tool(
      Icons.file_upload_outlined,
      _hasContent ? '替换谱例' : '添加谱例',
      _working ? null : _import,
    ),
    if (_draft != null)
      _tool(
        Icons.edit_outlined,
        '编辑节奏',
        _working ? null : () => _editRhythm(replace: true),
      )
    else
      _tool(
        Icons.playlist_add,
        _hasContent ? '改为节奏型' : '新建节奏',
        _working ? null : () => _editRhythm(),
      ),
  ];

  Widget _toolbar(BuildContext context) {
    final score = _score;
    final colors = Theme.of(context).colorScheme;
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.editable) ..._entryActions(),
        if (score != null && score.tracks.length > 1)
          PopupMenuButton<int>(
            tooltip: '切换轨道 · ${_trackName(score, _trackIndex)}',
            icon: const Icon(Icons.layers_outlined, size: 19),
            padding: EdgeInsets.zero,
            enabled: !_working,
            initialValue: _trackIndex,
            onSelected: (index) {
              if (index != _trackIndex) _selectTrack(index);
            },
            itemBuilder: (context) => [
              for (final track in score.tracks)
                CheckedPopupMenuItem(
                  value: track.index,
                  checked: track.index == _trackIndex,
                  child: Text(track.name),
                ),
            ],
          ),
        if (_draft == null &&
            score != null &&
            score.tracks.any(
              (track) => track.index == _trackIndex && track.hasTab,
            ))
          for (final notation in ScoreNotation.values)
            _tool(
              _notationIcon(notation),
              _notationLabel(notation),
              _working
                  ? null
                  : () {
                      if (score.notation != notation) _selectNotation(notation);
                    },
              selected: score.notation == notation,
            ),
      ],
    );
    final viewTools = Wrap(
      alignment: WrapAlignment.end,
      children: [
        _tool(
          Icons.zoom_out,
          '缩小谱面',
          _zoomLocked ? null : () => _changeZoom(factor: 1 / 1.25),
        ),
        _tool(
          Icons.zoom_in,
          '放大谱面',
          _zoomLocked ? null : () => _changeZoom(factor: 1.25),
        ),
        _tool(
          Icons.fit_screen_outlined,
          '适应整页',
          _zoomLocked ? null : () => _changeZoom(fit: _FitShortcut.page),
        ),
        _tool(
          Icons.width_full_outlined,
          '适应宽度',
          _zoomLocked ? null : () => _changeZoom(fit: _FitShortcut.width),
        ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(flex: 3, child: actions),
          if (_pages.isNotEmpty)
            Flexible(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                widthFactor: 1,
                child: viewTools,
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorBanner(BuildContext context, String message) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
    child: Tooltip(
      message: message,
      child: Text(
        message,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );

  void _changeZoom({double? factor, _FitShortcut? fit}) {
    if (_zoomLocked) return;
    final layout = _layout;
    if (layout == null) return;
    final index = layout.anchorAt(_scrollOffset.dy).index;
    final pageFit = _ScoreLayout.fitPage(layout.viewport, _pages[index].size);
    final widthFit = layout.viewport.width / _pages[index].size.width;
    setState(() {
      _zoom = factor == null
          ? (fit == _FitShortcut.width ? widthFit : pageFit)
          : (layout.scale * factor).clamp(
              math.min(pageFit / 4, layout.scale),
              math.max(widthFit * 5, layout.scale),
            );
      _fitShortcut = fit;
      _tilePages = fit == _FitShortcut.page;
    });
    unawaited(
      widget.log
          .saveScoreView(widget.project, widget.item, (
            scale: _zoom!,
            tilePages: _tilePages,
          ))
          .catchError((Object error) {
            if (mounted) setState(() => _error = '无法保存谱面缩放：${_message(error)}');
          }),
    );
  }

  Widget _preview() => LayoutBuilder(
    builder: (context, constraints) {
      final viewport = constraints.biggest;
      if (viewport.isEmpty) return const SizedBox.shrink();
      final previous = _layout;
      final zoom = _zoom ?? _ScoreLayout.fitPage(viewport, _pages.first.size);
      if (previous == null ||
          previous.pages != _pages ||
          previous.viewport != viewport ||
          previous.scale != zoom ||
          _fitShortcut != null) {
        final layout = _ScoreLayout(
          _pages,
          viewport,
          zoom,
          tilePages: _tilePages,
        );
        final anchor =
            previous?.anchorAt(_scrollOffset.dy) ?? (index: 0, fraction: .5);
        final horizontalAnchor = previous == null || _fitShortcut != null
            ? 0.0
            : (_scrollOffset.dx -
                      (previous.contentWidth - previous.viewport.width) / 2) /
                  previous.scale;
        _scrollOffset = Offset(
          ((layout.contentWidth - viewport.width) / 2 + horizontalAnchor * zoom)
              .clamp(0.0, layout.contentWidth - viewport.width),
          layout.offsetAt(
            _fitShortcut == _FitShortcut.page
                ? (index: anchor.index, fraction: .5)
                : anchor,
          ),
        );
        _layout = layout;
        _zoom = zoom;
        _fitShortcut = null;
        widget.onScaleChanged?.call(zoom);
      }
      final layout = _layout!;
      return Listener(
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent ||
              !HardwareKeyboard.instance.isControlPressed ||
              event.scrollDelta.dy == 0) {
            return;
          }
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {
            event.respond(allowPlatformDefault: false);
            _changeZoom(factor: event.scrollDelta.dy < 0 ? 1.25 : 1 / 1.25);
          });
        },
        child: _ScorePages(
          key: ObjectKey(layout),
          layout: layout,
          initialOffset: _scrollOffset,
          onScroll: (metrics) {
            if (_layout != layout) return;
            _scrollOffset = metrics.axis == Axis.vertical
                ? Offset(_scrollOffset.dx, metrics.pixels)
                : Offset(metrics.pixels, _scrollOffset.dy);
          },
        ),
      );
    },
  );
}

class _ScoreLayout {
  _ScoreLayout(this.pages, this.viewport, this.scale, {required bool tilePages})
    : contentWidth = viewport.width {
    final sizes = [
      for (final page in pages)
        page.size *
            (tilePages ? math.min(scale, fitPage(viewport, page.size)) : scale),
    ];
    var first = 0;
    while (first < sizes.length) {
      var end = first + 1;
      var width = sizes[first].width;
      var height = math.max(viewport.height, sizes[first].height);
      while (tilePages &&
          end < sizes.length &&
          width + gap + sizes[end].width <= viewport.width) {
        width += gap + sizes[end].width;
        height = math.max(height, sizes[end].height);
        end++;
      }
      final trailingGap = end < sizes.length ? gap : 0.0;
      bands.add((
        first: first,
        end: end,
        top: contentHeight,
        extent: height + trailingGap,
        gap: trailingGap,
      ));
      for (var index = first; index < end; index++) {
        final size = sizes[index];
        rows.add((
          imageTop: contentHeight + (height - size.height) / 2,
          size: size,
        ));
      }
      contentHeight += height + trailingGap;
      contentWidth = math.max(contentWidth, width);
      first = end;
    }
  }

  static const gap = 12.0;
  final List<_PreviewPage> pages;
  final Size viewport;
  final double scale;
  final rows = <({double imageTop, Size size})>[];
  final bands =
      <({int first, int end, double top, double extent, double gap})>[];
  double contentWidth;
  double contentHeight = 0;

  static double fitPage(Size viewport, Size page) =>
      math.min(viewport.width / page.width, viewport.height / page.height);

  _PageAnchor anchorAt(double offset) {
    final center = offset + viewport.height / 2;
    final index = bands.indexWhere((band) => center < band.top + band.extent);
    final page = (index < 0 ? bands.last : bands[index]).first;
    final row = rows[page];
    return (
      index: page,
      fraction: ((center - row.imageTop) / row.size.height).clamp(0.0, 1.0),
    );
  }

  double offsetAt(_PageAnchor anchor) {
    final row = rows[math.min(anchor.index, rows.length - 1)];
    return (row.imageTop +
            row.size.height * anchor.fraction -
            viewport.height / 2)
        .clamp(0.0, contentHeight - viewport.height);
  }
}

class _ScorePages extends StatefulWidget {
  const _ScorePages({
    super.key,
    required this.layout,
    required this.initialOffset,
    required this.onScroll,
  });

  final _ScoreLayout layout;
  final Offset initialOffset;
  final ValueChanged<ScrollMetrics> onScroll;

  @override
  State<_ScorePages> createState() => _ScorePagesState();
}

class _ScorePagesState extends State<_ScorePages> {
  late final _vertical = ScrollController(
    initialScrollOffset: widget.initialOffset.dy,
    keepScrollOffset: false,
  );
  late final _horizontal = ScrollController(
    initialScrollOffset: widget.initialOffset.dx,
    keepScrollOffset: false,
  );

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final pages = ListView.builder(
      physics: const _ScoreScrollPhysics(),
      controller: _vertical,
      padding: EdgeInsets.zero,
      itemCount: layout.bands.length,
      itemExtentBuilder: (index, _) => layout.bands[index].extent,
      itemBuilder: (context, index) {
        final band = layout.bands[index];
        return Padding(
          padding: EdgeInsets.only(bottom: band.gap),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: _ScoreLayout.gap,
            children: [
              for (var page = band.first; page < band.end; page++)
                SizedBox.fromSize(
                  size: layout.rows[page].size,
                  child: Image(
                    image: layout.pages[page].image,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                    semanticLabel: layout.pages[page].label,
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('无法显示这张谱例')),
                  ),
                ),
            ],
          ),
        );
      },
    );
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) {
          widget.onScroll(notification.metrics);
          return false;
        },
        child: Scrollbar(
          controller: _vertical,
          notificationPredicate: (notification) =>
              notification.metrics.axis == Axis.vertical,
          child: layout.contentWidth <= layout.viewport.width
              ? pages
              : Scrollbar(
                  controller: _horizontal,
                  thumbVisibility: true,
                  notificationPredicate: (notification) =>
                      notification.metrics.axis == Axis.horizontal,
                  child: SingleChildScrollView(
                    physics: const _ScoreScrollPhysics(),
                    scrollDirection: Axis.horizontal,
                    controller: _horizontal,
                    child: SizedBox(width: layout.contentWidth, child: pages),
                  ),
                ),
        ),
      ),
    );
  }
}

class _ScoreScrollPhysics extends ScrollPhysics {
  const _ScoreScrollPhysics({super.parent});

  @override
  _ScoreScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _ScoreScrollPhysics(parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      !HardwareKeyboard.instance.isControlPressed &&
      super.shouldAcceptUserOffset(position);
}
