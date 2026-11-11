import 'rhythm_draft.dart';

/// Toggles the ties between selected notes in one voice.
/// A single selected note toggles its connection to the next note.
List<RhythmDraftEvent> toggleRhythmTie(
  List<RhythmDraftEvent> events,
  int first,
  int last,
) {
  _validateSelection(events, first, last);
  final end = first == last ? last + 1 : last;
  if (end >= events.length ||
      events
          .getRange(first, end + 1)
          .any((event) => event.kind == RhythmEventKind.rest)) {
    throw const FormatException('请选择同一声部内相邻的音符加延音线。');
  }
  final targets = events.getRange(first + 1, end + 1);
  final kind = targets.every((event) => event.kind == RhythmEventKind.tie)
      ? RhythmEventKind.attack
      : RhythmEventKind.tie;
  final result = events.toList();
  result.setRange(
    first + 1,
    end + 1,
    targets.map((event) => _edit(event, kind: kind)),
  );
  return result;
}

/// Applies a tuplet ratio to one contiguous group of equal written duration.
List<RhythmDraftEvent> applyRhythmTuplet(
  List<RhythmDraftEvent> events,
  int first,
  int last, {
  required int actual,
  required int normal,
}) {
  _validateSelection(events, first, last);
  if (actual < 2 ||
      actual > RhythmDraftEvent.maxTupletCount ||
      normal < 1 ||
      normal > RhythmDraftEvent.maxTupletCount ||
      actual == normal) {
    throw const FormatException('请输入有效的连音比例。');
  }
  if (last - first + 1 != actual) {
    throw FormatException('请选择连续的 $actual 个音符或休止符。');
  }
  final group = events.getRange(first, last + 1);
  final base = events[first];
  if (group.any(
    (event) =>
        event.value != base.value ||
        event.dots != base.dots ||
        event.customDuration != null,
  )) {
    throw const FormatException('连音组需要相同的基本时值和附点。');
  }
  return _replaceRatios(events, first, last, actual: actual, normal: normal);
}

/// Clears the selected tuplet ratios, preserving explicit fractional durations.
List<RhythmDraftEvent> clearRhythmTuplet(
  List<RhythmDraftEvent> events,
  int first,
  int last,
) {
  _validateSelection(events, first, last);
  return _replaceRatios(events, first, last, actual: 1, normal: 1);
}

List<RhythmDraftEvent> _replaceRatios(
  List<RhythmDraftEvent> events,
  int first,
  int last, {
  required int actual,
  required int normal,
}) => events.toList()
  ..setRange(
    first,
    last + 1,
    events
        .getRange(first, last + 1)
        .map((event) => _edit(event, actual: actual, normal: normal)),
  );

void _validateSelection(List<RhythmDraftEvent> events, int first, int last) {
  if (first < 0 || last < first || last >= events.length) {
    throw const FormatException('请选择要编辑的节奏符号。');
  }
}

RhythmDraftEvent _edit(
  RhythmDraftEvent event, {
  RhythmEventKind? kind,
  int? actual,
  int? normal,
}) => RhythmDraftEvent(
  kind: kind ?? event.kind,
  value: event.value,
  dots: event.dots,
  actual: actual ?? event.actual,
  normal: normal ?? event.normal,
  customDuration: event.customDuration,
);
