import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/record_link_guard.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../bills/data/bill_repository_impl.dart';
import '../../bills/domain/bill_item.dart';
import '../../records/data/record_repository_impl.dart';
import '../../records/domain/record.dart';
import '../../tasks/data/task_repository_impl.dart';
import '../../tasks/domain/task_item.dart';
import '../domain/expense_item.dart';
import '../domain/expense_repository.dart';

/// Drift-backed SQLite implementation of [ExpenseRepository].
class ExpenseRepositoryImpl implements ExpenseRepository {
  final AppDatabase _db;

  const ExpenseRepositoryImpl(this._db);

  @override
  Future<void> createExpenseRecord({
    required Record record,
    required ExpenseItem expense,
  }) async {
    requireNonNegativeInt(expense.amountMinor, 'amountMinor');
    requireNonNegativeInt(expense.odometerReading, 'odometerReading');
    return _db.transaction(() async {
      if (expense.linkedAssetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedAssetRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        );
      }
      if (expense.linkedTaskRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedTaskRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'task',
          fieldName: 'linkedTaskRecordId',
        );
      }
      if (expense.linkedBillRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedBillRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'bill',
          fieldName: 'linkedBillRecordId',
        );
      }

      final now = DateTime.now().toUtc();
      final stampedRecord = record.copyWith(
        recordType: 'expense',
        updatedAt: now,
      );
      final syncedExpense = expense.copyWith(recordId: record.id);

      await _db.into(_db.records).insert(_toRecordCompanion(stampedRecord));
      await _db.into(_db.expenses).insert(_toExpenseCompanion(syncedExpense));

