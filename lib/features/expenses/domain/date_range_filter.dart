const List<String> _monthsFull = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _monthsShort = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Supported temporal presets for filtering transactions and financial analytics.
enum DateRangePreset {
  thisMonth('This Month'),
  lastMonth('Last Month'),
  last30Days('30 Days'),
  last3Months('3 Months'),
  thisYear('This Year'),
  allTime('All Time'),
  custom('Custom');

  final String label;

  const DateRangePreset(this.label);
}

/// Immutable calendar-date range filter with period stepping and formatting.
class DateRangeFilter {
  final DateRangePreset preset;
  final DateTime? customStart;
  final DateTime? customEnd;
  final int periodOffset;

  const DateRangeFilter._({
    required this.preset,
    this.customStart,
    this.customEnd,
    this.periodOffset = 0,
  });

  /// Creates a filter for a built-in [DateRangePreset].
  const DateRangeFilter.preset(
    DateRangePreset preset, {
    int periodOffset = 0,
  }) : this._(
          preset: preset,
          periodOffset: preset == DateRangePreset.allTime ? 0 : periodOffset,
        );

  /// Creates an inclusive custom calendar-date range normalized to UTC midnight.
  factory DateRangeFilter.custom({
    required DateTime start,
    required DateTime end,
  }) {
    final normStart = _toUtcMidnight(start);
    final normEnd = _toUtcMidnight(end);
    if (normStart.isAfter(normEnd)) {
      return DateRangeFilter._(
        preset: DateRangePreset.custom,
        customStart: normEnd,
        customEnd: normStart,
      );
    }
    return DateRangeFilter._(
      preset: DateRangePreset.custom,
      customStart: normStart,
      customEnd: normEnd,
    );
  }

  /// Creates an unbounded all-time filter.
  const DateRangeFilter.allTime() : this._(preset: DateRangePreset.allTime);

  /// Resolves inclusive UTC calendar-midnight bounds for [referenceDate].
  /// Returns `(start: null, end: null)` for [DateRangePreset.allTime].
  ({DateTime? start, DateTime? end}) resolveBounds(DateTime referenceDate) {
    final ref = _toUtcMidnight(referenceDate);

    switch (preset) {
      case DateRangePreset.allTime:
        return (start: null, end: null);
      case DateRangePreset.custom:
        return (start: customStart, end: customEnd);
      case DateRangePreset.thisMonth:
        final start = DateTime.utc(ref.year, ref.month + periodOffset, 1);
        final end = DateTime.utc(ref.year, ref.month + periodOffset + 1, 0);
        return (start: start, end: end);
      case DateRangePreset.lastMonth:
        final start = DateTime.utc(ref.year, ref.month - 1 + periodOffset, 1);
        final end = DateTime.utc(ref.year, ref.month + periodOffset, 0);
        return (start: start, end: end);
      case DateRangePreset.last30Days:
        final end = ref.add(Duration(days: periodOffset * 30));
        final start = end.subtract(const Duration(days: 29));
        return (start: start, end: end);
      case DateRangePreset.last3Months:
        final monthShift = periodOffset * 3;
        final start = DateTime.utc(ref.year, ref.month - 2 + monthShift, 1);
        final end = DateTime.utc(ref.year, ref.month + 1 + monthShift, 0);
        return (start: start, end: end);
      case DateRangePreset.thisYear:
        final targetYear = ref.year + periodOffset;
        return (
          start: DateTime.utc(targetYear, 1, 1),
          end: DateTime.utc(targetYear, 12, 31),
        );
    }
  }

  /// Calendar-date inclusive check against [resolveBounds].
  bool matches(DateTime date, {DateTime? now}) {
    if (preset == DateRangePreset.allTime) return true;
    final bounds = resolveBounds(now ?? DateTime.now());
    final target = _toUtcMidnight(date);
    if (bounds.start != null && target.isBefore(bounds.start!)) return false;
    if (bounds.end != null && target.isAfter(bounds.end!)) return false;
    return true;
  }

  /// Whether this filter supports stepping backward/forward by period.
  bool get canStepPeriod => preset != DateRangePreset.allTime;

