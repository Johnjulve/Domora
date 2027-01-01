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

class _FinancialAnalyticsScreenState extends ConsumerState<FinancialAnalyticsScreen> {
  late DateRangeFilter _activeFilter;
  final Set<String> _expandedCategoryIds = <String>{};
  bool _hasAutoExpandedTop = false;
  int? _selectedBucketIndex;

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
          _buildTrendCard(context, breakdown),
        ],
        const SizedBox(height: 16),
        if (breakdown.categories.isEmpty)
          _buildEmptyState(context, now, hasExpensesInOtherRanges: allExpenses.isNotEmpty)
        else
          _buildCategoryBreakdownCard(context, breakdown),
        const SizedBox(height: 18),
        _buildViewTransactionsButton(context),
      ],
    );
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

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < presets.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _buildPresetPill(
              context: context,
              preset: presets[i],
              isSelected: _activeFilter.preset == presets[i],
              colorScheme: colorScheme,
            ),
          ],
        ],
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
      color: isSelected ? colorScheme.primary : context.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: isSelected ? colorScheme.primary : context.borderSubtle,
        ),
      ),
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            preset.label,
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

    return Container(
      key: const Key('analytics_period_stepper'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Row(
        children: [
          IconButton(
            key: const Key('analytics_period_prev'),
            tooltip: 'Previous period',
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
                color: context.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            key: const Key('analytics_period_next'),
            tooltip: 'Next period',
            icon: Icon(
              Icons.chevron_right_rounded,
              color: canNext ? context.textPrimary : context.textTertiary,
            ),
            onPressed: canNext ? () => _setFilter(_activeFilter.nextPeriod(now)) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(BuildContext context, SpendingBreakdown breakdown) {
    final comparison = breakdown.comparison;
    final countText =
        '${breakdown.expenseCount} ${breakdown.expenseCount == 1 ? 'transaction' : 'transactions'}';

    return Container(
      key: const Key('analytics_summary_card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Total Spend',
            style: AppTypography.caption.copyWith(
              color: context.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          if (breakdown.hasMixedCurrencies)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final entry in breakdown.totalsByCurrency.entries)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                        fontSize: 18,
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
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: context.textPrimary,
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                countText,
                style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
              ),
              if (!breakdown.hasMixedCurrencies && breakdown.trendBuckets.isNotEmpty)
                Text(
                  'Avg ${CurrencyFormatter.formatMinor(breakdown.averagePerBucketMinor, currencyCode: breakdown.currencyCode)} / period',
                  style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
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

  Widget _buildTrendCard(BuildContext context, SpendingBreakdown breakdown) {
    final buckets = breakdown.trendBuckets;
    final peak = breakdown.peakBucket;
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
                  'Spending Trend',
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
                  height: 148,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _TrendBarChartPainter(
                      buckets: buckets,
                      selectedIndex: selectedIdx,
                      peakBucket: peak,
                      barColor: context.brandAccent.withValues(alpha: 0.45),
                      highlightColor: context.brandAccent,
                      gridColor: context.borderSubtle,
                      labelColor: context.textSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryBreakdownCard(BuildContext context, SpendingBreakdown breakdown) {
    final segments = [
      for (var i = 0; i < breakdown.categories.length; i++)
        SpendingDonutSegment(
          value: breakdown.categories[i].totalMinor.toDouble(),
          color: spendingChartPaletteColor(context, i),
        ),
    ];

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
          Text(
            'Category Breakdown',
            style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
          ),
          const SizedBox(height: 16),
          Center(
            child: SpendingDonutChart(
              segments: segments,
              totalLabel: CurrencyFormatter.formatMinor(
                breakdown.totalMinor,
                currencyCode: breakdown.currencyCode,
              ),
              countLabel:
                  '${breakdown.expenseCount} ${breakdown.expenseCount == 1 ? 'expense' : 'expenses'}',
              emptyRingColor: context.borderSubtle,
            ),
          ),
          const SizedBox(height: 18),
          for (var i = 0; i < breakdown.categories.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            SpendingCategoryCard(
              category: breakdown.categories[i],
              currencyCode: breakdown.currencyCode,
              accentColor: spendingChartPaletteColor(context, i),
              isExpanded: _expandedCategoryIds.contains(breakdown.categories[i].id),
              onToggle: () => _toggleCategory(breakdown.categories[i].id),
            ),
          ],
        ],
      ),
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
    return OutlinedButton.icon(
      key: const Key('analytics_view_matching_transactions_button'),
      onPressed: _openMatchingTransactions,
      icon: const Icon(Icons.receipt_long_outlined, size: 18),
      label: const Text(
        'View Matching Transactions',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: context.brandAccent,
        side: BorderSide(color: context.borderSubtle),
        backgroundColor: context.surfaceCard,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        textStyle: AppTypography.bodySecondary.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TrendBarChartPainter extends CustomPainter {
  final List<SpendingTrendBucket> buckets;
  final int? selectedIndex;
  final SpendingTrendBucket? peakBucket;
  final Color barColor;
  final Color highlightColor;
  final Color gridColor;
  final Color labelColor;

  const _TrendBarChartPainter({
    required this.buckets,
    required this.selectedIndex,
    required this.peakBucket,
    required this.barColor,
    required this.highlightColor,
    required this.gridColor,
    required this.labelColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty) return;

    const labelHeight = 22.0;
    const topPadding = 8.0;
    final chartHeight = math.max(1.0, size.height - labelHeight - topPadding);

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;

    for (var i = 0; i <= 2; i++) {
      final y = topPadding + (chartHeight * i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final maxMinor = buckets.fold<int>(0, (m, b) => math.max(m, b.totalMinor));
    final slotWidth = size.width / buckets.length;
    final barWidth = math.min(28.0, math.max(6.0, slotWidth * 0.56));
    final labelStep = buckets.length > 7 ? (buckets.length / 5).ceil() : 1;

    for (var i = 0; i < buckets.length; i++) {
      final bucket = buckets[i];
      final centerX = slotWidth * i + slotWidth / 2;
      final isHighlighted = selectedIndex != null
          ? selectedIndex == i
          : (peakBucket != null &&
              bucket.bucketStart == peakBucket!.bucketStart &&
              bucket.totalMinor > 0);

      final ratio = maxMinor <= 0 ? 0.0 : bucket.totalMinor / maxMinor;
      final barHeight = bucket.totalMinor > 0 ? math.max(4.0, ratio * chartHeight) : 2.0;
      final barRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(
          centerX - barWidth / 2,
          topPadding + chartHeight - barHeight,
          barWidth,
          barHeight,
        ),
        topLeft: const Radius.circular(5),
        topRight: const Radius.circular(5),
      );

      final paint = Paint()..color = isHighlighted ? highlightColor : barColor;
      canvas.drawRRect(barRect, paint);

      if (i % labelStep == 0 || i == buckets.length - 1) {
        final tp = TextPainter(
          text: TextSpan(
            text: bucket.label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: isHighlighted ? FontWeight.w700 : FontWeight.w500,
              color: isHighlighted ? highlightColor : labelColor,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: slotWidth * labelStep);
        final dx =
            (centerX - tp.width / 2).clamp(0.0, math.max(0.0, size.width - tp.width)).toDouble();
        tp.paint(canvas, Offset(dx, topPadding + chartHeight + 5));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendBarChartPainter oldDelegate) {
    return oldDelegate.buckets != buckets ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.peakBucket != peakBucket ||
        oldDelegate.barColor != barColor ||
        oldDelegate.highlightColor != highlightColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor;
  }
}
