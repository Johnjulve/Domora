import 'dart:async';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/bills/presentation/bill_detail_sheet.dart';
import 'package:domora/features/expenses/domain/date_range_filter.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/today/presentation/activity_history_screen.dart';
import 'package:domora/features/today/presentation/today_screen.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Deterministic local reference date: Dec 12, 2026 at 14:00.
  final referenceDate = DateTime(2026, 12, 12, 14, 0);

  // Fixture dates
  final todayLate = DateTime(2026, 12, 12, 12, 30);
  final todayEarly = DateTime(2026, 12, 12, 9, 0);
  final yesterday = DateTime(2026, 12, 11, 16, 0);
  final thisWeek = DateTime(2026, 12, 8, 10, 0);
  final lastMonth = DateTime(2026, 11, 15, 11, 0);
  final olderMonth = DateTime(2026, 10, 20, 8, 30);

  Record makeRecord({
    required String id,
    required String type,
    required String title,
    String? description,
    required DateTime updatedAt,
  }) {
    return Record(
      id: id,
      workspaceId: AppConstants.defaultWorkspaceId,
      recordType: type,
      title: title,
      description: description,
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }

  // 3 expenses: standalone, bill payment, vehicle maintenance (2 PHP + 1 USD to test per-currency totals)
  final billPaymentExpense = RecordWithExpense(
    record: makeRecord(
      id: 'exp-bill-pay',
      type: 'expense',
      title: 'Meralco Dec Payment',
      description: 'Auto-logged electricity payment',
      updatedAt: todayLate,
    ),
    expense: ExpenseItem(
      recordId: 'exp-bill-pay',
      amountMinor: 425000, // PHP 4,250.00
      currencyCode: 'PHP',
      transactionDate: todayLate,
      expenseCategory: 'utility',
      linkedBillRecordId: 'bill-1',
      paymentMethod: 'Bank Transfer',
    ),
    linkedBillTitle: 'Meralco Electricity',
  );

  final vehicleMaintenanceExpense = RecordWithExpense(
    record: makeRecord(
      id: 'exp-maint',
      type: 'expense',
      title: 'Civic 20k PMS Oil Change',
      description: 'Synthetic oil and filter replacement',
      updatedAt: yesterday,
    ),
    expense: ExpenseItem(
      recordId: 'exp-maint',
      amountMinor: 650000, // PHP 6,500.00
      currencyCode: 'PHP',
      transactionDate: yesterday,
      expenseCategory: 'maintenance',
      linkedAssetRecordId: 'asset-1',
    ),
    linkedAssetTitle: 'Honda Civic',
  );

  final standaloneExpense = RecordWithExpense(
    record: makeRecord(
      id: 'exp-standalone',
      type: 'expense',
      title: 'Cloud Storage Annual',
      description: 'Backup storage renewal',
      updatedAt: lastMonth,
    ),
    expense: ExpenseItem(
      recordId: 'exp-standalone',
      amountMinor: 9900, // USD 99.00
      currencyCode: 'USD',
      transactionDate: lastMonth,
      expenseCategory: 'subscription',
    ),
  );

  final billItem = RecordWithBill(
    record: makeRecord(
      id: 'bill-1',
      type: 'bill',
      title: 'Meralco Electricity',
      description: 'Monthly power bill',
      updatedAt: todayEarly,
    ),
    bill: BillItem(
      recordId: 'bill-1',
      utilityType: 'electricity',
      providerName: 'Meralco',
      dueDate: DateTime(2026, 12, 20),
      amountDueMinor: 425000,
      currencyCode: 'PHP',
      paymentStatus: 'unpaid',
    ),
  );

  final taskItem = RecordWithTask(
    record: makeRecord(
      id: 'task-1',
      type: 'task',
      title: 'Replace Aircon Filter',
      description: 'Clean bedroom split-type unit',
      updatedAt: thisWeek,
    ),
    task: TaskItem(
      recordId: 'task-1',
      priority: 'high',
      status: 'completed',
      completedAt: thisWeek,
    ),
  );

  final assetItem = RecordWithAsset(
    record: makeRecord(
      id: 'asset-1',
      type: 'asset',
      title: 'Honda Civic',
      description: 'Family sedan',
      updatedAt: lastMonth.subtract(const Duration(hours: 2)),
    ),
    asset: const Asset(
      recordId: 'asset-1',
      brand: 'Honda',
      model: 'Civic RS',
    ),
  );

  // Non-asset record in dashboardRecordsStreamProvider that MUST NOT be duplicated under Assets.
  final nonAssetRecordInStream = RecordWithAsset(
    record: makeRecord(
      id: 'bill-1',
      type: 'bill',
      title: 'Meralco Electricity',
      updatedAt: todayEarly,
    ),
  );

  final documentItem = RecordWithDocument(
    record: makeRecord(
      id: 'doc-1',
      type: 'document',
      title: 'Civic Extended Warranty',
      description: '3-year dealer coverage',
      updatedAt: olderMonth,
    ),
    document: const DocumentItem(
      recordId: 'doc-1',
      fileName: 'civic_warranty.pdf',
      documentType: 'warranty',
    ),
  );

  Widget buildSubject({
    ActivityHistoryFilter initialFilter = ActivityHistoryFilter.all,
    DateRangeFilter? initialDateRange,
    ThemeMode themeMode = ThemeMode.light,
    List<RecordWithExpense>? expenses,
    List<RecordWithBill>? bills,
    List<RecordWithTask>? tasks,
    List<RecordWithAsset>? records,
    List<RecordWithDocument>? documents,
    Object? expensesError,
  }) {
    final allExpenses = expenses ?? [billPaymentExpense, vehicleMaintenanceExpense, standaloneExpense];
    final allBills = bills ?? [billItem];
    final allTasks = tasks ?? [taskItem];
    final allRecords = records ?? [assetItem, nonAssetRecordInStream];
    final allDocuments = documents ?? [documentItem];

    return ProviderScope(
      overrides: [
        dashboardExpensesStreamProvider.overrideWith((ref) {
          if (expensesError != null) {
            return Stream<List<RecordWithExpense>>.error(expensesError);
          }
          return Stream.value(allExpenses);
        }),
        dashboardBillsStreamProvider.overrideWith((ref) => Stream.value(allBills)),
        dashboardTasksStreamProvider.overrideWith((ref) => Stream.value(allTasks)),
        dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value(allRecords)),
        dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value(allDocuments)),
        billPaymentHistoryStreamProvider.overrideWith((ref, _) => Stream.value(const [])),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: ActivityHistoryScreen(
          initialFilter: initialFilter,
          initialDateRange: initialDateRange,
          referenceDate: referenceDate,
        ),
      ),
    );
  }

  group('ActivityHistoryScreen', () {
    testWidgets(
      '1. All view displays all 5 entity types sorted newest-first under Today / Yesterday / Month Year headers without duplicating non-asset records',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        expect(find.text('Activity & Transactions'), findsOneWidget);

        // All 7 unique items (3 expenses + 1 bill + 1 task + 1 asset + 1 document)
        expect(find.text('All 7'), findsOneWidget);
        expect(find.text('Transactions 3'), findsOneWidget);
        expect(find.text('Bills 1'), findsOneWidget);
        expect(find.text('Tasks 1'), findsOneWidget);
        expect(find.text('Assets 1'), findsOneWidget);
        expect(find.text('Documents 1'), findsOneWidget);

        // Compact date-range dropdown defaults to All time
        expect(find.byKey(const Key('activity_date_range_dropdown')), findsOneWidget);
        expect(find.text('All time'), findsOneWidget);

        // Date section headers
        expect(find.text('Today, Dec 12'), findsOneWidget);
        expect(find.text('Yesterday, Dec 11'), findsOneWidget);
        expect(find.text('This Week'), findsOneWidget);
        expect(find.text('November 2026'), findsOneWidget);
        expect(find.text('October 2026'), findsOneWidget);

        // Verify all 7 items are present and bill is not duplicated from dashboardRecordsStreamProvider
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Meralco Electricity'), findsOneWidget);
        expect(find.text('Civic 20k PMS Oil Change'), findsOneWidget);
        expect(find.text('Replace Aircon Filter'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsOneWidget);
        expect(find.text('Honda Civic'), findsOneWidget);
        expect(find.text('Civic Extended Warranty'), findsOneWidget);

        // Verify newest-first vertical order
        final yTodayLate = tester.getTopLeft(find.text('Meralco Dec Payment')).dy;
        final yTodayEarly = tester.getTopLeft(find.text('Meralco Electricity')).dy;
        final yYesterday = tester.getTopLeft(find.text('Civic 20k PMS Oil Change')).dy;
        final yThisWeek = tester.getTopLeft(find.text('Replace Aircon Filter')).dy;
        final yNovExpense = tester.getTopLeft(find.text('Cloud Storage Annual')).dy;
        final yNovAsset = tester.getTopLeft(find.text('Honda Civic')).dy;
        final yOctDoc = tester.getTopLeft(find.text('Civic Extended Warranty')).dy;

        expect(yTodayLate, lessThan(yTodayEarly));
        expect(yTodayEarly, lessThan(yYesterday));
        expect(yYesterday, lessThan(yThisWeek));
        expect(yThisWeek, lessThan(yNovExpense));
        expect(yNovExpense, lessThan(yNovAsset));
        expect(yNovAsset, lessThan(yOctDoc));

        // Summary card is hidden on All filter
        expect(find.byKey(const Key('transactions_summary_card')), findsNothing);
      },
    );

    testWidgets(
      '2. Transactions filter shows all 3 expenses with source badges and per-currency summary card while hiding non-expenses',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          buildSubject(initialFilter: ActivityHistoryFilter.transactions),
        );
        await tester.pumpAndSettle();

        // Title uses Transaction History when opened directly on Transactions
        expect(find.text('Transaction History'), findsOneWidget);

        // Summary card with honest per-currency totals (PHP 4,250 + 6,500 = 10,750; USD 99.00)
        expect(find.byKey(const Key('transactions_summary_card')), findsOneWidget);
        expect(find.text('3 transactions'), findsOneWidget);
        expect(find.text('PHP 10,750.00'), findsOneWidget);
        expect(find.text('USD 99.00'), findsAtLeastNWidgets(1));

        // All 3 expense items and their category subtitles are visible
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Bill Payment'), findsOneWidget);
        expect(find.text('Bank Transfer'), findsOneWidget);
        expect(find.text('Civic 20k PMS Oil Change'), findsOneWidget);
        expect(find.text('Maintenance'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsOneWidget);
        expect(find.text('Subscription & Dues · Nov 15'), findsOneWidget);

        // Non-expense items are hidden
        expect(find.text('Meralco Electricity'), findsNothing);
        expect(find.text('Replace Aircon Filter'), findsNothing);
        expect(find.text('Honda Civic'), findsNothing);
        expect(find.text('Civic Extended Warranty'), findsNothing);

        // Switching away updates AppBar title to Activity & Transactions
        await tester.tap(find.byKey(const Key('activity_filter_all')));
        await tester.pumpAndSettle();
        expect(find.text('Activity & Transactions'), findsOneWidget);
      },
    );

    testWidgets(
      '3. Bills, Tasks, Assets, and Documents filter chips isolate their respective items accurately',
      (tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        Future<void> tapFilter(String name) async {
          final chip = find.byKey(Key('activity_filter_$name'));
          await tester.ensureVisible(chip);
          await tester.pumpAndSettle();
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }

        // Bills
        await tapFilter('bills');
        expect(find.text('Meralco Electricity'), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsNothing);
        expect(find.text('Replace Aircon Filter'), findsNothing);
        expect(find.text('Honda Civic'), findsNothing);
        expect(find.text('Civic Extended Warranty'), findsNothing);

        // Tasks
        await tapFilter('tasks');
        expect(find.text('Replace Aircon Filter'), findsOneWidget);
        expect(find.text('Meralco Electricity'), findsNothing);
        expect(find.text('Honda Civic'), findsNothing);

        // Assets
        await tapFilter('assets');
        expect(find.text('Honda Civic'), findsOneWidget);
        expect(find.text('Replace Aircon Filter'), findsNothing);
        expect(find.text('Civic Extended Warranty'), findsNothing);

        // Documents
        await tapFilter('documents');
        expect(find.text('Civic Extended Warranty'), findsOneWidget);
        expect(find.text('Honda Civic'), findsNothing);
        expect(find.text('Meralco Dec Payment'), findsNothing);
      },
    );

    testWidgets(
      '4. Search bar filters items by title and amount and recovers from empty search with Clear filters',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        final searchField = find.byKey(const Key('activity_history_search_field'));

        // Search by title
        await tester.enterText(searchField, 'aircon');
        await tester.pumpAndSettle();
        expect(find.text('Replace Aircon Filter'), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsNothing);

        // Search by formatted amount
        await tester.enterText(searchField, '6,500.00');
        await tester.pumpAndSettle();
        expect(find.text('Civic 20k PMS Oil Change'), findsOneWidget);
        expect(find.text('Replace Aircon Filter'), findsNothing);

        // Non-matching search shows empty-search state with Clear filters button
        await tester.enterText(searchField, 'nonexistent-xyz');
        await tester.pumpAndSettle();
        expect(find.text('No matching records found.'), findsOneWidget);
        expect(find.text('Clear filters'), findsOneWidget);

        // Clear filters restores full list
        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Civic Extended Warranty'), findsOneWidget);
      },
    );

    testWidgets(
      '5. Tapping a transaction row opens ExpenseDetailSheet and tapping a bill row opens BillDetailSheet',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(buildSubject());
        await tester.pumpAndSettle();

        // Tap transaction row -> ExpenseDetailSheet
        await tester.tap(find.text('Meralco Dec Payment'));
        await tester.pumpAndSettle();
        expect(find.byType(ExpenseDetailSheet), findsOneWidget);

        // Dismiss sheet
        Navigator.of(tester.element(find.byType(ExpenseDetailSheet))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(ExpenseDetailSheet), findsNothing);

        // Tap bill row -> BillDetailSheet
        await tester.tap(find.text('Meralco Electricity'));
        await tester.pumpAndSettle();
        expect(find.byType(BillDetailSheet), findsOneWidget);
      },
    );

    testWidgets(
      '6. Error state shows error message and Retry button; Dark Mode renders cleanly with zero overflow at 360x800',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // First verify error state + Retry recovery
        var shouldFail = true;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dashboardExpensesStreamProvider.overrideWith((ref) {
                if (shouldFail) {
                  return Stream<List<RecordWithExpense>>.error(
                    StateError('Database unavailable'),
                  );
                }
                return Stream.value([billPaymentExpense, vehicleMaintenanceExpense, standaloneExpense]);
              }),
              dashboardBillsStreamProvider.overrideWith((ref) => Stream.value([billItem])),
              dashboardTasksStreamProvider.overrideWith((ref) => Stream.value([taskItem])),
              dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value([assetItem])),
              dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value([documentItem])),
              billPaymentHistoryStreamProvider.overrideWith((ref, _) => Stream.value(const [])),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: ActivityHistoryScreen(
                initialFilter: ActivityHistoryFilter.transactions,
                referenceDate: referenceDate,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unable to load activity history'), findsOneWidget);
        expect(find.textContaining('Database unavailable'), findsOneWidget);
        expect(find.byKey(const Key('activity_history_retry_button')), findsOneWidget);

        // Flip error flag and tap Retry -> recovers cleanly in Dark Mode at 360x800
        shouldFail = false;
        await tester.tap(find.byKey(const Key('activity_history_retry_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('transactions_summary_card')), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Civic 20k PMS Oil Change'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '7. Partial initial loading shows CircularProgressIndicator instead of false empty state and renders once stream emits',
      (tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final pendingExpenses = StreamController<List<RecordWithExpense>>();
        addTearDown(pendingExpenses.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dashboardExpensesStreamProvider.overrideWith((ref) => pendingExpenses.stream),
              dashboardBillsStreamProvider.overrideWith((ref) => Stream.value([billItem])),
              dashboardTasksStreamProvider.overrideWith((ref) => Stream.value([taskItem])),
              dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value([assetItem])),
              dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value([documentItem])),
              billPaymentHistoryStreamProvider.overrideWith((ref, _) => Stream.value(const [])),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              home: ActivityHistoryScreen(
                initialFilter: ActivityHistoryFilter.transactions,
                referenceDate: referenceDate,
              ),
            ),
          ),
        );
        await tester.pump();

        // While expenses stream has not emitted its initial snapshot, show loading spinner
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('No matching records found.'), findsNothing);
        expect(find.text('No activity recorded yet.'), findsNothing);

        // Once expenses stream emits, transactions and summary card render cleanly
        pendingExpenses.add([billPaymentExpense, vehicleMaintenanceExpense]);
        await tester.pumpAndSettle();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byKey(const Key('transactions_summary_card')), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Civic 20k PMS Oil Change'), findsOneWidget);
      },
    );

    testWidgets(
      '8. TodayScreen Recent Records Activity See all button navigates to ActivityHistoryScreen on All filter',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dashboardExpensesStreamProvider.overrideWith(
                (ref) => Stream.value([billPaymentExpense, vehicleMaintenanceExpense, standaloneExpense]),
              ),
              dashboardBillsStreamProvider.overrideWith((ref) => Stream.value([billItem])),
              upcomingBillsStreamProvider.overrideWith((ref) => Stream.value([billItem])),
              dashboardTasksStreamProvider.overrideWith((ref) => Stream.value([taskItem])),
              dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value([assetItem, nonAssetRecordInStream])),
              dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value([documentItem])),
              workspaceTotalExpensesByCurrencyProvider.overrideWith((ref) => Stream.value(const {'PHP': 1084900})),
              billPaymentHistoryStreamProvider.overrideWith((ref, _) => Stream.value(const [])),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              home: const TodayScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final seeAllButton = find.byKey(const Key('recent_activity_see_all_button'));
        await tester.scrollUntilVisible(
          seeAllButton,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(seeAllButton, findsOneWidget);
        await tester.tap(seeAllButton);
        await tester.pumpAndSettle();

        expect(find.byType(ActivityHistoryScreen), findsOneWidget);
        expect(find.text('Activity & Transactions'), findsOneWidget);
        expect(find.text('All 7'), findsOneWidget);
        expect(find.byKey(const Key('transactions_summary_card')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '9. Date-range chip filtering, initialDateRange, summary range label, and Clear filters work together',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          buildSubject(
            initialFilter: ActivityHistoryFilter.transactions,
            initialDateRange: const DateRangeFilter.preset(DateRangePreset.thisMonth),
          ),
        );
        await tester.pumpAndSettle();

        // Only Dec 2026 expenses visible (PHP 4,250 + 6,500 = 10,750); Nov USD expense hidden
        expect(find.byKey(const Key('activity_date_range_dropdown')), findsOneWidget);
        expect(find.text('This month'), findsOneWidget);
        expect(find.byKey(const Key('transactions_summary_range_label')), findsOneWidget);
        expect(find.text('December 2026'), findsOneWidget);
        expect(find.text('2 transactions'), findsOneWidget);
        expect(find.text('PHP 10,750.00'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsNothing);

        // Open date-range dropdown and select Last month -> only Nov USD expense visible
        await tester.tap(find.byKey(const Key('activity_date_range_dropdown')));
        await tester.pumpAndSettle();
        final lastMonthOption = find.byKey(const Key('activity_date_range_lastMonth'));
        expect(lastMonthOption, findsOneWidget);
        await tester.tap(lastMonthOption);
        await tester.pumpAndSettle();

        expect(find.text('Last month'), findsOneWidget);
        expect(find.text('November 2026'), findsWidgets);
        expect(find.text('1 transaction'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsNothing);

        // Search something non-matching and tap Clear filters -> resets date range to All time
        await tester.enterText(
          find.byKey(const Key('activity_history_search_field')),
          'does-not-exist',
        );
        await tester.pumpAndSettle();
        expect(find.text('Clear filters'), findsOneWidget);

        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();

        expect(find.text('All 7'), findsOneWidget);
        expect(find.text('All time'), findsOneWidget);
        expect(find.text('Meralco Dec Payment'), findsOneWidget);
        expect(find.text('Cloud Storage Annual'), findsOneWidget);
      },
    );

    testWidgets(
      '10. Date section headers display per-currency transaction totals alongside count and omit totals for non-transaction sections',
      (tester) async {
        tester.view.physicalSize = const Size(360, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final todayCoffee = RecordWithExpense(
          record: makeRecord(
            id: 'exp-today-1',
            type: 'expense',
            title: 'Morning Coffee',
            updatedAt: todayLate,
          ),
          expense: ExpenseItem(
            recordId: 'exp-today-1',
            amountMinor: 10000, // PHP 100.00
            currencyCode: 'php',
            transactionDate: todayLate,
            expenseCategory: 'household',
          ),
        );

        final todayLunch = RecordWithExpense(
          record: makeRecord(
            id: 'exp-today-2',
            type: 'expense',
            title: 'Lunch',
            updatedAt: todayEarly,
          ),
          expense: ExpenseItem(
            recordId: 'exp-today-2',
            amountMinor: 8000, // PHP 80.00
            currencyCode: 'PHP',
            transactionDate: todayEarly,
            expenseCategory: 'household',
          ),
        );

        final yesterdayPhp = RecordWithExpense(
          record: makeRecord(
            id: 'exp-yest-php',
            type: 'expense',
            title: 'Groceries',
            updatedAt: yesterday,
          ),
          expense: ExpenseItem(
            recordId: 'exp-yest-php',
            amountMinor: 18000, // PHP 180.00
            currencyCode: 'PHP',
            transactionDate: yesterday,
            expenseCategory: 'household',
          ),
        );

        final yesterdayUsd = RecordWithExpense(
          record: makeRecord(
            id: 'exp-yest-usd',
            type: 'expense',
            title: 'App Store Purchase',
            updatedAt: yesterday.subtract(const Duration(hours: 1)),
          ),
          expense: ExpenseItem(
            recordId: 'exp-yest-usd',
            amountMinor: 500, // USD 5.00
            currencyCode: 'usd',
            transactionDate: yesterday.subtract(const Duration(hours: 1)),
            expenseCategory: 'subscription',
          ),
        );

        await tester.pumpWidget(
          buildSubject(
            expenses: [todayCoffee, todayLunch, yesterdayPhp, yesterdayUsd],
            bills: const [],
            tasks: [taskItem], // in "This Week"
            records: const [],
            documents: const [],
          ),
        );
        await tester.pumpAndSettle();

        // Today: single currency summed (PHP 100.00 + PHP 80.00 = PHP 180.00)
        final todayHeader = find.byKey(const Key('date_section_header_today'));
        expect(todayHeader, findsOneWidget);
        expect(
          find.descendant(of: todayHeader, matching: find.text('Today, Dec 12')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: todayHeader, matching: find.text('PHP 180.00')),
          findsOneWidget,
        );

        // Yesterday: mixed currencies kept separate and sorted alphabetically
        final yesterdayHeader = find.byKey(const Key('date_section_header_yesterday'));
        expect(yesterdayHeader, findsOneWidget);
        expect(
          find.descendant(of: yesterdayHeader, matching: find.text('Yesterday, Dec 11')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: yesterdayHeader,
            matching: find.text('PHP 180.00 · USD 5.00'),
          ),
          findsOneWidget,
        );

        // This Week: task-only section shows only the count without any currency total
        final thisWeekHeader = find.byKey(const Key('date_section_header_this_week'));
        expect(thisWeekHeader, findsOneWidget);
        expect(
          find.descendant(of: thisWeekHeader, matching: find.text('1')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: thisWeekHeader, matching: find.textContaining('PHP')),
          findsNothing,
        );
        expect(
          find.descendant(of: thisWeekHeader, matching: find.textContaining('USD')),
          findsNothing,
        );

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '11. Future-dated entries group under Future dated header at the top with date in row subtitle',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final futureDate = DateTime(2026, 12, 29, 9, 0);
        final futureExpense = RecordWithExpense(
          record: makeRecord(
            id: 'exp-future',
            type: 'expense',
            title: 'Scheduled Renewal',
            updatedAt: futureDate,
          ),
          expense: ExpenseItem(
            recordId: 'exp-future',
            amountMinor: 150000, // PHP 1,500.00
            currencyCode: 'PHP',
            transactionDate: futureDate,
            expenseCategory: 'subscription',
            paymentMethod: 'cash',
          ),
        );

        await tester.pumpWidget(
          buildSubject(
            initialFilter: ActivityHistoryFilter.transactions,
            expenses: [futureExpense, billPaymentExpense],
            bills: const [],
            tasks: const [],
            records: const [],
            documents: const [],
          ),
        );
        await tester.pumpAndSettle();

        final futureHeader = find.byKey(const Key('date_section_header_future_dated'));
        expect(futureHeader, findsOneWidget);
        expect(
          find.descendant(of: futureHeader, matching: find.text('Future dated')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: futureHeader, matching: find.text('PHP 1,500.00')),
          findsOneWidget,
        );
        expect(find.text('Subscription & Dues · Dec 29'), findsOneWidget);
        expect(find.text('Cash'), findsOneWidget);

        // Future dated appears above Today
        final futureY = tester.getTopLeft(futureHeader).dy;
        final todayY = tester.getTopLeft(find.byKey(const Key('date_section_header_today'))).dy;
        expect(futureY, lessThan(todayY));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
