import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/records/presentation/records_screen.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/today/presentation/activity_history_screen.dart';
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

  Future<void> seedStandaloneExpense() async {
    final now = DateTime.utc(2026, 11, 25, 10, 0, 0);
    await expenseRepo.createExpenseRecord(
      record: Record(
        id: 'exp-grocery-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: CategoryRepositoryImpl.billsExpensesCategoryId,
        recordType: 'expense',
        title: 'Weekly Groceries',
        createdAt: now,
        updatedAt: now,
      ),
      expense: ExpenseItem(
        recordId: 'exp-grocery-1',
        amountMinor: 250000,
        currencyCode: 'PHP',
        expenseCategory: 'purchase',
        transactionDate: now,
      ),
    );
  }

  testWidgets('tapping AppBar Transaction History button opens Transaction History', (tester) async {
    await tester.pumpWidget(buildHarness());
    await tester.pumpAndSettle();

    final historyButton = find.byKey(const Key('records_transaction_history_button'));
    expect(historyButton, findsOneWidget);

    await tester.tap(historyButton);
    await tester.pumpAndSettle();

    expect(find.byType(ActivityHistoryScreen), findsOneWidget);
    expect(find.text('Transaction History'), findsOneWidget);

    await flush(tester);
  });

  testWidgets('tapping Bills & Expenses View Transaction History footer opens Transaction History',
      (tester) async {
    await seedStandaloneExpense();

    await tester.pumpWidget(buildHarness());
    await tester.pumpAndSettle();

    final footerButton = find.byKey(const Key('bills_expenses_view_history_button'));
    expect(footerButton, findsOneWidget);
    expect(find.text('View Transaction History'), findsOneWidget);

    await tester.ensureVisible(footerButton);
    await tester.tap(footerButton);
    await tester.pumpAndSettle();

    expect(find.byType(ActivityHistoryScreen), findsOneWidget);
    expect(find.text('Transaction History'), findsOneWidget);

    await flush(tester);
  });
}
