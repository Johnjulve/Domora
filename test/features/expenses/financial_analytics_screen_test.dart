import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/categories/domain/category.dart';
import 'package:domora/features/expenses/domain/date_range_filter.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/financial_analytics_screen.dart';
import 'package:domora/features/expenses/presentation/spending_breakdown_sheet.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/today/presentation/activity_history_screen.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final refDate = DateTime.utc(2027, 1, 20);

  final categories = [
    Category(
      id: CategoryRepositoryImpl.billsExpensesCategoryId,
      workspaceId: AppConstants.defaultWorkspaceId,
      name: 'Bills & Expenses',
      iconKey: 'receipt_long',
      colorHex: '#1E4B38',
      createdAt: refDate,
    ),
  ];

  final subCategories = [
    Category(
      id: 'cat-sub-bill',
      workspaceId: AppConstants.defaultWorkspaceId,
      parentCategoryId: CategoryRepositoryImpl.billsExpensesCategoryId,
      name: 'Bill',
      iconKey: 'receipt_long',
      colorHex: '#1E4B38',
      createdAt: refDate,
    ),
  ];

  RecordWithExpense makeExpense({
    required String id,
    required String title,
    required int amountMinor,
    required DateTime date,
    String currency = 'PHP',
  }) {
    return RecordWithExpense(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: 'cat-sub-bill',
        recordType: 'expense',
        title: title,
        createdAt: date,
        updatedAt: date,
      ),
      expense: ExpenseItem(
        recordId: id,
        amountMinor: amountMinor,
        currencyCode: currency,
        transactionDate: date,
        expenseCategory: 'utility',
      ),
    );
  }

  Widget buildSubject({
    required List<RecordWithExpense> expenses,
    DateRangeFilter? initialFilter,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [
        dashboardExpensesStreamProvider.overrideWith((ref) => Stream.value(expenses)),
        activeAssetsStreamProvider.overrideWith((ref) => Stream.value(const <RecordWithAsset>[])),
        defaultCategoriesStreamProvider.overrideWith((ref) => Stream.value(categories)),
        billsExpensesSubCategoriesStreamProvider.overrideWith((ref) => Stream.value(subCategories)),
        dashboardBillsStreamProvider.overrideWith((ref) => Stream.value(const <RecordWithBill>[])),
        dashboardTasksStreamProvider.overrideWith((ref) => Stream.value(const <RecordWithTask>[])),
        dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value(const <RecordWithAsset>[])),
        dashboardDocumentsStreamProvider
            .overrideWith((ref) => Stream.value(const <RecordWithDocument>[])),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: FinancialAnalyticsScreen(
          initialFilter: initialFilter,
          referenceDate: refDate,
        ),
      ),
    );
  }

  group('FinancialAnalyticsScreen', () {
    testWidgets('renders summary, comparison badge, trend chart, and supports period stepping',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final expenses = [
        makeExpense(
          id: 'jan-1',
          title: 'Jan Power',
          amountMinor: 150000,
          date: DateTime.utc(2027, 1, 10),
        ),
        makeExpense(
          id: 'dec-1',
          title: 'Dec Power',
          amountMinor: 100000,
          date: DateTime.utc(2026, 12, 12),
        ),
      ];

      await tester.pumpWidget(buildSubject(expenses: expenses));
      await tester.pumpAndSettle();

      expect(find.text('Financial Analytics'), findsOneWidget);
      expect(find.text('January 2027'), findsOneWidget);
      expect(find.byKey(const Key('analytics_total_spend_value')), findsOneWidget);
      expect(find.text('PHP 1,500.00'), findsWidgets);
      expect(find.text('+50.0% vs December 2026'), findsOneWidget);
      expect(find.byKey(const Key('analytics_trend_card')), findsOneWidget);
      expect(find.byKey(const Key('analytics_category_breakdown_card')), findsOneWidget);

      // Step backward to December 2026
      await tester.tap(find.byKey(const Key('analytics_period_prev')));
      await tester.pumpAndSettle();

      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('PHP 1,000.00'), findsWidgets);
      expect(find.text('No prior spend in November 2026'), findsOneWidget);

      // Step forward back to January 2027
      await tester.tap(find.byKey(const Key('analytics_period_next')));
      await tester.pumpAndSettle();
      expect(find.text('January 2027'), findsOneWidget);
    });

    testWidgets('switches presets and handles custom range and empty state', (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final expenses = [
        makeExpense(
          id: 'old-1',
          title: 'Nov Water',
          amountMinor: 80000,
          date: DateTime.utc(2026, 11, 5),
        ),
      ];

      await tester.pumpWidget(buildSubject(expenses: expenses));
      await tester.pumpAndSettle();

      // Current month (Jan 2027) is empty -> shows View All Time shortcut
      expect(find.byKey(const Key('analytics_empty_state')), findsOneWidget);
      await tester.tap(find.byKey(const Key('analytics_view_all_time_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('analytics_period_stepper')), findsNothing);
      expect(find.text('PHP 800.00'), findsWidgets);

      // Custom range passed via initialFilter (fresh widget tree)
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(
        buildSubject(
          expenses: expenses,
          initialFilter: DateRangeFilter.custom(
            start: DateTime.utc(2026, 11, 1),
            end: DateTime.utc(2026, 11, 10),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nov 1 – Nov 10, 2026'), findsOneWidget);
      expect(find.text('PHP 800.00'), findsWidgets);
    });

    testWidgets('keeps mixed currencies separate across category and date views',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final expenses = [
        makeExpense(
          id: 'php-1',
          title: 'PHP Bill',
          amountMinor: 200000,
          date: DateTime.utc(2027, 1, 5),
          currency: 'PHP',
        ),
        makeExpense(
          id: 'usd-1',
          title: 'USD Sub',
          amountMinor: 1500,
          date: DateTime.utc(2027, 1, 6),
          currency: 'USD',
        ),
      ];

      await tester.pumpWidget(buildSubject(expenses: expenses));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('analytics_mixed_currency_notice')), findsOneWidget);
      void expectSeparateTotals() {
        expect(find.text('PHP 2,000.00'), findsWidgets);
        expect(find.text('USD 15.00'), findsWidgets);
        expect(find.text('PHP 2,015.00'), findsNothing);
        expect(find.byType(SpendingDonutChart), findsNothing);
        expect(find.byType(SpendingCategoryCard), findsNothing);
      }

      expectSeparateTotals();
      expect(find.textContaining('Category totals require'), findsOneWidget);
      expect(find.byKey(const Key('analytics_trend_card')), findsNothing);
      expect(find.byKey(const Key('analytics_comparison_badge')), findsNothing);

      // Switching to By date keeps currencies separate without summing minor units
      final byDateChip = find.byKey(const Key('analytics_breakdown_by_date'));
      await tester.ensureVisible(byDateChip);
      await tester.tap(byDateChip);
      await tester.pumpAndSettle();

      expect(find.text('Jan 5 · 1 item'), findsOneWidget);
      expect(find.text('Jan 6 · 1 item'), findsOneWidget);
      expectSeparateTotals();
      expect(find.textContaining('Category totals require'), findsNothing);

      final byCategoryChip = find.byKey(const Key('analytics_breakdown_by_category'));
      await tester.ensureVisible(byCategoryChip);
      await tester.tap(byCategoryChip);
      await tester.pumpAndSettle();
      expectSeparateTotals();
      expect(find.textContaining('Category totals require'), findsOneWidget);
      expect(find.text('Jan 5 · 1 item'), findsNothing);
    });

    testWidgets('tapping View Matching Transactions opens ActivityHistoryScreen with active filter',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final expenses = [
        makeExpense(
          id: 'jan-1',
          title: 'Jan Power',
          amountMinor: 150000,
          date: DateTime.utc(2027, 1, 10),
        ),
        makeExpense(
          id: 'dec-1',
          title: 'Dec Power',
          amountMinor: 100000,
          date: DateTime.utc(2026, 12, 12),
        ),
      ];

      await tester.pumpWidget(buildSubject(expenses: expenses));
      await tester.pumpAndSettle();

      final button = find.byKey(const Key('analytics_view_matching_transactions_button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.byType(ActivityHistoryScreen), findsOneWidget);
      expect(find.text('Transaction History'), findsOneWidget);
      expect(find.text('Jan Power'), findsOneWidget);
      expect(find.text('Dec Power'), findsNothing);
      expect(find.byKey(const Key('transactions_summary_range_label')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('transactions_summary_card')),
          matching: find.text('January 2027'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows Avg each, By date breakdown toggle, and dashed future bar caption',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // refDate is 2027-01-20; Jan 29 is in the future (week 5 starts after Jan 20).
      final expenses = [
        makeExpense(
          id: 'jan-past-1',
          title: 'Jan 1 Groceries',
          amountMinor: 50000,
          date: DateTime.utc(2027, 1, 1),
        ),
        makeExpense(
          id: 'jan-past-2',
          title: 'Jan 1 Coffee',
          amountMinor: 10000,
          date: DateTime.utc(2027, 1, 1),
        ),
        makeExpense(
          id: 'jan-future-1',
          title: 'Jan 29 Scheduled Bill',
          amountMinor: 30000,
          date: DateTime.utc(2027, 1, 29),
        ),
      ];

      await tester.pumpWidget(buildSubject(expenses: expenses));
      await tester.pumpAndSettle();

      // Compact summary card: total PHP 900.00 across 3 transactions -> Avg PHP 300.00 each
      expect(find.text('3 transactions'), findsOneWidget);
      expect(find.text('Avg PHP 300.00 each'), findsOneWidget);

      // Future-dated bucket caption is shown
      expect(find.byKey(const Key('analytics_future_bucket_caption')), findsOneWidget);
      expect(find.text('Dashed bar: dated in the future'), findsOneWidget);

      // Switch Breakdown toggle to By date
      final byDateChip = find.byKey(const Key('analytics_breakdown_by_date'));
      await tester.ensureVisible(byDateChip);
      await tester.tap(byDateChip);
      await tester.pumpAndSettle();

      expect(find.text('2 dates'), findsOneWidget);
      expect(find.text('Jan 1 · 2 items'), findsOneWidget);
      expect(find.text('PHP 600.00'), findsOneWidget);
      expect(find.text('Jan 29 · 1 item'), findsOneWidget);
      expect(find.text('PHP 300.00'), findsOneWidget);
    });
  });
}
