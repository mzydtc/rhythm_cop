import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/rhythm_draft.dart';
import '../models/rhythm_note_edits.dart';
import '../models/rhythm_score.dart';
import '../services/musicxml_score_loader.dart';
import '../services/rhythm_draft_codec.dart';
import 'rhythm_note_lane.dart';

Future<RhythmDraft?> showRhythmEditor(
  BuildContext context, {
  RhythmDraft? initial,
}) => showDialog<RhythmDraft>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _RhythmEditor(initial: initial ?? RhythmDraft.empty()),
);

class _RhythmEditor extends StatefulWidget {
  const _RhythmEditor({required this.initial});

  final RhythmDraft initial;

  @override
  State<_RhythmEditor> createState() => _RhythmEditorState();
}

class _RhythmEditorState extends State<_RhythmEditor> {
  late final _title = TextEditingController(text: widget.initial.title);
  late final _bars = widget.initial.bars.toList();
  int _barIndex = 0;
  int _voiceIndex = 0;
  int? _eventIndex;
  int? _rangeEnd;
  bool _selectingRange = false;
  int _dots = 0;
  String? _error;

  RhythmDraftBar get _bar => _bars[_barIndex];
  List<RhythmDraftEvent> get _events => _bar.voices[_voiceIndex];
  List<RhythmDraftEvent>? get _nextVoice =>
      _bars.elementAtOrNull(_barIndex + 1)?.voices.elementAtOrNull(_voiceIndex);

  ({int first, int last})? get _selection {
    final anchor = _eventIndex;
    if (anchor == null) return null;
    final end = _rangeEnd ?? anchor;
    return (first: math.min(anchor, end), last: math.max(anchor, end));
  }

  void _clearSelection() {
    _eventIndex = null;
    _rangeEnd = null;
  }

  void _selectEvent(int index) => _change(() {
    if (_eventIndex != null &&
        (_selectingRange || HardwareKeyboard.instance.isShiftPressed)) {
      _rangeEnd = index;
    } else {
      _eventIndex = index;
      _rangeEnd = null;
    }
  });

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _change(VoidCallback operation) => setState(() {
    operation();
    _error = null;
  });

  void _selectBar(int index) {
    _barIndex = index;
    _voiceIndex = math.min(_voiceIndex, _bar.voices.length - 1);
    _clearSelection();
  }

  void _insertBars(List<RhythmDraftBar> bars) {
    final index = _barIndex + 1;
    _change(() {
      _bars.insertAll(index, bars);
      _selectBar(index);
    });
  }

  void _addBar() => _insertBars([
    RhythmDraftBar(
      groups: _bar.groups,
      beatUnit: _bar.beatUnit,
      voices: List.generate(_bar.voices.length, (_) => []),
    ),
  ]);

  void _moveBar(int offset) => _change(() {
    final destination = _barIndex + offset;
    _bars.insert(destination, _bars.removeAt(_barIndex));
    _selectBar(destination);
  });

  Future<void> _copyRange() async {
    final result = await showDialog<({int start, int end, int count})>(
      context: context,
      builder: (_) =>
          _CopyRangeDialog(length: _bars.length, after: _barIndex + 1),
    );
    if (!mounted || result == null) return;
    final bars = _bars.sublist(result.start - 1, result.end);
    _insertBars([for (var i = 0; i < result.count; i++) ...bars]);
  }

  Future<void> _editBar() async {
    final result = await showDialog<RhythmDraftBar>(
      context: context,
      builder: (_) => _BarDialog(bar: _bar),
    );
    if (!mounted || result == null) return;
    _change(() => _bars[_barIndex] = result);
  }

  void _setVoices(List<List<RhythmDraftEvent>> voices, {int? atBar}) {
    final index = atBar ?? _barIndex;
    final bar = _bars[index];
    _bars[index] = RhythmDraftBar(
      groups: bar.groups,
      beatUnit: bar.beatUnit,
      voices: voices,
      bpm: bar.bpm,
      length: bar.length,
    );
  }

