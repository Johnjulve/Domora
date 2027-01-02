import 'package:domora/features/expenses/domain/date_range_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DateRangeFilter', () {
    final ref = DateTime.utc(2027, 1, 15, 14, 30);

    test('resolves bounds for all built-in presets', () {
      final thisMonth = const DateRangeFilter.preset(DateRangePreset.thisMonth).resolveBounds(ref);
      expect(thisMonth.start, DateTime.utc(2027, 1, 1));
      expect(thisMonth.end, DateTime.utc(2027, 1, 31));

      final lastMonth = const DateRangeFilter.preset(DateRangePreset.lastMonth).resolveBounds(ref);
      expect(lastMonth.start, DateTime.utc(2026, 12, 1));
      expect(lastMonth.end, DateTime.utc(2026, 12, 31));

      final last30 = const DateRangeFilter.preset(DateRangePreset.last30Days).resolveBounds(ref);
      expect(last30.start, DateTime.utc(2026, 12, 17));
      expect(last30.end, DateTime.utc(2027, 1, 15));
      expect(last30.end!.difference(last30.start!).inDays + 1, 30);

      final last3Months =
          const DateRangeFilter.preset(DateRangePreset.last3Months).resolveBounds(ref);
      expect(last3Months.start, DateTime.utc(2026, 11, 1));
      expect(last3Months.end, DateTime.utc(2027, 1, 31));

      final thisYear = const DateRangeFilter.preset(DateRangePreset.thisYear).resolveBounds(ref);
      expect(thisYear.start, DateTime.utc(2027, 1, 1));
      expect(thisYear.end, DateTime.utc(2027, 12, 31));

      final allTime = const DateRangeFilter.allTime().resolveBounds(ref);
      expect(allTime.start, isNull);
      expect(allTime.end, isNull);
    });

    test('normalizes custom range to UTC midnight and swaps reversed bounds', () {
      final filter = DateRangeFilter.custom(
        start: DateTime(2027, 1, 20, 18, 45),
        end: DateTime(2027, 1, 5, 9, 15),
      );
      expect(filter.customStart, DateTime.utc(2027, 1, 5));
      expect(filter.customEnd, DateTime.utc(2027, 1, 20));
      expect(filter.matches(DateTime(2027, 1, 5, 23, 59)), isTrue);
      expect(filter.matches(DateTime(2027, 1, 20, 0, 1)), isTrue);
      expect(filter.matches(DateTime(2027, 1, 4)), isFalse);
      expect(filter.matches(DateTime(2027, 1, 21)), isFalse);
    });

    test('handles leap-year and month-end stepping safely', () {
      final march31Leap = DateTime.utc(2024, 3, 31);
      const thisMonth = DateRangeFilter.preset(DateRangePreset.thisMonth);
      final feb2024 = thisMonth.previousPeriod(march31Leap);
      final bounds = feb2024.resolveBounds(march31Leap);
      expect(bounds.start, DateTime.utc(2024, 2, 1));
      expect(bounds.end, DateTime.utc(2024, 2, 29));

      final march31NonLeap = DateTime.utc(2025, 3, 31);
      final feb2025 = thisMonth.previousPeriod(march31NonLeap);
      final nonLeapBounds = feb2025.resolveBounds(march31NonLeap);
      expect(nonLeapBounds.start, DateTime.utc(2025, 2, 1));
      expect(nonLeapBounds.end, DateTime.utc(2025, 2, 28));
    });

    test('enforces canStepNext and shifts custom ranges by inclusive span', () {
      const currentMonth = DateRangeFilter.preset(DateRangePreset.thisMonth);
      expect(currentMonth.canStepPeriod, isTrue);
      expect(currentMonth.canStepNext(ref), isFalse);
      expect(currentMonth.nextPeriod(ref), currentMonth);

      final prevMonth = currentMonth.previousPeriod(ref);
      expect(prevMonth.periodOffset, -1);
      expect(prevMonth.canStepNext(ref), isTrue);
      expect(prevMonth.nextPeriod(ref), currentMonth);

      const allTime = DateRangeFilter.allTime();
      expect(allTime.canStepPeriod, isFalse);
      expect(allTime.canStepNext(ref), isFalse);
      expect(allTime.previousEquivalentRange(ref), isNull);

      final custom = DateRangeFilter.custom(
        start: DateTime.utc(2027, 1, 1),
        end: DateTime.utc(2027, 1, 10),
      );
      expect(custom.canStepNext(ref), isTrue); // nextStart = Jan 11 <= Jan 15
      final nextCustom = custom.nextPeriod(ref);
      expect(nextCustom.customStart, DateTime.utc(2027, 1, 11));
      expect(nextCustom.customEnd, DateTime.utc(2027, 1, 20));
      expect(nextCustom.canStepNext(ref), isFalse); // nextStart = Jan 21 > Jan 15

      final prevCustom = custom.previousPeriod(ref);
      expect(prevCustom.customStart, DateTime.utc(2026, 12, 22));
      expect(prevCustom.customEnd, DateTime.utc(2026, 12, 31));
    });

    test('formats human-readable labels for each preset and custom range', () {
      expect(
        const DateRangeFilter.preset(DateRangePreset.thisMonth).formatLabel(ref),
        'January 2027',
      );
      expect(
        const DateRangeFilter.preset(DateRangePreset.lastMonth).formatLabel(ref),
        'December 2026',
      );
      expect(
        const DateRangeFilter.preset(DateRangePreset.last3Months)
            .formatLabel(DateTime.utc(2026, 12, 15)),
        'Oct – Dec 2026',
      );
      expect(
        const DateRangeFilter.preset(DateRangePreset.last3Months).formatLabel(ref),
        'Nov 2026 – Jan 2027',
      );
      expect(
        const DateRangeFilter.preset(DateRangePreset.thisYear)
            .formatLabel(DateTime.utc(2026, 6, 1)),
        '2026',
      );
      expect(const DateRangeFilter.allTime().formatLabel(ref), 'All Time');
      expect(
        DateRangeFilter.custom(
          start: DateTime.utc(2027, 1, 1),
          end: DateTime.utc(2027, 1, 15),
        ).formatLabel(ref),
        'Jan 1 – Jan 15, 2027',
      );
    });
  });
}
