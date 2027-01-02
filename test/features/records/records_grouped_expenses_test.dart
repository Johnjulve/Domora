import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/records/presentation/records_screen.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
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
  late DocumentRepositoryImpl documentRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final wsRepo = WorkspaceRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    documentRepo = DocumentRepositoryImpl(db);

    await wsRepo.getOrCreateDefaultWorkspace();
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildHarness() {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(db)),
        categoryRepositoryProvider.overrideWithValue(categoryRepo),
        recordRepositoryProvider.overrideWithValue(recordRepo),
        billRepositoryProvider.overrideWithValue(billRepo),
        expenseRepositoryProvider.overrideWithValue(expenseRepo),
        taskRepositoryProvider.overrideWithValue(taskRepo),
        documentRepositoryProvider.overrideWithValue(documentRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const RecordsScreen(),
      ),
    );
  }

  Future<void> flush(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets(
    '2+ standalone expenses with the same title in the same sub-category collapse into one row with logs badge and open ExpenseDetailSheet with Log Again and Log History',
    (WidgetTester tester) async {
      final olderDate = DateTime(2026, 4, 2);
      final newerDate = DateTime(2026, 4, 18);

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-gas-old',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Gas',
          createdAt: DateTime.utc(2026, 4, 2, 8, 0),
          updatedAt: DateTime.utc(2026, 4, 2, 8, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-gas-old',
          amountMinor: 50000,
          currencyCode: 'PHP',
          transactionDate: olderDate,
          paymentMethod: 'cash',
          expenseCategory: 'purchase',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-gas-new',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: ' gas ',
          createdAt: DateTime.utc(2026, 4, 18, 9, 0),
          updatedAt: DateTime.utc(2026, 4, 18, 9, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-gas-new',
          amountMinor: 65000,
          currencyCode: 'PHP',
          transactionDate: newerDate,
          paymentMethod: 'card',
          expenseCategory: 'purchase',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-parking-single',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Parking',
          createdAt: DateTime.utc(2026, 4, 12, 10, 0),
          updatedAt: DateTime.utc(2026, 4, 12, 10, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-parking-single',
          amountMinor: 10000,
          currencyCode: 'PHP',
          transactionDate: DateTime(2026, 4, 12),
          paymentMethod: 'cash',
          expenseCategory: 'purchase',
        ),
      );

      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();

      // Gas collapses to a single row represented by the latest entry (exp-gas-new)
      expect(find.byKey(const Key('expense_item_exp-gas-new')), findsOneWidget);
      expect(find.byKey(const Key('expense_item_exp-gas-old')), findsNothing);
      expect(find.byKey(const Key('expense_group_badge_exp-gas-new')), findsOneWidget);
      expect(find.text('2 logs'), findsOneWidget);
      expect(find.text('PHP 650.00'), findsOneWidget);

      // Single-entry Parking renders normally without a logs badge
      expect(find.byKey(const Key('expense_item_exp-parking-single')), findsOneWidget);
      expect(find.byKey(const Key('expense_group_badge_exp-parking-single')), findsNothing);

      // Sub-category header shows 'General Expense', while tiles omit the redundant badge pill
      expect(find.byKey(const Key('bills_subgroup_General Expense')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('expense_item_exp-gas-new')),
          matching: find.text('General Expense'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('expense_item_exp-parking-single')),
          matching: find.text('General Expense'),
        ),
        findsNothing,
      );

      // Tapping the collapsed Gas row opens ExpenseDetailSheet with Log Again and Log History (2)
      await tester.tap(find.byKey(const Key('expense_item_exp-gas-new')));
      await tester.pumpAndSettle();

      expect(find.byType(ExpenseDetailSheet), findsOneWidget);
      expect(find.byKey(const Key('expense_log_again_button')), findsOneWidget);
      expect(find.text('Log History (2)'), findsOneWidget);
      expect(find.text('Total: PHP 1,150.00'), findsOneWidget);

      await flush(tester);
    },
  );

  testWidgets(
    'Standalone expenses in the same resolved sub-category with differing expenseCategory/categoryId collapse in RecordsScreen and both appear in ExpenseDetailSheet Log History',
    (WidgetTester tester) async {
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-gas-purchase',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: null,
          recordType: 'expense',
          title: 'Gas',
          createdAt: DateTime.utc(2026, 4, 3, 8, 0),
          updatedAt: DateTime.utc(2026, 4, 3, 8, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-gas-purchase',
          amountMinor: 40000,
          currencyCode: 'PHP',
          transactionDate: DateTime(2026, 4, 3),
          paymentMethod: 'cash',
          expenseCategory: 'purchase',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-gas-other',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-sub-general-expense',
          recordType: 'expense',
          title: 'Gas',
          createdAt: DateTime.utc(2026, 4, 20, 9, 0),
          updatedAt: DateTime.utc(2026, 4, 20, 9, 0),
        ),
        expense: ExpenseItem(
          recordId: 'exp-gas-other',
          amountMinor: 55000,
          currencyCode: 'PHP',
          transactionDate: DateTime(2026, 4, 20),
          paymentMethod: 'card',
          expenseCategory: 'other',
        ),
      );

      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();

      // Both map to 'General Expense' -> collapsed into latest entry with 2 logs badge
      expect(find.byKey(const Key('expense_item_exp-gas-other')), findsOneWidget);
      expect(find.byKey(const Key('expense_item_exp-gas-purchase')), findsNothing);
      expect(find.text('2 logs'), findsOneWidget);

      // Tapping opens ExpenseDetailSheet where both entries are reachable in Log History (2)
      await tester.tap(find.byKey(const Key('expense_item_exp-gas-other')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('expense_log_history_section')), findsOneWidget);
      expect(find.text('Log History (2)'), findsOneWidget);
      expect(find.text('Total: PHP 950.00'), findsOneWidget);
      expect(find.byKey(const Key('expense_history_row_exp-gas-purchase')), findsOneWidget);
      expect(find.byKey(const Key('expense_history_row_exp-gas-other')), findsOneWidget);

      await flush(tester);
    },
  );
}