  void _setEvents(List<RhythmDraftEvent> events) {
    _setVoices(_bar.voices.toList()..[_voiceIndex] = events);
  }

  void _insertEvents(List<RhythmDraftEvent> events) {
    if (_events.length + events.length > RhythmDraftBar.maxEventsPerVoice) {
      setState(() => _error = '单个声部的事件数量超限');
      return;
    }
    final at = (_selection?.last ?? _events.length - 1) + 1;
    _change(() {
      _setEvents(_events.toList()..insertAll(at, events));
      _eventIndex = at + events.length - 1;
      _rangeEnd = null;
    });
  }

  Future<void> _editEvent([int? index]) async {
    final result = await showDialog<({RhythmDraftEvent event, int count})>(
      context: context,
      builder: (_) => _EventDialog(
        initial: index == null
            ? RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.eighth,
                dots: _dots,
                actual: 3,
                normal: 2,
              )
            : _events[index],
        inserting: index == null,
      ),
    );
    if (!mounted || result == null) return;
    if (index == null) {
      _insertEvents(List.filled(result.count, result.event));
    } else {
      _change(() {
        _setEvents(_events.toList()..[index] = result.event);
        _eventIndex = index;
        _rangeEnd = null;
      });
    }
  }

  void _moveEvent(int index, int offset) => _change(() {
    final events = _events.toList();
    final event = events.removeAt(index);
    events.insert(index + offset, event);
    _setEvents(events);
    _eventIndex = index + offset;
    _rangeEnd = null;
  });

  void _transformSelection(
    List<RhythmDraftEvent> Function(int first, int last) transform,
  ) {
    final selection = _selection;
    if (selection == null) return;
    try {
      final events = transform(selection.first, selection.last);
      _change(() => _setEvents(events));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  void _toggleTie() {
    final selection = _selection;
    if (selection == null) return;
    final nextVoice = _nextVoice;
    if (selection.first == selection.last &&
        selection.last == _events.length - 1 &&
        nextVoice != null &&
        nextVoice.isNotEmpty) {
      try {
        const zero = (numerator: 0, denominator: 1);
        final used = _events.fold(zero, (sum, event) => sum + event.duration);
        if (used.compareTo(_bar.duration) != 0) {
          throw const FormatException('跨小节延音需要两个相接的音符。');
        }
        final linked = toggleRhythmTie([_events.last, nextVoice.first], 0, 1);
        _change(() {
          final voices = _bars[_barIndex + 1].voices.toList();
          voices[_voiceIndex] = nextVoice.toList()..[0] = linked.last;
          _setVoices(voices, atBar: _barIndex + 1);
        });
      } on FormatException catch (error) {
        setState(() => _error = error.message);
      } on ArgumentError {
        setState(() => _error = '当前小节的时值无法组合。');
      }
      return;
    }
    _transformSelection((first, last) => toggleRhythmTie(_events, first, last));
  }

  void _applyTuplet(int actual, int normal) => _transformSelection(
    (first, last) =>
        applyRhythmTuplet(_events, first, last, actual: actual, normal: normal),
  );

  Future<void> _customTuplet(int count) async {
    final normal = await showDialog<int>(
      context: context,
      builder: (_) => _TupletRatioDialog(actual: count),
    );
    if (mounted && normal != null) _applyTuplet(count, normal);
  }

  void _save() {
    try {
      final draft = RhythmDraft(
        title: _title.text.trim(),
        bars: _bars.toList(),
      );
      final musicXml = const RhythmDraftCodec().encode(draft);
      const MusicXmlScoreCompiler().parse(musicXml);
      Navigator.pop(context, draft);
    } catch (error) {
      setState(
        () => _error = switch (error) {
          FormatException(:final message) => message,
          ArgumentError(:final message) => message.toString(),
          _ => error.toString(),
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(20),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 1100,
      height: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            child: TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: '节奏谱例名称'),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => constraints.maxWidth >= 720
                  ? Row(
                      children: [
                        SizedBox(width: 216, child: _barList(vertical: true)),
                        const VerticalDivider(width: 1),
                        Expanded(child: _voiceEditor()),
                      ],
                    )
                  : Column(
                      children: [
                        _barList(vertical: false),
                        const Divider(height: 1),
                        Expanded(child: _voiceEditor()),
                      ],
                    ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error ?? '',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('rhythm-editor-save'),
                  onPressed: _save,
                  child: const Text('保存谱例'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _barList({required bool vertical}) {
    final canAdd = _bars.length < RhythmDraft.maxBars;
    final toolbar = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: '添加小节',
          onPressed: canAdd ? _addBar : null,
          icon: const Icon(Icons.add),
        ),
        IconButton(
          tooltip: '复制小节',
          onPressed: canAdd ? () => _insertBars([_bar]) : null,
          icon: const Icon(Icons.content_copy),
        ),
        IconButton(
          tooltip: '复制小节区间',
          onPressed: canAdd ? _copyRange : null,
          icon: const Icon(Icons.repeat),
        ),
        IconButton(
          tooltip: '前移小节',
          onPressed: _barIndex > 0 ? () => _moveBar(-1) : null,
          icon: const Icon(Icons.arrow_upward),
        ),
        IconButton(
          tooltip: '后移小节',
          onPressed: _barIndex + 1 < _bars.length ? () => _moveBar(1) : null,
          icon: const Icon(Icons.arrow_downward),
        ),
        IconButton(
          tooltip: '删除小节',
          onPressed: _bars.length > 1
              ? () => _change(() {
                  _bars.removeAt(_barIndex);
                  _selectBar(math.min(_barIndex, _bars.length - 1));
                })
              : null,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
    Widget buildBar(BuildContext context, int index) {
      final bar = _bars[index];
      final label = '第 ${index + 1} 小节';
      if (!vertical) {
        return ChoiceChip(
          label: Text('$label · ${_meter(bar)}'),
          selected: _barIndex == index,
          onSelected: (_) => _change(() => _selectBar(index)),
        );
      }
      return ListTile(
        dense: true,
        selected: _barIndex == index,
        title: Text(label),
        subtitle: Text(_meter(bar)),
        onTap: () => _change(() => _selectBar(index)),
      );
    }

    final bars = ListView.separated(
      padding: vertical
          ? const EdgeInsets.fromLTRB(8, 0, 8, 8)
          : const EdgeInsets.symmetric(horizontal: 12),
      scrollDirection: vertical ? Axis.vertical : Axis.horizontal,
      itemCount: _bars.length,
      itemBuilder: buildBar,
      separatorBuilder: (_, _) =>
          vertical ? const SizedBox(height: 2) : const SizedBox(width: 8),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: toolbar,
        ),
        if (vertical)
          Expanded(child: bars)
        else
          SizedBox(height: 48, child: bars),
      ],
    );
  }

  Widget _voiceEditor() {
    final used = _events.fold(
      0.0,
      (time, event) => time + event.duration.asDouble,
    );
    final length = _bar.duration.asDouble;
    final overflow = used > length + 1e-8;
    final theme = Theme.of(context);
    final selection = _selection;
    return ListView(
      key: ValueKey((_barIndex, _voiceIndex)),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('第 ${_barIndex + 1} 小节', style: theme.textTheme.titleMedium),
            Tooltip(
              message: '设置拍号、速度和弱起',
              child: OutlinedButton(
                onPressed: _editBar,
                child: Text(_meter(_bar)),
              ),
            ),
            if (_bar.bpm case final bpm?)
              Text('${_beat(bpm)} BPM', style: theme.textTheme.bodySmall),
            Text(
              '${_beat(used)} / ${_beat(length)} 四分拍'
              '${overflow ? ' · 超出小节' : ''}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: overflow ? theme.colorScheme.error : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (var i = 0; i < _bar.voices.length; i++)
              ChoiceChip(
                label: Text('声部 ${i + 1}'),
                selected: i == _voiceIndex,
                onSelected: (_) => _change(() {
                  _voiceIndex = i;
                  _clearSelection();
                }),
              ),
            IconButton(
              tooltip: '添加声部',
              onPressed: _bar.voices.length < RhythmDraftBar.maxVoices
                  ? () => _change(() {
                      _setVoices([..._bar.voices, []]);
                      _voiceIndex = _bar.voices.length - 1;
                      _clearSelection();
                    })
                  : null,
              icon: const Icon(Icons.add),
            ),
            IconButton(
              tooltip: '删除当前声部',
              onPressed: _bar.voices.length > 1
                  ? () => _change(() {
                      _setVoices(_bar.voices.toList()..removeAt(_voiceIndex));
                      _voiceIndex = math.min(
                        _voiceIndex,
                        _bar.voices.length - 1,
                      );
                      _clearSelection();
                    })
                  : null,
              icon: const Icon(Icons.remove),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('输入附点'),
            _dotChoices(_dots, (value) => _change(() => _dots = value)),
          ],
        ),
        const SizedBox(height: 6),
        _symbolPalette('音符', RhythmEventKind.attack),
        const SizedBox(height: 6),
        _symbolPalette('休止符', RhythmEventKind.rest),
        const SizedBox(height: 10),
        RhythmNoteLane(
          events: _events,
          bar: _bar,
          tiesToNext:
              (used - length).abs() < 1e-8 &&
              _events.lastOrNull?.kind != RhythmEventKind.rest &&
              _nextVoice?.firstOrNull?.kind == RhythmEventKind.tie,
          selected: {
            if (selection != null)
              for (var i = selection.first; i <= selection.last; i++) i,
          },
          onSelect: _selectEvent,
          onTail: () => _change(_clearSelection),
        ),
        const SizedBox(height: 8),
        _selectionActions(selection),
        const SizedBox(height: 16),
        _insertToolbar(),
      ],
    );
  }

  Widget _selectionActions(({int first, int last})? selection) {
    final count = selection == null ? 0 : selection.last - selection.first + 1;
    final normal = switch (count) {
      3 => 2,
      5 || 7 => 4,
      _ => null,
    };
    final single = count == 1 ? selection!.first : null;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilterChip(
          key: const ValueKey('rhythm-editor-multi-select'),
          label: const Text('连续多选'),
          tooltip: '选中两端音符，或按住 Shift 选中一段',
          selected: _selectingRange,
          onSelected: (value) => _change(() {
            _selectingRange = value;
            if (!value) _rangeEnd = null;
          }),
        ),
        if (selection != null) ...[
          OutlinedButton.icon(
            key: const ValueKey('rhythm-editor-tie'),
            onPressed: _toggleTie,
            icon: const Icon(Icons.link),
            label: const Text('延音线'),
          ),
          if (normal != null)
            OutlinedButton(
              key: const ValueKey('rhythm-editor-apply-tuplet'),
              onPressed: () => _applyTuplet(count, normal),
              child: Text('$count:$normal 连音'),
            ),
          if (count >= 2 && count <= RhythmDraftEvent.maxTupletCount)
            TextButton(
              onPressed: () => _customTuplet(count),
              child: const Text('连音比例…'),
            ),
          if (_events
              .getRange(selection.first, selection.last + 1)
              .any((event) => event.actual != event.normal))
            TextButton(
              onPressed: () => _transformSelection(
                (first, last) => clearRhythmTuplet(_events, first, last),
              ),
              child: const Text('取消连音'),
            ),
          if (single != null) ...[
            TextButton(
              onPressed: () => _editEvent(single),
              child: const Text('改时值…'),
            ),
            IconButton(
              tooltip: '前移事件',
              onPressed: single > 0 ? () => _moveEvent(single, -1) : null,
              icon: const Icon(Icons.arrow_back),
            ),
            IconButton(
              tooltip: '后移事件',
              onPressed: single + 1 < _events.length
                  ? () => _moveEvent(single, 1)
                  : null,
              icon: const Icon(Icons.arrow_forward),
            ),
          ],
          IconButton(
            tooltip: '删除所选',
            onPressed: () => _change(() {
              _setEvents(
                _events.toList()
                  ..removeRange(selection.first, selection.last + 1),
              );
              _clearSelection();
            }),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ],
    );
  }

  Widget _insertToolbar() {
    const eighth = RhythmDraftEvent(
      kind: RhythmEventKind.attack,
      value: RhythmNoteValue.eighth,
    );
    const sixteenth = RhythmDraftEvent(
      kind: RhythmEventKind.attack,
      value: RhythmNoteValue.sixteenth,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('节奏型'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _patternButton('两个八分', const [eighth, eighth]),
            _patternButton('四个十六分', List.filled(4, sixteenth)),
            _patternButton('附点八分 + 十六分', const [
              RhythmDraftEvent(
                kind: RhythmEventKind.attack,
                value: RhythmNoteValue.eighth,
                dots: 1,
              ),
              sixteenth,
            ]),
            _patternButton(
              '三连音',
              _eighthTuplet(3, 2),
              key: const ValueKey('rhythm-editor-triplet'),
            ),
            _patternButton(
              '五连音',
              _eighthTuplet(5, 4),
              key: const ValueKey('rhythm-editor-quintuplet'),
            ),
            _patternButton('七连音', _eighthTuplet(7, 4)),
            TextButton(
              key: const ValueKey('rhythm-editor-custom-group'),
              onPressed: _events.length < RhythmDraftBar.maxEventsPerVoice
                  ? () => _editEvent()
                  : null,
              child: const Text('自定义节奏型…'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _symbolPalette(String title, RhythmEventKind kind) {
    final note = kind == RhythmEventKind.attack;
    final canInsert = _events.length < RhythmDraftBar.maxEventsPerVoice;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(width: 44, child: Text(title)),
        for (final value in RhythmNoteValue.values)
          IconButton.outlined(
            key: ValueKey(
              note && value == RhythmNoteValue.quarter
                  ? 'rhythm-editor-add-event'
                  : 'rhythm-editor-${note ? 'note' : 'rest'}-${value.name}',
            ),
            tooltip:
                '插入${note ? _value(value) : _value(value).replaceAll('音符', '休止符')}',
            visualDensity: VisualDensity.compact,
            onPressed: canInsert
                ? () => _insertEvents([
                    RhythmDraftEvent(kind: kind, value: value, dots: _dots),
                  ])
                : null,
            icon: RhythmNoteSymbol(
              event: RhythmDraftEvent(kind: kind, value: value, dots: _dots),
            ),
          ),
      ],
    );
  }

  List<RhythmDraftEvent> _eighthTuplet(int actual, int normal) => List.filled(
    actual,
    RhythmDraftEvent(
      kind: RhythmEventKind.attack,
      value: RhythmNoteValue.eighth,
      actual: actual,
      normal: normal,
    ),
  );

  Widget _patternButton(
    String label,
    List<RhythmDraftEvent> events, {
    Key? key,
  }) => OutlinedButton(
    key: key,
    onPressed:
        _events.length + events.length <= RhythmDraftBar.maxEventsPerVoice
        ? () => _insertEvents(events)
        : null,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final event in events)
          RhythmNoteSymbol(event: event, size: events.length > 4 ? 14 : 18),
        const SizedBox(width: 4),
        Text(label),
      ],
    ),
  );
}

class _EventDialog extends StatefulWidget {
  const _EventDialog({required this.initial, required this.inserting});

  final RhythmDraftEvent initial;
  final bool inserting;

  @override
  State<_EventDialog> createState() => _EventDialogState();
}

enum _DurationMode { regular, tuplet, fraction }

class _EventDialogState extends State<_EventDialog> {
  final _form = GlobalKey<FormState>();
  late var _kindValue = widget.initial.kind;
  late var _noteValue = widget.initial.value;
  late var _dots = widget.initial.dots;
  late var _mode = widget.initial.customDuration != null
      ? _DurationMode.fraction
      : widget.initial.actual != widget.initial.normal
      ? _DurationMode.tuplet
      : _DurationMode.regular;
  late var _group = widget.inserting && _mode == _DurationMode.tuplet;
  late var _actual = '${widget.initial.actual}';
  late var _normal = '${widget.initial.normal}';
  late var _custom = widget.initial.customDuration == null
      ? ''
      : _fraction(widget.initial.customDuration!);

  void _apply() {
    if (!_form.currentState!.validate()) return;
    final event = RhythmDraftEvent(
      kind: _kindValue,
      value: _noteValue,
      dots: _dots,
      actual: _mode == _DurationMode.tuplet ? int.parse(_actual.trim()) : 1,
      normal: _mode == _DurationMode.tuplet ? int.parse(_normal.trim()) : 1,
      customDuration: _mode == _DurationMode.fraction
          ? _parseFraction(_custom)
          : null,
    );
    Navigator.pop(context, (
      event: event,
      count: _mode == _DurationMode.tuplet && _group ? event.actual : 1,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.inserting ? '插入节奏' : '编辑节奏事件'),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final kind in RhythmEventKind.values)
                    ChoiceChip(
                      avatar: RhythmNoteSymbol(
                        event: RhythmDraftEvent(kind: kind),
                        size: 20,
                      ),
                      label: Text(_kind(kind)),
                      selected: _kindValue == kind,
                      onSelected: (_) => setState(() => _kindValue = kind),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final (mode, label) in const [
                    (_DurationMode.regular, '常规时值'),
                    (_DurationMode.tuplet, '连音比例'),
                    (_DurationMode.fraction, '自定义分数'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _mode == mode,
                      onSelected: (_) => setState(() => _mode = mode),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (_mode == _DurationMode.fraction)
                TextFormField(
                  initialValue: _custom,
                  decoration: const InputDecoration(
                    labelText: '时长（四分拍）',
                    helperText: '例如 1/3 或 5/12',
                  ),
                  onChanged: (value) => _custom = value,
                  validator: (value) =>
                      _parseFraction(value ?? '') == null ? '请输入正整数或正分数' : null,
                )
              else ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final value in RhythmNoteValue.values)
                      IconButton.outlined(
                        tooltip: _value(value),
                        isSelected: _noteValue == value,
                        onPressed: () => setState(() => _noteValue = value),
                        icon: RhythmNoteSymbol(
                          event: RhythmDraftEvent(
                            kind: _kindValue,
                            value: value,
                            dots: _dots,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                _dotChoices(_dots, (value) => setState(() => _dots = value)),
              ],
              if (_mode == _DurationMode.tuplet) ...[
                Row(
                  children: [
                    Expanded(
                      child: _integerField(
                        '实际音数',
                        _actual,
                        RhythmDraftEvent.maxTupletCount,
                        (value) => _actual = value,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _integerField(
                        '占用音数',
                        _normal,
                        RhythmDraftEvent.maxTupletCount,
                        (value) => _normal = value,
                      ),
                    ),
                  ],
                ),
                if (widget.inserting)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('一次插入整组'),
                    value: _group,
                    onChanged: (value) => setState(() => _group = value!),
                  ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _apply,
        child: Text(widget.inserting ? '插入' : '应用'),
      ),
    ],
  );
}

class _TupletRatioDialog extends StatefulWidget {
  const _TupletRatioDialog({required this.actual});

  final int actual;

  @override
  State<_TupletRatioDialog> createState() => _TupletRatioDialogState();
}

class _TupletRatioDialogState extends State<_TupletRatioDialog> {
  final _form = GlobalKey<FormState>();
  late String _normal = '${widget.actual - 1}';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('设置 ${widget.actual} 个音符的连音比例'),
    content: Form(
      key: _form,
      child: _integerField(
        '占用音数',
        _normal,
        RhythmDraftEvent.maxTupletCount,
        (value) => _normal = value,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, int.parse(_normal.trim()));
          }
        },
        child: const Text('应用'),
      ),
    ],
  );
}

class _BarDialog extends StatefulWidget {
  const _BarDialog({required this.bar});

  final RhythmDraftBar bar;

  @override
  State<_BarDialog> createState() => _BarDialogState();
}

class _BarDialogState extends State<_BarDialog> {
  final _form = GlobalKey<FormState>();
  late var _signature = _meter(widget.bar);
  late var _tempo = widget.bar.bpm?.toString() ?? '';
  late var _length = widget.bar.length == null
      ? ''
      : _fraction(widget.bar.length!);

  void _apply() {
    if (!_form.currentState!.validate()) return;
    final meter = _parseMeter(_signature)!;
    Navigator.pop(
      context,
      RhythmDraftBar(
        groups: meter.groups,
        beatUnit: meter.beatUnit,
        voices: widget.bar.voices,
        bpm: double.tryParse(_tempo.trim()),
        length: _parseFraction(_length),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('小节设置'),
    content: SizedBox(
      width: 360,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: _signature,
                decoration: const InputDecoration(
                  labelText: '拍号',
                  helperText: '例如 4/4 或 3+2+2/8',
                ),
                onChanged: (value) => _signature = value,
                validator: (value) =>
                    _parseMeter(value ?? '') == null ? '请输入有效的拍号' : null,
              ),
              TextFormField(
                initialValue: _tempo,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '速度（BPM）',
                  helperText: '留空时沿用前一小节',
                ),
                onChanged: (value) => _tempo = value,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  final bpm = double.tryParse(value.trim());
                  return bpm == null ||
                          !bpm.isFinite ||
                          bpm < 1 ||
                          bpm > RhythmDraftBar.maxBpm
                      ? '请输入 1 至 999 之间的速度'
                      : null;
                },
              ),
              TextFormField(
                initialValue: _length,
                decoration: const InputDecoration(
                  labelText: '缩短小节（四分拍）',
                  helperText: '弱起可填写分数，留空用完整拍号',
                ),
                onChanged: (value) => _length = value,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  final length = _parseFraction(value);
                  final meter = _parseMeter(_signature);
                  if (length == null) return '请输入正整数或正分数';
                  if (meter == null) return null;
                  final capacity = (
                    numerator: meter.groups.fold<int>(0, (a, b) => a + b) * 4,
                    denominator: meter.beatUnit,
                  );
                  return length.compareTo(capacity) > 0 ? '时长不能超过完整小节' : null;
                },
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _apply, child: const Text('应用')),
    ],
  );
}

class _CopyRangeDialog extends StatefulWidget {
  const _CopyRangeDialog({required this.length, required this.after});

  final int length;
  final int after;

  @override
  State<_CopyRangeDialog> createState() => _CopyRangeDialogState();
}

class _CopyRangeDialogState extends State<_CopyRangeDialog> {
  final _form = GlobalKey<FormState>();
  late var _start = '${widget.after}';
  late var _end = '${widget.after}';
  var _count = '1';
  String? _error;

  void _apply() {
    if (!_form.currentState!.validate()) return;
    final start = int.parse(_start.trim());
    final end = int.parse(_end.trim());
    final count = int.parse(_count.trim());
    if (end < start ||
        widget.length + (end - start + 1) * count > RhythmDraft.maxBars) {
      setState(() => _error = end < start ? '结束小节不能早于起始小节' : '复制后的小节数量超限');
      return;
    }
    Navigator.pop(context, (start: start, end: end, count: count));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('复制小节区间'),
    content: SizedBox(
      width: 300,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('副本将插入第 ${widget.after} 小节之后'),
              _integerField(
                '起始小节',
                _start,
                widget.length,
                (value) => _start = value,
              ),
              _integerField(
                '结束小节',
                _end,
                widget.length,
                (value) => _end = value,
              ),
              _integerField(
                '复制次数',
                _count,
                RhythmDraft.maxBars,
                (value) => _count = value,
              ),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _apply, child: const Text('复制')),
    ],
  );
}

