import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/add_expense_sheet.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late CategoryRepositoryImpl categoryRepo;
  late RecordRepositoryImpl recordRepo;
  late BillRepositoryImpl billRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late TaskRepositoryImpl taskRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final wsRepo = WorkspaceRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);

    await wsRepo.getOrCreateDefaultWorkspace();
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildHarness(RecordWithExpense initialItem) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(db)),
        categoryRepositoryProvider.overrideWithValue(categoryRepo),
        recordRepositoryProvider.overrideWithValue(recordRepo),
        billRepositoryProvider.overrideWithValue(billRepo),
        expenseRepositoryProvider.overrideWithValue(expenseRepo),
        taskRepositoryProvider.overrideWithValue(taskRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ExpenseDetailSheet(item: initialItem),
        ),
      ),
    );
  }

  Future<void> flush(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    'Log Again opens pre-filled quick dialog, saves repeat expense reusing metadata, and updates Log History',
    (WidgetTester tester) async {
      final past = DateTime(2026, 4, 10);
      final createdAt = DateTime.utc(2026, 4, 10, 8, 0);
      final seedRecord = Record(
        id: 'exp-gas-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: 'cat-sub-general-expense',
        recordType: 'expense',
        title: 'Gas',
        createdAt: createdAt,
        updatedAt: createdAt,
      );
      final seedExpense = ExpenseItem(
        recordId: 'exp-gas-1',
        amountMinor: 50000,
        currencyCode: 'PHP',
        transactionDate: past,
        paymentMethod: 'cash',
        expenseCategory: 'purchase',
      );
      await expenseRepo.createExpenseRecord(record: seedRecord, expense: seedExpense);

      final initialItem = RecordWithExpense(record: seedRecord, expense: seedExpense);
      await tester.pumpWidget(buildHarness(initialItem));
      await tester.pumpAndSettle();

      // Initially only 1 matching log -> Log History section is hidden, Log Again button is visible
      expect(find.byKey(const Key('expense_log_again_button')), findsOneWidget);
      expect(find.byKey(const Key('expense_log_history_section')), findsNothing);

      // Tap Log Again
      await tester.tap(find.byKey(const Key('expense_log_again_button')));
      await tester.pumpAndSettle();

      // Dialog opens with pre-filled amount and today's date
      final amountField = find.byKey(const Key('repeat_expense_amount_field'));
      expect(amountField, findsOneWidget);
      expect(find.byKey(const Key('repeat_expense_date_picker')), findsOneWidget);

      final fieldWidget = tester.widget<TextFormField>(amountField);
      expect(fieldWidget.controller?.text, '500.00');

      final now = DateTime.now();
      final todayStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      expect(find.text('Date: $todayStr'), findsOneWidget);

      // Change amount to 750.50, enter optional notes, and confirm
      await tester.enterText(amountField, '750.50');
      final notesField = find.byKey(const Key('repeat_expense_notes_field'));
      expect(notesField, findsOneWidget);
      await tester.enterText(notesField, 'Full tank at Shell');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('repeat_expense_confirm_button')));
      await tester.pumpAndSettle();

      // Confirmation SnackBar shown
      expect(find.text('Logged PHP 750.50 for "Gas"'), findsOneWidget);

      // Verify persistence reused title, categoryId, expenseCategory, paymentMethod, currency and saved notes
      final allExpenses =
          await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(allExpenses.length, 2);
      final newEntry = allExpenses.firstWhere((e) => e.record.id != 'exp-gas-1');
      expect(newEntry.record.title, 'Gas');
      expect(newEntry.record.description, 'Full tank at Shell');
      expect(newEntry.record.categoryId, 'cat-sub-general-expense');
      expect(newEntry.expense.expenseCategory, 'purchase');
      expect(newEntry.expense.paymentMethod, 'cash');
      expect(newEntry.expense.currencyCode, 'PHP');
      expect(newEntry.expense.amountMinor, 75050);

      // Log History (2) now appears with combined total PHP 1,250.50 and displays the saved notes
      expect(find.byKey(const Key('expense_log_history_section')), findsOneWidget);
      expect(find.text('Log History (2)'), findsOneWidget);
      expect(find.text('Total: PHP 1,250.50'), findsOneWidget);
      expect(find.byKey(Key('expense_history_notes_${newEntry.record.id}')), findsOneWidget);
      expect(find.text('Full tank at Shell'), findsOneWidget);

      await flush(tester);
    },
  );

  testWidgets(
    'Log History displays currency-safe total, notes, and opens AddExpenseSheet on row tap',
    (WidgetTester tester) async {
      final d1 = DateTime(2026, 4, 1);
      final d2 = DateTime(2026, 4, 15);
      final created1 = DateTime.utc(2026, 4, 1, 9, 0);
      final created2 = DateTime.utc(2026, 4, 15, 9, 0);

      final rec1 = Record(
        id: 'exp-coffee-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'Coffee',
        description: 'Iced Americano at Bean Leaf',
        createdAt: created1,
        updatedAt: created1,
      );
      final exp1 = ExpenseItem(
        recordId: 'exp-coffee-1',
        amountMinor: 18000,
        currencyCode: 'PHP',
        transactionDate: d1,
        paymentMethod: 'card',
        expenseCategory: 'other',
      );
      final rec2 = Record(
        id: 'exp-coffee-2',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'coffee ',
        description: 'Airport latte',
        createdAt: created2,
        updatedAt: created2,
      );
      final exp2 = ExpenseItem(
        recordId: 'exp-coffee-2',
        amountMinor: 500,
        currencyCode: 'USD',
        transactionDate: d2,
        paymentMethod: 'e_wallet',
        expenseCategory: 'other',
      );
      await expenseRepo.createExpenseRecord(record: rec1, expense: exp1);
      await expenseRepo.createExpenseRecord(record: rec2, expense: exp2);

      await tester.pumpWidget(
        buildHarness(RecordWithExpense(record: rec2, expense: exp2)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_log_history_section')), findsOneWidget);
      expect(find.text('Log History (2)'), findsOneWidget);
      expect(find.text('Total: PHP 180.00 + USD 5.00'), findsOneWidget);
      expect(find.byKey(const Key('expense_history_current_badge')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_notes_exp-coffee-1')), findsOneWidget);
      expect(find.text('Iced Americano at Bean Leaf'), findsOneWidget);
      expect(find.byKey(const Key('expense_history_edit_exp-coffee-1')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_delete_exp-coffee-1')), findsOneWidget);

      // Tap the older entry row to open AddExpenseSheet directly for editing
      await tester.ensureVisible(find.byKey(const Key('expense_history_row_exp-coffee-1')));
      await tester.tap(find.byKey(const Key('expense_history_row_exp-coffee-1')));
      await tester.pumpAndSettle();

      final editSheetFinder = find.byType(AddExpenseSheet);
      expect(editSheetFinder, findsOneWidget);
      final editSheet = tester.widget<AddExpenseSheet>(editSheetFinder);
      expect(editSheet.existingItem?.record.id, 'exp-coffee-1');
      expect(editSheet.existingItem?.record.description, 'Iced Americano at Bean Leaf');
      expect(find.text('Iced Americano at Bean Leaf'), findsWidgets);

      await flush(tester);
    },
  );

  testWidgets(
    'Log History inline delete removes individual log without closing sheet when another log remains',
    (WidgetTester tester) async {
      final d1 = DateTime(2026, 4, 1);
      final d2 = DateTime(2026, 4, 10);
      final d3 = DateTime(2026, 4, 15);

      final rec1 = Record(
        id: 'exp-lunch-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'Lunch',
        description: 'Bento box',
        createdAt: DateTime.utc(2026, 4, 1, 12, 0),
        updatedAt: DateTime.utc(2026, 4, 1, 12, 0),
      );
      final exp1 = ExpenseItem(
        recordId: 'exp-lunch-1',
        amountMinor: 25000,
        currencyCode: 'PHP',
        transactionDate: d1,
        paymentMethod: 'cash',
        expenseCategory: 'other',
      );
      final rec2 = Record(
        id: 'exp-lunch-2',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'Lunch',
        description: 'Ramen',
        createdAt: DateTime.utc(2026, 4, 10, 12, 0),
        updatedAt: DateTime.utc(2026, 4, 10, 12, 0),
      );
      final exp2 = ExpenseItem(
        recordId: 'exp-lunch-2',
        amountMinor: 35000,
        currencyCode: 'PHP',
        transactionDate: d2,
        paymentMethod: 'card',
        expenseCategory: 'other',
      );
      final rec3 = Record(
        id: 'exp-lunch-3',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'Lunch',
        description: 'Salad bowl',
        createdAt: DateTime.utc(2026, 4, 15, 12, 0),
        updatedAt: DateTime.utc(2026, 4, 15, 12, 0),
      );
      final exp3 = ExpenseItem(
        recordId: 'exp-lunch-3',
        amountMinor: 30000,
        currencyCode: 'PHP',
        transactionDate: d3,
        paymentMethod: 'e_wallet',
        expenseCategory: 'other',
      );

      await expenseRepo.createExpenseRecord(record: rec1, expense: exp1);
      await expenseRepo.createExpenseRecord(record: rec2, expense: exp2);
      await expenseRepo.createExpenseRecord(record: rec3, expense: exp3);

      await tester.pumpWidget(
        buildHarness(RecordWithExpense(record: rec3, expense: exp3)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Log History (3)'), findsOneWidget);

      // 1) Delete a non-current log (exp-lunch-1): sheet stays open and Log History updates to (2)
      final deleteOldBtn = find.byKey(const Key('expense_history_delete_exp-lunch-1'));
      await tester.ensureVisible(deleteOldBtn);
      await tester.tap(deleteOldBtn);
      await tester.pumpAndSettle();

      expect(find.text('Move to Trash?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseDetailSheet), findsOneWidget);
      expect(find.text('Log History (2)'), findsOneWidget);
      expect(find.byKey(const Key('expense_history_row_exp-lunch-1')), findsNothing);
      final afterFirstDelete =
          await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(afterFirstDelete.map((e) => e.record.id), containsAll(['exp-lunch-2', 'exp-lunch-3']));
      expect(afterFirstDelete.length, 2);

      // 2) Delete the currently displayed log (exp-lunch-3): sheet stays open and switches to exp-lunch-2
      final deleteCurrentBtn = find.byKey(const Key('expense_history_delete_exp-lunch-3'));
      await tester.ensureVisible(deleteCurrentBtn);
      await tester.tap(deleteCurrentBtn);
      await tester.pumpAndSettle();

      expect(find.text('Move to Trash?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseDetailSheet), findsOneWidget);
      expect(find.byKey(const Key('expense_log_history_section')), findsNothing);
      expect(find.text('Ramen'), findsOneWidget);
      expect(find.text('2026-04-10'), findsOneWidget);

      final afterSecondDelete =
          await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(afterSecondDelete.map((e) => e.record.id), ['exp-lunch-2']);

      await flush(tester);
    },
  );

  testWidgets(
    'Bill-linked expenses do not show Log Again button or Log History section',
    (WidgetTester tester) async {
      final now = DateTime.utc(2026, 4, 15, 10, 0);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-internet',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Fiber Internet',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-internet',
          utilityType: 'internet',
          amountDueMinor: 169900,
          currencyCode: 'PHP',
          dueDate: now,
          paymentStatus: 'paid',
          paidAt: now,
        ),
      );

      final rec = Record(
        id: 'exp-internet-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: 'Fiber Internet Payment',
        createdAt: now,
        updatedAt: now,
      );
      final exp = ExpenseItem(
        recordId: 'exp-internet-1',
        amountMinor: 169900,
        currencyCode: 'PHP',
        transactionDate: now,
        expenseCategory: 'utility',
        linkedBillRecordId: 'bill-internet',
      );
      await expenseRepo.createExpenseRecord(record: rec, expense: exp);

      await tester.pumpWidget(
        buildHarness(
          RecordWithExpense(
            record: rec,
            expense: exp,
            linkedBillTitle: 'Fiber Internet',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_log_again_button')), findsNothing);
      expect(find.byKey(const Key('expense_log_history_section')), findsNothing);
      expect(find.byKey(const Key('expense_linked_bill_link')), findsOneWidget);

      await flush(tester);
    },
  );
}