  /// Whether stepping forward is allowed without entering a future period.
  bool canStepNext(DateTime referenceDate) {
    if (!canStepPeriod) return false;
    if (preset == DateRangePreset.custom) {
      if (customStart == null || customEnd == null) return false;
      final ref = _toUtcMidnight(referenceDate);
      final spanDays = customEnd!.difference(customStart!).inDays + 1;
      final nextStart = customStart!.add(Duration(days: spanDays));
      return !nextStart.isAfter(ref);
    }
    return periodOffset < 0;
  }

  /// Returns the immediately preceding period of the same granularity/span.
  DateRangeFilter previousPeriod(DateTime referenceDate) {
    if (!canStepPeriod) return this;
    if (preset == DateRangePreset.custom) {
      if (customStart == null || customEnd == null) return this;
      final spanDays = customEnd!.difference(customStart!).inDays + 1;
      return DateRangeFilter.custom(
        start: customStart!.subtract(Duration(days: spanDays)),
        end: customEnd!.subtract(Duration(days: spanDays)),
      );
    }
    return DateRangeFilter.preset(preset, periodOffset: periodOffset - 1);
  }

  /// Returns the next period if [canStepNext] is true; otherwise returns `this`.
  DateRangeFilter nextPeriod(DateTime referenceDate) {
    if (!canStepNext(referenceDate)) return this;
    if (preset == DateRangePreset.custom) {
      final spanDays = customEnd!.difference(customStart!).inDays + 1;
      return DateRangeFilter.custom(
        start: customStart!.add(Duration(days: spanDays)),
        end: customEnd!.add(Duration(days: spanDays)),
      );
    }
    return DateRangeFilter.preset(preset, periodOffset: periodOffset + 1);
  }

  /// Returns the immediately preceding period for period-over-period comparison,
  /// or `null` for [DateRangePreset.allTime].
  DateRangeFilter? previousEquivalentRange(DateTime referenceDate) {
    if (preset == DateRangePreset.allTime) return null;
    if (preset == DateRangePreset.custom && (customStart == null || customEnd == null)) {
      return null;
    }
    return previousPeriod(referenceDate);
  }

  /// Human-readable label for the resolved period.
  String formatLabel(DateTime referenceDate) {
    if (preset == DateRangePreset.allTime) return 'All Time';

    final bounds = resolveBounds(referenceDate);
    final start = bounds.start;
    final end = bounds.end;
    if (start == null || end == null) return preset.label;

    switch (preset) {
      case DateRangePreset.allTime:
        return 'All Time';
      case DateRangePreset.thisMonth:
      case DateRangePreset.lastMonth:
        return '${_monthsFull[start.month - 1]} ${start.year}';
      case DateRangePreset.thisYear:
        return '${start.year}';
      case DateRangePreset.last3Months:
        if (start.year == end.year) {
          return '${_monthsShort[start.month - 1]} – ${_monthsShort[end.month - 1]} ${end.year}';
        }
        return '${_monthsShort[start.month - 1]} ${start.year} – ${_monthsShort[end.month - 1]} ${end.year}';
      case DateRangePreset.last30Days:
      case DateRangePreset.custom:
        if (start == end) {
          return '${_monthsShort[start.month - 1]} ${start.day}, ${start.year}';
        }
        if (start.year == end.year) {
          return '${_monthsShort[start.month - 1]} ${start.day} – ${_monthsShort[end.month - 1]} ${end.day}, ${end.year}';
        }
        return '${_monthsShort[start.month - 1]} ${start.day}, ${start.year} – ${_monthsShort[end.month - 1]} ${end.day}, ${end.year}';
    }
  }

  static DateTime _toUtcMidnight(DateTime date) {
    return DateTime.utc(date.year, date.month, date.day);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DateRangeFilter &&
        other.preset == preset &&
        other.customStart == customStart &&
        other.customEnd == customEnd &&
        other.periodOffset == periodOffset;
  }

  @override
  int get hashCode => Object.hash(preset, customStart, customEnd, periodOffset);
}
