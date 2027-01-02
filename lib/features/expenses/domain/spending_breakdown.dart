import '../../../core/constants/app_constants.dart';
import '../../bills/domain/bill_item.dart';
import '../../categories/data/category_repository_impl.dart';
import '../../categories/domain/category.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/record_section_card.dart';
import 'date_range_filter.dart';
import 'expense_item.dart';

const List<String> _trendMonthsShort = [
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

/// Supported time windows for aggregating household spending.
enum SpendingTimeRange {
  thisMonth('This Month'),
  last3Months('3 Months'),
  thisYear('This Year'),
  allTime('All Time');

  final String label;

  const SpendingTimeRange(this.label);
}

/// Immutable spending rollup for a single sub-category inside a main category.
class SpendingSubCategorySummary {
  final String id;
  final String name;
  final int totalMinor;
  final int expenseCount;
  final double sharePercent;

  const SpendingSubCategorySummary({
    required this.id,
    required this.name,
    required this.totalMinor,
    required this.expenseCount,
    required this.sharePercent,
  });
}

/// Immutable spending rollup for a top-level section/category and its sub-categories.
class SpendingCategorySummary {
  final String id;
  final String name;
  final String? iconKey;
  final int totalMinor;
  final int expenseCount;
  final double sharePercent;
  final List<SpendingSubCategorySummary> subCategories;

  const SpendingCategorySummary({
    required this.id,
    required this.name,
    this.iconKey,
    required this.totalMinor,
    required this.expenseCount,
    required this.sharePercent,
    required this.subCategories,
  });
}

/// Period-over-period spending comparison against the immediately preceding window.
class SpendingPeriodComparison {
  final int previousTotalMinor;
  final int deltaMinor;
  final double? deltaPercent;
  final String previousPeriodLabel;
  final bool isComparable;

  const SpendingPeriodComparison({
    required this.previousTotalMinor,
    required this.deltaMinor,
    required this.deltaPercent,
    required this.previousPeriodLabel,
    required this.isComparable,
  });
}

/// Aggregated spending bucket for a single bar in the historical trend chart.
class SpendingTrendBucket {
  final String label;
  final DateTime bucketStart;
  final DateTime bucketEnd;
  final int totalMinor;
  final int expenseCount;

  const SpendingTrendBucket({
    required this.label,
    required this.bucketStart,
    required this.bucketEnd,
    required this.totalMinor,
    required this.expenseCount,
  });
}

/// Complete aggregated spending breakdown for a chosen [DateRangeFilter] or [SpendingTimeRange].
class SpendingBreakdown {
  final int totalMinor;
  final int expenseCount;
  final String currencyCode;
  final List<String> currencies;
  final Map<String, int> totalsByCurrency;
  final List<SpendingCategorySummary> categories;
  final SpendingPeriodComparison? comparison;
  final List<SpendingTrendBucket> trendBuckets;

  /// Average spending per bucket across all buckets in [trendBuckets] when
  /// single-currency and non-empty; 0 when empty or mixed currencies.
  final int averagePerBucketMinor;
  final SpendingTrendBucket? peakBucket;

  const SpendingBreakdown({
    required this.totalMinor,
    required this.expenseCount,
    this.currencyCode = AppConstants.defaultCurrency,
    this.currencies = const [],
    this.totalsByCurrency = const {},
    required this.categories,
    this.comparison,
    this.trendBuckets = const [],
    this.averagePerBucketMinor = 0,
    this.peakBucket,
  });

  /// Whether expenses in this breakdown span more than one currency code.
  bool get hasMixedCurrencies => currencies.length > 1;

  /// Aggregates [expenses] by top-level category and sub-category using exact
  /// integer minor-unit sums and calendar-date range filtering.
  ///
  /// When [filter] is provided, it takes precedence over [range].
  static SpendingBreakdown compute({
    required List<RecordWithExpense> expenses,
    required List<RecordWithAsset> activeAssets,
    required List<Category> topLevelCategories,
    required List<Category> billsExpensesSubCategories,
    required List<RecordWithBill> bills,
    SpendingTimeRange range = SpendingTimeRange.thisMonth,
    DateRangeFilter? filter,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final refDate = DateTime.utc(reference.year, reference.month, reference.day);
    final effectiveFilter = filter ?? _filterFromRange(range);

    final assetById = {for (final a in activeAssets) a.record.id: a};
    final categoryById = {for (final c in topLevelCategories) c.id: c};
    final billById = {for (final b in bills) b.record.id: b};
    final billsCategory = categoryById[CategoryRepositoryImpl.billsExpensesCategoryId];

    final categoryBuckets = <String, _MutableCategoryBucket>{};
    final rawTotalsByCurrency = <String, int>{};
    final currencySet = <String>{};
    final matchedExpenses = <RecordWithExpense>[];
    var grandTotalMinor = 0;
    var totalCount = 0;

    for (final item in expenses) {
      if (!effectiveFilter.matches(item.expense.transactionDate, now: refDate)) {
        continue;
      }

      matchedExpenses.add(item);
      final amount = item.expense.amountMinor;
      grandTotalMinor += amount;
      totalCount += 1;

      final trimmedCurrency = item.expense.currencyCode.trim();
      if (trimmedCurrency.isNotEmpty) {
        currencySet.add(trimmedCurrency);
      }
      final normalizedCurrency = trimmedCurrency.isEmpty
          ? AppConstants.defaultCurrency
          : trimmedCurrency.toUpperCase();
      rawTotalsByCurrency[normalizedCurrency] =
          (rawTotalsByCurrency[normalizedCurrency] ?? 0) + amount;

      final resolved = _resolveClassification(
        item: item,
        assetById: assetById,
        categoryById: categoryById,
        billById: billById,
        billsCategory: billsCategory,
        billsExpensesSubCategories: billsExpensesSubCategories,
      );

      final catBucket = categoryBuckets.putIfAbsent(
        resolved.categoryId,
        () => _MutableCategoryBucket(
          id: resolved.categoryId,
          name: resolved.categoryName,
          iconKey: resolved.iconKey,
        ),
      );
      catBucket.totalMinor += amount;
      catBucket.expenseCount += 1;

      final subBucket = catBucket.subBuckets.putIfAbsent(
        resolved.subCategoryId,
        () => _MutableSubCategoryBucket(
          id: resolved.subCategoryId,
          name: resolved.subCategoryName,
        ),
      );
      subBucket.totalMinor += amount;
      subBucket.expenseCount += 1;
    }

    final sortedCurrencies = currencySet.where((c) => c.isNotEmpty).toList()..sort();
    final resolvedCurrency =
        sortedCurrencies.length == 1 ? sortedCurrencies.first : AppConstants.defaultCurrency;
    final sortedCurrencyKeys = rawTotalsByCurrency.keys.toList()..sort();
    final totalsByCurrency = <String, int>{
      for (final code in sortedCurrencyKeys) code: rawTotalsByCurrency[code]!,
    };
    final hasMixed = sortedCurrencies.length > 1;

    final comparison = _computeComparison(
      expenses: expenses,
      effectiveFilter: effectiveFilter,
      refDate: refDate,
      currentTotalMinor: grandTotalMinor,
      currentCurrencies: sortedCurrencies,
    );

    final trendBuckets = _computeTrendBuckets(
      matchedExpenses: matchedExpenses,
      effectiveFilter: effectiveFilter,
      refDate: refDate,
    );

    final averagePerBucketMinor = (!hasMixed && trendBuckets.isNotEmpty)
        ? grandTotalMinor ~/ trendBuckets.length
        : 0;

    SpendingTrendBucket? peakBucket;
    if (!hasMixed) {
      for (final bucket in trendBuckets) {
        if (bucket.totalMinor > 0 &&
            (peakBucket == null || bucket.totalMinor > peakBucket.totalMinor)) {
          peakBucket = bucket;
        }
      }
    }

    return SpendingBreakdown(
      totalMinor: grandTotalMinor,
      expenseCount: totalCount,
      currencyCode: resolvedCurrency,
      currencies: sortedCurrencies,
      totalsByCurrency: totalsByCurrency,
      categories: _buildCategorySummaries(categoryBuckets, grandTotalMinor),
      comparison: comparison,
      trendBuckets: trendBuckets,
      averagePerBucketMinor: averagePerBucketMinor,
      peakBucket: peakBucket,
    );
  }

  static DateRangeFilter _filterFromRange(SpendingTimeRange range) {
    switch (range) {
      case SpendingTimeRange.thisMonth:
        return const DateRangeFilter.preset(DateRangePreset.thisMonth);
      case SpendingTimeRange.last3Months:
        return const DateRangeFilter.preset(DateRangePreset.last3Months);
      case SpendingTimeRange.thisYear:
        return const DateRangeFilter.preset(DateRangePreset.thisYear);
      case SpendingTimeRange.allTime:
        return const DateRangeFilter.allTime();
    }
  }

  static SpendingPeriodComparison? _computeComparison({
    required List<RecordWithExpense> expenses,
    required DateRangeFilter effectiveFilter,
    required DateTime refDate,
    required int currentTotalMinor,
    required List<String> currentCurrencies,
  }) {
    final prevFilter = effectiveFilter.previousEquivalentRange(refDate);
    if (prevFilter == null) return null;

    var prevTotalMinor = 0;
    final prevCurrencies = <String>{};
    for (final item in expenses) {
      if (!prevFilter.matches(item.expense.transactionDate, now: refDate)) {
        continue;
      }
      prevTotalMinor += item.expense.amountMinor;
      final code = item.expense.currencyCode.trim();
      if (code.isNotEmpty) {
        prevCurrencies.add(code);
      }
    }

    final combinedCurrencies = <String>{...currentCurrencies, ...prevCurrencies};
    final isComparable = combinedCurrencies.length <= 1;
    final deltaMinor = currentTotalMinor - prevTotalMinor;
    final double? deltaPercent =
        (!isComparable || prevTotalMinor == 0) ? null : (deltaMinor * 100.0) / prevTotalMinor;

    return SpendingPeriodComparison(
      previousTotalMinor: prevTotalMinor,
      deltaMinor: deltaMinor,
      deltaPercent: deltaPercent,
      previousPeriodLabel: prevFilter.formatLabel(refDate),
      isComparable: isComparable,
    );
  }

  static List<SpendingTrendBucket> _computeTrendBuckets({
    required List<RecordWithExpense> matchedExpenses,
    required DateRangeFilter effectiveFilter,
    required DateTime refDate,
  }) {
    final bounds = effectiveFilter.resolveBounds(refDate);
    DateTime? start = bounds.start;
    DateTime? end = bounds.end;

    if (start == null || end == null) {
      if (matchedExpenses.isEmpty) return const [];
      for (final item in matchedExpenses) {
        final d = DateTime.utc(
          item.expense.transactionDate.year,
          item.expense.transactionDate.month,
          item.expense.transactionDate.day,
        );
        if (start == null || d.isBefore(start)) start = d;
        if (end == null || d.isAfter(end)) end = d;
      }
    }

    final spanDays = end!.difference(start!).inDays + 1;
    final buckets = <_MutableTrendBucket>[];

    if (spanDays <= 14) {
      for (var i = 0; i < spanDays; i++) {
        final day = start.add(Duration(days: i));
        buckets.add(
          _MutableTrendBucket(
            label: '${_trendMonthsShort[day.month - 1]} ${day.day}',
            bucketStart: day,
            bucketEnd: day,
          ),
        );
      }
    } else if (spanDays <= 31) {
      var cursor = start;
      while (!cursor.isAfter(end)) {
        final candidateEnd = cursor.add(const Duration(days: 6));
        final chunkEnd = candidateEnd.isAfter(end) ? end : candidateEnd;
        buckets.add(
          _MutableTrendBucket(
            label: '${_trendMonthsShort[cursor.month - 1]} ${cursor.day}',
            bucketStart: cursor,
            bucketEnd: chunkEnd,
          ),
        );
        cursor = chunkEnd.add(const Duration(days: 1));
      }
    } else {
      final spansMultipleYears = start.year != end.year;
      var cursor = DateTime.utc(start.year, start.month, 1);
      final lastMonthStart = DateTime.utc(end.year, end.month, 1);
      while (!cursor.isAfter(lastMonthStart)) {
        final monthEnd = DateTime.utc(cursor.year, cursor.month + 1, 0);
        final shortYear = (cursor.year % 100).toString().padLeft(2, '0');
        final label = spansMultipleYears
            ? "${_trendMonthsShort[cursor.month - 1]} '$shortYear"
            : _trendMonthsShort[cursor.month - 1];
        buckets.add(
          _MutableTrendBucket(
            label: label,
            bucketStart: cursor,
            bucketEnd: monthEnd,
          ),
        );
        cursor = DateTime.utc(cursor.year, cursor.month + 1, 1);
      }
    }

    for (final item in matchedExpenses) {
      final txDay = DateTime.utc(
        item.expense.transactionDate.year,
        item.expense.transactionDate.month,
        item.expense.transactionDate.day,
      );
      for (final bucket in buckets) {
        if (!txDay.isBefore(bucket.bucketStart) && !txDay.isAfter(bucket.bucketEnd)) {
          bucket.totalMinor += item.expense.amountMinor;
          bucket.expenseCount += 1;
          break;
        }
      }
    }

    return buckets
        .map(
          (b) => SpendingTrendBucket(
            label: b.label,
            bucketStart: b.bucketStart,
            bucketEnd: b.bucketEnd,
            totalMinor: b.totalMinor,
            expenseCount: b.expenseCount,
          ),
        )
        .toList();
  }

  static List<SpendingCategorySummary> _buildCategorySummaries(
    Map<String, _MutableCategoryBucket> buckets,
    int grandTotalMinor,
  ) {
    final categories = buckets.values.map((bucket) {
      final subSummaries = bucket.subBuckets.values.map((sub) {
        final subShare =
            bucket.totalMinor <= 0 ? 0.0 : (sub.totalMinor * 100.0) / bucket.totalMinor;
        return SpendingSubCategorySummary(
          id: sub.id,
          name: sub.name,
          totalMinor: sub.totalMinor,
          expenseCount: sub.expenseCount,
          sharePercent: subShare,
        );
      }).toList()
        ..sort(_compareSubCategories);

      final catShare =
          grandTotalMinor <= 0 ? 0.0 : (bucket.totalMinor * 100.0) / grandTotalMinor;
      return SpendingCategorySummary(
        id: bucket.id,
        name: bucket.name,
        iconKey: bucket.iconKey,
        totalMinor: bucket.totalMinor,
        expenseCount: bucket.expenseCount,
        sharePercent: catShare,
        subCategories: subSummaries,
      );
    }).toList()
      ..sort(_compareCategories);
    return categories;
  }

  static _ExpenseClassification _resolveClassification({
    required RecordWithExpense item,
    required Map<String, RecordWithAsset> assetById,
    required Map<String, Category> categoryById,
    required Map<String, RecordWithBill> billById,
    required Category? billsCategory,
    required List<Category> billsExpensesSubCategories,
  }) {
    final linkedAssetId = item.expense.linkedAssetRecordId;
    final linkedAsset = linkedAssetId != null ? assetById[linkedAssetId] : null;
    if (linkedAsset != null) {
      final parentCategory =
          linkedAsset.record.categoryId != null ? categoryById[linkedAsset.record.categoryId!] : null;
      final expenseLabel = _resolveAssetExpenseLabel(
        item: item,
        billsExpensesSubCategories: billsExpensesSubCategories,
      );
      final assetTitle = linkedAsset.record.title.trim();
      final subName = assetTitle.toLowerCase() == expenseLabel.toLowerCase()
          ? assetTitle
          : '$assetTitle • $expenseLabel';

      return _ExpenseClassification(
        categoryId: parentCategory?.id ?? 'other-assets',
        categoryName: parentCategory?.name ?? 'Other Assets',
        iconKey: parentCategory?.iconKey ?? 'folder',
        subCategoryId: '${linkedAsset.record.id}::${expenseLabel.toLowerCase()}',
        subCategoryName: subName,
      );
    }

    final linkedBillId = item.expense.linkedBillRecordId;
    final linkedBill = linkedBillId != null ? billById[linkedBillId] : null;
    final subLabel = linkedBill != null
        ? resolveBillsExpensesSubCategoryLabel(
            rawType: linkedBill.bill.utilityType,
            billsExpensesSubCategories: billsExpensesSubCategories,
            categoryId: linkedBill.record.categoryId,
          )
        : resolveBillsExpensesSubCategoryLabel(
            rawType: item.expense.expenseCategory,
            billsExpensesSubCategories: billsExpensesSubCategories,
            categoryId: item.record.categoryId,
          );

    return _ExpenseClassification(
      categoryId: CategoryRepositoryImpl.billsExpensesCategoryId,
      categoryName: billsCategory?.name ?? 'Bills & Expenses',
      iconKey: billsCategory?.iconKey ?? 'receipt_long',
      subCategoryId: 'bills-sub::${subLabel.toLowerCase()}',
      subCategoryName: subLabel,
    );
  }

  static String _resolveAssetExpenseLabel({
    required RecordWithExpense item,
    required List<Category> billsExpensesSubCategories,
  }) {
    if (item.record.categoryId != null) {
      for (final sub in billsExpensesSubCategories) {
        if (sub.id == item.record.categoryId) return sub.name;
      }
    }
    return ExpenseCategory.fromString(item.expense.expenseCategory).label;
  }

  static int _compareCategories(SpendingCategorySummary a, SpendingCategorySummary b) {
    final byAmount = b.totalMinor.compareTo(a.totalMinor);
    return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
  }

  static int _compareSubCategories(
    SpendingSubCategorySummary a,
    SpendingSubCategorySummary b,
  ) {
    final byAmount = b.totalMinor.compareTo(a.totalMinor);
    return byAmount != 0 ? byAmount : a.name.compareTo(b.name);
  }
}

class _ExpenseClassification {
  final String categoryId;
  final String categoryName;
  final String? iconKey;
  final String subCategoryId;
  final String subCategoryName;

  const _ExpenseClassification({
    required this.categoryId,
    required this.categoryName,
    required this.iconKey,
    required this.subCategoryId,
    required this.subCategoryName,
  });
}

class _MutableCategoryBucket {
  final String id;
  final String name;
  final String? iconKey;
  int totalMinor = 0;
  int expenseCount = 0;
  final Map<String, _MutableSubCategoryBucket> subBuckets = {};

  _MutableCategoryBucket({
    required this.id,
    required this.name,
    required this.iconKey,
  });
}

class _MutableSubCategoryBucket {
  final String id;
  final String name;
  int totalMinor = 0;
  int expenseCount = 0;

  _MutableSubCategoryBucket({
    required this.id,
    required this.name,
  });
}

class _MutableTrendBucket {
  final String label;
  final DateTime bucketStart;
  final DateTime bucketEnd;
  int totalMinor = 0;
  int expenseCount = 0;

  _MutableTrendBucket({
    required this.label,
    required this.bucketStart,
    required this.bucketEnd,
  });
}
