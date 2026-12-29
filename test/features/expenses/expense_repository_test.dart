import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';

void main() {
  late AppDatabase db;
  late WorkspaceRepositoryImpl workspaceRepo;
  late RecordRepositoryImpl recordRepo;
  late TaskRepositoryImpl taskRepo;
  late ExpenseRepositoryImpl expenseRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    workspaceRepo = WorkspaceRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);

    await workspaceRepo.getOrCreateDefaultWorkspace();
  });

  tearDown(() async {
    await db.close();
  });

  group('ExpenseRepositoryImpl Tests', () {
    test('Can create an expense record linked to an asset and retrieve it', () async {
      final now = DateTime.now().toUtc();

      // Seed asset
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-generator',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Honda Generator EU2200i',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-generator', brand: 'Honda'),
      );

      // Create expense
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'expense-oil-service',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Oil Change & Spark Plug',
          description: 'Synthetic 10W-30 oil and NGK spark plug',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'expense-oil-service',
          amountMinor: 85000, // PHP 850.00
          currencyCode: 'PHP',
          transactionDate: now,
          paymentMethod: 'cash',
          expenseCategory: 'maintenance',
          linkedAssetRecordId: 'asset-generator',
        ),
      );

      final expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.length, 1);

      final item = expenses.first;
      expect(item.record.title, 'Oil Change & Spark Plug');
      expect(item.expense.amountMinor, 85000);
      expect(item.expense.formattedAmount, 'PHP 850.00');
      expect(item.expense.expenseCategory, 'maintenance');
      expect(item.linkedAssetTitle, 'Honda Generator EU2200i');
    });

    test('Filter by category returns only matching expenses', () async {
      final now = DateTime.now().toUtc();

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-maint',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Brake Pad Replacement',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-maint',
          amountMinor: 350000,
          transactionDate: now,
          expenseCategory: 'maintenance',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-util',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Meralco Electric Bill',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-util',
          amountMinor: 642000,
          transactionDate: now,
          expenseCategory: 'utility',
        ),
      );

      final maintenanceOnly = await expenseRepo.getExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
        category: 'maintenance',
      );
      expect(maintenanceOnly.length, 1);
      expect(maintenanceOnly.first.record.title, 'Brake Pad Replacement');

      final utilityOnly = await expenseRepo.getExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
        category: 'utility',
      );
      expect(utilityOnly.length, 1);
      expect(utilityOnly.first.record.title, 'Meralco Electric Bill');
    });

    test('softDeleteExpense sets deletedAt and excludes expense from active list', () async {
      final now = DateTime.now().toUtc();

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-del',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Accidental Entry',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-del',
          amountMinor: 50000,
          transactionDate: now,
        ),
      );

      var expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.length, 1);

      await expenseRepo.softDeleteExpense('exp-del');

      expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses, isEmpty);

      final rawRecord = await (db.select(db.records)..where((r) => r.id.equals('exp-del'))).getSingle();
      expect(rawRecord.deletedAt, isNotNull);
    });

    test('Deleting an asset cascades setNull on linked expense linkedAssetRecordId', () async {
      final now = DateTime.now().toUtc();

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'parent-car',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Mazda CX-5',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'parent-car', brand: 'Mazda'),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-oil',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Mazda 10k PMS',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-oil',
          amountMinor: 750000,
          transactionDate: now,
          linkedAssetRecordId: 'parent-car',
        ),
      );

      var expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.first.linkedAssetTitle, 'Mazda CX-5');

      // Hard delete the asset record
      await (db.delete(db.records)..where((r) => r.id.equals('parent-car'))).go();

      expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.length, 1);
      expect(expenses.first.expense.linkedAssetRecordId, isNull);
      expect(expenses.first.linkedAssetTitle, isNull);
    });

    test('Soft-deleting an asset immediately decouples linkedAssetTitle from active expense query', () async {
      final now = DateTime.now().toUtc();

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'soft-del-asset',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Espresso Machine',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'soft-del-asset', brand: 'Gaggia'),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-descaling',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Descaling Kit',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-descaling',
          amountMinor: 65000,
          transactionDate: now,
          linkedAssetRecordId: 'soft-del-asset',
        ),
      );

      var expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.first.linkedAssetTitle, 'Espresso Machine');

      await recordRepo.softDeleteRecord('soft-del-asset');

      expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      expect(expenses.length, 1);
      expect(expenses.first.linkedAssetTitle, isNull);
    });

    test('watchTotalExpensesByAsset correctly aggregates active expenses for a specific asset', () async {
      final now = DateTime.now().toUtc();

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-car-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Honda City',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-car-1', brand: 'Honda'),
      );

      // Add 2 expenses to asset-car-1 (PHP 1,000 + PHP 2,500 = PHP 3,500 = 350000 minor units)
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Car Wash & Wax',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-1',
          amountMinor: 100000,
          transactionDate: now,
          linkedAssetRecordId: 'asset-car-1',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-2',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Tire Rotation',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-2',
          amountMinor: 250000,
          transactionDate: now,
          linkedAssetRecordId: 'asset-car-1',
        ),
      );

      // Add expense to another asset
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-other',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'House Paint',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-other',
          amountMinor: 500000,
          transactionDate: now,
        ),
      );

      final totalCarExpenses = await expenseRepo.watchTotalExpensesByAsset('asset-car-1').first;
      expect(totalCarExpenses, 350000); // exactly 350,000 minor units = PHP 3,500.00
    });

    test('watchTotalWorkspaceExpenses aggregates all active expenses across the workspace', () async {
      final now = DateTime.now().toUtc();

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-exp-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Groceries',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-exp-1',
          amountMinor: 420000, // PHP 4,200
          transactionDate: now,
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-exp-2',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Wi-Fi Internet',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-exp-2',
          amountMinor: 189900, // PHP 1,899
          transactionDate: now,
        ),
      );

      final total = await expenseRepo.watchTotalWorkspaceExpenses(AppConstants.defaultWorkspaceId).first;
      expect(total, 609900); // PHP 6,099.00
    });

    test('Can link an expense to a task and populate linkedTaskTitle', () async {
      final now = DateTime.now().toUtc();

      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-plumb-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Fix Kitchen Sink',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(
          recordId: 'task-plumb-1',
          priority: 'High',
          status: 'pending',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-pipe-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Replacement P-Trap & Sealant',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-pipe-1',
          amountMinor: 85000, // PHP 850.00
          transactionDate: now,
          linkedTaskRecordId: 'task-plumb-1',
        ),
      );

      final expenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      final linkedExpense = expenses.firstWhere((e) => e.record.id == 'exp-pipe-1');
      expect(linkedExpense.linkedTaskTitle, 'Fix Kitchen Sink');
      expect(linkedExpense.expense.linkedTaskRecordId, 'task-plumb-1');
    });

    test('watchTotalExpensesByAssetByCurrency groups PHP, lowercase php, and USD separately and excludes soft-deleted', () async {
      final now = DateTime.now().toUtc();

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-multi-curr',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Travel Laptop',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-multi-curr', brand: 'Apple'),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'asset-exp-php-upper',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Keyboard Case',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'asset-exp-php-upper',
          amountMinor: 150000,
          currencyCode: 'PHP',
          transactionDate: now,
          linkedAssetRecordId: 'asset-multi-curr',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'asset-exp-php-lower',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Screen Cleaning',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'asset-exp-php-lower',
          amountMinor: 50000,
          currencyCode: 'php',
          transactionDate: now,
          linkedAssetRecordId: 'asset-multi-curr',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'asset-exp-usd',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'AppleCare Extension',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'asset-exp-usd',
          amountMinor: 9900,
          currencyCode: 'USD',
          transactionDate: now,
          linkedAssetRecordId: 'asset-multi-curr',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'asset-exp-deleted',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Deleted USD Expense',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'asset-exp-deleted',
          amountMinor: 5000,
          currencyCode: 'USD',
          transactionDate: now,
          linkedAssetRecordId: 'asset-multi-curr',
        ),
      );
      await expenseRepo.softDeleteExpense('asset-exp-deleted');

      final totals = await expenseRepo
          .watchTotalExpensesByAssetByCurrency('asset-multi-curr')
          .first;
      expect(totals.keys.toList(), ['PHP', 'USD']);
      expect(totals, {'PHP': 200000, 'USD': 9900});
    });

    test('watchTotalWorkspaceExpensesByCurrency groups PHP, lowercase php, and USD separately and excludes soft-deleted', () async {
      final now = DateTime.now().toUtc();

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-curr-php-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Electricity',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-curr-php-1',
          amountMinor: 420000,
          currencyCode: 'PHP',
          transactionDate: now,
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-curr-php-2',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Water',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-curr-php-2',
          amountMinor: 80000,
          currencyCode: 'php',
          transactionDate: now,
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-curr-usd',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Cloud Storage',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-curr-usd',
          amountMinor: 1200,
          currencyCode: 'USD',
          transactionDate: now,
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'ws-curr-deleted',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Refunded Subscription',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'ws-curr-deleted',
          amountMinor: 2500,
          currencyCode: 'USD',
          transactionDate: now,
        ),
      );
      await expenseRepo.softDeleteExpense('ws-curr-deleted');

      final totals = await expenseRepo
          .watchTotalWorkspaceExpensesByCurrency(AppConstants.defaultWorkspaceId)
          .first;
      expect(totals.keys.toList(), ['PHP', 'USD']);
      expect(totals, {'PHP': 500000, 'USD': 1200});
    });

    test(
      'softDeleteExpense rolls back asset odometer to next highest active log, clears to null on sole log, and ignores lower historical logs',
      () async {
        final now = DateTime.utc(2026, 5, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-odo-rollback',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Yamaha NMAX',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 'veh-odo-rollback', brand: 'Yamaha'),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-odo-1000',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '1k Service',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-odo-1000',
            amountMinor: 50000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-rollback',
            odometerReading: 1000,
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-odo-3000',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '3k Service',
            createdAt: now.add(const Duration(days: 30)),
            updatedAt: now.add(const Duration(days: 30)),
          ),
          expense: ExpenseItem(
            recordId: 'exp-odo-3000',
            amountMinor: 60000,
            transactionDate: now.add(const Duration(days: 30)),
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-rollback',
            odometerReading: 3000,
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-odo-50000-typo',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Typo Mileage Service',
            createdAt: now.add(const Duration(days: 60)),
            updatedAt: now.add(const Duration(days: 60)),
          ),
          expense: ExpenseItem(
            recordId: 'exp-odo-50000-typo',
            amountMinor: 70000,
            transactionDate: now.add(const Duration(days: 60)),
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-rollback',
            odometerReading: 50000,
          ),
        );

        expect(
          (await recordRepo.getRecordWithAsset('veh-odo-rollback'))?.asset?.odometerReading,
          50000,
        );

        // Deleting a lower historical log (1000 km) keeps current odometer at 50000 km.
        await expenseRepo.softDeleteExpense('exp-odo-1000');
        expect(
          (await recordRepo.getRecordWithAsset('veh-odo-rollback'))?.asset?.odometerReading,
          50000,
        );

        // Deleting the highest typo log (50000 km) rolls odometer back to 3000 km.
        await expenseRepo.softDeleteExpense('exp-odo-50000-typo');
        expect(
          (await recordRepo.getRecordWithAsset('veh-odo-rollback'))?.asset?.odometerReading,
          3000,
        );

        // Deleting the sole remaining log (3000 km) clears odometerReading to null.
        await expenseRepo.softDeleteExpense('exp-odo-3000');
        expect(
          (await recordRepo.getRecordWithAsset('veh-odo-rollback'))?.asset?.odometerReading,
          isNull,
        );
      },
    );

    test(
      'softDeleteExpense on bill-linked expense rolls back one-time and recurring bills and still deletes when parent bill is soft-deleted',
      () async {
        final billRepo = BillRepositoryImpl(db);
        final now = DateTime.utc(2026, 5, 1);

        // 1. One-time bill: paid -> softDeleteExpense -> unpaid with cleared paidAt & linkedExpenseRecordId
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-one-time',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Association Special Assessment',
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: 'bill-one-time',
            utilityType: 'other',
            amountDueMinor: 250000,
            dueDate: DateTime.utc(2026, 5, 15),
          ),
        );
        final paidOneTime = await billRepo.markBillAsPaid(
          billRecordId: 'bill-one-time',
          paidAt: DateTime.utc(2026, 5, 10),
        );
        expect(paidOneTime.bill.paymentStatus, 'paid');
        expect(paidOneTime.bill.linkedExpenseRecordId, isNotNull);

        await expenseRepo.softDeleteExpense(paidOneTime.bill.linkedExpenseRecordId!);

        final rolledBackOneTime = await billRepo.getBillById('bill-one-time');
        expect(rolledBackOneTime, isNotNull);
        expect(rolledBackOneTime!.bill.paymentStatus, 'unpaid');
        expect(rolledBackOneTime.bill.paidAt, isNull);
        expect(rolledBackOneTime.bill.linkedExpenseRecordId, isNull);
        final deletedOneTimeExp = await (db.select(db.records)
              ..where((r) => r.id.equals(paidOneTime.bill.linkedExpenseRecordId!)))
            .getSingle();
        expect(deletedOneTimeExp.deletedAt, isNotNull);

        // 2. Recurring bill: mark paid advances dueDate; softDeleteExpense rolls dueDate back
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-recurring',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Fiber Internet',
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: 'bill-recurring',
            utilityType: 'internet',
            amountDueMinor: 189900,
            dueDate: DateTime.utc(2026, 5, 15),
            recurrenceCycle: 'monthly',
          ),
        );
        final paidRecurring = await billRepo.markBillAsPaid(
          billRecordId: 'bill-recurring',
          paidAt: DateTime.utc(2026, 5, 15),
        );
        expect(paidRecurring.bill.dueDate, DateTime.utc(2026, 6, 15));
        expect(paidRecurring.bill.linkedExpenseRecordId, isNotNull);

        await expenseRepo.softDeleteExpense(paidRecurring.bill.linkedExpenseRecordId!);

        final rolledBackRecurring = await billRepo.getBillById('bill-recurring');
        expect(rolledBackRecurring, isNotNull);
        expect(rolledBackRecurring!.bill.dueDate, DateTime.utc(2026, 5, 15));
        expect(rolledBackRecurring.bill.paidAt, isNull);
        expect(rolledBackRecurring.bill.linkedExpenseRecordId, isNull);

        // 3. Soft-deleted parent bill: softDeleteExpense still soft-deletes the expense cleanly
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-trashed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Old Streaming Plan',
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: 'bill-trashed',
            utilityType: 'subscription',
            amountDueMinor: 54900,
            dueDate: DateTime.utc(2026, 5, 1),
          ),
        );
        final paidTrashed = await billRepo.markBillAsPaid(
          billRecordId: 'bill-trashed',
          paidAt: DateTime.utc(2026, 5, 1),
        );
        final trashedBillExpenseId = paidTrashed.bill.linkedExpenseRecordId!;
        await recordRepo.softDeleteRecord('bill-trashed');

        await expenseRepo.softDeleteExpense(trashedBillExpenseId);

        final deletedTrashedExp = await (db.select(db.records)
              ..where((r) => r.id.equals(trashedBillExpenseId)))
            .getSingle();
        expect(deletedTrashedExp.deletedAt, isNotNull);
      },
    );

    test(
      'softDeleteExpense with tied max odometer preserves asset odometer and does not bump asset updatedAt',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final baselineUpdatedAt = DateTime.utc(2026, 1, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-odo-tied',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Suzuki Ertiga',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 'veh-odo-tied', brand: 'Suzuki'),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-tied-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '15k PMS Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-tied-1',
            amountMinor: 350000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-tied',
            odometerReading: 15000,
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-tied-2',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '15k Wheel Alignment',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-tied-2',
            amountMinor: 120000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-tied',
            odometerReading: 15000,
          ),
        );

        await (db.update(db.records)..where((r) => r.id.equals('veh-odo-tied')))
            .write(RecordsCompanion(updatedAt: Value(baselineUpdatedAt)));

        await expenseRepo.softDeleteExpense('exp-tied-1');

        final vehicle = await recordRepo.getRecordWithAsset('veh-odo-tied');
        expect(vehicle?.asset?.odometerReading, 15000);
        expect(vehicle?.record.updatedAt, baselineUpdatedAt);
      },
    );

    test(
      'softDeleteExpense linked to soft-deleted asset does not mutate trashed asset or bump updatedAt',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final trashedUpdatedAt = DateTime.utc(2026, 1, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-odo-trashed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Mitsubishi Xpander',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 'veh-odo-trashed', brand: 'Mitsubishi'),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-trashed-asset',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '15k PMS Service',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-trashed-asset',
            amountMinor: 400000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-odo-trashed',
            odometerReading: 15000,
          ),
        );

        await recordRepo.softDeleteRecord('veh-odo-trashed');
        await (db.update(db.records)..where((r) => r.id.equals('veh-odo-trashed')))
            .write(RecordsCompanion(updatedAt: Value(trashedUpdatedAt)));

        await expenseRepo.softDeleteExpense('exp-trashed-asset');

        final rawAsset = await (db.select(db.assets)
              ..where((a) => a.recordId.equals('veh-odo-trashed')))
            .getSingle();
        final rawRecord = await (db.select(db.records)
              ..where((r) => r.id.equals('veh-odo-trashed')))
            .getSingle();
        expect(rawAsset.odometerReading, 15000);
        expect(rawRecord.updatedAt.toUtc(), trashedUpdatedAt);
      },
    );

    test(
      'softDeleteExpense cascade-deleting a linked task clears linkedTaskRecordId on other active expenses pointing to that task',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final baselineUpdatedAt = DateTime.utc(2026, 1, 1);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-shared-cascade',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (20000 km)',
            createdAt: now,
            updatedAt: now,
          ),
          task: const TaskItem(
            recordId: 'task-shared-cascade',
            status: 'pending',
            taskKind: TaskItem.pmsKind,
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-cascade-primary',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Primary Service Log',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-cascade-primary',
            amountMinor: 300000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedTaskRecordId: 'task-shared-cascade',
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-cascade-other',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Secondary Parts Purchase',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-cascade-other',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedTaskRecordId: 'task-shared-cascade',
          ),
        );

        await (db.update(db.records)..where((r) => r.id.equals('exp-cascade-other')))
            .write(RecordsCompanion(updatedAt: Value(baselineUpdatedAt)));

        await expenseRepo.softDeleteExpense(
          'exp-cascade-primary',
          linkedTaskRecordIdsToDelete: const ['task-shared-cascade'],
        );

        final deletedTask = await (db.select(db.records)
              ..where((r) => r.id.equals('task-shared-cascade')))
            .getSingle();
        expect(deletedTask.deletedAt, isNotNull);

        final otherExpense = await (db.select(db.expenses)
              ..where((e) => e.recordId.equals('exp-cascade-other')))
            .getSingle();
        final otherExpenseRecord = await (db.select(db.records)
              ..where((r) => r.id.equals('exp-cascade-other')))
            .getSingle();
        expect(otherExpense.linkedTaskRecordId, isNull);
        expect(otherExpenseRecord.updatedAt.isAfter(baselineUpdatedAt), isTrue);
      },
    );
  });
}