Widget _integerField(
  String label,
  String initial,
  int maximum,
  ValueChanged<String> onChanged,
) => TextFormField(
  initialValue: initial,
  decoration: InputDecoration(labelText: label),
  keyboardType: TextInputType.number,
  onChanged: onChanged,
  validator: (value) {
    final number = int.tryParse((value ?? '').trim());
    return number == null || number <= 0 || number > maximum
        ? '请输入 1–$maximum 的整数'
        : null;
  },
);

Widget _dotChoices(int dots, ValueChanged<int> onChanged) => Wrap(
  spacing: 6,
  runSpacing: 4,
  children: [
    for (var i = 0; i <= RhythmDraftEvent.maxDots; i++)
      ChoiceChip(
        label: Text(i == 0 ? '无' : List.filled(i, '·').join()),
        tooltip: i == 0 ? '无附点' : '$i 个附点',
        selected: dots == i,
        onSelected: (_) => onChanged(i),
      ),
  ],
);

String _kind(RhythmEventKind kind) => switch (kind) {
  RhythmEventKind.attack => '音符',
  RhythmEventKind.rest => '休止',
  RhythmEventKind.tie => '延音',
};

String _value(RhythmNoteValue value) => switch (value) {
  RhythmNoteValue.whole => '全音符',
  RhythmNoteValue.half => '二分音符',
  RhythmNoteValue.quarter => '四分音符',
  RhythmNoteValue.eighth => '八分音符',
  RhythmNoteValue.sixteenth => '十六分音符',
  RhythmNoteValue.thirtySecond => '三十二分音符',
  RhythmNoteValue.sixtyFourth => '六十四分音符',
  RhythmNoteValue.hundredTwentyEighth => '一百二十八分音符',
};

