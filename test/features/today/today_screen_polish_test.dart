import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_colors.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/today/presentation/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const List<String> _monthsShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _shortDate(DateTime date) => '${_monthsShort[date.month - 1]} ${date.day}';

void main() {
  Record makeRecord({
    required String id,
    required String type,
    required String title,
    required DateTime updatedAt,
  }) {
    return Record(
      id: id,
      workspaceId: AppConstants.defaultWorkspaceId,
      recordType: type,
      title: title,
      createdAt: updatedAt,
      updatedAt: updatedAt,
    );
  }

  testWidgets(
    'TodayScreen displays clean header, clean Total spent KPI card, unified Next 30 days card, maintenance caption, and Recent records card',
    (tester) async {
      tester.view.physicalSize = const Size(540, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 10, 0);
      final overdueDate = today.subtract(const Duration(days: 2));
      final dueSoonDate = today.add(const Duration(days: 3));
      final farOutDate = today.add(const Duration(days: 25));

      final overdueBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-overdue',
          type: 'bill',
          title: 'Overdue Water Bill',
          updatedAt: today.subtract(const Duration(days: 5)),
        ),
        bill: BillItem(
          recordId: 'bill-overdue',
          utilityType: 'water',
          providerName: 'Maynilad',
          dueDate: overdueDate,
          amountDueMinor: 85000,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          taskReminderDaysBefore: 5,
        ),
      );

      final dueTodayBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-today',
          type: 'bill',
          title: 'Due Today Fiber',
          updatedAt: today.subtract(const Duration(days: 4)),
        ),
        bill: BillItem(
          recordId: 'bill-today',
          utilityType: 'internet',
          providerName: 'PLDT',
          dueDate: today,
          amountDueMinor: 169900,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          taskReminderDaysBefore: 5,
        ),
      );

      final dueSoonBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-3d',
          type: 'bill',
          title: 'Meralco Power',
          updatedAt: today.subtract(const Duration(days: 3)),
        ),
        bill: BillItem(
          recordId: 'bill-3d',
          utilityType: 'electricity',
          providerName: 'Meralco',
          dueDate: dueSoonDate,
          amountDueMinor: 425000,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          taskReminderDaysBefore: 5,
        ),
      );

      final farOutBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-25d',
          type: 'bill',
          title: 'Monthly Rent',
          updatedAt: today.subtract(const Duration(hours: 2)),
        ),
        bill: BillItem(
          recordId: 'bill-25d',
          utilityType: 'rent',
          providerName: 'Landlord',
          dueDate: farOutDate,
          amountDueMinor: 2500000,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          taskReminderDaysBefore: 5,
        ),
      );

      final recentExpense = RecordWithExpense(
        record: makeRecord(
          id: 'exp-1',
          type: 'expense',
          title: 'Grocery Run',
          updatedAt: DateTime(now.year, 1, 2, 12, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-1',
          amountMinor: 150000,
          currencyCode: 'PHP',
          transactionDate: DateTime(now.year, 1, 2, 12, 0),
          expenseCategory: 'purchase',
        ),
      );

      final recentAsset = RecordWithAsset(
        record: makeRecord(
          id: 'asset-1',
          type: 'asset',
          title: 'Honda Civic',
          updatedAt: DateTime(now.year, 1, 1, 9, 0),
        ),
        asset: const Asset(recordId: 'asset-1'),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardRecordsStreamProvider.overrideWith(
              (ref) => Stream.value([recentAsset]),
            ),
            dashboardTasksStreamProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            dashboardExpensesStreamProvider.overrideWith(
              (ref) => Stream.value([recentExpense]),
            ),
            dashboardBillsStreamProvider.overrideWith(
              (ref) => Stream.value([farOutBill]),
            ),
            upcomingBillsStreamProvider.overrideWith(
              (ref) => Stream.value([overdueBill, dueTodayBill, dueSoonBill, farOutBill]),
            ),
            dashboardDocumentsStreamProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            workspaceTotalExpensesByCurrencyProvider.overrideWith(
              (ref) => Stream.value(const {'PHP': 150000}),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            home: const TodayScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Clean top header (no On-device pill, single Settings button) and clean Total spent KPI card
      expect(find.text('On-device'), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
      expect(find.text('Total spent'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('today_spent_summary_card')),
          matching: find.byIcon(Icons.bar_chart_rounded),
        ),
        findsNothing,
      );

      // 2. Unified Next 30 days card with summary header, clean due lines, and Pay buttons
      await tester.scrollUntilVisible(
        find.text('Maintenance: nothing scheduled'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Next 30 days'), findsOneWidget);
      expect(find.text('4 bills and renewals'), findsOneWidget);
      expect(find.text('PHP 31,799.00'), findsOneWidget);

      expect(find.text('Due ${_shortDate(overdueDate)} · 2 days overdue'), findsOneWidget);
      expect(find.text('Due ${_shortDate(today)} · today'), findsOneWidget);
      expect(find.text('Due ${_shortDate(dueSoonDate)} · in 3 days'), findsOneWidget);
      expect(find.text('Due ${_shortDate(farOutDate)} · in 25 days'), findsOneWidget);

      // Old pill badges are gone
      expect(find.text('OVERDUE'), findsNothing);
      expect(find.text('DUE TODAY'), findsNothing);
      expect(find.text('DUE IN 3d'), findsNothing);
      expect(find.text('IN 25d'), findsNothing);
      expect(find.text('DUE SOON'), findsNothing);

      // Pay buttons: urgent/near-term prominent vs far-out muted
      final payButtons = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, 'Pay'),
      ).toList();
      expect(payButtons, hasLength(4));
      expect(payButtons[0].style?.backgroundColor?.resolve({}), AppColors.brandPrimary);
      expect(payButtons[1].style?.backgroundColor?.resolve({}), AppColors.brandPrimary);
      expect(payButtons[2].style?.backgroundColor?.resolve({}), AppColors.brandPrimary);
      expect(payButtons[3].style?.backgroundColor?.resolve({}), AppColors.surfaceContainerLow);

      // Maintenance 1-line summary caption
      expect(find.text('Maintenance: nothing scheduled'), findsOneWidget);

      // 3. Recent records unified card with clean title + trailing type label
      await tester.scrollUntilVisible(
        find.text('Honda Civic'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Recent records'), findsOneWidget);
      expect(find.text('Recent Records Activity'), findsNothing);
      expect(find.text('Grocery Run'), findsOneWidget);
      expect(find.text('Honda Civic'), findsOneWidget);
      expect(find.text('Expense'), findsWidgets);
      expect(find.text('Asset'), findsWidgets);
      expect(find.text('Bill'), findsWidgets);
      expect(find.text('EXPENSE'), findsNothing);
      expect(find.text('BILL'), findsNothing);
      expect(find.text('ASSET'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TodayScreen Next 30 days handles multi-currency totals on 360px viewport without overflow and adapts Pay buttons in dark mode',
    (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 10, 0);

      final phpBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-php',
          type: 'bill',
          title: 'Meralco Electricity',
          updatedAt: today,
        ),
        bill: BillItem(
          recordId: 'bill-php',
          utilityType: 'electricity',
          dueDate: today.add(const Duration(days: 4)),
          amountDueMinor: 3179900,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
        ),
      );

      final usdBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-usd',
          type: 'bill',
          title: 'Cloud Storage Pro',
          updatedAt: today,
        ),
        bill: BillItem(
          recordId: 'bill-usd',
          utilityType: 'subscription',
          dueDate: today.add(const Duration(days: 20)),
          amountDueMinor: 12000,
          currencyCode: 'USD',
          paymentStatus: 'unpaid',
        ),
      );

      final eurBill = RecordWithBill(
        record: makeRecord(
          id: 'bill-eur',
          type: 'bill',
          title: 'Domain Hosting',
          updatedAt: today,
        ),
        bill: BillItem(
          recordId: 'bill-eur',
          utilityType: 'subscription',
          dueDate: today.add(const Duration(days: 26)),
          amountDueMinor: 4500,
          currencyCode: 'EUR',
          paymentStatus: 'unpaid',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardTasksStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardExpensesStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardBillsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            upcomingBillsStreamProvider.overrideWith(
              (ref) => Stream.value([phpBill, usdBill, eurBill]),
            ),
            dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            workspaceTotalExpensesByCurrencyProvider.overrideWith(
              (ref) => Stream.value(const <String, int>{}),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            home: const TodayScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Maintenance: nothing scheduled'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('3 bills and renewals'), findsOneWidget);
      expect(find.text('EUR 45.00 + PHP 31,799.00 + USD 120.00'), findsOneWidget);

      final payButtons = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, 'Pay'),
      ).toList();
      expect(payButtons, hasLength(3));
      // Near-term in dark mode: darkBrandSecondary bg + dark text
      expect(payButtons[0].style?.backgroundColor?.resolve({}), AppTheme.darkBrandSecondary);
      expect(payButtons[0].style?.foregroundColor?.resolve({}), const Color(0xFF0F1A14));
      // Far-out in dark mode: darkSurfaceContainerLow bg + darkTextSecondary fg
      expect(payButtons[1].style?.backgroundColor?.resolve({}), AppTheme.darkSurfaceContainerLow);
      expect(payButtons[1].style?.foregroundColor?.resolve({}), AppTheme.darkTextSecondary);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TodayScreen Next 30 days displays clean empty state when no bills are due',
    (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardRecordsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardTasksStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardExpensesStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardBillsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            upcomingBillsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value(const [])),
            workspaceTotalExpensesByCurrencyProvider.overrideWith(
              (ref) => Stream.value(const <String, int>{}),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            home: const TodayScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Maintenance: nothing scheduled'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('0 bills and renewals'), findsOneWidget);
      expect(find.text('All up to date'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Pay'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
