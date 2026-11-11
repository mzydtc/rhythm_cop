import 'package:flutter/material.dart';
import 'package:table_calendar/table_calendar.dart';

import '../models/practice_plan.dart';
import 'rhythm_theme.dart';

class PracticeMonthCalendar extends StatefulWidget {
  const PracticeMonthCalendar({
    super.key,
    required this.date,
    required this.onDate,
    this.compact = false,
    this.practiced = const {},
    this.checkedIn = const {},
  });

  final DateTime? date;
  final ValueChanged<DateTime>? onDate;
  final bool compact;
  final Set<String> practiced, checkedIn;

  @override
  State<PracticeMonthCalendar> createState() => _PracticeMonthCalendarState();
}

class _PracticeMonthCalendarState extends State<PracticeMonthCalendar> {
  late DateTime _focusedDay = widget.date ?? DateTime.now();

  @override
  void didUpdateWidget(covariant PracticeMonthCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.date case final date?) {
      if (!isSameDay(date, oldWidget.date)) _focusedDay = date;
    }
  }

  @override
  Widget build(BuildContext context) => TableCalendar<IconData>(
    firstDay: DateTime.utc(1900),
    lastDay: DateTime.utc(2200, 12, 31),
    focusedDay: _focusedDay,
    startingDayOfWeek: StartingDayOfWeek.monday,
    rowHeight: widget.compact ? 34 : 42,
    daysOfWeekHeight: 22,
    headerStyle: const HeaderStyle(
      formatButtonVisible: false,
      titleCentered: true,
      leftChevronMargin: EdgeInsets.zero,
      rightChevronMargin: EdgeInsets.zero,
    ),
    calendarStyle: const CalendarStyle(
      outsideDaysVisible: false,
      cellMargin: EdgeInsets.all(2),
      selectedDecoration: BoxDecoration(
        color: RhythmColors.accent,
        shape: BoxShape.circle,
      ),
      todayDecoration: BoxDecoration(
        color: RhythmColors.mint,
        shape: BoxShape.circle,
      ),
      todayTextStyle: TextStyle(
        color: RhythmColors.accent,
        fontWeight: FontWeight.w600,
      ),
    ),
    calendarBuilders: CalendarBuilders(
      headerTitleBuilder: (context, day) =>
          Center(child: Text('${day.year} 年 ${day.month} 月')),
      dowBuilder: (context, day) => Center(
        child: Text(const ['一', '二', '三', '四', '五', '六', '日'][day.weekday - 1]),
      ),
      singleMarkerBuilder: (context, day, icon) => Icon(
        icon,
        size: 10,
        color: isSameDay(day, widget.date) ? Colors.white : RhythmColors.accent,
      ),
    ),
    eventLoader: (day) {
      final key = practiceDateKey(day);
      if (widget.checkedIn.contains(key)) return const [Icons.check];
      if (widget.practiced.contains(key)) return const [Icons.circle];
      return const [];
    },
    selectedDayPredicate: (day) => isSameDay(day, widget.date),
    onDaySelected: widget.onDate == null
        ? null
        : (day, focusedDay) {
            _focusedDay = focusedDay;
            widget.onDate!(DateTime(day.year, day.month, day.day));
          },
    onPageChanged: (day) => _focusedDay = day,
  );
}