String _meter(RhythmDraftBar bar) => '${bar.groups.join('+')}/${bar.beatUnit}';

String _beat(double value) =>
    value.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');

String _fraction(RhythmPosition position) => position.denominator == 1
    ? '${position.numerator}'
    : '${position.numerator}/${position.denominator}';

RhythmPosition? _parseFraction(String value) {
  final match = RegExp(r'^\s*(\d+)\s*(?:/\s*(\d+)\s*)?$').firstMatch(value);
  if (match == null) return null;
  final numerator = int.tryParse(match[1]!);
  final denominator = int.tryParse(match[2] ?? '1');
  if (numerator == null ||
      numerator <= 0 ||
      denominator == null ||
      denominator <= 0 ||
      denominator > 1000000) {
    return null;
  }
  final divisor = numerator.gcd(denominator);
  return (numerator: numerator ~/ divisor, denominator: denominator ~/ divisor);
}

({List<int> groups, int beatUnit})? _parseMeter(String value) {
  final parts = value.split('/');
  if (parts.length != 2) return null;
  final unit = int.tryParse(parts[1].trim());
  if (unit == null || unit <= 0 || unit > RhythmDraftBar.maxBeatUnit) {
    return null;
  }
  final groups = <int>[];
  var count = 0;
  for (final part in parts.first.split('+')) {
    final group = int.tryParse(part.trim());
    if (group == null ||
        group <= 0 ||
        group > RhythmDraftBar.maxBeats - count) {
      return null;
    }
    count += group;
    groups.add(group);
  }
  return (groups: groups, beatUnit: unit);
}
