import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late WorkspaceRepositoryImpl workspaceRepo;
  late RecordRepositoryImpl recordRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late BillRepositoryImpl billRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    workspaceRepo = WorkspaceRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);

    await workspaceRepo.getOrCreateDefaultWorkspace();
  });

  tearDown(() async {
    await db.close();
  });

  group('BillRepositoryImpl Tests', () {
    test('Can create a bill record linked to an asset and retrieve it', () async {
      final now = DateTime.now().toUtc();

      // Seed property asset
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-condo',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Makati Condo Unit 14B',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-condo', brand: 'Ayala Land'),
      );

      // Create bill
      final created = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-meralco-oct',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Meralco Electric Bill - Oct',
          description: 'Includes AC summer rate adjustment',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-meralco-oct',
          utilityType: UtilityType.electricity.value,
          providerName: 'Meralco',
          accountNumber: '1092837465',
          billingPeriodStart: now.subtract(const Duration(days: 30)),
          billingPeriodEnd: now,
          dueDate: now.add(const Duration(days: 7)),
          amountDueMinor: 385050, // PHP 3,850.50
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          linkedAssetRecordId: 'asset-condo',
        ),
      );

      expect(created.record.id, equals('bill-meralco-oct'));
      expect(created.bill.amountDueMinor, equals(385050));
      expect(created.bill.formattedAmountDue, equals('PHP 3,850.50'));
      expect(created.bill.providerName, equals('Meralco'));
      expect(created.linkedAssetRecord?.title, equals('Makati Condo Unit 14B'));
      expect(created.bill.paymentStatus, equals('unpaid'));
      expect(created.bill.isPastDue, isFalse);
    });

    test('markBillAsPaid automatically logs utility expense and bridges relationships', () async {
      final now = DateTime.now().toUtc();

      // Create initial unpaid bill
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-water-nov',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Manila Water Nov',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-water-nov',
          utilityType: UtilityType.water.value,
          providerName: 'Manila Water',
          dueDate: now.add(const Duration(days: 3)),
          amountDueMinor: 65000, // PHP 650.00
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
        ),
      );

      // Verify no expenses exist initially
      final initialExpenses = await expenseRepo.watchExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
      ).first;
      expect(initialExpenses, isEmpty);

      // Mark bill as paid
      final paidTimestamp = DateTime.now().toUtc();
      final paidBill = await billRepo.markBillAsPaid(
        billRecordId: 'bill-water-nov',
        paidAt: paidTimestamp,
        paymentMethod: 'e_wallet',
      );

      // Verify bill status updated
      expect(paidBill.bill.paymentStatus, equals('paid'));
      expect(paidBill.bill.paidAt, isNotNull);
      expect(paidBill.bill.linkedExpenseRecordId, isNotNull);

      // Verify Expense was automatically created
      final expensesAfter = await expenseRepo.watchExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
      ).first;
      expect(expensesAfter.length, equals(1));

      final createdExpense = expensesAfter.first;
      expect(createdExpense.record.title, contains('Paid: Manila Water Nov'));
      expect(createdExpense.expense.amountMinor, equals(65000));
      expect(createdExpense.expense.expenseCategory, equals('utility'));
      expect(createdExpense.expense.paymentMethod, equals('e_wallet'));
      expect(createdExpense.expense.linkedBillRecordId, equals('bill-water-nov'));

      // Verify workspace total expenses reflects the paid utility bill
      final totalExpenses = await expenseRepo.watchTotalWorkspaceExpenses(
        AppConstants.defaultWorkspaceId,
      ).first;
      expect(totalExpenses, equals(65000));
    });

    test('watchUpcomingBillsByWorkspace sorts by due date and filters paid bills', () async {
      final now = DateTime.now().toUtc();

      // Bill 1: Due in 2 days
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Internet Fiber',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-1',
          utilityType: UtilityType.internet.value,
          dueDate: now.add(const Duration(days: 2)),
          amountDueMinor: 189900,
        ),
      );

      // Bill 2: Due in 10 days
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-2',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Electricity',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-2',
          utilityType: UtilityType.electricity.value,
          dueDate: now.add(const Duration(days: 10)),
          amountDueMinor: 420000,
        ),
      );

      // Bill 3: Already paid bill
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-3',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Water Bill',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-3',
          utilityType: UtilityType.water.value,
          dueDate: now.add(const Duration(days: 5)),
          amountDueMinor: 50000,
          paymentStatus: 'paid',
        ),
      );

      final upcoming = await billRepo.watchUpcomingBillsByWorkspace(
        AppConstants.defaultWorkspaceId,
      ).first;

      // Only unpaid bills are returned
      expect(upcoming.length, equals(2));
      // First is due sooner (bill-1)
      expect(upcoming.first.record.id, equals('bill-1'));
      expect(upcoming.last.record.id, equals('bill-2'));
    });

    test('watchTotalUnpaidBillsAmount calculates sum of unpaid obligations accurately', () async {
      final now = DateTime.now().toUtc();

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-a',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Bill A',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(
          recordId: 'bill-a',
          amountDueMinor: 100000, // 1000.00
          paymentStatus: 'unpaid',
        ),
      );

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-b',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Bill B',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(
          recordId: 'bill-b',
          amountDueMinor: 250000, // 2500.00
          paymentStatus: 'unpaid',
        ),
      );

      final totalUnpaid = await billRepo.watchTotalUnpaidBillsAmount(
        AppConstants.defaultWorkspaceId,
      ).first;
      expect(totalUnpaid, equals(350000));
    });

    test('softDeleteBillRecord hides bill from active stream', () async {
      final now = DateTime.now().toUtc();

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-trash',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Trash to Delete',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(
          recordId: 'bill-trash',
          amountDueMinor: 9900,
        ),
      );

      final before = await billRepo.watchBillsByWorkspace(AppConstants.defaultWorkspaceId).first;
      expect(before.length, equals(1));

      await billRepo.softDeleteBillRecord('bill-trash');

      final after = await billRepo.watchBillsByWorkspace(AppConstants.defaultWorkspaceId).first;
      expect(after, isEmpty);
    });

    test('BillItem isDueToday and isPastDueAt date boundary logic works correctly', () {
      final now = DateTime(2026, 11, 7, 14, 30);
      final todayMidnight = DateTime(2026, 11, 7, 0, 0);
      final yesterday = DateTime(2026, 11, 6, 0, 0);
      final tomorrow = DateTime(2026, 11, 8, 0, 0);

      final billDueToday = BillItem(
        recordId: 'bill-today',
        utilityType: 'electricity',
        amountDueMinor: 100000,
        currencyCode: 'PHP',
        dueDate: todayMidnight,
        paymentStatus: 'unpaid',
      );

      final billDueYesterday = BillItem(
        recordId: 'bill-yesterday',
        utilityType: 'water',
        amountDueMinor: 50000,
        currencyCode: 'PHP',
        dueDate: yesterday,
        paymentStatus: 'unpaid',
      );

      final billDueTomorrow = BillItem(
        recordId: 'bill-tomorrow',
        utilityType: 'internet',
        amountDueMinor: 150000,
        currencyCode: 'PHP',
        dueDate: tomorrow,
        paymentStatus: 'unpaid',
      );

      expect(billDueToday.isDueToday(now), isTrue);
      expect(billDueToday.isPastDueAt(now), isFalse);

      expect(billDueYesterday.isDueToday(now), isFalse);
      expect(billDueYesterday.isPastDueAt(now), isTrue);

      expect(billDueTomorrow.isDueToday(now), isFalse);
      expect(billDueTomorrow.isPastDueAt(now), isFalse);

      // Paused and cancelled bills are never past due
      final pausedBill = billDueYesterday.copyWith(paymentStatus: BillPaymentStatus.paused.value);
      final cancelledBill = billDueYesterday.copyWith(paymentStatus: BillPaymentStatus.cancelled.value);
      expect(pausedBill.isPaused, isTrue);
      expect(pausedBill.isPastDueAt(now), isFalse);
      expect(cancelledBill.isCancelled, isTrue);
      expect(cancelledBill.isPastDueAt(now), isFalse);

      // daysUntilDue calendar-day math
      expect(billDueYesterday.daysUntilDue(now), equals(-1));
      expect(billDueToday.daysUntilDue(now), equals(0));
      expect(billDueTomorrow.daysUntilDue(now), equals(1));
    });

    test('BillRecurrenceCycle.advanceDate handles weekly, month-end clamping, leap years, quarterly, semi-annual, annual, and preserves UTC/local', () {
      // Weekly
      final monUtc = DateTime.utc(2026, 3, 2, 9, 30);
      final nextWeek = BillRecurrenceCycle.weekly.advanceDate(monUtc);
      expect(nextWeek, equals(DateTime.utc(2026, 3, 9, 9, 30)));
      expect(nextWeek.isUtc, isTrue);

      // Monthly: Jan 31 -> Feb 28 (non-leap year 2026)
      final jan31NonLeap = DateTime.utc(2026, 1, 31, 8, 0);
      expect(
        BillRecurrenceCycle.monthly.advanceDate(jan31NonLeap),
        equals(DateTime.utc(2026, 2, 28, 8, 0)),
      );

      // Monthly: Jan 31 -> Feb 29 (leap year 2028)
      final jan31Leap = DateTime(2028, 1, 31, 8, 0);
      final feb29 = BillRecurrenceCycle.monthly.advanceDate(jan31Leap);
      expect(feb29, equals(DateTime(2028, 2, 29, 8, 0)));
      expect(feb29.isUtc, isFalse);

      // Quarterly: Nov 30 -> Feb 28 next year
      expect(
        BillRecurrenceCycle.quarterly.advanceDate(DateTime.utc(2026, 11, 30)),
        equals(DateTime.utc(2027, 2, 28)),
      );

      // Semi-annual: Aug 31 -> Feb 28 next year
      expect(
        BillRecurrenceCycle.semiAnnual.advanceDate(DateTime.utc(2026, 8, 31)),
        equals(DateTime.utc(2027, 2, 28)),
      );

      // Annual: Feb 29 (leap) -> Feb 28 next year
      expect(
        BillRecurrenceCycle.annual.advanceDate(DateTime.utc(2028, 2, 29)),
        equals(DateTime.utc(2029, 2, 28)),
      );
    });

    test('Drift v9 to v10 migration preserves existing bills and enables recurrenceCycle and autoLogPayment', () async {
      final rawDb = sqlite3.openInMemory();
      rawDb.execute('''
        CREATE TABLE workspaces (
          id TEXT NOT NULL PRIMARY KEY,
          name TEXT NOT NULL,
          workspace_type TEXT NOT NULL DEFAULT 'personal',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          archived_at INTEGER,
          deleted_at INTEGER
        );
        CREATE TABLE categories (
          id TEXT NOT NULL PRIMARY KEY,
          workspace_id TEXT NOT NULL REFERENCES workspaces (id) ON DELETE CASCADE,
          name TEXT NOT NULL,
          icon_key TEXT,
          color_hex TEXT,
          is_system INTEGER NOT NULL DEFAULT 1,
          parent_category_id TEXT REFERENCES categories (id) ON DELETE CASCADE,
          created_at INTEGER NOT NULL,
          archived_at INTEGER
        );
        CREATE TABLE records (
          id TEXT NOT NULL PRIMARY KEY,
          workspace_id TEXT NOT NULL REFERENCES workspaces (id) ON DELETE CASCADE,
          category_id TEXT REFERENCES categories (id) ON DELETE SET NULL,
          record_type TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT,
          status TEXT NOT NULL DEFAULT 'active',
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          archived_at INTEGER,
          deleted_at INTEGER
        );
        CREATE TABLE tasks (
          record_id TEXT NOT NULL PRIMARY KEY REFERENCES records (id) ON DELETE CASCADE,
          due_date INTEGER,
          priority TEXT NOT NULL DEFAULT 'medium',
          status TEXT NOT NULL DEFAULT 'pending',
          completed_at INTEGER,
          recurrence_rule TEXT,
          asset_record_id TEXT REFERENCES records (id) ON DELETE SET NULL
        );
        CREATE TABLE bills (
          record_id TEXT NOT NULL PRIMARY KEY REFERENCES records (id) ON DELETE CASCADE,
          utility_type TEXT NOT NULL DEFAULT 'utility',
          provider_name TEXT,
          account_number TEXT,
          billing_period_start INTEGER,
          billing_period_end INTEGER,
          due_date INTEGER,
          amount_due_minor INTEGER NOT NULL,
          currency_code TEXT NOT NULL DEFAULT 'PHP',
          payment_status TEXT NOT NULL DEFAULT 'unpaid',
          paid_at INTEGER,
          linked_asset_record_id TEXT REFERENCES records (id) ON DELETE SET NULL,
          linked_expense_record_id TEXT REFERENCES records (id) ON DELETE SET NULL
        );
        PRAGMA user_version = 9;
      ''');

      final epochSec = DateTime.utc(2026, 11, 1).millisecondsSinceEpoch ~/ 1000;
      rawDb.execute('''
        INSERT INTO workspaces (id, name, created_at, updated_at)
        VALUES ('ws-v9', 'Legacy v9 Workspace', $epochSec, $epochSec);

        INSERT INTO records (id, workspace_id, record_type, title, created_at, updated_at)
        VALUES ('bill-v9', 'ws-v9', 'bill', 'Legacy Internet Bill', $epochSec, $epochSec);

        INSERT INTO bills (record_id, utility_type, amount_due_minor, due_date)
        VALUES ('bill-v9', 'internet', 199900, $epochSec);
      ''');

      final migratedDb = AppDatabase.forTesting(NativeDatabase.opened(rawDb));
      addTearDown(migratedDb.close);
      final migratedRepo = BillRepositoryImpl(migratedDb);

      final legacy = await migratedRepo.getBillById('bill-v9');
      expect(legacy, isNotNull);
      expect(legacy!.record.title, equals('Legacy Internet Bill'));
      expect(legacy.bill.recurrenceCycle, isNull);
      expect(legacy.bill.autoLogPayment, isFalse);

      // Update legacy bill to recurring with autoLogPayment
      final updated = await migratedRepo.updateBillRecord(
        record: legacy.record,
        bill: legacy.bill.copyWith(
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );
      expect(updated.bill.recurrenceCycle, equals('monthly'));
      expect(updated.bill.autoLogPayment, isTrue);
    });

    test('processDueSubscriptions auto-logs multiple due cycles idempotently and skips paused, cancelled, manual, and one-time bills', () async {
      final created = DateTime.utc(2026, 1, 1);

      // 1. Auto-log monthly subscription due Jan 1 -> running on Mar 5 should log Jan 1, Feb 1, Mar 1 (3 cycles)
      await billRepo.createBillRecord(
        record: Record(
          id: 'sub-spotify',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Spotify Family',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'sub-spotify',
          utilityType: UtilityType.subscription.value,
          dueDate: DateTime.utc(2026, 1, 1),
          amountDueMinor: 23900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );

      // 2. Paused auto-log subscription (must be skipped)
      await billRepo.createBillRecord(
        record: Record(
          id: 'sub-paused',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Paused Gym',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'sub-paused',
          utilityType: UtilityType.subscription.value,
          dueDate: DateTime.utc(2026, 1, 1),
          amountDueMinor: 150000,
          paymentStatus: BillPaymentStatus.paused.value,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );

      // 3. Cancelled subscription (must be skipped)
      await billRepo.createBillRecord(
        record: Record(
          id: 'sub-cancelled',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Old Streaming',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'sub-cancelled',
          utilityType: UtilityType.subscription.value,
          dueDate: DateTime.utc(2026, 1, 1),
          amountDueMinor: 50000,
          paymentStatus: BillPaymentStatus.cancelled.value,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      // 4. Manual recurring bill (autoLogPayment: false -> must be skipped)
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-manual-rec',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Manual Rent',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-manual-rec',
          utilityType: UtilityType.rent.value,
          dueDate: DateTime.utc(2026, 1, 1),
          amountDueMinor: 2500000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      // 5. One-time bill (even if passed autoLogPayment: true -> coerced to false & skipped)
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-onetime',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'One-Time Permit',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-onetime',
          utilityType: UtilityType.other.value,
          dueDate: DateTime.utc(2026, 1, 1),
          amountDueMinor: 50000,
          autoLogPayment: true,
        ),
      );

      final referenceNow = DateTime.utc(2026, 3, 5, 10, 0);
      final loggedFirstRun = await billRepo.processDueSubscriptions(
        AppConstants.defaultWorkspaceId,
        now: referenceNow,
      );
      expect(loggedFirstRun, equals(3));

      // Verify Spotify advanced to Apr 1 and logged 3 subscription expenses
      final spotifyAfter = await billRepo.getBillById('sub-spotify');
      expect(spotifyAfter!.bill.dueDate, equals(DateTime.utc(2026, 4, 1)));
      expect(spotifyAfter.bill.paymentStatus, equals('unpaid'));
      expect(spotifyAfter.bill.paidAt, equals(DateTime.utc(2026, 3, 1)));

      final history = await billRepo.watchPaymentHistoryForBill('sub-spotify').first;
      expect(history.length, equals(3));
      expect(history.every((e) => e.expense.expenseCategory == 'subscription'), isTrue);
      expect(
        history.map((e) => e.expense.transactionDate).toList(),
        equals([
          DateTime.utc(2026, 3, 1),
          DateTime.utc(2026, 2, 1),
          DateTime.utc(2026, 1, 1),
        ]),
      );

      // Running again on the same date is 100% idempotent
      final loggedSecondRun = await billRepo.processDueSubscriptions(
        AppConstants.defaultWorkspaceId,
        now: referenceNow,
      );
      expect(loggedSecondRun, equals(0));
      expect((await billRepo.watchPaymentHistoryForBill('sub-spotify').first).length, equals(3));

      // Verify skipped bills untouched
      expect((await billRepo.watchPaymentHistoryForBill('sub-paused').first), isEmpty);
      expect((await billRepo.watchPaymentHistoryForBill('sub-cancelled').first), isEmpty);
      expect((await billRepo.watchPaymentHistoryForBill('bill-manual-rec').first), isEmpty);
      expect((await billRepo.watchPaymentHistoryForBill('bill-onetime').first), isEmpty);
    });

    test('Manual markBillAsPaid records Paid late description, advances recurring dueDate, and appears in watchPaymentHistoryForBill', () async {
      final created = DateTime.utc(2026, 5, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-manual-late',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'PLDT Fiber',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-manual-late',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2026, 5, 10),
          billingPeriodStart: DateTime.utc(2026, 4, 10),
          billingPeriodEnd: DateTime.utc(2026, 5, 10),
          amountDueMinor: 169900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      // Pay 5 days late on May 15
      final paidLateDate = DateTime.utc(2026, 5, 15, 14, 0);
      final updated = await billRepo.markBillAsPaid(
        billRecordId: 'bill-manual-late',
        paidAt: paidLateDate,
        paymentMethod: 'e_wallet',
      );

      expect(updated.bill.paymentStatus, equals('unpaid'));
      expect(updated.bill.dueDate, equals(DateTime.utc(2026, 6, 10)));
      expect(updated.bill.billingPeriodStart, equals(DateTime.utc(2026, 5, 10)));
      expect(updated.bill.billingPeriodEnd, equals(DateTime.utc(2026, 6, 10)));
      expect(updated.bill.paidAt, equals(paidLateDate));

      final history = await billRepo.watchPaymentHistoryForBill('bill-manual-late').first;
      expect(history.length, equals(1));
      expect(history.single.expense.transactionDate, equals(paidLateDate));
      expect(history.single.expense.expenseCategory, equals('utility'));
      expect(history.single.record.description, contains('Paid late (due 2026-05-10)'));
    });

    test('pauseSubscription, cancelSubscription, and resumeSubscription update obligations and never back-charge missed months', () async {
      final created = DateTime.utc(2025, 1, 1);
      final oldPastDue = DateTime.utc(2025, 6, 1);

      await billRepo.createBillRecord(
        record: Record(
          id: 'sub-cloud',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Cloud Storage 2TB',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'sub-cloud',
          utilityType: UtilityType.subscription.value,
          dueDate: oldPastDue,
          amountDueMinor: 49900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );

      // Active initially -> shows in upcoming & unpaid total
      expect((await billRepo.watchUpcomingBillsByWorkspace(AppConstants.defaultWorkspaceId).first).length, equals(1));
      expect(await billRepo.watchTotalUnpaidBillsAmount(AppConstants.defaultWorkspaceId).first, equals(49900));

      // Pause -> removed from upcoming & unpaid total, preserves autoLogPayment, rejects markBillAsPaid
      final paused = await billRepo.pauseSubscription('sub-cloud');
      expect(paused.bill.isPaused, isTrue);
      expect(paused.bill.autoLogPayment, isTrue);
      expect(await billRepo.watchUpcomingBillsByWorkspace(AppConstants.defaultWorkspaceId).first, isEmpty);
      expect(await billRepo.watchTotalUnpaidBillsAmount(AppConstants.defaultWorkspaceId).first, equals(0));
      await expectLater(
        billRepo.markBillAsPaid(billRecordId: 'sub-cloud', paidAt: DateTime.now().toUtc()),
        throwsA(isA<StateError>()),
      );

      // Cancel -> sets cancelled & disables autoLogPayment
      final cancelled = await billRepo.cancelSubscription('sub-cloud');
      expect(cancelled.bill.isCancelled, isTrue);
      expect(cancelled.bill.autoLogPayment, isFalse);

      // Resume without explicit nextDueDate -> stored dueDate is in the past, so advances forward from today (never back-charged!)
      final todayUtc = DateTime.now().toUtc();
      final resumed = await billRepo.resumeSubscription(
        billRecordId: 'sub-cloud',
        autoLogPayment: true,
      );
      expect(resumed.bill.paymentStatus, equals('unpaid'));
      expect(resumed.bill.autoLogPayment, isTrue);
      expect(resumed.bill.dueDate, isNotNull);
      expect(resumed.bill.dueDate!.isAfter(DateTime.utc(todayUtc.year, todayUtc.month, todayUtc.day)), isTrue);

      // Running processDueSubscriptions today logs 0 missed months!
      final autoLogged = await billRepo.processDueSubscriptions(
        AppConstants.defaultWorkspaceId,
        now: todayUtc,
      );
      expect(autoLogged, equals(0));
    });

    test('Local DateTime dueDate round-trips as UTC calendar midnight without timezone shift and is due today (not late)', () async {
      final now = DateTime.now().toUtc();
      final localDue = DateTime(2026, 5, 10);

      final created = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-local-date',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Local Date Water Bill',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-local-date',
          utilityType: UtilityType.water.value,
          dueDate: localDue,
          amountDueMinor: 50000,
        ),
      );

      expect(created.bill.dueDate, equals(DateTime.utc(2026, 5, 10)));
      final sameDayMorning = DateTime(2026, 5, 10, 9, 0);
      expect(created.bill.isDueToday(sameDayMorning), isTrue);
      expect(created.bill.isPastDueAt(sameDayMorning), isFalse);
      expect(created.bill.daysUntilDue(sameDayMorning), equals(0));

      // Paying on May 10 morning is NOT late
      await billRepo.markBillAsPaid(
        billRecordId: 'bill-local-date',
        paidAt: sameDayMorning,
      );
      final history = await billRepo.watchPaymentHistoryForBill('bill-local-date').first;
      expect(history.single.record.description, isNot(contains('Paid late')));
    });

    test('Paused/cancelled one-time bills reject markBillAsPaid, null-dueDate coerces autoLogPayment to false, and resume clears stale billing periods', () async {
      final now = DateTime.utc(2026, 1, 1);

      // One-time bill cancelled -> markBillAsPaid must throw StateError
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-onetime-cancel',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Cancelled Permit',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(
          recordId: 'bill-onetime-cancel',
          amountDueMinor: 10000,
        ),
      );
      await billRepo.cancelSubscription('bill-onetime-cancel');
      await expectLater(
        billRepo.markBillAsPaid(billRecordId: 'bill-onetime-cancel', paidAt: now),
        throwsA(isA<StateError>()),
      );

      // Recurring bill with null dueDate coerces autoLogPayment to false
      final noDueBill = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-no-due',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'No Due Date Sub',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(
          recordId: 'bill-no-due',
          amountDueMinor: 19900,
          recurrenceCycle: 'monthly',
          autoLogPayment: true,
        ),
      );
      expect(noDueBill.bill.autoLogPayment, isFalse);

      // Resuming a paused bill with stale 2025 billingPeriod clears stale period dates when dueDate shifts
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-stale-period',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Stale Period Sub',
          createdAt: DateTime.utc(2025, 1, 1),
          updatedAt: DateTime.utc(2025, 1, 1),
        ),
        bill: BillItem(
          recordId: 'bill-stale-period',
          amountDueMinor: 29900,
          dueDate: DateTime.utc(2025, 2, 1),
          billingPeriodStart: DateTime.utc(2025, 1, 1),
          billingPeriodEnd: DateTime.utc(2025, 2, 1),
          recurrenceCycle: 'monthly',
          autoLogPayment: true,
        ),
      );
      await billRepo.pauseSubscription('bill-stale-period');
      final resumed = await billRepo.resumeSubscription(billRecordId: 'bill-stale-period');
      expect(resumed.bill.billingPeriodStart, isNull);
      expect(resumed.bill.billingPeriodEnd, isNull);
    });

    test('Backfilling older manual payments on a monthly bill logs expenses without advancing dueDate and pins paidAt/linkedExpenseRecordId to latest payment', () async {
      final created = DateTime.utc(2026, 10, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-backfill-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Condo Association Dues',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-backfill-1',
          utilityType: UtilityType.rent.value,
          dueDate: DateTime.utc(2026, 12, 10),
          billingPeriodStart: DateTime.utc(2026, 11, 10),
          billingPeriodEnd: DateTime.utc(2026, 12, 10),
          amountDueMinor: 350000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      // Backfill Oct 15 (advanceDate(Oct 15) = Nov 15 <= Dec 10 -> prior-cycle backfill)
      final octPaidAt = DateTime.utc(2026, 10, 15, 10, 0);
      final afterOct = await billRepo.markBillAsPaid(
        billRecordId: 'bill-backfill-1',
        paidAt: octPaidAt,
        paymentMethod: 'bank_transfer',
      );
      expect(afterOct.bill.paymentStatus, equals('unpaid'));
      expect(afterOct.bill.dueDate, equals(DateTime.utc(2026, 12, 10)));
      expect(afterOct.bill.billingPeriodStart, equals(DateTime.utc(2026, 11, 10)));
      expect(afterOct.bill.billingPeriodEnd, equals(DateTime.utc(2026, 12, 10)));
      expect(afterOct.bill.paidAt, equals(octPaidAt));
      expect(afterOct.bill.linkedExpenseRecordId, isNotNull);

      // Backfill Nov 10 (advanceDate(Nov 10) = Dec 10 <= Dec 10 -> prior-cycle backfill)
      final novPaidAt = DateTime.utc(2026, 11, 10, 11, 0);
      final afterNov = await billRepo.markBillAsPaid(
        billRecordId: 'bill-backfill-1',
        paidAt: novPaidAt,
        paymentMethod: 'bank_transfer',
      );
      expect(afterNov.bill.paymentStatus, equals('unpaid'));
      expect(afterNov.bill.dueDate, equals(DateTime.utc(2026, 12, 10)));
      expect(afterNov.bill.billingPeriodStart, equals(DateTime.utc(2026, 11, 10)));
      expect(afterNov.bill.billingPeriodEnd, equals(DateTime.utc(2026, 12, 10)));
      expect(afterNov.bill.paidAt, equals(novPaidAt));
      expect(afterNov.bill.linkedExpenseRecordId, isNot(equals(afterOct.bill.linkedExpenseRecordId)));

      // Both payments appear in payment history and workspace expense ledger
      final history = await billRepo.watchPaymentHistoryForBill('bill-backfill-1').first;
      expect(history.length, equals(2));
      expect(history.first.expense.transactionDate, equals(novPaidAt));
      expect(history.first.record.id, equals(afterNov.bill.linkedExpenseRecordId));
      expect(history.last.expense.transactionDate, equals(octPaidAt));

      final allExpenses = await expenseRepo.watchExpensesByWorkspace(
        AppConstants.defaultWorkspaceId,
      ).first;
      expect(allExpenses.length, equals(2));
    });

    test('Logging an older payment after a newer payment preserves latest paidAt and linkedExpenseRecordId', () async {
      final created = DateTime.utc(2026, 10, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-out-of-order',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Fiber Broadband',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-out-of-order',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2026, 12, 10),
          amountDueMinor: 189900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      // Log newer payment first (Nov 10)
      final novPaidAt = DateTime.utc(2026, 11, 10, 9, 0);
      final afterNov = await billRepo.markBillAsPaid(
        billRecordId: 'bill-out-of-order',
        paidAt: novPaidAt,
      );
      final novExpenseId = afterNov.bill.linkedExpenseRecordId;
      expect(novExpenseId, isNotNull);
      expect(afterNov.bill.paidAt, equals(novPaidAt));
      expect(afterNov.bill.dueDate, equals(DateTime.utc(2026, 12, 10)));

      // Log older backfilled payment second (Oct 15)
      final octPaidAt = DateTime.utc(2026, 10, 15, 9, 0);
      final afterOct = await billRepo.markBillAsPaid(
        billRecordId: 'bill-out-of-order',
        paidAt: octPaidAt,
      );

      // paidAt and linkedExpenseRecordId stay pinned to Nov 10, and dueDate does not shift
      expect(afterOct.bill.paidAt, equals(novPaidAt));
      expect(afterOct.bill.linkedExpenseRecordId, equals(novExpenseId));
      expect(afterOct.bill.dueDate, equals(DateTime.utc(2026, 12, 10)));

      final history = await billRepo.watchPaymentHistoryForBill('bill-out-of-order').first;
      expect(history.length, equals(2));
      expect(history[0].expense.transactionDate, equals(novPaidAt));
      expect(history[0].record.id, equals(novExpenseId));
      expect(history[1].expense.transactionDate, equals(octPaidAt));
    });

    test('Paying a multi-month overdue monthly bill anchors dueDate and billing periods to next cycle after paidAt', () async {
      final created = DateTime.utc(2026, 4, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-overdue-multi',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Electric Utility',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-overdue-multi',
          utilityType: UtilityType.electricity.value,
          dueDate: DateTime.utc(2026, 5, 10),
          billingPeriodStart: DateTime.utc(2026, 4, 10),
          billingPeriodEnd: DateTime.utc(2026, 5, 10),
          amountDueMinor: 420000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      final augPaidAt = DateTime.utc(2026, 8, 15, 12, 0);
      final updated = await billRepo.markBillAsPaid(
        billRecordId: 'bill-overdue-multi',
        paidAt: augPaidAt,
      );

      expect(updated.bill.paymentStatus, equals('unpaid'));
      expect(updated.bill.dueDate, equals(DateTime.utc(2026, 9, 10)));
      expect(updated.bill.billingPeriodStart, equals(DateTime.utc(2026, 8, 10)));
      expect(updated.bill.billingPeriodEnd, equals(DateTime.utc(2026, 9, 10)));
      expect(updated.bill.paidAt, equals(augPaidAt));

      final history = await billRepo.watchPaymentHistoryForBill('bill-overdue-multi').first;
      expect(history.length, equals(1));
      expect(history.single.expense.transactionDate, equals(augPaidAt));
    });

    test('Early current-cycle payment advances recurring dueDate once', () async {
      final created = DateTime.utc(2026, 4, 15);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-early-cycle',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Water Utility',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-early-cycle',
          utilityType: UtilityType.water.value,
          dueDate: DateTime.utc(2026, 5, 10),
          billingPeriodStart: DateTime.utc(2026, 4, 10),
          billingPeriodEnd: DateTime.utc(2026, 5, 10),
          amountDueMinor: 75000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      final earlyPaidAt = DateTime.utc(2026, 5, 2, 8, 30);
      final updated = await billRepo.markBillAsPaid(
        billRecordId: 'bill-early-cycle',
        paidAt: earlyPaidAt,
      );

      expect(updated.bill.paymentStatus, equals('unpaid'));
      expect(updated.bill.dueDate, equals(DateTime.utc(2026, 6, 10)));
      expect(updated.bill.billingPeriodStart, equals(DateTime.utc(2026, 5, 10)));
      expect(updated.bill.billingPeriodEnd, equals(DateTime.utc(2026, 6, 10)));
      expect(updated.bill.paidAt, equals(earlyPaidAt));

      final history = await billRepo.watchPaymentHistoryForBill('bill-early-cycle').first;
      expect(history.length, equals(1));
      expect(history.single.expense.transactionDate, equals(earlyPaidAt));
      expect(history.single.record.description, isNot(contains('Paid late')));
    });

    test('Same-day repeat payment after on-time or late payment logs expense without double-advancing dueDate', () async {
      final created = DateTime.utc(2026, 11, 1);

      // Case 1: On-time payment on Dec 10 (due Dec 10 -> Jan 10), then repeat payment on Dec 10
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-repeat-ontime',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'On-Time Repeat Bill',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-repeat-ontime',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2026, 12, 10),
          amountDueMinor: 150000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      final firstOnTime = await billRepo.markBillAsPaid(
        billRecordId: 'bill-repeat-ontime',
        paidAt: DateTime.utc(2026, 12, 10),
      );
      expect(firstOnTime.bill.dueDate, equals(DateTime.utc(2027, 1, 10)));

      final secondOnTime = await billRepo.markBillAsPaid(
        billRecordId: 'bill-repeat-ontime',
        paidAt: DateTime.utc(2026, 12, 10),
      );
      expect(secondOnTime.bill.dueDate, equals(DateTime.utc(2027, 1, 10)));
      expect(
        (await billRepo.watchPaymentHistoryForBill('bill-repeat-ontime').first).length,
        equals(2),
      );

      // Case 2: Late payment on Dec 10 (due Dec 5 -> Jan 5), then repeat payment on Dec 10
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-repeat-late',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Late Repeat Bill',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-repeat-late',
          utilityType: UtilityType.electricity.value,
          dueDate: DateTime.utc(2026, 12, 5),
          amountDueMinor: 300000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      final firstLate = await billRepo.markBillAsPaid(
        billRecordId: 'bill-repeat-late',
        paidAt: DateTime.utc(2026, 12, 10),
      );
      expect(firstLate.bill.dueDate, equals(DateTime.utc(2027, 1, 5)));

      final secondLate = await billRepo.markBillAsPaid(
        billRecordId: 'bill-repeat-late',
        paidAt: DateTime.utc(2026, 12, 10),
      );
      expect(secondLate.bill.dueDate, equals(DateTime.utc(2027, 1, 5)));
      expect(
        (await billRepo.watchPaymentHistoryForBill('bill-repeat-late').first).length,
        equals(2),
      );
    });

    test('BillRecurrenceCycle.previousDate handles weekly, monthly with clamping, quarterly, semi-annual, annual, and preserves UTC/local', () {
      // Weekly
      final monUtc = DateTime.utc(2026, 3, 9, 9, 30);
      final prevWeek = BillRecurrenceCycle.weekly.previousDate(monUtc);
      expect(prevWeek, equals(DateTime.utc(2026, 3, 2, 9, 30)));
      expect(prevWeek.isUtc, isTrue);

      // Monthly: Mar 31 -> Feb 28 (non-leap 2026) and Mar 31 -> Feb 29 (leap 2028)
      expect(
        BillRecurrenceCycle.monthly.previousDate(DateTime.utc(2026, 3, 31, 8, 0)),
        equals(DateTime.utc(2026, 2, 28, 8, 0)),
      );
      final localLeap = BillRecurrenceCycle.monthly.previousDate(DateTime(2028, 3, 31, 8, 0));
      expect(localLeap, equals(DateTime(2028, 2, 29, 8, 0)));
      expect(localLeap.isUtc, isFalse);

      // Monthly across year boundary: Jan 15 -> Dec 15 prior year
      expect(
        BillRecurrenceCycle.monthly.previousDate(DateTime.utc(2026, 1, 15)),
        equals(DateTime.utc(2025, 12, 15)),
      );

      // Quarterly: May 31 -> Feb 28
      expect(
        BillRecurrenceCycle.quarterly.previousDate(DateTime.utc(2026, 5, 31)),
        equals(DateTime.utc(2026, 2, 28)),
      );

      // Semi-annual: Aug 31 -> Feb 28
      expect(
        BillRecurrenceCycle.semiAnnual.previousDate(DateTime.utc(2026, 8, 31)),
        equals(DateTime.utc(2026, 2, 28)),
      );

      // Annual: Feb 29 (leap) -> Feb 28 prior year
      expect(
        BillRecurrenceCycle.annual.previousDate(DateTime.utc(2028, 2, 29)),
        equals(DateTime.utc(2027, 2, 28)),
      );
    });

    test('Manual payment on Dec 16 after Dec 15 payment (dueDate = Jan 15) saves to history without double-advancing dueDate', () async {
      final created = DateTime.utc(2026, 11, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-already-paid-cycle',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Fiber Plan',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-already-paid-cycle',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2026, 12, 15),
          billingPeriodStart: DateTime.utc(2026, 11, 15),
          billingPeriodEnd: DateTime.utc(2026, 12, 15),
          amountDueMinor: 169900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );

      final first = await billRepo.markBillAsPaid(
        billRecordId: 'bill-already-paid-cycle',
        paidAt: DateTime.utc(2026, 12, 15),
      );
      expect(first.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));

      final second = await billRepo.markBillAsPaid(
        billRecordId: 'bill-already-paid-cycle',
        paidAt: DateTime.utc(2026, 12, 16),
      );
      expect(second.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));
      expect(second.bill.billingPeriodStart, equals(DateTime.utc(2026, 12, 15)));
      expect(second.bill.billingPeriodEnd, equals(DateTime.utc(2027, 1, 15)));
      expect(second.bill.paidAt, equals(DateTime.utc(2026, 12, 16)));

      final history = await billRepo.watchPaymentHistoryForBill('bill-already-paid-cycle').first;
      expect(history, hasLength(2));
    });

    test('processDueSubscriptions skips auto-logging a cycle if an active payment already exists in that cycle window', () async {
      final created = DateTime.utc(2026, 11, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'sub-window-skip',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Cloud Plan',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'sub-window-skip',
          utilityType: UtilityType.subscription.value,
          dueDate: DateTime.utc(2026, 12, 15),
          amountDueMinor: 49900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );

      // Manually insert an active payment on Dec 10 (within (Nov 15, Dec 15]) without advancing dueDate
      await db.into(db.records).insert(
            RecordsCompanion(
              id: const Value('exp-dec-10-manual'),
              workspaceId: const Value(AppConstants.defaultWorkspaceId),
              recordType: const Value('expense'),
              title: const Value('Paid: Cloud Plan'),
              status: const Value('active'),
              createdAt: Value(DateTime.utc(2026, 12, 10)),
              updatedAt: Value(DateTime.utc(2026, 12, 10)),
            ),
          );
      await db.into(db.expenses).insert(
            ExpensesCompanion(
              recordId: const Value('exp-dec-10-manual'),
              amountMinor: const Value(49900),
              currencyCode: const Value('PHP'),
              transactionDate: Value(DateTime.utc(2026, 12, 10)),
              paymentMethod: const Value('bank_transfer'),
              expenseCategory: const Value('subscription'),
              linkedBillRecordId: const Value('sub-window-skip'),
            ),
          );

      final newlyLogged = await billRepo.processDueSubscriptions(
        AppConstants.defaultWorkspaceId,
        now: DateTime.utc(2026, 12, 16),
      );
      expect(newlyLogged, equals(0));

      final refreshed = await billRepo.getBillById('sub-window-skip');
      expect(refreshed!.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));
      final history = await billRepo.watchPaymentHistoryForBill('sub-window-skip').first;
      expect(history, hasLength(1));
      expect(history.single.record.id, equals('exp-dec-10-manual'));
    });

    test('deleteBillPaymentLog restores latest payment, rolls back cycle when appropriate, preserves cycle for older logs, and resets one-time bill', () async {
      final created = DateTime.utc(2026, 11, 1);

      // 1. Recurring bill with accidental duplicate that had advanced dueDate to 2027-02-15
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-del-dup',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Monthly Internet',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-del-dup',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2027, 2, 15),
          billingPeriodStart: DateTime.utc(2027, 1, 15),
          billingPeriodEnd: DateTime.utc(2027, 2, 15),
          amountDueMinor: 169900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          paidAt: DateTime.utc(2026, 12, 16),
        ),
      );

      for (final entry in [
        ('exp-dec-10', DateTime.utc(2026, 12, 10)),
        ('exp-dec-15', DateTime.utc(2026, 12, 15)),
        ('exp-dec-16', DateTime.utc(2026, 12, 16)),
      ]) {
        await db.into(db.records).insert(
              RecordsCompanion(
                id: Value(entry.$1),
                workspaceId: const Value(AppConstants.defaultWorkspaceId),
                recordType: const Value('expense'),
                title: const Value('Paid: Monthly Internet'),
                status: const Value('active'),
                createdAt: Value(entry.$2),
                updatedAt: Value(entry.$2),
              ),
            );
        await db.into(db.expenses).insert(
              ExpensesCompanion(
                recordId: Value(entry.$1),
                amountMinor: const Value(169900),
                currencyCode: const Value('PHP'),
                transactionDate: Value(entry.$2),
                paymentMethod: const Value('bank_transfer'),
                expenseCategory: const Value('utility'),
                linkedBillRecordId: const Value('bill-del-dup'),
              ),
            );
      }
      await (db.update(db.bills)..where((b) => b.recordId.equals('bill-del-dup'))).write(
        const BillsCompanion(linkedExpenseRecordId: Value('exp-dec-16')),
      );

      // Deleting accidental duplicate 2026-12-16 restores paidAt to 2026-12-15 and rolls dueDate back to 2027-01-15
      final afterDupDelete = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-del-dup',
        expenseRecordId: 'exp-dec-16',
      );
      expect(afterDupDelete, isNotNull);
      expect(afterDupDelete!.bill.paidAt, equals(DateTime.utc(2026, 12, 15)));
      expect(afterDupDelete.bill.linkedExpenseRecordId, equals('exp-dec-15'));
      expect(afterDupDelete.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));
      expect(afterDupDelete.bill.billingPeriodStart, equals(DateTime.utc(2026, 12, 15)));
      expect(afterDupDelete.bill.billingPeriodEnd, equals(DateTime.utc(2027, 1, 15)));

      // Deleting older historical payment 2026-12-10 preserves paidAt (2026-12-15) and dueDate (2027-01-15)
      final afterOldDelete = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-del-dup',
        expenseRecordId: 'exp-dec-10',
      );
      expect(afterOldDelete!.bill.paidAt, equals(DateTime.utc(2026, 12, 15)));
      expect(afterOldDelete.bill.linkedExpenseRecordId, equals('exp-dec-15'));
      expect(afterOldDelete.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));
      expect((await billRepo.watchPaymentHistoryForBill('bill-del-dup').first), hasLength(1));

      // 2. Deleting sole payment on a one-time bill resets paymentStatus to unpaid and clears paidAt/linkedExpenseRecordId
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-onetime-del',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'One-time Permit',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-onetime-del',
          utilityType: UtilityType.other.value,
          dueDate: DateTime.utc(2026, 12, 15),
          amountDueMinor: 50000,
        ),
      );
      final paidOneTime = await billRepo.markBillAsPaid(
        billRecordId: 'bill-onetime-del',
        paidAt: DateTime.utc(2026, 12, 15),
      );
      expect(paidOneTime.bill.paymentStatus, equals('paid'));

      final afterOneTimeDelete = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-onetime-del',
        expenseRecordId: paidOneTime.bill.linkedExpenseRecordId!,
      );
      expect(afterOneTimeDelete!.bill.paymentStatus, equals('unpaid'));
      expect(afterOneTimeDelete.bill.paidAt, isNull);
      expect(afterOneTimeDelete.bill.linkedExpenseRecordId, isNull);
      expect((await billRepo.watchPaymentHistoryForBill('bill-onetime-del').first), isEmpty);

      // 3. Deleting sole early payment (May 2 on May 10 bill -> Jun 10) rolls dueDate back to May 10
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-del-sole-early',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Early Water Bill',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-del-sole-early',
          utilityType: UtilityType.water.value,
          dueDate: DateTime.utc(2026, 5, 10),
          billingPeriodStart: DateTime.utc(2026, 4, 10),
          billingPeriodEnd: DateTime.utc(2026, 5, 10),
          amountDueMinor: 75000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
        ),
      );
      final paidEarly = await billRepo.markBillAsPaid(
        billRecordId: 'bill-del-sole-early',
        paidAt: DateTime.utc(2026, 5, 2),
      );
      expect(paidEarly.bill.dueDate, equals(DateTime.utc(2026, 6, 10)));

      final afterEarlyDelete = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-del-sole-early',
        expenseRecordId: paidEarly.bill.linkedExpenseRecordId!,
      );
      expect(afterEarlyDelete!.bill.dueDate, equals(DateTime.utc(2026, 5, 10)));
      expect(afterEarlyDelete.bill.billingPeriodStart, equals(DateTime.utc(2026, 4, 10)));
      expect(afterEarlyDelete.bill.billingPeriodEnd, equals(DateTime.utc(2026, 5, 10)));
      expect(afterEarlyDelete.bill.paidAt, isNull);

      // 4. Deleting duplicate logged after an early payment keeps advanced dueDate intact
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-del-early-dup',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Early Fiber Bill',
          createdAt: created,
          updatedAt: created,
        ),
        bill: BillItem(
          recordId: 'bill-del-early-dup',
          utilityType: UtilityType.internet.value,
          dueDate: DateTime.utc(2026, 12, 15),
          amountDueMinor: 169900,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
        ),
      );
      final firstEarly = await billRepo.markBillAsPaid(
        billRecordId: 'bill-del-early-dup',
        paidAt: DateTime.utc(2026, 12, 10),
      );
      expect(firstEarly.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));

      final dupAfterEarly = await billRepo.markBillAsPaid(
        billRecordId: 'bill-del-early-dup',
        paidAt: DateTime.utc(2026, 12, 12),
      );
      expect(dupAfterEarly.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));

      final afterEarlyDupDelete = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-del-early-dup',
        expenseRecordId: dupAfterEarly.bill.linkedExpenseRecordId!,
      );
      expect(afterEarlyDupDelete!.bill.dueDate, equals(DateTime.utc(2027, 1, 15)));
      expect(afterEarlyDupDelete.bill.paidAt, equals(DateTime.utc(2026, 12, 10)));
      expect(
        afterEarlyDupDelete.bill.linkedExpenseRecordId,
        equals(firstEarly.bill.linkedExpenseRecordId),
      );
    });

    test('watchTotalUnpaidBillsByCurrency groups unpaid and overdue PHP and USD bills and excludes paid, paused, cancelled, and deleted', () async {
      final now = DateTime.now().toUtc();

      Future<void> seedBill({
        required String id,
        required int amountMinor,
        required String currencyCode,
        required String status,
      }) {
        return billRepo.createBillRecord(
          record: Record(
            id: id,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: id,
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: id,
            amountDueMinor: amountMinor,
            currencyCode: currencyCode,
            paymentStatus: status,
          ),
        );
      }

      await seedBill(id: 'unpaid-php', amountMinor: 100000, currencyCode: 'PHP', status: 'unpaid');
      await seedBill(id: 'overdue-php-lower', amountMinor: 50000, currencyCode: 'php', status: 'overdue');
      await seedBill(id: 'unpaid-usd', amountMinor: 1500, currencyCode: 'USD', status: 'unpaid');
      await seedBill(id: 'overdue-usd', amountMinor: 2500, currencyCode: 'USD', status: 'overdue');
      await seedBill(id: 'paid-usd', amountMinor: 9999, currencyCode: 'USD', status: 'paid');
      await seedBill(id: 'paused-php', amountMinor: 88888, currencyCode: 'PHP', status: 'paused');
      await seedBill(id: 'cancelled-php', amountMinor: 77777, currencyCode: 'PHP', status: 'cancelled');
      await seedBill(id: 'deleted-usd', amountMinor: 6666, currencyCode: 'USD', status: 'unpaid');
      await billRepo.softDeleteBillRecord('deleted-usd');

      final totals = await billRepo
          .watchTotalUnpaidBillsByCurrency(AppConstants.defaultWorkspaceId)
          .first;
      expect(totals.keys.toList(), ['PHP', 'USD']);
      expect(totals, {'PHP': 150000, 'USD': 4000});
    });

    test('markBillAsPaid supports amount override, custom title/description, linked asset validation, and allowAdditionalPaymentWhenPaid', () async {
      final now = DateTime.utc(2026, 6, 1);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-house',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Family Home',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-house'),
      );

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-surneco',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Surneco Electricity',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-surneco',
          utilityType: UtilityType.electricity.value,
          providerName: 'Surneco',
          dueDate: DateTime.utc(2026, 6, 10),
          amountDueMinor: 250000,
          currencyCode: 'PHP',
        ),
      );

      // Non-positive amountMinor is rejected
      await expectLater(
        billRepo.markBillAsPaid(
          billRecordId: 'bill-surneco',
          paidAt: DateTime.utc(2026, 6, 10),
          amountMinor: 0,
        ),
        throwsArgumentError,
      );
      await expectLater(
        billRepo.markBillAsPaid(
          billRecordId: 'bill-surneco',
          paidAt: DateTime.utc(2026, 6, 10),
          amountMinor: -500,
        ),
        throwsArgumentError,
      );

      // Invalid linkedAssetRecordId is rejected
      await expectLater(
        billRepo.markBillAsPaid(
          billRecordId: 'bill-surneco',
          paidAt: DateTime.utc(2026, 6, 10),
          linkedAssetRecordId: 'missing-asset',
        ),
        throwsA(isA<StateError>()),
      );

      // Pay late with edited amount, custom title, custom description, and linked asset
      final paid = await billRepo.markBillAsPaid(
        billRecordId: 'bill-surneco',
        paidAt: DateTime.utc(2026, 6, 12),
        paymentMethod: 'e_wallet',
        amountMinor: 287550,
        expenseTitle: 'Surneco June Bill',
        expenseDescription: 'GCash ref #9912',
        linkedAssetRecordId: 'asset-house',
      );

      // Unpaid one-time bill updates amountDueMinor to actual paid amount
      expect(paid.bill.paymentStatus, equals('paid'));
      expect(paid.bill.amountDueMinor, equals(287550));
      final historyAfterFirst = await billRepo.watchPaymentHistoryForBill('bill-surneco').first;
      expect(historyAfterFirst, hasLength(1));
      expect(historyAfterFirst.single.record.title, equals('Surneco June Bill'));
      expect(
        historyAfterFirst.single.record.description,
        equals('GCash ref #9912 — Paid late (due 2026-06-10)'),
      );
      expect(historyAfterFirst.single.expense.amountMinor, equals(287550));
      expect(historyAfterFirst.single.expense.linkedAssetRecordId, equals('asset-house'));

      // Default idempotency on already-paid one-time bill skips inserting another expense
      await billRepo.markBillAsPaid(
        billRecordId: 'bill-surneco',
        paidAt: DateTime.utc(2026, 6, 15),
        amountMinor: 10000,
      );
      expect(
        await billRepo.watchPaymentHistoryForBill('bill-surneco').first,
        hasLength(1),
      );

      // allowAdditionalPaymentWhenPaid: true inserts an extra payment without falsely
      // marking it late against the old cycle or overwriting amountDueMinor
      final afterExtra = await billRepo.markBillAsPaid(
        billRecordId: 'bill-surneco',
        paidAt: DateTime.utc(2026, 6, 20),
        amountMinor: 50000,
        expenseTitle: 'Surneco Meter Fee',
        expenseDescription: 'Extra adjustment',
        allowAdditionalPaymentWhenPaid: true,
      );
      expect(afterExtra.bill.amountDueMinor, equals(287550));
      expect(afterExtra.bill.paidAt, equals(DateTime.utc(2026, 6, 20)));
      final historyAfterExtra = await billRepo.watchPaymentHistoryForBill('bill-surneco').first;
      expect(historyAfterExtra, hasLength(2));
      expect(historyAfterExtra.first.record.title, equals('Surneco Meter Fee'));
      expect(historyAfterExtra.first.record.description, equals('Extra adjustment'));
      expect(historyAfterExtra.first.record.description, isNot(contains('Paid late')));
    });

    test('markBillAsPaid with amountMinor on recurring bill logs override without changing recurring amountDueMinor', () async {
      final now = DateTime.utc(2026, 6, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-rec-var',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Monthly Water',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-rec-var',
          utilityType: UtilityType.water.value,
          dueDate: DateTime.utc(2026, 6, 15),
          amountDueMinor: 80000,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
        ),
      );

      final updated = await billRepo.markBillAsPaid(
        billRecordId: 'bill-rec-var',
        paidAt: DateTime.utc(2026, 6, 14),
        amountMinor: 92500,
      );
      expect(updated.bill.amountDueMinor, equals(80000));
      expect(updated.bill.dueDate, equals(DateTime.utc(2026, 7, 15)));
      final history = await billRepo.watchPaymentHistoryForBill('bill-rec-var').first;
      expect(history.single.expense.amountMinor, equals(92500));
    });

    test('startNewBillCycle reopens variable one-time bill, preserves history, and deleteBillPaymentLog handles multi-cycle rollbacks accurately', () async {
      final now = DateTime.utc(2026, 5, 1);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-var-cycle',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Surneco Electricity',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-var-cycle',
          utilityType: UtilityType.electricity.value,
          dueDate: DateTime.utc(2026, 5, 20),
          amountDueMinor: 310000,
        ),
      );

      // Validation errors
      await expectLater(
        billRepo.startNewBillCycle(billRecordId: 'bill-var-cycle', amountDueMinor: 0),
        throwsArgumentError,
      );
      await expectLater(
        billRepo.startNewBillCycle(billRecordId: 'does-not-exist', amountDueMinor: 10000),
        throwsArgumentError,
      );

      // Pay Cycle 1 (May)
      final paidCycle1 = await billRepo.markBillAsPaid(
        billRecordId: 'bill-var-cycle',
        paidAt: DateTime.utc(2026, 5, 18),
      );
      final cycle1ExpId = paidCycle1.bill.linkedExpenseRecordId!;
      expect(paidCycle1.bill.paymentStatus, equals('paid'));

      // Start Cycle 2 (June) with different amount and due date
      final cycle2 = await billRepo.startNewBillCycle(
        billRecordId: 'bill-var-cycle',
        amountDueMinor: 345000,
        dueDate: DateTime.utc(2026, 6, 22),
        billingPeriodStart: DateTime.utc(2026, 5, 20),
        billingPeriodEnd: DateTime.utc(2026, 6, 20),
      );
      expect(cycle2.bill.paymentStatus, equals('unpaid'));
      expect(cycle2.bill.amountDueMinor, equals(345000));
      expect(cycle2.bill.dueDate, equals(DateTime.utc(2026, 6, 22)));
      expect(cycle2.bill.billingPeriodStart, equals(DateTime.utc(2026, 5, 20)));
      expect(cycle2.bill.billingPeriodEnd, equals(DateTime.utc(2026, 6, 20)));
      expect(cycle2.bill.paidAt, equals(DateTime.utc(2026, 5, 18)));
      expect(cycle2.bill.linkedExpenseRecordId, equals(cycle1ExpId));

      // Pay Cycle 2 (June) — inserts a second expense even with allowAdditionalPaymentWhenPaid: false
      final paidCycle2 = await billRepo.markBillAsPaid(
        billRecordId: 'bill-var-cycle',
        paidAt: DateTime.utc(2026, 6, 21),
        amountMinor: 350000,
      );
      final cycle2ExpId = paidCycle2.bill.linkedExpenseRecordId!;
      expect(cycle2ExpId, isNot(equals(cycle1ExpId)));
      expect(paidCycle2.bill.paymentStatus, equals('paid'));
      expect(paidCycle2.bill.amountDueMinor, equals(350000));
      expect(
        await billRepo.watchPaymentHistoryForBill('bill-var-cycle').first,
        hasLength(2),
      );

      // Start Cycle 3 (July) and pay it so we have 3 historical payments
      await billRepo.startNewBillCycle(
        billRecordId: 'bill-var-cycle',
        amountDueMinor: 390000,
        dueDate: DateTime.utc(2026, 7, 22),
      );
      final paidCycle3 = await billRepo.markBillAsPaid(
        billRecordId: 'bill-var-cycle',
        paidAt: DateTime.utc(2026, 7, 20),
      );
      final cycle3ExpId = paidCycle3.bill.linkedExpenseRecordId!;
      expect(
        await billRepo.watchPaymentHistoryForBill('bill-var-cycle').first,
        hasLength(3),
      );

      // Deleting older Cycle 1 payment keeps paymentStatus == 'paid' and Cycle 3 pinned
      final afterDeleteOld = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-var-cycle',
        expenseRecordId: cycle1ExpId,
      );
      expect(afterDeleteOld!.bill.paymentStatus, equals('paid'));
      expect(afterDeleteOld.bill.linkedExpenseRecordId, equals(cycle3ExpId));

      // Deleting current Cycle 3 payment while Cycle 2 remains reverts paymentStatus to 'unpaid'
      final afterDeleteCurrent = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-var-cycle',
        expenseRecordId: cycle3ExpId,
      );
      expect(afterDeleteCurrent!.bill.paymentStatus, equals('unpaid'));
      expect(afterDeleteCurrent.bill.linkedExpenseRecordId, equals(cycle2ExpId));
      expect(afterDeleteCurrent.bill.paidAt, equals(DateTime.utc(2026, 6, 21)));

      // Paused or cancelled bill rejects startNewBillCycle
      await billRepo.pauseSubscription('bill-var-cycle');
      await expectLater(
        billRepo.startNewBillCycle(billRecordId: 'bill-var-cycle', amountDueMinor: 10000),
        throwsStateError,
      );
      await billRepo.cancelSubscription('bill-var-cycle');
      await expectLater(
        billRepo.startNewBillCycle(billRecordId: 'bill-var-cycle', amountDueMinor: 10000),
        throwsStateError,
      );
    });

    test('markBillAsPaid rejects soft-deleted and cross-workspace linkedAssetRecordId even when matching existing bill asset', () async {
      final now = DateTime.utc(2026, 6, 1);

      // Seed active asset in default workspace and another workspace with its own asset
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-to-delete',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Old Condo',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-to-delete'),
      );
      await db.into(db.workspaces).insert(
            WorkspacesCompanion(
              id: const Value('ws-other'),
              name: const Value('Other Workspace'),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-other-ws',
          workspaceId: 'ws-other',
          recordType: 'asset',
          title: 'Other WS Asset',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-other-ws'),
      );

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-asset-guard',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Condo Electric',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-asset-guard',
          utilityType: UtilityType.electricity.value,
          dueDate: DateTime.utc(2026, 6, 15),
          amountDueMinor: 150000,
          linkedAssetRecordId: 'asset-to-delete',
        ),
      );

      // Soft-delete the asset linked on the bill
      await recordRepo.softDeleteRecord('asset-to-delete');

      // Explicitly passing the soft-deleted asset ID (even though it matches bill.linkedAssetRecordId) must throw
      await expectLater(
        billRepo.markBillAsPaid(
          billRecordId: 'bill-asset-guard',
          paidAt: DateTime.utc(2026, 6, 15),
          linkedAssetRecordId: 'asset-to-delete',
        ),
        throwsStateError,
      );

      // Explicitly passing a cross-workspace asset ID must throw
      await expectLater(
        billRepo.markBillAsPaid(
          billRecordId: 'bill-asset-guard',
          paidAt: DateTime.utc(2026, 6, 15),
          linkedAssetRecordId: 'asset-other-ws',
        ),
        throwsStateError,
      );
    });

    test('createBillRecord, updateBillRecord, and startNewBillCycle reject inverted billing periods', () async {
      final now = DateTime.utc(2026, 6, 1);

      await expectLater(
        billRepo.createBillRecord(
          record: Record(
            id: 'bill-inverted-create',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Inverted Create',
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: 'bill-inverted-create',
            amountDueMinor: 10000,
            billingPeriodStart: DateTime.utc(2026, 6, 20),
            billingPeriodEnd: DateTime.utc(2026, 6, 10),
          ),
        ),
        throwsArgumentError,
      );

      final valid = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-inverted-ops',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Valid Period Bill',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-inverted-ops',
          amountDueMinor: 10000,
          billingPeriodStart: DateTime.utc(2026, 5, 1),
          billingPeriodEnd: DateTime.utc(2026, 5, 31),
        ),
      );

      await expectLater(
        billRepo.updateBillRecord(
          record: valid.record,
          bill: valid.bill.copyWith(
            billingPeriodStart: DateTime.utc(2026, 6, 25),
            billingPeriodEnd: DateTime.utc(2026, 6, 10),
          ),
        ),
        throwsArgumentError,
      );

      await expectLater(
        billRepo.startNewBillCycle(
          billRecordId: 'bill-inverted-ops',
          amountDueMinor: 20000,
          billingPeriodStart: DateTime.utc(2026, 7, 15),
          billingPeriodEnd: DateTime.utc(2026, 7, 1),
        ),
        throwsArgumentError,
      );
    });

    test('updateBillRecord normalizes lifecycle transitions and deleteBillPaymentLog preserves paused/cancelled one-time status', () async {
      final now = DateTime.utc(2026, 6, 1);

      // 1. Paid one-time bill converted to recurring -> normalized to unpaid
      final oneTime = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-paid-to-rec',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Paid One-Time',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-paid-to-rec',
          dueDate: DateTime.utc(2026, 6, 10),
          amountDueMinor: 120000,
          paymentStatus: BillPaymentStatus.paid.value,
        ),
      );
      final convertedToRec = await billRepo.updateBillRecord(
        record: oneTime.record,
        bill: oneTime.bill.copyWith(
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
        ),
      );
      expect(convertedToRec.bill.paymentStatus, equals('unpaid'));
      expect(convertedToRec.bill.recurrenceCycle, equals('monthly'));
      expect(convertedToRec.bill.autoLogPayment, isTrue);

      // 2. Paused recurring bill converted to one-time -> normalized to unpaid & autoLogPayment = false
      final pausedRec = await billRepo.pauseSubscription('bill-paid-to-rec');
      expect(pausedRec.bill.isPaused, isTrue);
      final pausedToOneTime = await billRepo.updateBillRecord(
        record: pausedRec.record,
        bill: BillItem(
          recordId: pausedRec.record.id,
          utilityType: pausedRec.bill.utilityType,
          dueDate: pausedRec.bill.dueDate,
          amountDueMinor: pausedRec.bill.amountDueMinor,
          currencyCode: pausedRec.bill.currencyCode,
          paymentStatus: pausedRec.bill.paymentStatus,
          recurrenceCycle: null,
          autoLogPayment: true,
        ),
      );
      expect(pausedToOneTime.bill.paymentStatus, equals('unpaid'));
      expect(pausedToOneTime.bill.recurrenceCycle, isNull);
      expect(pausedToOneTime.bill.autoLogPayment, isFalse);

      // 3. Cancelled recurring bill forces autoLogPayment = false while cancelled,
      //    and converting to one-time normalizes to unpaid
      final cancelledRec = await billRepo.createBillRecord(
        record: Record(
          id: 'bill-cancel-norm',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Cancelled Sub',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-cancel-norm',
          dueDate: DateTime.utc(2026, 6, 15),
          amountDueMinor: 50000,
          paymentStatus: BillPaymentStatus.cancelled.value,
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: false,
        ),
      );
      final updatedCancelledRec = await billRepo.updateBillRecord(
        record: cancelledRec.record,
        bill: cancelledRec.bill.copyWith(autoLogPayment: true),
      );
      expect(updatedCancelledRec.bill.paymentStatus, equals('cancelled'));
      expect(updatedCancelledRec.bill.autoLogPayment, isFalse);

      final cancelledToOneTime = await billRepo.updateBillRecord(
        record: updatedCancelledRec.record,
        bill: BillItem(
          recordId: updatedCancelledRec.record.id,
          utilityType: updatedCancelledRec.bill.utilityType,
          dueDate: updatedCancelledRec.bill.dueDate,
          amountDueMinor: updatedCancelledRec.bill.amountDueMinor,
          currencyCode: updatedCancelledRec.bill.currencyCode,
          paymentStatus: BillPaymentStatus.cancelled.value,
          recurrenceCycle: null,
          autoLogPayment: true,
        ),
      );
      expect(cancelledToOneTime.bill.paymentStatus, equals('unpaid'));
      expect(cancelledToOneTime.bill.autoLogPayment, isFalse);

      // 4. deleteBillPaymentLog on a paused one-time bill does NOT revert it to unpaid
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-paused-onetime-del',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'Paused One-Time',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-paused-onetime-del',
          dueDate: DateTime.utc(2026, 6, 10),
          amountDueMinor: 50000,
        ),
      );
      final paidBeforePause = await billRepo.markBillAsPaid(
        billRecordId: 'bill-paused-onetime-del',
        paidAt: DateTime.utc(2026, 6, 10),
      );
      await billRepo.pauseSubscription('bill-paused-onetime-del');
      final afterDeleteWhilePaused = await billRepo.deleteBillPaymentLog(
        billRecordId: 'bill-paused-onetime-del',
        expenseRecordId: paidBeforePause.bill.linkedExpenseRecordId!,
      );
      expect(afterDeleteWhilePaused!.bill.paymentStatus, equals('paused'));
    });
  });
}
