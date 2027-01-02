import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../bills/domain/bill_item.dart';
import '../../categories/domain/category.dart';
import '../../records/domain/record.dart';
import '../../today/presentation/activity_history_screen.dart';
import '../domain/date_range_filter.dart';
import '../domain/expense_item.dart';
import '../domain/spending_breakdown.dart';
import 'spending_breakdown_sheet.dart';

/// Dedicated Financial Analytics screen with temporal filtering, period stepping,
/// period-over-period comparison, historical trend bar chart, and category breakdown.
class FinancialAnalyticsScreen extends ConsumerStatefulWidget {
  final DateRangeFilter? initialFilter;
  final DateTime? referenceDate;

  const FinancialAnalyticsScreen({
    super.key,
    this.initialFilter,
    this.referenceDate,
  });

  @override
  ConsumerState<FinancialAnalyticsScreen> createState() => _FinancialAnalyticsScreenState();
}

enum _BreakdownMode { byCategory, byDate }

class _DateSpendGroup {
  final DateTime date;
  final Map<String, int> totalsByCurrency;
  final int itemCount;
  final bool isFuture;

  const _DateSpendGroup({
    required this.date,
    required this.totalsByCurrency,
    required this.itemCount,
    required this.isFuture,
  });

  int get totalMinor => totalsByCurrency.values.fold<int>(0, (a, b) => a + b);
}

