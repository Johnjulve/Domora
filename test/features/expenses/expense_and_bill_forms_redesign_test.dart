import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/presentation/add_bill_sheet.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/add_expense_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';

void main() {
  late AppDatabase db;
  late RecordRepositoryImpl recordRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late CategoryRepositoryImpl categoryRepo;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.into(db.workspaces).insert(
          WorkspacesCompanion.insert(
            id: AppConstants.defaultWorkspaceId,
            name: 'Personal',
            createdAt: DateTime.utc(2027, 1, 1),
            updatedAt: DateTime.utc(2027, 1, 1),
          ),
        );
    recordRepo = RecordRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp(Widget child) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets(
    'Log maintenance hides Category selector and saves with ExpenseCategory.maintenance automatically',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final now = DateTime.utc(2027, 1, 2);
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'veh-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-vehicles',
          recordType: 'asset',
          title: 'Honda ADV 160',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(
          recordId: 'veh-1',
          odometerReading: 1510,
        ),
      );

      await tester.pumpWidget(
        buildApp(
          const AddExpenseSheet(
            isMaintenanceMode: true,
            initialAssetRecordId: 'veh-1',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Log maintenance'), findsOneWidget);
      expect(find.byKey(const Key('expense_category_dropdown')), findsNothing);
      expect(find.text('Category'), findsNothing);
      expect(find.text('Asset (required)'), findsOneWidget);
      expect(find.text('What was done (required)'), findsOneWidget);
      expect(find.text('Cost in PHP (required)'), findsOneWidget);
      expect(find.text('Odometer in km'), findsOneWidget);
      expect(find.text('Used to schedule the next PMS'), findsOneWidget);
      expect(find.text('Payment method and notes'), findsOneWidget);
      expect(find.text('Save maintenance'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'What was done (required)'),
        'Engine oil',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Cost in PHP (required)'),
        '650.00',
      );
      await tester.ensureVisible(find.text('Save maintenance'));
      await tester.tap(find.text('Save maintenance'));
      await tester.pumpAndSettle();

      final expenses = await expenseRepo.getExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
      );
      expect(expenses, hasLength(1));
      expect(expenses.single.record.title, 'Engine oil');
      expect(expenses.single.expense.expenseCategory, ExpenseCategory.maintenance.value);
      expect(expenses.single.expense.linkedAssetRecordId, 'veh-1');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );

  testWidgets(
    'Log expense opens Choose category sheet with plain-English descriptions and saves',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildApp(const AddExpenseSheet()));
      await tester.pumpAndSettle();

      expect(find.text('Log expense'), findsOneWidget);
      expect(find.text('Title (required)'), findsOneWidget);
      expect(find.text('Amount in PHP (required)'), findsOneWidget);
      expect(find.text('Category'), findsOneWidget);
      expect(find.text('Anything that fits no other category'), findsOneWidget);
      expect(find.text('Payment method and notes'), findsOneWidget);
      expect(find.text('Save expense'), findsOneWidget);

      // Open Choose category sheet
      await tester.tap(find.byKey(const Key('expense_category_dropdown')));
      await tester.pumpAndSettle();

      expect(find.text('Choose category'), findsOneWidget);
      expect(find.text('Fixing or servicing something you own'), findsOneWidget);
      expect(find.text('Buying goods, food or a new item'), findsOneWidget);
      expect(find.text('Power, water, gas or internet'), findsOneWidget);
      expect(find.text('Paying for expertise, like legal or medical'), findsOneWidget);
      expect(find.text('Recurring plans and membership fees'), findsOneWidget);

      await tester.tap(find.text('Purchase / Acquisition'));
      await tester.pumpAndSettle();

      expect(find.text('Buying goods, food or a new item'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title (required)'),
        'Beefsilog',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount in PHP (required)'),
        '145.00',
      );
      await tester.ensureVisible(find.text('Save expense'));
      await tester.tap(find.text('Save expense'));
      await tester.pumpAndSettle();

      final expenses = await expenseRepo.getExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
      );
      expect(expenses, hasLength(1));
      expect(expenses.single.record.title, 'Beefsilog');
      expect(expenses.single.expense.expenseCategory, ExpenseCategory.purchase.value);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );

  testWidgets(
    'AddBillSheet displays streamlined Add bill or subscription layout',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildApp(const AddBillSheet()));
      await tester.pumpAndSettle();

      expect(find.text('Add bill or subscription'), findsOneWidget);
      expect(find.text('Title (required)'), findsOneWidget);
      expect(find.text('Amount due in PHP (required)'), findsOneWidget);
      expect(find.text('Due date'), findsOneWidget);
      expect(find.text('Type'), findsOneWidget);
      expect(find.text('Repeats'), findsOneWidget);
      expect(find.text('Billing details and notes'), findsOneWidget);
      expect(find.text('Save bill'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
    },
  );
}
