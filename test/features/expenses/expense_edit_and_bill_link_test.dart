import 'dart:async';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/bills/presentation/bill_detail_sheet.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/presentation/add_expense_sheet.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late WorkspaceRepositoryImpl workspaceRepo;
  late CategoryRepositoryImpl categoryRepo;
  late RecordRepositoryImpl recordRepo;
  late BillRepositoryImpl billRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late TaskRepositoryImpl taskRepo;
  late DocumentRepositoryImpl documentRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    workspaceRepo = WorkspaceRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    documentRepo = DocumentRepositoryImpl(db);

    await workspaceRepo.getOrCreateDefaultWorkspace();
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp(
    Widget home, {
    ThemeMode themeMode = ThemeMode.light,
    Stream<List<RecordWithAsset>>? activeAssetsStreamOverride,
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        workspaceRepositoryProvider.overrideWithValue(workspaceRepo),
        categoryRepositoryProvider.overrideWithValue(categoryRepo),
        recordRepositoryProvider.overrideWithValue(recordRepo),
        billRepositoryProvider.overrideWithValue(billRepo),
        expenseRepositoryProvider.overrideWithValue(expenseRepo),
        taskRepositoryProvider.overrideWithValue(taskRepo),
        documentRepositoryProvider.overrideWithValue(documentRepo),
        if (activeAssetsStreamOverride != null)
          activeAssetsStreamProvider.overrideWith((ref) => activeAssetsStreamOverride),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: home,
      ),
    );
  }

  Future<void> flush(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<RecordWithBill> seedBill({
    required String id,
    required String title,
    String workspaceId = AppConstants.defaultWorkspaceId,
    String utilityType = 'electricity',
    String? providerName,
    DateTime? dueDate,
    int amountDueMinor = 250000,
    String currencyCode = 'PHP',
    String paymentStatus = 'unpaid',
    String? recurrenceCycle,
    bool autoLogPayment = false,
  }) async {
    final now = DateTime.utc(2026, 5, 1);
    return billRepo.createBillRecord(
      record: Record(
        id: id,
        workspaceId: workspaceId,
        recordType: 'bill',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      bill: BillItem(
        recordId: id,
        utilityType: utilityType,
        providerName: providerName,
        dueDate: dueDate ?? DateTime.utc(2026, 5, 25),
        amountDueMinor: amountDueMinor,
        currencyCode: currencyCode,
        paymentStatus: paymentStatus,
        recurrenceCycle: recurrenceCycle,
        autoLogPayment: autoLogPayment,
      ),
    );
  }

  Future<RecordWithExpense> seedExpense({
    required String id,
    required String title,
    int amountMinor = 100000,
    String currencyCode = 'PHP',
    DateTime? transactionDate,
    String? paymentMethod = 'card',
    String expenseCategory = 'utility',
    String? description,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
    String? linkedBillRecordId,
    int? odometerReading,
    DateTime? createdAt,
  }) async {
    final ts = createdAt ?? DateTime.utc(2026, 5, 10, 12, 0);
    final txDate = transactionDate ?? DateTime.utc(2026, 5, 10);
    final record = Record(
      id: id,
      workspaceId: AppConstants.defaultWorkspaceId,
      recordType: 'expense',
      title: title,
      description: description,
      createdAt: ts,
      updatedAt: ts,
    );
    final expense = ExpenseItem(
      recordId: id,
      amountMinor: amountMinor,
      currencyCode: currencyCode,
      transactionDate: txDate,
      paymentMethod: paymentMethod,
      expenseCategory: expenseCategory,
      linkedAssetRecordId: linkedAssetRecordId,
      linkedTaskRecordId: linkedTaskRecordId,
      linkedBillRecordId: linkedBillRecordId,
      odometerReading: odometerReading,
    );
    await expenseRepo.createExpenseRecord(record: record, expense: expense);
    final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
    return all.firstWhere((e) => e.record.id == id);
  }

  Future<void> seedTask({
    required String id,
    required String title,
    String? assetRecordId,
  }) async {
    final now = DateTime.utc(2026, 5, 1);
    await taskRepo.createTaskRecord(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'task',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      task: TaskItem(
        recordId: id,
        dueDate: DateTime.utc(2026, 6, 1),
        assetRecordId: assetRecordId,
      ),
    );
  }

  Future<RecordWithAsset> seedVehicle({
    required String id,
    required String title,
    int? odometerReading,
  }) async {
    final now = DateTime.utc(2026, 5, 1);
    return recordRepo.createAssetRecord(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: 'cat-vehicles',
        recordType: 'asset',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      asset: Asset(
        recordId: id,
        brand: 'Honda',
        model: 'Civic',
        condition: 'Good',
        odometerReading: odometerReading,
      ),
    );
  }

  group('ExpenseRepositoryImpl.updateExpenseRecord', () {
    test('updates standalone expense fields (title, amount, category, date, payment method, notes)',
        () async {
      final seeded = await seedExpense(
        id: 'exp-standalone-1',
        title: 'Groceries',
        amountMinor: 150000,
        expenseCategory: ExpenseCategory.purchase.value,
        transactionDate: DateTime.utc(2026, 4, 15),
        paymentMethod: 'cash',
        description: 'Weekly run',
      );

      final updatedDate = DateTime.utc(2026, 4, 20);
      await expenseRepo.updateExpenseRecord(
        record: Record(
          id: seeded.record.id,
          workspaceId: seeded.record.workspaceId,
          categoryId: 'cat-sub-general-expense',
          recordType: 'expense',
          title: 'Supermarket Bulk Run',
          description: 'Added household supplies',
          status: seeded.record.status,
          createdAt: seeded.record.createdAt,
          updatedAt: DateTime.utc(2026, 4, 21),
        ),
        expense: ExpenseItem(
          recordId: seeded.record.id,
          amountMinor: 275050,
          currencyCode: 'usd',
          transactionDate: updatedDate,
          paymentMethod: 'e_wallet',
          expenseCategory: ExpenseCategory.other.value,
        ),
      );

      final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      final updated = all.firstWhere((e) => e.record.id == seeded.record.id);
      expect(updated.record.title, equals('Supermarket Bulk Run'));
      expect(updated.record.description, equals('Added household supplies'));
      expect(updated.record.categoryId, equals('cat-sub-general-expense'));
      expect(updated.expense.amountMinor, equals(275050));
      expect(updated.expense.currencyCode, equals('USD'));
      expect(updated.expense.transactionDate.toUtc(), equals(updatedDate));
      expect(updated.expense.paymentMethod, equals('e_wallet'));
      expect(updated.expense.expenseCategory, equals(ExpenseCategory.other.value));
      expect(updated.expense.linkedBillRecordId, isNull);
    });

    test('validates recordId mismatch, negative numbers, and missing/deleted expenses', () async {
      final seeded = await seedExpense(id: 'exp-val-1', title: 'Fuel');

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: seeded.record,
          expense: seeded.expense.copyWith(recordId: 'other-id'),
        ),
        throwsArgumentError,
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: seeded.record,
          expense: seeded.expense.copyWith(amountMinor: -100),
        ),
        throwsArgumentError,
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: seeded.record,
          expense: seeded.expense.copyWith(odometerReading: -5),
        ),
        throwsArgumentError,
      );

      await expenseRepo.softDeleteExpense(seeded.record.id);
      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: seeded.record,
          expense: seeded.expense,
        ),
        throwsStateError,
      );
    });

    test(
      'retroactively linking standalone utility expense to a PAID bill adds it to Payment History, updates paidAt/linkedExpenseRecordId if newer, and removes it from standalone expenses',
      () async {
        final surneco = await seedBill(
          id: 'bill-surneco-paid',
          title: 'Surneco',
          utilityType: 'electricity',
          providerName: 'Surneco',
          amountDueMinor: 950000,
        );
        await billRepo.markBillAsPaid(
          billRecordId: surneco.record.id,
          paidAt: DateTime.utc(2026, 4, 10),
          amountMinor: 950000,
        );

        final standalone = await seedExpense(
          id: 'exp-surneco-may',
          title: 'Surneco May Bill',
          amountMinor: 1299000,
          transactionDate: DateTime.utc(2026, 5, 12),
          expenseCategory: ExpenseCategory.utility.value,
          paymentMethod: 'bank_transfer',
        );

        // Before linking, it is standalone (linkedBillRecordId == null)
        var allExpenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        expect(
          allExpenses.where((e) => e.expense.linkedBillRecordId == null).map((e) => e.record.id),
          contains(standalone.record.id),
        );

        // Retroactively link to the already-PAID Surneco bill
        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: surneco.record.id),
        );

        final history = await billRepo.watchPaymentHistoryForBill(surneco.record.id).first;
        expect(history.length, equals(2));
        expect(history.first.record.id, equals(standalone.record.id));
        expect(history.first.expense.amountMinor, equals(1299000));

        final refreshedBill = (await billRepo.getBillById(surneco.record.id))!;
        expect(refreshedBill.bill.paymentStatus, equals('paid'));
        expect(refreshedBill.bill.linkedExpenseRecordId, equals(standalone.record.id));
        expect(refreshedBill.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 12)));

        // No longer a standalone expense
        allExpenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        expect(
          allExpenses.where((e) => e.expense.linkedBillRecordId == null).map((e) => e.record.id),
          isNot(contains(standalone.record.id)),
        );
      },
    );

    test(
      'retroactively linking standalone expense to an UNPAID one-time bill marks it PAID and syncs amountDueMinor & paidAt',
      () async {
        final unpaidBill = await seedBill(
          id: 'bill-water-unpaid',
          title: 'PrimeWater',
          utilityType: 'water',
          amountDueMinor: 50000,
          paymentStatus: 'unpaid',
        );

        final standalone = await seedExpense(
          id: 'exp-water-paid',
          title: 'PrimeWater Receipt',
          amountMinor: 67525,
          transactionDate: DateTime.utc(2026, 5, 14),
          expenseCategory: ExpenseCategory.utility.value,
        );

        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: unpaidBill.record.id),
        );

        final refreshedBill = (await billRepo.getBillById(unpaidBill.record.id))!;
        expect(refreshedBill.bill.paymentStatus, equals('paid'));
        expect(refreshedBill.bill.amountDueMinor, equals(67525));
        expect(refreshedBill.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 14)));
        expect(refreshedBill.bill.linkedExpenseRecordId, equals(standalone.record.id));

        // Editing amount & date while still linked to the same paid one-time bill syncs them
        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(
            linkedBillRecordId: unpaidBill.record.id,
            amountMinor: 71000,
            transactionDate: DateTime.utc(2026, 5, 16),
          ),
        );

        final resyncedBill = (await billRepo.getBillById(unpaidBill.record.id))!;
        expect(resyncedBill.bill.amountDueMinor, equals(71000));
        expect(resyncedBill.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 16)));
      },
    );

    test(
      'unlinking a bill-linked expense removes it from Payment History, reverts current cycle one-time bill to UNPAID, while unlinking older historical payment preserves PAID',
      () async {
        final bill = await seedBill(
          id: 'bill-internet-1',
          title: 'PLDT Fiber',
          utilityType: 'internet',
          amountDueMinor: 189900,
        );

        // Log older April payment and newer May payment
        await billRepo.markBillAsPaid(
          billRecordId: bill.record.id,
          paidAt: DateTime.utc(2026, 4, 15),
          amountMinor: 189900,
          expenseTitle: 'PLDT April',
        );
        await billRepo.markBillAsPaid(
          billRecordId: bill.record.id,
          paidAt: DateTime.utc(2026, 5, 15),
          amountMinor: 199900,
          expenseTitle: 'PLDT May',
          allowAdditionalPaymentWhenPaid: true,
        );

        var history = await billRepo.watchPaymentHistoryForBill(bill.record.id).first;
        expect(history.length, equals(2));
        final mayPayment = history.first;
        final aprilPayment = history.last;

        // 1. Unlink older April historical payment -> bill remains PAID and points to May
        await expenseRepo.updateExpenseRecord(
          record: aprilPayment.record,
          expense: ExpenseItem(
            recordId: aprilPayment.record.id,
            amountMinor: aprilPayment.expense.amountMinor,
            currencyCode: aprilPayment.expense.currencyCode,
            transactionDate: aprilPayment.expense.transactionDate,
            paymentMethod: aprilPayment.expense.paymentMethod,
            expenseCategory: aprilPayment.expense.expenseCategory,
            linkedBillRecordId: null,
          ),
        );

        history = await billRepo.watchPaymentHistoryForBill(bill.record.id).first;
        expect(history.map((e) => e.record.id), equals([mayPayment.record.id]));
        var refreshedBill = (await billRepo.getBillById(bill.record.id))!;
        expect(refreshedBill.bill.paymentStatus, equals('paid'));
        expect(refreshedBill.bill.linkedExpenseRecordId, equals(mayPayment.record.id));
        expect(refreshedBill.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 15)));

        // 2. Unlink current cycle May payment -> removed from history and bill reverts to UNPAID
        await expenseRepo.updateExpenseRecord(
          record: mayPayment.record,
          expense: ExpenseItem(
            recordId: mayPayment.record.id,
            amountMinor: mayPayment.expense.amountMinor,
            currencyCode: mayPayment.expense.currencyCode,
            transactionDate: mayPayment.expense.transactionDate,
            paymentMethod: mayPayment.expense.paymentMethod,
            expenseCategory: mayPayment.expense.expenseCategory,
            linkedBillRecordId: null,
          ),
        );

        history = await billRepo.watchPaymentHistoryForBill(bill.record.id).first;
        expect(history, isEmpty);
        refreshedBill = (await billRepo.getBillById(bill.record.id))!;
        expect(refreshedBill.bill.paymentStatus, equals('unpaid'));
        expect(refreshedBill.bill.linkedExpenseRecordId, isNull);
        expect(refreshedBill.bill.paidAt, isNull);
      },
    );

    test('rejects linking to paused, cancelled, soft-deleted, or cross-workspace bills', () async {
      final standalone = await seedExpense(
        id: 'exp-reject-target',
        title: 'Standalone Utility',
        amountMinor: 50000,
      );

      final pausedBill = await seedBill(
        id: 'bill-paused',
        title: 'Spotify',
        utilityType: 'subscription',
        recurrenceCycle: 'monthly',
      );
      await billRepo.pauseSubscription(pausedBill.record.id);

      final cancelledBill = await seedBill(
        id: 'bill-cancelled',
        title: 'Netflix',
        utilityType: 'subscription',
        recurrenceCycle: 'monthly',
      );
      await billRepo.cancelSubscription(cancelledBill.record.id);

      final deletedBill = await seedBill(
        id: 'bill-deleted',
        title: 'Old Cable',
      );
      await billRepo.softDeleteBillRecord(deletedBill.record.id);

      // Seed a second workspace and a bill in it
      const otherWorkspaceId = 'ws-other';
      final now = DateTime.utc(2026, 5, 1);
      await db.into(db.workspaces).insert(
            WorkspacesCompanion(
              id: const Value(otherWorkspaceId),
              name: const Value('Other Home'),
              workspaceType: const Value('personal'),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      final crossWorkspaceBill = await seedBill(
        id: 'bill-other-ws',
        title: 'Other Workspace Electric',
        workspaceId: otherWorkspaceId,
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: pausedBill.record.id),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cannot link expense to a paused or cancelled bill'),
          ),
        ),
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: cancelledBill.record.id),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Cannot link expense to a paused or cancelled bill'),
          ),
        ),
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: deletedBill.record.id),
        ),
        throwsStateError,
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: crossWorkspaceBill.record.id),
        ),
        throwsStateError,
      );
    });

    test('updating a maintenance expense odometer advances and rolls back linked asset odometer',
        () async {
      final vehicle = await seedVehicle(
        id: 'veh-civic',
        title: 'Honda Civic',
        odometerReading: 10000,
      );

      await seedExpense(
        id: 'exp-maint-1',
        title: '10k Service',
        expenseCategory: ExpenseCategory.maintenance.value,
        linkedAssetRecordId: vehicle.record.id,
        odometerReading: 12000,
      );
      final latestService = await seedExpense(
        id: 'exp-maint-2',
        title: '15k Service',
        expenseCategory: ExpenseCategory.maintenance.value,
        linkedAssetRecordId: vehicle.record.id,
        odometerReading: 15000,
      );

      var refreshedVehicle = (await recordRepo.getRecordWithAsset(vehicle.record.id))!;
      expect(refreshedVehicle.asset?.odometerReading, equals(15000));

      // 1. Advance odometer higher (15000 -> 16200)
      await expenseRepo.updateExpenseRecord(
        record: latestService.record,
        expense: latestService.expense.copyWith(odometerReading: 16200),
      );
      refreshedVehicle = (await recordRepo.getRecordWithAsset(vehicle.record.id))!;
      expect(refreshedVehicle.asset?.odometerReading, equals(16200));

      // 2. Correct odometer downwards (16200 -> 14000) -> rolls back to 14000
      await expenseRepo.updateExpenseRecord(
        record: latestService.record,
        expense: latestService.expense.copyWith(odometerReading: 14000),
      );
      refreshedVehicle = (await recordRepo.getRecordWithAsset(vehicle.record.id))!;
      expect(refreshedVehicle.asset?.odometerReading, equals(14000));

      // 3. Clear odometer on latestService -> rolls back to remaining max (12000)
      await expenseRepo.updateExpenseRecord(
        record: latestService.record,
        expense: ExpenseItem(
          recordId: latestService.record.id,
          amountMinor: latestService.expense.amountMinor,
          currencyCode: latestService.expense.currencyCode,
          transactionDate: latestService.expense.transactionDate,
          paymentMethod: latestService.expense.paymentMethod,
          expenseCategory: latestService.expense.expenseCategory,
          linkedAssetRecordId: vehicle.record.id,
          odometerReading: null,
        ),
      );
      refreshedVehicle = (await recordRepo.getRecordWithAsset(vehicle.record.id))!;
      expect(refreshedVehicle.asset?.odometerReading, equals(12000));
    });

    test(
      'moving an expense from Bill A to Bill B simultaneously rolls back Bill A and syncs Bill B',
      () async {
        final billA = await seedBill(
          id: 'bill-move-a',
          title: 'Electric Bill A',
          utilityType: 'electricity',
          amountDueMinor: 300000,
        );
        final billB = await seedBill(
          id: 'bill-move-b',
          title: 'Water Bill B',
          utilityType: 'water',
          amountDueMinor: 80000,
        );

        await billRepo.markBillAsPaid(
          billRecordId: billA.record.id,
          paidAt: DateTime.utc(2026, 5, 12),
          amountMinor: 315000,
          expenseTitle: 'Paid Electric Bill A',
        );

        final historyA = await billRepo.watchPaymentHistoryForBill(billA.record.id).first;
        expect(historyA.length, equals(1));
        final payment = historyA.first;

        // Reassign payment from Bill A -> Bill B
        await expenseRepo.updateExpenseRecord(
          record: payment.record,
          expense: payment.expense.copyWith(linkedBillRecordId: billB.record.id),
        );

        final refreshedA = (await billRepo.getBillById(billA.record.id))!;
        expect(refreshedA.bill.paymentStatus, equals('unpaid'));
        expect(refreshedA.bill.linkedExpenseRecordId, isNull);
        expect(refreshedA.bill.paidAt, isNull);
        expect(await billRepo.watchPaymentHistoryForBill(billA.record.id).first, isEmpty);

        final refreshedB = (await billRepo.getBillById(billB.record.id))!;
        expect(refreshedB.bill.paymentStatus, equals('paid'));
        expect(refreshedB.bill.linkedExpenseRecordId, equals(payment.record.id));
        expect(refreshedB.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 12)));
        expect(refreshedB.bill.amountDueMinor, equals(315000));
        final historyB = await billRepo.watchPaymentHistoryForBill(billB.record.id).first;
        expect(historyB.map((e) => e.record.id), equals([payment.record.id]));
      },
    );

    test(
      'linking, editing, and unlinking an expense on an active recurring bill keeps dueDate and unpaid status intact',
      () async {
        final originalDueDate = DateTime.utc(2026, 6, 15);
        final recurringBill = await seedBill(
          id: 'bill-recurring-1',
          title: 'Converge Fiber',
          utilityType: 'internet',
          dueDate: originalDueDate,
          amountDueMinor: 150000,
          paymentStatus: 'unpaid',
          recurrenceCycle: 'monthly',
        );
        final standalone = await seedExpense(
          id: 'exp-recurring-link',
          title: 'Converge May Receipt',
          amountMinor: 162500,
          transactionDate: DateTime.utc(2026, 5, 15),
          expenseCategory: ExpenseCategory.utility.value,
        );

        // 1. Link standalone expense to recurring bill
        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(linkedBillRecordId: recurringBill.record.id),
        );

        var refreshed = (await billRepo.getBillById(recurringBill.record.id))!;
        expect(refreshed.bill.paymentStatus, equals('unpaid'));
        expect(refreshed.bill.dueDate?.toUtc(), equals(originalDueDate));
        expect(refreshed.bill.amountDueMinor, equals(150000));
        expect(refreshed.bill.linkedExpenseRecordId, equals(standalone.record.id));
        expect(refreshed.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 15)));

        // 2. Edit amount & date while linked -> dueDate, status, and recurring amountDueMinor stay intact
        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: standalone.expense.copyWith(
            linkedBillRecordId: recurringBill.record.id,
            amountMinor: 175000,
            transactionDate: DateTime.utc(2026, 5, 18),
          ),
        );

        refreshed = (await billRepo.getBillById(recurringBill.record.id))!;
        expect(refreshed.bill.paymentStatus, equals('unpaid'));
        expect(refreshed.bill.dueDate?.toUtc(), equals(originalDueDate));
        expect(refreshed.bill.amountDueMinor, equals(150000));
        expect(refreshed.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 5, 18)));

        // 3. Unlink expense -> history empty, dueDate and unpaid status remain intact
        await expenseRepo.updateExpenseRecord(
          record: standalone.record,
          expense: ExpenseItem(
            recordId: standalone.record.id,
            amountMinor: 175000,
            currencyCode: standalone.expense.currencyCode,
            transactionDate: DateTime.utc(2026, 5, 18),
            paymentMethod: standalone.expense.paymentMethod,
            expenseCategory: standalone.expense.expenseCategory,
            linkedBillRecordId: null,
          ),
        );

        refreshed = (await billRepo.getBillById(recurringBill.record.id))!;
        expect(refreshed.bill.paymentStatus, equals('unpaid'));
        expect(refreshed.bill.dueDate?.toUtc(), equals(originalDueDate));
        expect(refreshed.bill.linkedExpenseRecordId, isNull);
        expect(refreshed.bill.paidAt, isNull);
        expect(await billRepo.watchPaymentHistoryForBill(recurringBill.record.id).first, isEmpty);
      },
    );

    test('rejects currency mismatch at updateExpenseRecord boundary when linking PHP expense to USD bill',
        () async {
      final usdBill = await seedBill(
        id: 'bill-usd-1',
        title: 'Cloud Storage USD',
        utilityType: 'subscription',
        amountDueMinor: 999,
        currencyCode: 'USD',
      );
      final phpExpense = await seedExpense(
        id: 'exp-php-1',
        title: 'Cloud Payment PHP',
        amountMinor: 58000,
        currencyCode: 'PHP',
        expenseCategory: ExpenseCategory.subscription.value,
      );

      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: phpExpense.record,
          expense: phpExpense.expense.copyWith(linkedBillRecordId: usdBill.record.id),
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message.toString(),
            'message',
            allOf(contains('PHP'), contains('USD')),
          ),
        ),
      );

      // Linking with matching USD currency succeeds
      await expenseRepo.updateExpenseRecord(
        record: phpExpense.record,
        expense: phpExpense.expense.copyWith(
          currencyCode: 'usd',
          linkedBillRecordId: usdBill.record.id,
        ),
      );

      // Mutating currency back to PHP while still linked is also rejected
      await expectLater(
        () => expenseRepo.updateExpenseRecord(
          record: phpExpense.record,
          expense: phpExpense.expense.copyWith(
            currencyCode: 'PHP',
            linkedBillRecordId: usdBill.record.id,
          ),
        ),
        throwsArgumentError,
      );
    });

    test(
      'same-bill edit syncs amountDueMinor when older payment becomes latest, and attaching an older receipt to a new unpaid cycle does not mark it paid',
      () async {
        final bill = await seedBill(
          id: 'bill-cycle-edge',
          title: 'Meralco',
          utilityType: 'electricity',
          amountDueMinor: 400000,
        );

        await billRepo.markBillAsPaid(
          billRecordId: bill.record.id,
          paidAt: DateTime.utc(2026, 4, 10),
          amountMinor: 400000,
          expenseTitle: 'Meralco April',
        );
        await billRepo.markBillAsPaid(
          billRecordId: bill.record.id,
          paidAt: DateTime.utc(2026, 5, 10),
          amountMinor: 450000,
          expenseTitle: 'Meralco May',
          allowAdditionalPaymentWhenPaid: true,
        );

        final history = await billRepo.watchPaymentHistoryForBill(bill.record.id).first;
        final aprilPayment = history.last;

        // Move April payment forward to June 10 with a new amount -> becomes latest & syncs amountDueMinor
        await expenseRepo.updateExpenseRecord(
          record: aprilPayment.record,
          expense: aprilPayment.expense.copyWith(
            transactionDate: DateTime.utc(2026, 6, 10),
            amountMinor: 512500,
          ),
        );

        var refreshed = (await billRepo.getBillById(bill.record.id))!;
        expect(refreshed.bill.linkedExpenseRecordId, equals(aprilPayment.record.id));
        expect(refreshed.bill.paidAt?.toUtc(), equals(DateTime.utc(2026, 6, 10)));
        expect(refreshed.bill.amountDueMinor, equals(512500));

        // Start a brand-new unpaid cycle, then backfill an older March receipt -> bill stays unpaid
        await billRepo.startNewBillCycle(
          billRecordId: bill.record.id,
          amountDueMinor: 600000,
          dueDate: DateTime.utc(2026, 7, 15),
        );
        final backfilledMarch = await seedExpense(
          id: 'exp-meralco-march',
          title: 'Meralco March Backfill',
          amountMinor: 380000,
          transactionDate: DateTime.utc(2026, 3, 10),
          expenseCategory: ExpenseCategory.utility.value,
        );

        await expenseRepo.updateExpenseRecord(
          record: backfilledMarch.record,
          expense: backfilledMarch.expense.copyWith(linkedBillRecordId: bill.record.id),
        );

        refreshed = (await billRepo.getBillById(bill.record.id))!;
        expect(refreshed.bill.paymentStatus, equals('unpaid'));
        expect(refreshed.bill.amountDueMinor, equals(600000));
        expect(refreshed.bill.linkedExpenseRecordId, equals(aprilPayment.record.id));
      },
    );

    test('preserves linkedTaskRecordId and clears optional fields (notes, odometerReading, linkedBillRecordId)',
        () async {
      final vehicle = await seedVehicle(id: 'veh-opt', title: 'Toyota Vios', odometerReading: 20000);
      final bill = await seedBill(id: 'bill-opt', title: 'Insurance', amountDueMinor: 120000);
      await seedTask(id: 'task-opt', title: 'Renew policy', assetRecordId: vehicle.record.id);

      final seeded = await seedExpense(
        id: 'exp-opt-1',
        title: 'Annual Policy',
        amountMinor: 120000,
        description: 'Original note',
        expenseCategory: ExpenseCategory.maintenance.value,
        linkedAssetRecordId: vehicle.record.id,
        linkedTaskRecordId: 'task-opt',
        linkedBillRecordId: bill.record.id,
        odometerReading: 21000,
      );

      await expenseRepo.updateExpenseRecord(
        record: Record(
          id: seeded.record.id,
          workspaceId: seeded.record.workspaceId,
          recordType: 'expense',
          title: 'Annual Policy Cleared',
          description: null,
          status: seeded.record.status,
          createdAt: seeded.record.createdAt,
          updatedAt: DateTime.utc(2026, 5, 11),
        ),
        expense: ExpenseItem(
          recordId: seeded.record.id,
          amountMinor: seeded.expense.amountMinor,
          currencyCode: seeded.expense.currencyCode,
          transactionDate: seeded.expense.transactionDate,
          paymentMethod: seeded.expense.paymentMethod,
          expenseCategory: seeded.expense.expenseCategory,
          linkedAssetRecordId: vehicle.record.id,
          linkedTaskRecordId: seeded.expense.linkedTaskRecordId,
          linkedBillRecordId: null,
          odometerReading: null,
        ),
      );

      final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
      final updated = all.firstWhere((e) => e.record.id == seeded.record.id);
      expect(updated.record.description, isNull);
      expect(updated.expense.odometerReading, isNull);
      expect(updated.expense.linkedBillRecordId, isNull);
      expect(updated.expense.linkedTaskRecordId, equals('task-opt'));
    });
  });

  group('ExpenseDetailSheet & AddExpenseSheet Edit + Bill Link Widget Flows', () {
    testWidgets(
      'ExpenseDetailSheet -> Edit -> change amount & link to Surneco -> live-updates with tappable Linked Bill -> opens BillDetailSheet showing linked expense in Payment History',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final surneco = await seedBill(
          id: 'bill-surneco-widget',
          title: 'Surneco',
          utilityType: 'electricity',
          providerName: 'Surneco',
          amountDueMinor: 980000,
        );
        await billRepo.markBillAsPaid(
          billRecordId: surneco.record.id,
          paidAt: DateTime.utc(2026, 4, 5),
          amountMinor: 980000,
        );

        final standalone = await seedExpense(
          id: 'exp-surneco-standalone-widget',
          title: 'Surneco Electricity',
          amountMinor: 1150000,
          transactionDate: DateTime(2026, 5, 10),
          expenseCategory: ExpenseCategory.utility.value,
          paymentMethod: 'cash',
          description: 'Paid at counter',
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(item: standalone),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Surneco Electricity'), findsOneWidget);
        expect(find.text('PHP 11,500.00'), findsOneWidget);
        expect(find.byKey(const Key('expense_linked_bill_link')), findsNothing);

        // Tap Edit button in ExpenseDetailSheet header
        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(AddExpenseSheet), findsOneWidget);
        expect(find.text('Edit expense'), findsOneWidget);
        expect(find.text('Save changes'), findsOneWidget);
        // Create-handoff banner is hidden in edit mode
        expect(find.byKey(const Key('expense_switch_to_bill_button')), findsNothing);

        // Update amount to 12,990.00
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount in PHP (required)'),
          '12990.00',
        );
        await tester.pumpAndSettle();

        // Expand Payment method and notes drawer if collapsed
        if (find.byKey(const Key('expense_link_bill_dropdown')).evaluate().isEmpty) {
          await tester.ensureVisible(find.byKey(const Key('expense_more_details_toggle')));
          await tester.tap(find.byKey(const Key('expense_more_details_toggle')));
          await tester.pumpAndSettle();
        }

        // Select Surneco in the Link to Bill dropdown
        await tester.ensureVisible(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.tap(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Surneco (PAID)').last);
        await tester.pumpAndSettle();

        // Save Changes
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        // AddExpenseSheet dismissed and confirmation snackbar shown
        expect(find.byType(AddExpenseSheet), findsNothing);
        expect(find.text('Linked "Surneco Electricity" to "Surneco"'), findsOneWidget);

        // ExpenseDetailSheet live-updated with new amount & tappable Linked Bill row
        expect(find.text('PHP 12,990.00'), findsOneWidget);
        final linkedBillLink = find.byKey(const Key('expense_linked_bill_link'));
        expect(linkedBillLink, findsOneWidget);
        expect(
          find.descendant(of: linkedBillLink, matching: find.text('Surneco')),
          findsOneWidget,
        );

        // Tap Linked Bill -> opens BillDetailSheet showing the linked expense in Payment History
        await tester.ensureVisible(linkedBillLink);
        await tester.tap(linkedBillLink);
        await tester.pumpAndSettle();

        expect(find.byType(BillDetailSheet), findsOneWidget);
        final historySection = find.byKey(const Key('bill_payment_history_section'));
        expect(historySection, findsOneWidget);
        expect(
          find.descendant(of: historySection, matching: find.text('PHP 12,990.00')),
          findsOneWidget,
        );

        await flush(tester);
      },
    );

    testWidgets(
      'editing an auto_debit bill-linked expense on a cancelled subscription opens without DropdownButtonFormField assertion error and saves cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final sub = await seedBill(
          id: 'bill-netflix-cancelled',
          title: 'Netflix',
          utilityType: 'subscription',
          amountDueMinor: 54900,
          dueDate: DateTime.utc(2026, 4, 1),
          recurrenceCycle: 'monthly',
          autoLogPayment: true,
        );

        // Auto-log a payment with paymentMethod = 'auto_debit', then cancel the subscription
        final logged = await billRepo.processDueSubscriptions(
          AppConstants.defaultWorkspaceId,
          now: DateTime.utc(2026, 4, 2),
        );
        expect(logged, equals(1));
        await billRepo.cancelSubscription(sub.record.id);

        final allExpenses =
            await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        final history = allExpenses
            .where((e) => e.expense.linkedBillRecordId == sub.record.id)
            .toList();
        expect(history.length, equals(1));
        final autoExpense = history.first;
        expect(autoExpense.expense.paymentMethod, equals('auto_debit'));

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(item: autoExpense),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Edit sheet -> must not assert on 'auto_debit' or cancelled bill in dropdowns
        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AddExpenseSheet), findsOneWidget);
        expect(find.text('Netflix (CANCELLED)'), findsOneWidget);
        // Payment method drawer auto-expanded because paymentMethod == 'auto_debit' (!= 'card')
        expect(find.text('Auto-Debit'), findsOneWidget);

        // Edit notes and save (keeping same cancelled bill link is allowed)
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Notes / Description (Optional)'),
          'Final cycle before cancel',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AddExpenseSheet), findsNothing);
        expect(find.text('Final cycle before cancel'), findsOneWidget);

        await flush(tester);
      },
    );

    testWidgets(
      'editing an expense whose linked asset was soft-deleted succeeds cleanly without StateError and clears the stale asset link',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final vehicle = await seedVehicle(
          id: 'veh-deleted-1',
          title: 'Old Sedan',
          odometerReading: 42000,
        );
        final maintenance = await seedExpense(
          id: 'exp-stale-asset',
          title: 'Brake Pad Replacement',
          amountMinor: 450000,
          expenseCategory: ExpenseCategory.maintenance.value,
          linkedAssetRecordId: vehicle.record.id,
          odometerReading: 42500,
        );

        // Soft-delete the linked vehicle so it is no longer in activeAssets
        await recordRepo.softDeleteRecord(vehicle.record.id);

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(item: maintenance),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'What was done (required)'),
          'Brake Pad Replacement (Edited)',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(AddExpenseSheet), findsNothing);
        expect(find.text('Updated expense: Brake Pad Replacement (Edited)'), findsOneWidget);

        final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        final updated = all.firstWhere((e) => e.record.id == maintenance.record.id);
        expect(updated.record.title, equals('Brake Pad Replacement (Edited)'));
        expect(updated.expense.linkedAssetRecordId, isNull);
        expect(updated.expense.odometerReading, isNull);

        await flush(tester);
      },
    );

    testWidgets(
      'saving in edit mode before activeAssetsStreamProvider finishes loading preserves linked asset and odometer',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final vehicle = await seedVehicle(
          id: 'veh-loading-guard',
          title: 'Mazda 3',
          odometerReading: 25000,
        );
        final maintenance = await seedExpense(
          id: 'exp-loading-guard',
          title: '25k PMS',
          amountMinor: 850000,
          expenseCategory: ExpenseCategory.maintenance.value,
          linkedAssetRecordId: vehicle.record.id,
          odometerReading: 25400,
        );

        final pendingAssetsController = StreamController<List<RecordWithAsset>>();
        addTearDown(pendingAssetsController.close);

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: AddExpenseSheet(existingItem: maintenance),
            ),
            activeAssetsStreamOverride: pendingAssetsController.stream,
          ),
        );
        // Pump without settling since pendingAssetsController stays in loading state
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.enterText(
          find.widgetWithText(TextFormField, 'What was done (required)'),
          '25k PMS Quick Save',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pump(const Duration(milliseconds: 300));

        final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        final updated = all.firstWhere((e) => e.record.id == maintenance.record.id);
        expect(updated.record.title, equals('25k PMS Quick Save'));
        expect(updated.expense.linkedAssetRecordId, equals(vehicle.record.id));
        expect(updated.expense.odometerReading, equals(25400));

        await flush(tester);
      },
    );

    testWidgets(
      'preserves UTC calendar date and linkedTaskRecordId across bill-linked edit, clears notes and bill link when switching category from utility to non-bill',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final bill = await seedBill(
          id: 'bill-utc-preserve',
          title: 'Maynilad',
          utilityType: 'water',
          amountDueMinor: 75000,
        );
        await seedTask(id: 'task-preserve-1', title: 'Confirm Maynilad receipt');

        final linkedExpense = await seedExpense(
          id: 'exp-utc-preserve',
          title: 'Maynilad May',
          amountMinor: 75000,
          transactionDate: DateTime.utc(2026, 5, 14),
          expenseCategory: ExpenseCategory.utility.value,
          description: 'Receipt #1234',
          linkedBillRecordId: bill.record.id,
          linkedTaskRecordId: 'task-preserve-1',
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(item: linkedExpense),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('May 14, 2026'), findsOneWidget);

        // 1. Edit title only -> preserves UTC calendar date (2026-05-14) and linkedTaskRecordId
        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Title (required)'),
          'Maynilad May Verified',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        var all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        var updated = all.firstWhere((e) => e.record.id == linkedExpense.record.id);
        expect(updated.expense.transactionDate.toUtc(), equals(DateTime.utc(2026, 5, 14)));
        expect(updated.expense.linkedBillRecordId, equals(bill.record.id));
        expect(updated.expense.linkedTaskRecordId, equals('task-preserve-1'));
        expect(find.text('May 14, 2026'), findsOneWidget);

        // 2. Switch category from Utility -> Purchase (clears bill link) and clear notes
        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(ExpenseCategory.purchase.label).last);
        await tester.pumpAndSettle();

        // Bill dropdown disappears once switched to non-bill category
        expect(find.byKey(const Key('expense_link_bill_dropdown')), findsNothing);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Notes / Description (Optional)'),
          '',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        updated = all.firstWhere((e) => e.record.id == linkedExpense.record.id);
        expect(updated.expense.expenseCategory, equals(ExpenseCategory.purchase.value));
        expect(updated.expense.linkedBillRecordId, isNull);
        expect(updated.record.description, isNull);
        expect(updated.expense.linkedTaskRecordId, equals('task-preserve-1'));

        await flush(tester);
      },
    );

    testWidgets(
      'odometer input rejects invalid values and clearing optional odometer & notes persists nulls',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final vehicle = await seedVehicle(
          id: 'veh-odo-form',
          title: 'Subaru XV',
          odometerReading: 18000,
        );
        final maintenance = await seedExpense(
          id: 'exp-odo-form',
          title: 'Oil Change',
          amountMinor: 520000,
          expenseCategory: ExpenseCategory.maintenance.value,
          description: 'Synthetic oil',
          linkedAssetRecordId: vehicle.record.id,
          odometerReading: 18500,
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(item: maintenance),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('expense_detail_edit_button')));
        await tester.pumpAndSettle();

        final odoFinder = find.widgetWithText(TextFormField, 'Odometer in km');
        expect(odoFinder, findsOneWidget);

        // Verify validator directly rejects comma-formatted and negative values
        final odoField = tester.widget<TextFormField>(odoFinder);
        expect(odoField.validator!('15,200'), equals('Enter a valid whole number'));
        expect(odoField.validator!('-500'), equals('Enter a valid whole number'));
        expect(odoField.validator!('15200'), isNull);
        expect(odoField.validator!(''), isNull);

        // Digits-only inputFormatter strips non-digits like commas
        await tester.enterText(odoFinder, '15,200');
        await tester.pumpAndSettle();
        expect(odoField.controller?.text, equals('15200'));

        // Out-of-range integer passes digitsOnly but is rejected by validator on submit
        await tester.enterText(odoFinder, '99999999999999999999999');
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        expect(find.text('Enter a valid whole number'), findsOneWidget);
        expect(find.byType(AddExpenseSheet), findsOneWidget);

        // Clearing optional odometer and notes succeeds and persists nulls
        await tester.enterText(odoFinder, '');
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Notes / Description (Optional)'),
          '',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        expect(find.byType(AddExpenseSheet), findsNothing);
        final all = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        final updated = all.firstWhere((e) => e.record.id == maintenance.record.id);
        expect(updated.expense.odometerReading, isNull);
        expect(updated.record.description, isNull);

        final refreshedVehicle = (await recordRepo.getRecordWithAsset(vehicle.record.id))!;
        expect(refreshedVehicle.asset?.odometerReading, isNull);

        await flush(tester);
      },
    );
  });
}