      // Auto-update linked asset's latest odometer reading if mileage was recorded in this service log
      // Guard against historical backfilling overwriting a higher current odometer reading
      if (syncedExpense.linkedAssetRecordId != null && syncedExpense.odometerReading != null) {
        final currentAsset = await (_db.select(_db.assets)
              ..where((a) => a.recordId.equals(syncedExpense.linkedAssetRecordId!)))
            .getSingleOrNull();

        if (currentAsset != null &&
            (currentAsset.odometerReading == null || syncedExpense.odometerReading! > currentAsset.odometerReading!)) {
          await (_db.update(_db.assets)..where((a) => a.recordId.equals(syncedExpense.linkedAssetRecordId!)))
              .write(AssetsCompanion(
                odometerReading: Value(syncedExpense.odometerReading),
              ));
        }
      }
    });
  }

  @override
  Future<void> updateExpenseRecord({
    required Record record,
    required ExpenseItem expense,
  }) async {
    await _db.transaction(() async {
      if (expense.recordId != record.id) {
        throw ArgumentError.value(
          expense.recordId,
          'expense.recordId',
          'Expense recordId must match record.id (${record.id})',
        );
      }
      requireNonNegativeInt(expense.amountMinor, 'amountMinor');
      requireNonNegativeInt(expense.odometerReading, 'odometerReading');

      final existingRecord = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(record.id) &
                  r.recordType.equals('expense') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      final existingExpense = await (_db.select(_db.expenses)
            ..where((e) => e.recordId.equals(record.id)))
          .getSingleOrNull();

      if (existingRecord == null || existingExpense == null) {
        throw StateError('Active expense record not found: ${record.id}');
      }

      if (expense.linkedAssetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedAssetRecordId!,
          expectedWorkspaceId: existingRecord.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        );
      }
      if (expense.linkedTaskRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedTaskRecordId!,
          expectedWorkspaceId: existingRecord.workspaceId,
          expectedRecordType: 'task',
          fieldName: 'linkedTaskRecordId',
        );
      }
      if (expense.linkedBillRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: expense.linkedBillRecordId!,
          expectedWorkspaceId: existingRecord.workspaceId,
          expectedRecordType: 'bill',
          fieldName: 'linkedBillRecordId',
        );
      }

      final oldBillId = existingExpense.linkedBillRecordId;
      final newBillId = expense.linkedBillRecordId;
      if (newBillId != null) {
        final targetBill = await (_db.select(_db.bills)
              ..where((b) => b.recordId.equals(newBillId)))
            .getSingleOrNull();
        if (targetBill == null) {
          throw StateError('Active bill record not found: $newBillId');
        }
        if (newBillId != oldBillId &&
            (targetBill.paymentStatus == BillPaymentStatus.paused.value ||
                targetBill.paymentStatus == BillPaymentStatus.cancelled.value)) {
          throw StateError('Cannot link expense to a paused or cancelled bill');
        }
        final normalizedExpenseCurrency =
            CurrencyFormatter.normalizeCurrencyCode(expense.currencyCode);
        final normalizedBillCurrency =
            CurrencyFormatter.normalizeCurrencyCode(targetBill.currencyCode);
        if (normalizedExpenseCurrency != normalizedBillCurrency) {
          throw ArgumentError(
            'Expense currency ($normalizedExpenseCurrency) must match linked bill currency ($normalizedBillCurrency)',
          );
        }
      }

      final now = DateTime.now().toUtc();
      await (_db.update(_db.records)..where((r) => r.id.equals(record.id))).write(
        RecordsCompanion(
          title: Value(record.title),
          description: Value(record.description),
          categoryId: Value(record.categoryId),
          status: Value(record.status),
          updatedAt: Value(now),
        ),
      );

      await (_db.update(_db.expenses)..where((e) => e.recordId.equals(record.id))).write(
        ExpensesCompanion(
          amountMinor: Value(expense.amountMinor),
          currencyCode: Value(CurrencyFormatter.normalizeCurrencyCode(expense.currencyCode)),
          transactionDate: Value(expense.transactionDate.toUtc()),
          paymentMethod: Value(expense.paymentMethod),
          expenseCategory: Value(expense.expenseCategory),
          linkedAssetRecordId: Value(expense.linkedAssetRecordId),
          linkedTaskRecordId: Value(expense.linkedTaskRecordId),
          linkedBillRecordId: Value(expense.linkedBillRecordId),
          odometerReading: Value(expense.odometerReading),
        ),
      );

      await _syncBillsAfterExpenseUpdate(
        expenseRecordId: record.id,
        updatedAmountMinor: expense.amountMinor,
        oldBillId: oldBillId,
        newBillId: newBillId,
        now: now,
      );

      final oldAssetId = existingExpense.linkedAssetRecordId;
      final oldOdometer = existingExpense.odometerReading;
      final newAssetId = expense.linkedAssetRecordId;
      final newOdometer = expense.odometerReading;

      if (oldAssetId != null &&
          oldOdometer != null &&
          (oldAssetId != newAssetId || oldOdometer != newOdometer)) {
        await _rollbackAssetOdometerIfMatches(
          assetRecordId: oldAssetId,
          deletedOdometerReading: oldOdometer,
          now: now,
        );
      }

      if (newAssetId != null && newOdometer != null) {
        final currentAsset = await (_db.select(_db.assets)
              ..where((a) => a.recordId.equals(newAssetId)))
            .getSingleOrNull();
        if (currentAsset != null &&
            (currentAsset.odometerReading == null ||
                newOdometer > currentAsset.odometerReading!)) {
          await (_db.update(_db.assets)..where((a) => a.recordId.equals(newAssetId))).write(
            AssetsCompanion(odometerReading: Value(newOdometer)),
          );
          await (_db.update(_db.records)
                ..where((r) => r.id.equals(newAssetId) & r.deletedAt.isNull()))
              .write(RecordsCompanion(updatedAt: Value(now)));
        }
      }
    });
  }

  Future<ExpenseEntity?> _getLatestActiveLinkedExpense(String billRecordId) async {
    final row = await (_db.select(_db.records).join([
      innerJoin(_db.expenses, _db.expenses.recordId.equalsExp(_db.records.id)),
    ])
          ..where(
            _db.records.recordType.equals('expense') &
                _db.records.deletedAt.isNull() &
                _db.expenses.linkedBillRecordId.equals(billRecordId),
          )
          ..orderBy([
            OrderingTerm(expression: _db.expenses.transactionDate, mode: OrderingMode.desc),
            OrderingTerm(expression: _db.records.createdAt, mode: OrderingMode.desc),
          ])
          ..limit(1))
        .getSingleOrNull();
    return row?.readTable(_db.expenses);
  }

  Future<BillEntity?> _getActiveBill(String billRecordId) async {
    final row = await (_db.select(_db.records).join([
      innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
    ])
          ..where(
            _db.records.id.equals(billRecordId) &
                _db.records.recordType.equals('bill') &
                _db.records.deletedAt.isNull(),
          ))
        .getSingleOrNull();
    return row?.readTable(_db.bills);
  }

  Future<void> _syncBillsAfterExpenseUpdate({
    required String expenseRecordId,
    required int updatedAmountMinor,
    required String? oldBillId,
    required String? newBillId,
    required DateTime now,
  }) async {
    if (oldBillId != null && oldBillId != newBillId) {
      final oldBill = await _getActiveBill(oldBillId);
      if (oldBill != null) {
        final remainingLatest = await _getLatestActiveLinkedExpense(oldBillId);
        final isRecurring =
            BillRecurrenceCycle.fromString(oldBill.recurrenceCycle).isRecurring;
        final isPausedOrCancelled =
            oldBill.paymentStatus == BillPaymentStatus.paused.value ||
                oldBill.paymentStatus == BillPaymentStatus.cancelled.value;
        final shouldRevertToUnpaid = !isRecurring &&
            !isPausedOrCancelled &&
            (remainingLatest == null ||
                (oldBill.paymentStatus == BillPaymentStatus.paid.value &&
                    oldBill.linkedExpenseRecordId == expenseRecordId));

        await (_db.update(_db.bills)..where((b) => b.recordId.equals(oldBillId))).write(
          BillsCompanion(
            paidAt: Value(remainingLatest?.transactionDate.toUtc()),
            linkedExpenseRecordId: Value(remainingLatest?.recordId),
            paymentStatus:
                shouldRevertToUnpaid ? const Value('unpaid') : const Value.absent(),
          ),
        );
        await (_db.update(_db.records)..where((r) => r.id.equals(oldBillId))).write(
          RecordsCompanion(updatedAt: Value(now)),
        );
      }
    }

    if (newBillId != null && newBillId != oldBillId) {
      final newBill = await _getActiveBill(newBillId);
      if (newBill != null) {
        final latest = await _getLatestActiveLinkedExpense(newBillId);
        final isRecurring =
            BillRecurrenceCycle.fromString(newBill.recurrenceCycle).isRecurring;
        final shouldMarkPaid = !isRecurring &&
            (newBill.paymentStatus == BillPaymentStatus.unpaid.value ||
                newBill.paymentStatus == BillPaymentStatus.overdue.value) &&
            latest?.recordId == expenseRecordId;

        await (_db.update(_db.bills)..where((b) => b.recordId.equals(newBillId))).write(
          BillsCompanion(
            paidAt: Value(latest?.transactionDate.toUtc()),
            linkedExpenseRecordId: Value(latest?.recordId),
            paymentStatus: shouldMarkPaid ? const Value('paid') : const Value.absent(),
            amountDueMinor: shouldMarkPaid ? Value(updatedAmountMinor) : const Value.absent(),
          ),
        );
        await (_db.update(_db.records)..where((r) => r.id.equals(newBillId))).write(
          RecordsCompanion(updatedAt: Value(now)),
        );
      }
    }

    if (newBillId != null && newBillId == oldBillId) {
      final bill = await _getActiveBill(newBillId);
      if (bill != null) {
        final latest = await _getLatestActiveLinkedExpense(newBillId);
        final isRecurring =
            BillRecurrenceCycle.fromString(bill.recurrenceCycle).isRecurring;
        final syncAmount = !isRecurring &&
            bill.paymentStatus == BillPaymentStatus.paid.value &&
            latest?.recordId == expenseRecordId;

        await (_db.update(_db.bills)..where((b) => b.recordId.equals(newBillId))).write(
          BillsCompanion(
            paidAt: Value(latest?.transactionDate.toUtc()),
            linkedExpenseRecordId: Value(latest?.recordId),
            amountDueMinor: syncAmount ? Value(updatedAmountMinor) : const Value.absent(),
          ),
        );
        await (_db.update(_db.records)..where((r) => r.id.equals(newBillId))).write(
          RecordsCompanion(updatedAt: Value(now)),
        );
      }
    }
  }

  @override
  Future<PmsMaintenanceAnchor?> getLatestMaintenanceAnchor(
    String assetRecordId, {
    String? excludeExpenseRecordId,
  }) async {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;

    final query = _db.select(expensesTable).join([
      innerJoin(expenseRecords, expenseRecords.id.equalsExp(expensesTable.recordId)),
    ]);

    Expression<bool> predicate = expenseRecords.deletedAt.isNull() &
        expenseRecords.recordType.equals('expense') &
        expensesTable.linkedAssetRecordId.equals(assetRecordId) &
        expensesTable.expenseCategory.equals(ExpenseCategory.maintenance.value) &
        expensesTable.odometerReading.isNotNull();

    if (excludeExpenseRecordId != null) {
      predicate = predicate & expenseRecords.id.isNotValue(excludeExpenseRecordId);
    }

    query.where(predicate);

    final rows = await query.get();
    if (rows.isEmpty) return null;

    TypedResult latestRow = rows.first;
    DateTime latestDay = _localCalendarDay(latestRow.readTable(expensesTable).transactionDate);
    int latestOdometer = latestRow.readTable(expensesTable).odometerReading!;
    DateTime latestCreatedAt = latestRow.readTable(expenseRecords).createdAt;

    for (var i = 1; i < rows.length; i++) {
      final candidate = rows[i];
      final candidateExpense = candidate.readTable(expensesTable);
      final candidateRecord = candidate.readTable(expenseRecords);
      final candidateDay = _localCalendarDay(candidateExpense.transactionDate);
      final candidateOdometer = candidateExpense.odometerReading!;
      final candidateCreatedAt = candidateRecord.createdAt;

      final dayComparison = candidateDay.compareTo(latestDay);
      final isNewer = dayComparison > 0 ||
          (dayComparison == 0 && candidateOdometer > latestOdometer) ||
          (dayComparison == 0 &&
              candidateOdometer == latestOdometer &&
              candidateCreatedAt.isAfter(latestCreatedAt));

      if (isNewer) {
        latestRow = candidate;
        latestDay = candidateDay;
        latestOdometer = candidateOdometer;
        latestCreatedAt = candidateCreatedAt;
      }
    }

    final expenseEntity = latestRow.readTable(expensesTable);
    return (
      odometerReading: expenseEntity.odometerReading!,
      serviceDate: expenseEntity.transactionDate.toLocal(),
    );
  }

  DateTime _localCalendarDay(DateTime value) {
    final local = value.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  @override
  Future<bool> hasMaintenanceLogForPmsTask({
    required String assetRecordId,
    required String taskRecordId,
    required DateTime taskCreatedAt,
  }) async {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;

    final query = _db.select(expensesTable).join([
      innerJoin(expenseRecords, expenseRecords.id.equalsExp(expensesTable.recordId)),
    ]);

    query
      ..where(
        expenseRecords.deletedAt.isNull() &
            expenseRecords.recordType.equals('expense') &
            expensesTable.linkedAssetRecordId.equals(assetRecordId) &
            expensesTable.expenseCategory.equals(ExpenseCategory.maintenance.value) &
            (expensesTable.linkedTaskRecordId.isNull() |
                expensesTable.linkedTaskRecordId.isNotValue(taskRecordId)) &
            expenseRecords.createdAt.isBiggerThanValue(taskCreatedAt.toUtc()),
      )
      ..limit(1);

    return (await query.getSingleOrNull()) != null;
  }

  @override
  Future<bool> scheduleNextPms(
    String expenseRecordId,
    PmsSchedule confirmed, {
    int? expectedAssetNextPmsOdometerTarget,
    DateTime? expectedAssetNextPmsDueDate,
    bool checkConcurrentAssetTargetChange = false,
  }) {
    return _db.transaction(() async {
      // The vehicle may have changed while the confirmation dialog was open.
      final expense = await (_db.select(_db.expenses)
            ..where((e) => e.recordId.equals(expenseRecordId)))
          .getSingle();
      if (expense.linkedTaskRecordId != null) {
        return false;
      }
      final assetId = expense.linkedAssetRecordId;
      final mileage = expense.odometerReading;
      if (assetId == null || mileage == null ||
          expense.expenseCategory != ExpenseCategory.maintenance.value) {
        throw StateError('A maintenance expense with a vehicle and mileage is required.');
      }
      final vehicle = await RecordRepositoryImpl(_db).getRecordWithAsset(assetId);
      if (vehicle == null || vehicle.asset == null) {
        throw StateError('The vehicle is no longer available.');
      }
      final asset = vehicle.asset!;
      if (checkConcurrentAssetTargetChange) {
        final odoChangedAhead =
            asset.nextPmsOdometerTarget != expectedAssetNextPmsOdometerTarget &&
            asset.nextPmsOdometerTarget != null &&
            asset.nextPmsOdometerTarget! > confirmed.targetMileage;
        final dateChanged = expectedAssetNextPmsDueDate == null
            ? asset.nextPmsDueDate != null
            : (asset.nextPmsDueDate == null ||
                !asset.nextPmsDueDate!.isAtSameMomentAs(expectedAssetNextPmsDueDate));
        final dateChangedAhead =
            dateChanged &&
            asset.nextPmsDueDate != null &&
            asset.nextPmsDueDate!.isAfter(confirmed.dueDate);
        if (odoChangedAhead || dateChangedAhead) {
          return false;
        }
      }

      final latestLog = await getLatestMaintenanceAnchor(
        assetId,
        excludeExpenseRecordId: expenseRecordId,
      );
      final proposal = nextPmsForService(
        asset,
        mileage,
        expense.transactionDate.toLocal(),
        latestMaintenanceLog: latestLog,
      );
      if (proposal == null ||
          proposal.targetMileage != confirmed.targetMileage ||
          !proposal.dueDate.isAtSameMomentAs(confirmed.dueDate)) {
        return false;
      }

      final now = DateTime.now().toUtc();
      final taskId = const Uuid().v4();
      await TaskRepositoryImpl(_db).createTaskRecord(
        record: Record(
          id: taskId,
          workspaceId: vehicle.record.workspaceId,
          recordType: 'task',
          title: 'Next PMS (${confirmed.targetMileage} km) - ${vehicle.record.title}',
          description: 'Auto-scheduled from maintenance log recorded at $mileage km.',
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: taskId,
          dueDate: confirmed.dueDate,
          taskKind: TaskItem.pmsKind,
          assetRecordId: assetId,
        ),
      );
      await linkTaskToExpense(expenseRecordId: expenseRecordId, taskRecordId: taskId);

      // createExpenseRecord already advanced the odometer. Only write new targets.
      await (_db.update(_db.assets)..where((a) => a.recordId.equals(assetId))).write(
        AssetsCompanion(
          nextPmsOdometerTarget: asset.nextPmsOdometerTarget == confirmed.targetMileage
              ? const Value.absent()
              : Value(confirmed.targetMileage),
          nextPmsDueDate: asset.nextPmsDueDate?.isAtSameMomentAs(confirmed.dueDate) == true
              ? const Value.absent()
              : Value(confirmed.dueDate.toUtc()),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(assetId)))
          .write(RecordsCompanion(updatedAt: Value(now)));
      return true;
    });
  }

  @override
  Future<void> linkTaskToExpense({
    required String expenseRecordId,
    required String taskRecordId,
  }) async {
    await _db.transaction(() async {
      final activeExpense = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(expenseRecordId) &
                  r.recordType.equals('expense') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (activeExpense == null) {
        throw StateError('Active expense record not found: $expenseRecordId');
      }

      final activeTask = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(taskRecordId) &
                  r.recordType.equals('task') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (activeTask == null) {
        throw StateError('Active task record not found: $taskRecordId');
      }
      if (activeExpense.workspaceId != activeTask.workspaceId) {
        throw StateError('Cannot link task and expense from different workspaces');
      }

      final now = DateTime.now().toUtc();
      await (_db.update(_db.expenses)..where((e) => e.recordId.equals(expenseRecordId))).write(
        ExpensesCompanion(linkedTaskRecordId: Value(taskRecordId)),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(expenseRecordId))).write(
        RecordsCompanion(updatedAt: Value(now)),
      );
    });
  }

  @override
  Future<void> softDeleteExpense(
    String recordId, {
    List<String> linkedTaskRecordIdsToDelete = const [],
    bool clearAssetNextPmsTarget = false,
  }) async {
    await _db.transaction(() async {
      final activeExpense = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(recordId) &
                  r.recordType.equals('expense') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (activeExpense == null) return;

      final now = DateTime.now().toUtc();
      final expenseRow = await (_db.select(_db.expenses)
            ..where((e) => e.recordId.equals(recordId)))
          .getSingleOrNull();

      var softDeletedByBillRollback = false;
      final linkedBillId = expenseRow?.linkedBillRecordId;
      if (linkedBillId != null) {
        final activeBill = await (_db.select(_db.records)
              ..where(
                (r) =>
                    r.id.equals(linkedBillId) &
                    r.recordType.equals('bill') &
                    r.deletedAt.isNull(),
              ))
            .getSingleOrNull();
        if (activeBill != null) {
          final rolledBackBill = await BillRepositoryImpl(_db).deleteBillPaymentLog(
            billRecordId: linkedBillId,
            expenseRecordId: recordId,
          );
          softDeletedByBillRollback = rolledBackBill != null;
        }
      }

      if (!softDeletedByBillRollback) {
        await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
          RecordsCompanion(
            deletedAt: Value(now),
            updatedAt: Value(now),
          ),
        );
      }

      final linkedAssetId = expenseRow?.linkedAssetRecordId;
      final deletedOdometer = expenseRow?.odometerReading;
      if (linkedAssetId != null && deletedOdometer != null) {
        await _rollbackAssetOdometerIfMatches(
          assetRecordId: linkedAssetId,
          deletedOdometerReading: deletedOdometer,
          now: now,
        );
      }

      final uniqueTaskIds = linkedTaskRecordIdsToDelete.toSet().toList();
      if (uniqueTaskIds.isNotEmpty) {
        final activeTasksToDelete = await (_db.select(_db.records)
              ..where(
                (r) =>
                    r.id.isIn(uniqueTaskIds) &
                    r.workspaceId.equals(activeExpense.workspaceId) &
                    r.recordType.equals('task') &
                    r.deletedAt.isNull(),
              ))
            .get();
        if (activeTasksToDelete.isNotEmpty) {
          final deletedTaskIds = activeTasksToDelete.map((r) => r.id).toList();
          await (_db.update(_db.records)..where((r) => r.id.isIn(deletedTaskIds))).write(
            RecordsCompanion(
              deletedAt: Value(now),
              updatedAt: Value(now),
            ),
          );
          await TaskRepositoryImpl.clearExpensesLinkedToTasks(_db, deletedTaskIds, now);
        }
      }

      if (clearAssetNextPmsTarget && linkedAssetId != null) {
        await TaskRepositoryImpl.clearAssetNextPmsIfNoneRemaining(_db, linkedAssetId, now);
      }
    });
  }

  Future<void> _rollbackAssetOdometerIfMatches({
    required String assetRecordId,
    required int deletedOdometerReading,
    required DateTime now,
  }) async {
    final activeAssetRow = await (_db.select(_db.assets).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.assets.recordId)),
    ])
          ..where(
            _db.records.id.equals(assetRecordId) &
                _db.records.recordType.equals('asset') &
                _db.records.deletedAt.isNull(),
          ))
        .getSingleOrNull();
    if (activeAssetRow == null) return;

    final asset = activeAssetRow.readTable(_db.assets);
    if (asset.odometerReading != deletedOdometerReading) return;

    final maxOdometerExpr = _db.expenses.odometerReading.max();
    final maxRow = await (_db.selectOnly(_db.expenses).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.expenses.recordId)),
    ])
          ..addColumns([maxOdometerExpr])
          ..where(
            _db.records.recordType.equals('expense') &
                _db.records.deletedAt.isNull() &
                _db.expenses.linkedAssetRecordId.equals(assetRecordId) &
                _db.expenses.odometerReading.isNotNull(),
          ))
        .getSingleOrNull();

    final nextOdometer = maxRow?.read(maxOdometerExpr);
    if (nextOdometer == asset.odometerReading) return;

    await (_db.update(_db.assets)..where((a) => a.recordId.equals(assetRecordId))).write(
      AssetsCompanion(odometerReading: Value(nextOdometer)),
    );
    await (_db.update(_db.records)
          ..where((r) => r.id.equals(assetRecordId) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  @override
  Stream<List<RecordWithExpense>> watchExpensesByWorkspace(
    String workspaceId, {
    String? category,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
  }) {
    final query = _buildExpensesQuery(
      workspaceId,
      category: category,
      linkedAssetRecordId: linkedAssetRecordId,
      linkedTaskRecordId: linkedTaskRecordId,
    );
    return query.watch().map(_mapRowsToRecordsWithExpenses);
  }

  @override
  Future<List<RecordWithExpense>> getExpensesByWorkspace(
    String workspaceId, {
    String? category,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
  }) async {
    final query = _buildExpensesQuery(
      workspaceId,
      category: category,
      linkedAssetRecordId: linkedAssetRecordId,
      linkedTaskRecordId: linkedTaskRecordId,
    );
    final rows = await query.get();
    return _mapRowsToRecordsWithExpenses(rows);
  }

  @override
  Stream<int> watchTotalExpensesByAsset(String assetRecordId) {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;

    final query = _db.selectOnly(expensesTable).join([
      innerJoin(expenseRecords, expenseRecords.id.equalsExp(expensesTable.recordId)),
    ]);

    final sumAmount = expensesTable.amountMinor.sum();
    query.addColumns([sumAmount]);

    query.where(
      expenseRecords.deletedAt.isNull() &
          expenseRecords.recordType.equals('expense') &
          expensesTable.linkedAssetRecordId.equals(assetRecordId),
    );

    return query.watchSingleOrNull().map((row) => row?.read(sumAmount) ?? 0);
  }

  @override
  Stream<Map<String, int>> watchTotalExpensesByAssetByCurrency(String assetRecordId) {
    return _watchExpensesTotalByCurrency(
      _db.records.deletedAt.isNull() &
          _db.records.recordType.equals('expense') &
          _db.expenses.linkedAssetRecordId.equals(assetRecordId),
    );
  }

  @override
  Stream<int> watchTotalWorkspaceExpenses(String workspaceId) {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;

    final query = _db.selectOnly(expensesTable).join([
      innerJoin(expenseRecords, expenseRecords.id.equalsExp(expensesTable.recordId)),
    ]);

    final sumAmount = expensesTable.amountMinor.sum();
    query.addColumns([sumAmount]);

    query.where(
      expenseRecords.workspaceId.equals(workspaceId) &
          expenseRecords.deletedAt.isNull() &
          expenseRecords.recordType.equals('expense'),
    );

    return query.watchSingleOrNull().map((row) => row?.read(sumAmount) ?? 0);
  }

  @override
  Stream<Map<String, int>> watchTotalWorkspaceExpensesByCurrency(String workspaceId) {
    return _watchExpensesTotalByCurrency(
      _db.records.workspaceId.equals(workspaceId) &
          _db.records.deletedAt.isNull() &
          _db.records.recordType.equals('expense'),
    );
  }

  Stream<Map<String, int>> _watchExpensesTotalByCurrency(Expression<bool> predicate) {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;

    final query = _db.selectOnly(expensesTable).join([
      innerJoin(expenseRecords, expenseRecords.id.equalsExp(expensesTable.recordId)),
    ]);

    final sumAmount = expensesTable.amountMinor.sum();
    query
      ..addColumns([expensesTable.currencyCode, sumAmount])
      ..where(predicate)
      ..groupBy([expensesTable.currencyCode]);

    return query.watch().map(
          (rows) => CurrencyFormatter.sumByCurrency(
            rows.map(
              (row) => (
                currencyCode: row.read(expensesTable.currencyCode),
                amountMinor: row.read(sumAmount) ?? 0,
              ),
            ),
          ),
        );
  }

  JoinedSelectStatement<HasResultSet, dynamic> _buildExpensesQuery(
    String workspaceId, {
    String? category,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
  }) {
    final expenseRecords = _db.records;
    final expensesTable = _db.expenses;
    final assetRecords = _db.alias(_db.records, 'asset_records');
    final taskRecords = _db.alias(_db.records, 'task_records');

    final query = _db.select(expenseRecords).join([
      innerJoin(expensesTable, expensesTable.recordId.equalsExp(expenseRecords.id)),
      leftOuterJoin(
        assetRecords,
        assetRecords.id.equalsExp(expensesTable.linkedAssetRecordId) &
            assetRecords.deletedAt.isNull(),
      ),
      leftOuterJoin(
        taskRecords,
        taskRecords.id.equalsExp(expensesTable.linkedTaskRecordId) &
            taskRecords.deletedAt.isNull(),
      ),
    ]);

    Expression<bool> predicate = expenseRecords.workspaceId.equals(workspaceId) &
        expenseRecords.deletedAt.isNull() &
        expenseRecords.recordType.equals('expense');

    if (category != null && category.isNotEmpty) {
      predicate = predicate & expensesTable.expenseCategory.equals(category);
    }

    if (linkedAssetRecordId != null && linkedAssetRecordId.isNotEmpty) {
      predicate = predicate & expensesTable.linkedAssetRecordId.equals(linkedAssetRecordId);
    }

    if (linkedTaskRecordId != null && linkedTaskRecordId.isNotEmpty) {
      predicate = predicate & expensesTable.linkedTaskRecordId.equals(linkedTaskRecordId);
    }

    query.where(predicate);

    query.orderBy([
      OrderingTerm(
        expression: expensesTable.transactionDate,
        mode: OrderingMode.desc,
      ),
      OrderingTerm(
        expression: expenseRecords.createdAt,
        mode: OrderingMode.desc,
      ),
    ]);

    return query;
  }

  List<RecordWithExpense> _mapRowsToRecordsWithExpenses(List<TypedResult> rows) {
    final assetRecords = _db.alias(_db.records, 'asset_records');
    final taskRecords = _db.alias(_db.records, 'task_records');

    return rows.map((row) {
      final recordEntity = row.readTable(_db.records);
      final expenseEntity = row.readTable(_db.expenses);
      final linkedAssetEntity = row.readTableOrNull(assetRecords);
      final linkedTaskEntity = row.readTableOrNull(taskRecords);

      return RecordWithExpense(
        record: _toDomainRecord(recordEntity),
        expense: _toDomainExpense(expenseEntity),
        linkedAssetTitle: linkedAssetEntity?.title,
        linkedTaskTitle: linkedTaskEntity?.title,
      );
    }).toList();
  }

  Record _toDomainRecord(RecordEntity entity) {
    return Record(
      id: entity.id,
      workspaceId: entity.workspaceId,
      categoryId: entity.categoryId,
      recordType: entity.recordType,
      title: entity.title,
      description: entity.description,
      status: entity.status,
      createdAt: entity.createdAt,
      updatedAt: entity.updatedAt,
      archivedAt: entity.archivedAt,
      deletedAt: entity.deletedAt,
    );
  }

  ExpenseItem _toDomainExpense(ExpenseEntity entity) {
    return ExpenseItem(
      recordId: entity.recordId,
      amountMinor: entity.amountMinor,
      currencyCode: entity.currencyCode,
      transactionDate: entity.transactionDate,
      paymentMethod: entity.paymentMethod,
      expenseCategory: entity.expenseCategory,
      linkedAssetRecordId: entity.linkedAssetRecordId,
      linkedTaskRecordId: entity.linkedTaskRecordId,
      linkedBillRecordId: entity.linkedBillRecordId,
      odometerReading: entity.odometerReading,
    );
  }

  RecordsCompanion _toRecordCompanion(Record record) {
    return RecordsCompanion(
      id: Value(record.id),
      workspaceId: Value(record.workspaceId),
      categoryId: Value(record.categoryId),
      recordType: Value(record.recordType),
      title: Value(record.title),
      description: Value(record.description),
      status: Value(record.status),
      createdAt: Value(record.createdAt),
      updatedAt: Value(record.updatedAt),
      archivedAt: Value(record.archivedAt),
      deletedAt: Value(record.deletedAt),
    );
  }

  ExpensesCompanion _toExpenseCompanion(ExpenseItem expense) {
    return ExpensesCompanion(
      recordId: Value(expense.recordId),
      amountMinor: Value(expense.amountMinor),
      currencyCode: Value(expense.currencyCode),
      transactionDate: Value(expense.transactionDate),
      paymentMethod: Value(expense.paymentMethod),
      expenseCategory: Value(expense.expenseCategory),
      linkedAssetRecordId: Value(expense.linkedAssetRecordId),
      linkedTaskRecordId: Value(expense.linkedTaskRecordId),
      linkedBillRecordId: Value(expense.linkedBillRecordId),
      odometerReading: Value(expense.odometerReading),
    );
  }
}