const List<String> _shortMonths = [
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

class _FinancialAnalyticsScreenState extends ConsumerState<FinancialAnalyticsScreen> {
  late DateRangeFilter _activeFilter;
  final Set<String> _expandedCategoryIds = <String>{};
  bool _hasAutoExpandedTop = false;
  int? _selectedBucketIndex;
  _BreakdownMode _breakdownMode = _BreakdownMode.byCategory;

  @override
  void initState() {
    super.initState();
    _activeFilter =
        widget.initialFilter ?? const DateRangeFilter.preset(DateRangePreset.thisMonth);
  }

  DateTime get _effectiveNow => widget.referenceDate ?? DateTime.now();

  void _setFilter(DateRangeFilter next) {
    if (_activeFilter == next) return;
    setState(() {
      _activeFilter = next;
      _hasAutoExpandedTop = false;
      _expandedCategoryIds.clear();
      _selectedBucketIndex = null;
    });
  }

  void _toggleCategory(String categoryId) {
    setState(() {
      if (!_expandedCategoryIds.remove(categoryId)) {
        _expandedCategoryIds.add(categoryId);
      }
    });
  }

  Future<void> _pickCustomRange() async {
    final now = _effectiveNow;
    final bounds = _activeFilter.resolveBounds(now);
    final initialRange = (bounds.start != null && bounds.end != null)
        ? DateTimeRange(start: bounds.start!, end: bounds.end!)
        : DateTimeRange(
            start: now.subtract(const Duration(days: 29)),
            end: now,
          );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: initialRange,
    );
    if (picked != null && mounted) {
      _setFilter(DateRangeFilter.custom(start: picked.start, end: picked.end));
    }
  }

  void _openMatchingTransactions() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ActivityHistoryScreen(
          initialFilter: ActivityHistoryFilter.transactions,
          initialDateRange: _activeFilter,
          referenceDate: widget.referenceDate,
        ),
      ),
    );
  }

  void _retryStreams() {
    ref.invalidate(dashboardExpensesStreamProvider);
    ref.invalidate(activeAssetsStreamProvider);
    ref.invalidate(defaultCategoriesStreamProvider);
    ref.invalidate(billsExpensesSubCategoriesStreamProvider);
    ref.invalidate(dashboardBillsStreamProvider);
  }

  @override
  Widget build(BuildContext context) {
    final expensesAsync = ref.watch(dashboardExpensesStreamProvider);
    final assetsAsync = ref.watch(activeAssetsStreamProvider);
    final categoriesAsync = ref.watch(defaultCategoriesStreamProvider);
    final subCategoriesAsync = ref.watch(billsExpensesSubCategoriesStreamProvider);
    final billsAsync = ref.watch(dashboardBillsStreamProvider);

    return Scaffold(
      key: const Key('financial_analytics_screen'),
      backgroundColor: context.surfaceCanvas,
      appBar: AppBar(
        title: const Text('Financial Analytics'),
        actions: [
          IconButton(
            key: const Key('analytics_appbar_transactions_button'),
            tooltip: 'View Matching Transactions',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: _openMatchingTransactions,
          ),
        ],
      ),
      body: SafeArea(
        child: _buildBody(
          context: context,
          expensesAsync: expensesAsync,
          assetsAsync: assetsAsync,
          categoriesAsync: categoriesAsync,
          subCategoriesAsync: subCategoriesAsync,
          billsAsync: billsAsync,
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required AsyncValue<List<RecordWithExpense>> expensesAsync,
    required AsyncValue<List<RecordWithAsset>> assetsAsync,
    required AsyncValue<List<Category>> categoriesAsync,
    required AsyncValue<List<Category>> subCategoriesAsync,
    required AsyncValue<List<RecordWithBill>> billsAsync,
  }) {
    final firstError = expensesAsync.error ??
        assetsAsync.error ??
        categoriesAsync.error ??
        subCategoriesAsync.error ??
        billsAsync.error;
    if (firstError != null) {
      return _buildErrorState(context, firstError);
    }

    final isLoading = (expensesAsync.isLoading && !expensesAsync.hasValue) ||
        (assetsAsync.isLoading && !assetsAsync.hasValue) ||
        (categoriesAsync.isLoading && !categoriesAsync.hasValue) ||
        (subCategoriesAsync.isLoading && !subCategoriesAsync.hasValue) ||
        (billsAsync.isLoading && !billsAsync.hasValue);
    if (isLoading) {
      return Center(
        child: CircularProgressIndicator(color: context.brandAccent),
      );
    }

    final now = _effectiveNow;
    final allExpenses = expensesAsync.value ?? const <RecordWithExpense>[];
    final breakdown = SpendingBreakdown.compute(
      expenses: allExpenses,
      activeAssets: assetsAsync.value ?? const <RecordWithAsset>[],
      topLevelCategories: categoriesAsync.value ?? const <Category>[],
      billsExpensesSubCategories: subCategoriesAsync.value ?? const <Category>[],
      bills: billsAsync.value ?? const <RecordWithBill>[],
      filter: _activeFilter,
      now: now,
    );

    if (!_hasAutoExpandedTop && breakdown.categories.isNotEmpty) {
      _hasAutoExpandedTop = true;
      _expandedCategoryIds.add(breakdown.categories.first.id);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        _buildTemporalFilterBar(context),
        if (_activeFilter.canStepPeriod) ...[
          const SizedBox(height: 12),
          _buildPeriodStepperRow(context, now),
        ],
        const SizedBox(height: 16),
        _buildSummaryCard(context, breakdown),
        if (breakdown.hasMixedCurrencies) ...[
          const SizedBox(height: 12),
          _buildMixedCurrencyNotice(context, breakdown.currencies),
        ],
        if (breakdown.trendBuckets.isNotEmpty && !breakdown.hasMixedCurrencies) ...[
          const SizedBox(height: 16),
          _buildTrendCard(context, breakdown, now),
        ],
        const SizedBox(height: 16),
        if (breakdown.categories.isEmpty)
          _buildEmptyState(context, now, hasExpensesInOtherRanges: allExpenses.isNotEmpty)
        else
          _buildCategoryBreakdownCard(context, breakdown, allExpenses, now),
        const SizedBox(height: 18),
        _buildViewTransactionsButton(context),
      ],
    );
  }

  String _presetShortLabel(DateRangePreset preset) {
    return switch (preset) {
      DateRangePreset.thisMonth => 'Month',
      DateRangePreset.lastMonth => 'Last month',
      DateRangePreset.last30Days => '30 days',
      DateRangePreset.last3Months => '3 months',
      DateRangePreset.thisYear => 'This year',
      DateRangePreset.allTime => 'All time',
      DateRangePreset.custom => 'Custom',
    };
  }

  Widget _buildTemporalFilterBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const presets = [
      DateRangePreset.thisMonth,
      DateRangePreset.lastMonth,
      DateRangePreset.last30Days,
      DateRangePreset.last3Months,
      DateRangePreset.thisYear,
      DateRangePreset.allTime,
      DateRangePreset.custom,
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < presets.length; i++) ...[
              if (i > 0) const SizedBox(width: 2),
              _buildPresetPill(
                context: context,
                preset: presets[i],
                isSelected: _activeFilter.preset == presets[i],
                colorScheme: colorScheme,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetPill({
    required BuildContext context,
    required DateRangePreset preset,
    required bool isSelected,
    required ColorScheme colorScheme,
  }) {
    return Material(
      color: isSelected ? colorScheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('analytics_preset_${preset.name}'),
        onTap: () {
          if (preset == DateRangePreset.custom) {
            _pickCustomRange();
          } else {
            _setFilter(DateRangeFilter.preset(preset));
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            _presetShortLabel(preset),
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: isSelected ? colorScheme.onPrimary : context.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPeriodStepperRow(BuildContext context, DateTime now) {
    final canNext = _activeFilter.canStepNext(now);
    final label = _activeFilter.formatLabel(now);

    return Row(
      key: const Key('analytics_period_stepper'),
      children: [
        IconButton(
          key: const Key('analytics_period_prev'),
          tooltip: 'Previous period',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.chevron_left_rounded, color: context.textPrimary),
          onPressed: () => _setFilter(_activeFilter.previousPeriod(now)),
        ),
        Expanded(
          child: Text(
            label,
            key: const Key('analytics_period_label'),
            textAlign: TextAlign.center,
            style: AppTypography.cardTitle.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: context.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          key: const Key('analytics_period_next'),
          tooltip: 'Next period',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            Icons.chevron_right_rounded,
            color: canNext ? context.textPrimary : context.textTertiary,
          ),
          onPressed: canNext ? () => _setFilter(_activeFilter.nextPeriod(now)) : null,
        ),
      ],
    );
  }

  Widget _buildSummaryCard(BuildContext context, SpendingBreakdown breakdown) {
    final comparison = breakdown.comparison;
    final countText =
        '${breakdown.expenseCount} ${breakdown.expenseCount == 1 ? 'transaction' : 'transactions'}';
    final avgEachText = (!breakdown.hasMixedCurrencies && breakdown.expenseCount > 0)
        ? 'Avg ${CurrencyFormatter.formatMinor(breakdown.totalMinor ~/ breakdown.expenseCount, currencyCode: breakdown.currencyCode)} each'
        : null;

    return Container(
      key: const Key('analytics_summary_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total spend',
                      style: AppTypography.caption.copyWith(
                        color: context.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (breakdown.hasMixedCurrencies)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final entry in breakdown.totalsByCurrency.entries)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: context.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: context.borderSubtle),
                              ),
                              child: Text(
                                CurrencyFormatter.formatMinor(
                                  entry.value,
                                  currencyCode: entry.key,
                                ),
                                style: AppTypography.cardTitle.copyWith(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: context.textPrimary,
                                ),
                              ),
                            ),
                        ],
                      )
                    else
                      Text(
                        CurrencyFormatter.formatMinor(
                          breakdown.totalMinor,
                          currencyCode: breakdown.currencyCode,
                        ),
                        key: const Key('analytics_total_spend_value'),
                        style: AppTypography.sectionTitle.copyWith(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: context.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    countText,
                    style: AppTypography.caption.copyWith(
                      color: context.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (avgEachText != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      avgEachText,
                      key: const Key('analytics_avg_each_label'),
                      style: AppTypography.caption.copyWith(
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (comparison != null && comparison.isComparable) ...[
            const SizedBox(height: 12),
            _buildComparisonBadge(context, comparison),
          ],
        ],
      ),
    );
  }

  Widget _buildComparisonBadge(
    BuildContext context,
    SpendingPeriodComparison comparison,
  ) {
    final double? pct = comparison.deltaPercent;
    final String label;
    final Color bg;
    final Color fg;
    final IconData icon;

    if (pct == null) {
      label = 'No prior spend in ${comparison.previousPeriodLabel}';
      bg = context.surfaceContainerLow;
      fg = context.textSecondary;
      icon = Icons.remove_rounded;
    } else if (comparison.deltaMinor > 0) {
      label = '+${pct.toStringAsFixed(1)}% vs ${comparison.previousPeriodLabel}';
      bg = context.isDarkMode
          ? AppColors.statusDangerStroke.withValues(alpha: 0.18)
          : AppColors.statusDangerFill;
      fg = context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;
      icon = Icons.trending_up_rounded;
    } else if (comparison.deltaMinor < 0) {
      label = '${pct.toStringAsFixed(1)}% vs ${comparison.previousPeriodLabel}';
      bg = context.isDarkMode
          ? context.surfaceContainerLow
          : AppColors.brandAccentSage;
      fg = context.brandAccent;
      icon = Icons.trending_down_rounded;
    } else {
      label = '0.0% vs ${comparison.previousPeriodLabel}';
      bg = context.surfaceContainerLow;
      fg = context.textSecondary;
      icon = Icons.trending_flat_rounded;
    }

    return Container(
      key: const Key('analytics_comparison_badge'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: AppTypography.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: fg,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  String _trendTitle(List<SpendingTrendBucket> buckets) {
    if (buckets.isEmpty) return 'Spending trend';
    final spanDays = buckets.first.bucketEnd.difference(buckets.first.bucketStart).inDays;
    if (spanDays <= 1) return 'Daily spending';
    if (spanDays <= 7) return 'Weekly spending';
    return 'Monthly spending';
  }

  Widget _buildTrendCard(BuildContext context, SpendingBreakdown breakdown, DateTime now) {
    final buckets = breakdown.trendBuckets;
    final peak = breakdown.peakBucket;
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    final hasFutureNonZeroBucket =
        buckets.any((b) => b.bucketStart.isAfter(todayUtc) && b.totalMinor > 0);
    final selectedIdx = (_selectedBucketIndex != null && _selectedBucketIndex! < buckets.length)
        ? _selectedBucketIndex
        : null;
    final activeBucket = selectedIdx != null ? buckets[selectedIdx] : peak;

    return Container(
      key: const Key('analytics_trend_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _trendTitle(buckets),
                  style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                ),
              ),
              if (peak != null)
                Text(
                  'Peak: ${peak.label}',
                  style: AppTypography.caption.copyWith(
                    color: context.brandAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (activeBucket != null) ...[
            const SizedBox(height: 6),
            Text(
              '${activeBucket.label}: ${CurrencyFormatter.formatMinor(activeBucket.totalMinor, currencyCode: breakdown.currencyCode)} (${activeBucket.expenseCount} ${activeBucket.expenseCount == 1 ? 'item' : 'items'})',
              key: const Key('analytics_trend_detail'),
              style: AppTypography.caption.copyWith(color: context.textSecondary),
            ),
          ],
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onTapUp: (details) {
                  if (buckets.isEmpty || constraints.maxWidth <= 0) return;
                  final tappedIndex = ((details.localPosition.dx / constraints.maxWidth) *
                          buckets.length)
                      .floor()
                      .clamp(0, buckets.length - 1);
                  setState(() {
                    _selectedBucketIndex =
                        _selectedBucketIndex == tappedIndex ? null : tappedIndex;
                  });
                },
                child: SizedBox(
                  key: const Key('analytics_trend_chart'),
                  height: 162,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _TrendBarChartPainter(
                      buckets: buckets,
                      todayUtc: todayUtc,
                      selectedIndex: selectedIdx,
                      peakBucket: peak,
                      barColor: context.brandAccent.withValues(alpha: 0.45),
                      highlightColor: context.brandAccent,
                      futureColor: AppColors.statusWarningStroke,
                      futureTextColor: context.isDarkMode
                          ? AppColors.statusWarningStroke
                          : AppColors.statusWarningText,
                      gridColor: context.borderSubtle,
                      labelColor: context.textSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
          if (hasFutureNonZeroBucket) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.schedule_rounded,
                  size: 14,
                  color: context.isDarkMode
                      ? AppColors.statusWarningStroke
                      : AppColors.statusWarningText,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Dashed bar: dated in the future',
                    key: const Key('analytics_future_bucket_caption'),
                    style: AppTypography.caption.copyWith(
                      color: context.isDarkMode
                          ? AppColors.statusWarningStroke
                          : AppColors.statusWarningText,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<_DateSpendGroup> _buildDateGroups(List<RecordWithExpense> allExpenses, DateTime now) {
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    final grouped = <DateTime, ({Map<String, int> totalsByCurrency, int count})>{};
    for (final item in allExpenses) {
      final txDate = item.expense.transactionDate;
      if (!_activeFilter.matches(txDate, now: now)) continue;
      final dayKey = DateTime.utc(txDate.year, txDate.month, txDate.day);
      final currency = item.expense.currencyCode;
      final prev = grouped[dayKey];
      final totals = prev != null
          ? Map<String, int>.from(prev.totalsByCurrency)
          : <String, int>{};
      totals[currency] = (totals[currency] ?? 0) + item.expense.amountMinor;
      grouped[dayKey] = (
        totalsByCurrency: totals,
        count: (prev?.count ?? 0) + 1,
      );
    }

    final sortedKeys = grouped.keys.toList()..sort();
    return [
      for (final day in sortedKeys)
        _DateSpendGroup(
          date: day,
          totalsByCurrency: Map<String, int>.unmodifiable(
            Map.fromEntries(
              grouped[day]!.totalsByCurrency.entries.toList()
                ..sort((a, b) => a.key.compareTo(b.key)),
            ),
          ),
          itemCount: grouped[day]!.count,
          isFuture: day.isAfter(todayUtc),
        ),
    ];
  }

  Widget _buildCategoryBreakdownCard(
    BuildContext context,
    SpendingBreakdown breakdown,
    List<RecordWithExpense> allExpenses,
    DateTime now,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final dateGroups = _breakdownMode == _BreakdownMode.byDate
        ? _buildDateGroups(allExpenses, now)
        : const <_DateSpendGroup>[];

    final segments = _breakdownMode == _BreakdownMode.byCategory
        ? [
            for (var i = 0; i < breakdown.categories.length; i++)
              SpendingDonutSegment(
                value: breakdown.categories[i].totalMinor.toDouble(),
                color: spendingChartPaletteColor(context, i),
              ),
          ]
        : [
            for (var i = 0; i < dateGroups.length; i++)
              SpendingDonutSegment(
                value: dateGroups[i].totalMinor.toDouble(),
                color: dateGroups[i].isFuture
                    ? AppColors.statusWarningStroke
                    : spendingChartPaletteColor(context, i),
              ),
          ];

    final countLabel = _breakdownMode == _BreakdownMode.byCategory
        ? '${breakdown.expenseCount} ${breakdown.expenseCount == 1 ? 'expense' : 'expenses'}'
        : '${dateGroups.length} ${dateGroups.length == 1 ? 'date' : 'dates'}';

    return Container(
      key: const Key('analytics_category_breakdown_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Breakdown',
                  style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildBreakdownToggleChip(
                      context: context,
                      key: const Key('analytics_breakdown_by_category'),
                      label: 'By category',
                      isSelected: _breakdownMode == _BreakdownMode.byCategory,
                      colorScheme: colorScheme,
                      onTap: () => setState(() => _breakdownMode = _BreakdownMode.byCategory),
                    ),
                    const SizedBox(width: 2),
                    _buildBreakdownToggleChip(
                      context: context,
                      key: const Key('analytics_breakdown_by_date'),
                      label: 'By date',
                      isSelected: _breakdownMode == _BreakdownMode.byDate,
                      colorScheme: colorScheme,
                      onTap: () => setState(() => _breakdownMode = _BreakdownMode.byDate),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!breakdown.hasMixedCurrencies) ...[
            const SizedBox(height: 16),
            Center(
              child: SpendingDonutChart(
                segments: segments,
                totalLabel: CurrencyFormatter.formatMinor(
                  breakdown.totalMinor,
                  currencyCode: breakdown.currencyCode,
                ),
                countLabel: countLabel,
                emptyRingColor: context.borderSubtle,
              ),
            ),
          ],
          const SizedBox(height: 18),
          if (_breakdownMode == _BreakdownMode.byCategory && breakdown.hasMixedCurrencies)
            Text(
              'Category totals require a single currency. Select By date to see amounts by currency.',
              style: TextStyle(color: context.textSecondary),
            )
          else if (_breakdownMode == _BreakdownMode.byCategory)
            for (var i = 0; i < breakdown.categories.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              SpendingCategoryCard(
                category: breakdown.categories[i],
                currencyCode: breakdown.currencyCode,
                accentColor: spendingChartPaletteColor(context, i),
                isExpanded: _expandedCategoryIds.contains(breakdown.categories[i].id),
                onToggle: () => _toggleCategory(breakdown.categories[i].id),
              ),
            ]
          else
            for (var i = 0; i < dateGroups.length; i++) ...[
              if (i > 0)
                Divider(height: 16, thickness: 1, color: context.borderSubtle),
              _buildDateBreakdownRow(
                context: context,
                group: dateGroups[i],
                dotColor: dateGroups[i].isFuture
                    ? AppColors.statusWarningStroke
                    : spendingChartPaletteColor(context, i),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildBreakdownToggleChip({
    required BuildContext context,
    required Key key,
    required String label,
    required bool isSelected,
    required ColorScheme colorScheme,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected ? colorScheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: AppTypography.caption.copyWith(
              fontWeight: FontWeight.w600,
              color: isSelected ? colorScheme.onPrimary : context.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDateBreakdownRow({
    required BuildContext context,
    required _DateSpendGroup group,
    required Color dotColor,
  }) {
    final month = _shortMonths[group.date.month - 1];
    final itemLabel = '${group.itemCount} ${group.itemCount == 1 ? 'item' : 'items'}';
    final leftLabel = '$month ${group.date.day} · $itemLabel';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            leftLabel,
            style: AppTypography.bodySecondary.copyWith(
              color: context.textPrimary,
              fontWeight: FontWeight.w500,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final entry in group.totalsByCurrency.entries)
              Text(
                CurrencyFormatter.formatMinor(entry.value, currencyCode: entry.key),
                style: AppTypography.bodySecondary.copyWith(
                  color: context.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMixedCurrencyNotice(BuildContext context, List<String> currencies) {
    final textColor =
        context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText;
    return Container(
      key: const Key('analytics_mixed_currency_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.isDarkMode
            ? AppColors.statusWarningStroke.withValues(alpha: 0.18)
            : AppColors.statusWarningFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.statusWarningStroke.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: textColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Mixed currencies (${currencies.join(', ')}) are shown separately without FX conversion.',
              style: AppTypography.caption.copyWith(color: textColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    DateTime now, {
    required bool hasExpensesInOtherRanges,
  }) {
    return Container(
      key: const Key('analytics_empty_state'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        children: [
          Icon(Icons.analytics_outlined, size: 34, color: context.textTertiary),
          const SizedBox(height: 8),
          Text(
            'No expenses recorded for ${_activeFilter.formatLabel(now)}.',
            style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
            textAlign: TextAlign.center,
          ),
          if (hasExpensesInOtherRanges && _activeFilter.preset != DateRangePreset.allTime) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const Key('analytics_view_all_time_button'),
              onPressed: () => _setFilter(const DateRangeFilter.allTime()),
              child: const Text('View All Time'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, Object error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          key: const Key('analytics_error_state'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: AppColors.statusDangerStroke),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: AppColors.statusDangerStroke, size: 40),
              const SizedBox(height: 10),
              Text(
                'Failed to load financial analytics: $error',
                style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const Key('analytics_retry_button'),
                onPressed: _retryStreams,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewTransactionsButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        key: const Key('analytics_view_matching_transactions_button'),
        onPressed: _openMatchingTransactions,
        style: OutlinedButton.styleFrom(
          foregroundColor: context.brandAccent,
          side: BorderSide(color: context.borderSubtle),
          backgroundColor: context.surfaceContainerLow,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: AppTypography.bodySecondary.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        child: const Text(
          'View matching transactions',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _TrendBarChartPainter extends CustomPainter {
  final List<SpendingTrendBucket> buckets;
  final DateTime todayUtc;
  final int? selectedIndex;
  final SpendingTrendBucket? peakBucket;
  final Color barColor;
  final Color highlightColor;
  final Color futureColor;
  final Color futureTextColor;
  final Color gridColor;
  final Color labelColor;

  const _TrendBarChartPainter({
    required this.buckets,
    required this.todayUtc,
    required this.selectedIndex,
    required this.peakBucket,
    required this.barColor,
    required this.highlightColor,
    required this.futureColor,
    required this.futureTextColor,
    required this.gridColor,
    required this.labelColor,
  });

  String _formatCompactMajor(int minor) {
    if (minor == 0) return '0';
    final major = minor / 100.0;
    if (major >= 1000000) {
      return '${(major / 1000000).toStringAsFixed(1)}M';
    }
    if (major >= 1000) {
      final k = major / 1000;
      return k == k.roundToDouble() ? '${k.toInt()}k' : '${k.toStringAsFixed(1)}k';
    }
    return major == major.roundToDouble() ? major.toInt().toString() : major.toStringAsFixed(0);
  }

  void _drawDashedRRect(Canvas canvas, RRect rrect, Paint paint) {
    final path = Path()..addRRect(rrect);
    const dashLength = 4.0;
    const gapLength = 3.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty) return;

    const labelHeight = 22.0;
    const valueLabelHeight = 18.0;
    final chartHeight = math.max(1.0, size.height - labelHeight - valueLabelHeight);

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;

    for (var i = 0; i <= 2; i++) {
      final y = valueLabelHeight + (chartHeight * i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final maxMinor = buckets.fold<int>(0, (m, b) => math.max(m, b.totalMinor));
    final slotWidth = size.width / buckets.length;
    final barWidth = math.min(28.0, math.max(6.0, slotWidth * 0.56));
    final labelStep = buckets.length > 7 ? (buckets.length / 5).ceil() : 1;

    for (var i = 0; i < buckets.length; i++) {
      final bucket = buckets[i];
      final centerX = slotWidth * i + slotWidth / 2;
      final isFuture = bucket.bucketStart.isAfter(todayUtc) && bucket.totalMinor > 0;
      final isHighlighted = selectedIndex != null
          ? selectedIndex == i
          : (peakBucket != null &&
              bucket.bucketStart == peakBucket!.bucketStart &&
              bucket.totalMinor > 0);

      final ratio = maxMinor <= 0 ? 0.0 : bucket.totalMinor / maxMinor;
      final barHeight = bucket.totalMinor > 0 ? math.max(4.0, ratio * chartHeight) : 2.0;
      final barTop = valueLabelHeight + chartHeight - barHeight;
      final barRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(
          centerX - barWidth / 2,
          barTop,
          barWidth,
          barHeight,
        ),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );

      if (isFuture) {
        final fillPaint = Paint()..color = futureColor.withValues(alpha: 0.14);
        canvas.drawRRect(barRect, fillPaint);
        final dashPaint = Paint()
          ..color = futureColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        _drawDashedRRect(canvas, barRect, dashPaint);
      } else {
        final paint = Paint()..color = isHighlighted ? highlightColor : barColor;
        canvas.drawRRect(barRect, paint);
      }

      if (buckets.length <= 12 || bucket.totalMinor > 0) {
        final valueText = _formatCompactMajor(bucket.totalMinor);
        final valuePainter = TextPainter(
          text: TextSpan(
            text: valueText,
            style: TextStyle(
              fontSize: 10,
              fontWeight: (isHighlighted || isFuture) ? FontWeight.w700 : FontWeight.w500,
              color: isFuture
                  ? futureTextColor
                  : (isHighlighted ? highlightColor : labelColor),
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: slotWidth);
        final vdx = (centerX - valuePainter.width / 2)
            .clamp(0.0, math.max(0.0, size.width - valuePainter.width))
            .toDouble();
        final vdy = math.max(0.0, barTop - valuePainter.height - 3);
        valuePainter.paint(canvas, Offset(vdx, vdy));
      }

      if (i % labelStep == 0 || i == buckets.length - 1) {
        final tp = TextPainter(
          text: TextSpan(
            text: bucket.label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: isHighlighted ? FontWeight.w700 : FontWeight.w500,
              color: isFuture
                  ? futureTextColor
                  : (isHighlighted ? highlightColor : labelColor),
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: slotWidth * labelStep);
        final dx =
            (centerX - tp.width / 2).clamp(0.0, math.max(0.0, size.width - tp.width)).toDouble();
        tp.paint(canvas, Offset(dx, valueLabelHeight + chartHeight + 5));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendBarChartPainter oldDelegate) {
    return oldDelegate.buckets != buckets ||
        oldDelegate.todayUtc != todayUtc ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.peakBucket != peakBucket ||
        oldDelegate.barColor != barColor ||
        oldDelegate.highlightColor != highlightColor ||
        oldDelegate.futureColor != futureColor ||
        oldDelegate.futureTextColor != futureTextColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor;
  }
}
