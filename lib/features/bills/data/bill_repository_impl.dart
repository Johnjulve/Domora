import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/record_link_guard.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../categories/domain/category.dart';
import '../../expenses/domain/expense_item.dart';
import '../../records/domain/record.dart';
import '../../tasks/domain/task_item.dart';
import '../domain/bill_item.dart';
import '../domain/bill_repository.dart';

class _BillPaymentExpense {
  final String workspaceId;
  final String? categoryId;
  final String billRecordId;
  final String expenseTitle;
  final String description;
  final int amountMinor;
  final String currencyCode;
  final DateTime transactionDate;
  final String paymentMethod;
  final String expenseCategory;
  final String? linkedAssetRecordId;

  const _BillPaymentExpense({
    required this.workspaceId,
    required this.categoryId,
    required this.billRecordId,
    required this.expenseTitle,
    required this.description,
    required this.amountMinor,
    required this.currencyCode,
    required this.transactionDate,
    required this.paymentMethod,
    required this.expenseCategory,
    required this.linkedAssetRecordId,
  });
}

/// Drift SQLite implementation of [BillRepository].
class BillRepositoryImpl implements BillRepository {
  static const int maxAutoLogCyclesPerRun = 24;

  final AppDatabase _db;
  final Uuid _uuid;

  const BillRepositoryImpl(this._db, [Uuid? uuid]) : _uuid = uuid ?? const Uuid();

  String? _normalizeRecurrenceCycle(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed == BillRecurrenceCycle.none.value) {
      return null;
    }
    final parsed = BillRecurrenceCycle.fromString(trimmed);
    if (!parsed.isRecurring) {
      throw ArgumentError.value(raw, 'recurrenceCycle', 'Unsupported recurrence cycle');
    }
    return parsed.value;
  }

  DateTime _calendarDate(DateTime dt) => DateTime.utc(dt.year, dt.month, dt.day);

  DateTime? _normalizeCalendarDate(DateTime? dt) => dt == null ? null : _calendarDate(dt);

  void _validateBillingPeriod(DateTime? start, DateTime? end) {
    if (start != null && end != null && start.isAfter(end)) {
      throw ArgumentError('billingPeriodStart cannot be after billingPeriodEnd');
    }
  }

  String _formatIsoDate(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  String _expenseCategoryForUtilityType(String utilityType) {
    return utilityType == UtilityType.subscription.value ? 'subscription' : 'utility';
  }

  Future<String> _insertLinkedBillExpense(_BillPaymentExpense payment) async {
    final expenseRecordId = _uuid.v4();
    final txDateUtc = payment.transactionDate.toUtc();
    final nowUtc = DateTime.now().toUtc();
    await _db.into(_db.records).insert(
          RecordsCompanion(
            id: Value(expenseRecordId),
            workspaceId: Value(payment.workspaceId),
            categoryId: Value(payment.categoryId),
            recordType: const Value('expense'),
            title: Value(payment.expenseTitle),
            description: Value(payment.description),
            status: const Value('active'),
            createdAt: Value(nowUtc),
            updatedAt: Value(nowUtc),
          ),
        );

    await _db.into(_db.expenses).insert(
          ExpensesCompanion(
            recordId: Value(expenseRecordId),
            amountMinor: Value(payment.amountMinor),
            currencyCode: Value(payment.currencyCode),
            transactionDate: Value(txDateUtc),
            paymentMethod: Value(payment.paymentMethod),
            expenseCategory: Value(payment.expenseCategory),
            linkedAssetRecordId: Value(payment.linkedAssetRecordId),
            linkedBillRecordId: Value(payment.billRecordId),
          ),
        );

    return expenseRecordId;
  }

  @override
  Future<RecordWithBill> createBillRecord({
    required Record record,
    required BillItem bill,
  }) async {
    requireNonNegativeInt(bill.amountDueMinor, 'amountDueMinor');
    final normalizedCycle = _normalizeRecurrenceCycle(bill.recurrenceCycle);
    final normalizedDueDate = _normalizeCalendarDate(bill.dueDate);
    final normalizedPeriodStart = _normalizeCalendarDate(bill.billingPeriodStart);
    final normalizedPeriodEnd = _normalizeCalendarDate(bill.billingPeriodEnd);
    _validateBillingPeriod(normalizedPeriodStart, normalizedPeriodEnd);
    final effectiveAutoLog =
        normalizedCycle != null && normalizedDueDate != null && bill.autoLogPayment;

    return _db.transaction(() async {
      if (bill.linkedAssetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: bill.linkedAssetRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        );
      }
      if (bill.linkedExpenseRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: bill.linkedExpenseRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'expense',
          fieldName: 'linkedExpenseRecordId',
        );
      }

      await _db.into(_db.records).insert(
            RecordsCompanion(
              id: Value(record.id),
              workspaceId: Value(record.workspaceId),
              categoryId: Value(record.categoryId),
              recordType: const Value('bill'),
              title: Value(record.title),
              description: Value(record.description),
              status: Value(record.status),
              createdAt: Value(record.createdAt.toUtc()),
              updatedAt: Value(record.updatedAt.toUtc()),
            ),
          );

      await _db.into(_db.bills).insert(
            BillsCompanion(
              recordId: Value(record.id),
              utilityType: Value(bill.utilityType),
              providerName: Value(bill.providerName),
              accountNumber: Value(bill.accountNumber),
              billingPeriodStart: Value(normalizedPeriodStart),
              billingPeriodEnd: Value(normalizedPeriodEnd),
              dueDate: Value(normalizedDueDate),
              amountDueMinor: Value(bill.amountDueMinor),
              currencyCode: Value(bill.currencyCode),
              paymentStatus: Value(bill.paymentStatus),
              paidAt: Value(bill.paidAt?.toUtc()),
              recurrenceCycle: Value(normalizedCycle),
              autoLogPayment: Value(effectiveAutoLog),
              taskReminderEnabled: Value(bill.taskReminderEnabled),
              taskReminderDaysBefore: Value(bill.taskReminderDaysBefore),
              linkedAssetRecordId: Value(bill.linkedAssetRecordId),
              linkedExpenseRecordId: Value(bill.linkedExpenseRecordId),
            ),
          );

      final fetched = await getBillById(record.id);
      return fetched!;
    });
  }

  @override
  Future<RecordWithBill> updateBillRecord({
    required Record record,
    required BillItem bill,
  }) async {
    if (bill.recordId != record.id) {
      throw ArgumentError.value(
        bill.recordId,
        'bill.recordId',
        'Bill recordId must match record.id (${record.id})',
      );
    }
    requireNonNegativeInt(bill.amountDueMinor, 'amountDueMinor');
    final normalizedCycle = _normalizeRecurrenceCycle(bill.recurrenceCycle);
    final normalizedDueDate = _normalizeCalendarDate(bill.dueDate);
    final normalizedPeriodStart = _normalizeCalendarDate(bill.billingPeriodStart);
    final normalizedPeriodEnd = _normalizeCalendarDate(bill.billingPeriodEnd);
    _validateBillingPeriod(normalizedPeriodStart, normalizedPeriodEnd);
    var effectivePaymentStatus = bill.paymentStatus;
    if (normalizedCycle != null &&
        effectivePaymentStatus == BillPaymentStatus.paid.value) {
      effectivePaymentStatus = BillPaymentStatus.unpaid.value;
    } else if (normalizedCycle == null &&
        (effectivePaymentStatus == BillPaymentStatus.paused.value ||
            effectivePaymentStatus == BillPaymentStatus.cancelled.value)) {
      effectivePaymentStatus = BillPaymentStatus.unpaid.value;
    }
    final effectiveAutoLog = normalizedCycle != null &&
        normalizedDueDate != null &&
        effectivePaymentStatus != BillPaymentStatus.cancelled.value &&
        bill.autoLogPayment;

    return _db.transaction(() async {
      final existingBillRecord = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(record.id) &
                  r.recordType.equals('bill') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (existingBillRecord == null) {
        throw StateError('Active bill record not found: ${record.id}');
      }
      if (bill.linkedAssetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: bill.linkedAssetRecordId!,
          expectedWorkspaceId: existingBillRecord.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        );
      }
      if (bill.linkedExpenseRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: bill.linkedExpenseRecordId!,
          expectedWorkspaceId: existingBillRecord.workspaceId,
          expectedRecordType: 'expense',
          fieldName: 'linkedExpenseRecordId',
        );
      }

      await (_db.update(_db.records)..where((r) => r.id.equals(record.id))).write(
        RecordsCompanion(
          title: Value(record.title),
          description: Value(record.description),
          categoryId: Value(record.categoryId),
          status: Value(record.status),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );

      await (_db.update(_db.bills)..where((b) => b.recordId.equals(record.id))).write(
        BillsCompanion(
          utilityType: Value(bill.utilityType),
          providerName: Value(bill.providerName),
          accountNumber: Value(bill.accountNumber),
          billingPeriodStart: Value(normalizedPeriodStart),
          billingPeriodEnd: Value(normalizedPeriodEnd),
          dueDate: Value(normalizedDueDate),
          amountDueMinor: Value(bill.amountDueMinor),
          currencyCode: Value(bill.currencyCode),
          paymentStatus: Value(effectivePaymentStatus),
          paidAt: Value(bill.paidAt?.toUtc()),
          recurrenceCycle: Value(normalizedCycle),
          autoLogPayment: Value(effectiveAutoLog),
          taskReminderEnabled: Value(bill.taskReminderEnabled),
          taskReminderDaysBefore: Value(bill.taskReminderDaysBefore),
          linkedAssetRecordId: Value(bill.linkedAssetRecordId),
          linkedExpenseRecordId: Value(bill.linkedExpenseRecordId),
        ),
      );

      final syncNow = DateTime.now().toUtc();
      final isBillActiveUnpaid =
          effectivePaymentStatus == BillPaymentStatus.unpaid.value ||
          effectivePaymentStatus == BillPaymentStatus.overdue.value;
      if (!bill.taskReminderEnabled ||
          normalizedCycle == null ||
          !isBillActiveUnpaid ||
          normalizedDueDate == null) {
        await _cancelPendingBillDueTasks(record.id, syncNow);
      } else {
        final todayUtc = _calendarDate(DateTime.now());
        if (normalizedDueDate.difference(todayUtc).inDays > bill.taskReminderDaysBefore) {
          await _cancelPendingBillDueTasks(record.id, syncNow);
        } else {
          await _syncPendingBillDueTasks(
            billRecordId: record.id,
            previousBillTitle: existingBillRecord.title,
            newBillTitle: record.title,
            newDueDate: normalizedDueDate,
            todayUtc: todayUtc,
            now: syncNow,
          );
        }
      }

      final fetched = await getBillById(record.id);
      return fetched!;
    });
  }

  @override
  Future<RecordWithBill> markBillAsPaid({
    required String billRecordId,
    required DateTime paidAt,
    String? paymentMethod,
    int? amountMinor,
    String? expenseTitle,
    String? expenseDescription,
    String? linkedAssetRecordId,
    bool allowAdditionalPaymentWhenPaid = false,
  }) async {
    if (amountMinor != null && amountMinor <= 0) {
      throw ArgumentError.value(
        amountMinor,
        'amountMinor',
        'Must be greater than zero',
      );
    }

    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) {
        throw ArgumentError('Bill with record ID $billRecordId not found');
      }
      if (existing.bill.isPaused || existing.bill.isCancelled) {
        throw StateError(
          'Cannot mark ${existing.bill.paymentStatus} bill "$billRecordId" as paid; resume it first.',
        );
      }

      if (linkedAssetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: linkedAssetRecordId,
          expectedWorkspaceId: existing.record.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        );
      }

      final effectiveAmountMinor = amountMinor ?? existing.bill.amountDueMinor;
      final wasAlreadyPaid =
          existing.bill.paymentStatus == BillPaymentStatus.paid.value;
      final paidAtUtc = paidAt.toUtc();
      final paidDay = _calendarDate(paidAt);
      final dueDate = existing.bill.dueDate;
      final isLate = !wasAlreadyPaid &&
          dueDate != null &&
          paidDay.isAfter(_calendarDate(dueDate));

      final resolvedExpenseTitle =
          expenseTitle != null && expenseTitle.trim().isNotEmpty
              ? expenseTitle.trim()
              : 'Paid: ${existing.record.title}';

      final trimmedCustomDesc = expenseDescription?.trim() ?? '';
      final String description;
      if (trimmedCustomDesc.isNotEmpty) {
        if (isLate && !trimmedCustomDesc.contains('Paid late')) {
          description =
              '$trimmedCustomDesc — Paid late (due ${_formatIsoDate(dueDate)})';
        } else {
          description = trimmedCustomDesc;
        }
      } else {
        final providerInfo = existing.bill.providerName != null
            ? ' (${existing.bill.providerName})'
            : '';
        description = isLate
            ? 'Manual payment for ${existing.record.title} — Paid late (due ${_formatIsoDate(dueDate)})'
            : 'Manual payment for ${existing.record.title}$providerInfo';
      }

      final priorLatestExpense = await _getLatestLinkedExpense(billRecordId);
      final priorLatestPaidAtUtc =
          priorLatestExpense?.transactionDate.toUtc() ?? existing.bill.paidAt?.toUtc();

      final shouldInsertExpense = existing.bill.isRecurring ||
          !wasAlreadyPaid ||
          existing.bill.linkedExpenseRecordId == null ||
          allowAdditionalPaymentWhenPaid;
      final expenseRecordId = shouldInsertExpense
          ? await _insertLinkedBillExpense(
              _BillPaymentExpense(
                workspaceId: existing.record.workspaceId,
                categoryId: existing.record.categoryId,
                billRecordId: billRecordId,
                expenseTitle: resolvedExpenseTitle,
                description: description,
                amountMinor: effectiveAmountMinor,
                currencyCode: existing.bill.currencyCode,
                transactionDate: paidAtUtc,
                paymentMethod: paymentMethod ?? 'bank_transfer',
                expenseCategory: _expenseCategoryForUtilityType(existing.bill.utilityType),
                linkedAssetRecordId:
                    linkedAssetRecordId ?? existing.bill.linkedAssetRecordId,
              ),
            )
          : existing.bill.linkedExpenseRecordId!;

      final latestExpense = await _getLatestLinkedExpense(billRecordId);
      final latestPaidAtUtc = latestExpense?.transactionDate.toUtc() ?? paidAtUtc;
      final latestExpenseRecordId = latestExpense?.recordId ?? expenseRecordId;

      final companion = _buildPaidBillCompanion(
        bill: existing.bill,
        paidDay: paidDay,
        priorLatestPaidAtUtc: priorLatestPaidAtUtc,
        latestPaidAtUtc: latestPaidAtUtc,
        latestExpenseRecordId: latestExpenseRecordId,
        updatedAmountDueMinor: (!existing.bill.isRecurring &&
                !wasAlreadyPaid &&
                amountMinor != null)
            ? effectiveAmountMinor
            : null,
      );
      final nowUtc = DateTime.now().toUtc();
      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(companion);
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(nowUtc)),
      );

      final dueDateAdvanced =
          companion.dueDate.present && companion.dueDate.value != existing.bill.dueDate;
      if (!existing.bill.isRecurring || dueDateAdvanced) {
        await _completePendingBillDueTasks(billRecordId, nowUtc);
      }

      return (await getBillById(billRecordId))!;
    });
  }

  @override
  Future<RecordWithBill> startNewBillCycle({
    required String billRecordId,
    required int amountDueMinor,
    DateTime? dueDate,
    DateTime? billingPeriodStart,
    DateTime? billingPeriodEnd,
  }) async {
    if (amountDueMinor <= 0) {
      throw ArgumentError.value(
        amountDueMinor,
        'amountDueMinor',
        'Must be greater than zero',
      );
    }
    final normalizedPeriodStart = _normalizeCalendarDate(billingPeriodStart);
    final normalizedPeriodEnd = _normalizeCalendarDate(billingPeriodEnd);
    _validateBillingPeriod(normalizedPeriodStart, normalizedPeriodEnd);

    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) {
        throw ArgumentError('Bill with record ID $billRecordId not found');
      }
      if (existing.bill.isPaused || existing.bill.isCancelled) {
        throw StateError(
          'Cannot start a new cycle for ${existing.bill.paymentStatus} bill "$billRecordId"; resume it first.',
        );
      }

      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(
        BillsCompanion(
          amountDueMinor: Value(amountDueMinor),
          dueDate: Value(_normalizeCalendarDate(dueDate)),
          billingPeriodStart: Value(normalizedPeriodStart),
          billingPeriodEnd: Value(normalizedPeriodEnd),
          paymentStatus: const Value('unpaid'),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(DateTime.now().toUtc())),
      );

      return (await getBillById(billRecordId))!;
    });
  }

  Future<ExpenseEntity?> _getLatestLinkedExpense(String billRecordId) async {
    final row = await (_db.select(_db.records).join([
      innerJoin(_db.expenses, _db.expenses.recordId.equalsExp(_db.records.id)),
    ])
          ..where(_db.records.recordType.equals('expense'))
          ..where(_db.records.deletedAt.isNull())
          ..where(_db.expenses.linkedBillRecordId.equals(billRecordId))
          ..orderBy([
            OrderingTerm(expression: _db.expenses.transactionDate, mode: OrderingMode.desc),
            OrderingTerm(expression: _db.records.createdAt, mode: OrderingMode.desc),
          ])
          ..limit(1))
        .getSingleOrNull();
    return row?.readTable(_db.expenses);
  }

  BillsCompanion _buildPaidBillCompanion({
    required BillItem bill,
    required DateTime paidDay,
    required DateTime? priorLatestPaidAtUtc,
    required DateTime latestPaidAtUtc,
    required String latestExpenseRecordId,
    int? updatedAmountDueMinor,
  }) {
    if (!bill.isRecurring) {
      return BillsCompanion(
        paymentStatus: const Value('paid'),
        paidAt: Value(latestPaidAtUtc),
        linkedExpenseRecordId: Value(latestExpenseRecordId),
        amountDueMinor: updatedAmountDueMinor != null
            ? Value(updatedAmountDueMinor)
            : const Value.absent(),
      );
    }

    final cycle = bill.recurrenceCycleEnum;
    final isSameOrOlderThanPriorPayment = priorLatestPaidAtUtc != null &&
        !paidDay.isAfter(_calendarDate(priorLatestPaidAtUtc));
    DateTime? nextDue = bill.dueDate;
    DateTime? nextPeriodStart = bill.billingPeriodStart;
    DateTime? nextPeriodEnd = bill.billingPeriodEnd;

    if (bill.dueDate != null) {
      final dueDay = _calendarDate(bill.dueDate!);
      final prevDueDay = _calendarDate(cycle.previousDate(dueDay));
      final isPriorCycleBackfill = !cycle.advanceDate(paidDay).isAfter(dueDay);
      final isCurrentCycleAlreadyPaid = priorLatestPaidAtUtc != null &&
          !_calendarDate(priorLatestPaidAtUtc).isBefore(prevDueDay) &&
          paidDay.isBefore(dueDay);

      if (!isSameOrOlderThanPriorPayment &&
          !isPriorCycleBackfill &&
          !isCurrentCycleAlreadyPaid) {
        var cyclesAdvanced = 0;
        do {
          nextDue = cycle.advanceDate(nextDue!);
          nextPeriodStart =
              nextPeriodStart != null ? cycle.advanceDate(nextPeriodStart) : null;
          nextPeriodEnd =
              nextPeriodEnd != null ? cycle.advanceDate(nextPeriodEnd) : null;
          cyclesAdvanced++;
        } while (!_calendarDate(nextDue).isAfter(paidDay) &&
            cyclesAdvanced < maxAutoLogCyclesPerRun);
      }
    } else if (!isSameOrOlderThanPriorPayment) {
      nextPeriodStart =
          nextPeriodStart != null ? cycle.advanceDate(nextPeriodStart) : null;
      nextPeriodEnd =
          nextPeriodEnd != null ? cycle.advanceDate(nextPeriodEnd) : null;
    }

    return BillsCompanion(
      paymentStatus: const Value('unpaid'),
      dueDate: Value(nextDue),
      billingPeriodStart: Value(nextPeriodStart),
      billingPeriodEnd: Value(nextPeriodEnd),
      paidAt: Value(latestPaidAtUtc),
      linkedExpenseRecordId: Value(latestExpenseRecordId),
    );
  }

  @override
  Future<int> processDueSubscriptions(String workspaceId, {DateTime? now}) async {
    final referenceDate = now ?? DateTime.now();
    final referenceDay = _calendarDate(referenceDate);
    final updatedAtUtc = referenceDate.toUtc();

    return _db.transaction(() async {
      final candidateQuery = _db.select(_db.records).join([
        innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
      ])
        ..where(_db.records.workspaceId.equals(workspaceId))
        ..where(_db.records.recordType.equals('bill'))
        ..where(_db.records.deletedAt.isNull())
        ..where(_db.bills.autoLogPayment.equals(true))
        ..where(_db.bills.recurrenceCycle.isNotNull())
        ..where(_db.bills.paymentStatus.isIn(['unpaid', 'overdue']))
        ..where(_db.bills.dueDate.isNotNull());

      final rows = await candidateQuery.get();
      var totalNewlyLogged = 0;

      for (final row in rows) {
        final rec = row.readTable(_db.records);
        final billEntity = row.readTable(_db.bills);
        final cycle = BillRecurrenceCycle.fromString(billEntity.recurrenceCycle);
        if (!cycle.isRecurring || billEntity.dueDate == null) continue;

        totalNewlyLogged += await _processSingleDueBill(
          rec: rec,
          billEntity: billEntity,
          cycle: cycle,
          referenceDay: referenceDay,
          updatedAtUtc: updatedAtUtc,
        );
      }

      await _generateUpcomingBillDueTasks(
        workspaceId: workspaceId,
        todayUtc: referenceDay,
        nowUtc: updatedAtUtc,
      );

      return totalNewlyLogged;
    });
  }

  Future<void> _generateUpcomingBillDueTasks({
    required String workspaceId,
    required DateTime todayUtc,
    required DateTime nowUtc,
  }) async {
    final reminderQuery = _db.select(_db.records).join([
      innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
    ])
      ..where(_db.records.workspaceId.equals(workspaceId))
      ..where(_db.records.recordType.equals('bill'))
      ..where(_db.records.deletedAt.isNull())
      ..where(_db.bills.taskReminderEnabled.equals(true))
      ..where(_db.bills.recurrenceCycle.isNotNull())
      ..where(_db.bills.paymentStatus.isIn(const ['unpaid', 'overdue']))
      ..where(_db.bills.dueDate.isNotNull());

    final rows = await reminderQuery.get();
    for (final row in rows) {
      final rec = row.readTable(_db.records);
      final billEntity = row.readTable(_db.bills);
      final cycle = BillRecurrenceCycle.fromString(billEntity.recurrenceCycle);
      if (!cycle.isRecurring || billEntity.dueDate == null) continue;

      final dueUtc = _calendarDate(billEntity.dueDate!.toUtc());
      if (dueUtc.difference(todayUtc).inDays > billEntity.taskReminderDaysBefore) {
        continue;
      }

      final existingTasks = await (_db.select(_db.tasks).join([
        innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
      ])
            ..where(
              _db.records.recordType.equals('task') &
                  _db.records.deletedAt.isNull() &
                  _db.tasks.taskKind.equals(TaskItem.billDueKind) &
                  _db.tasks.linkedBillRecordId.equals(billEntity.recordId) &
                  _db.tasks.status.isIn(const ['pending', 'in_progress']),
            )
            ..limit(1))
          .get();

      final overdue = dueUtc.isBefore(todayUtc);
      if (existingTasks.isNotEmpty) {
        final task = existingTasks.single.readTable(_db.tasks);
        // Escalate once without downgrading a manually urgent task.
        if (overdue && (task.priority == 'medium' || task.priority == 'low')) {
          await (_db.update(_db.tasks)..where((t) => t.recordId.equals(task.recordId)))
              .write(const TasksCompanion(priority: Value('high')));
          await (_db.update(_db.records)..where((r) => r.id.equals(task.recordId)))
              .write(RecordsCompanion(updatedAt: Value(nowUtc)));
        }
        continue;
      }

      final taskRecordId = _uuid.v4();
      await _db.into(_db.records).insert(
            RecordsCompanion(
              id: Value(taskRecordId),
              workspaceId: Value(workspaceId),
              categoryId: Value(rec.categoryId),
              recordType: const Value('task'),
              title: Value('Pay ${rec.title}'),
              status: const Value('active'),
              createdAt: Value(nowUtc),
              updatedAt: Value(nowUtc),
            ),
          );
      await _db.into(_db.tasks).insert(
            TasksCompanion(
              recordId: Value(taskRecordId),
              dueDate: Value(billEntity.dueDate),
              priority: Value(overdue ? 'high' : 'medium'),
              status: const Value('pending'),
              taskKind: const Value(TaskItem.billDueKind),
              linkedBillRecordId: Value(billEntity.recordId),
            ),
          );
    }
  }

  Future<void> _completePendingBillDueTasks(String billRecordId, DateTime now) async {
    final rows = await (_db.select(_db.tasks).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.tasks.taskKind.equals(TaskItem.billDueKind) &
                _db.tasks.linkedBillRecordId.equals(billRecordId) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();
    if (rows.isEmpty) return;

    final taskIds = rows.map((r) => r.readTable(_db.tasks).recordId).toList();
    await (_db.update(_db.tasks)..where((t) => t.recordId.isIn(taskIds))).write(
      TasksCompanion(
        status: const Value('completed'),
        completedAt: Value(now),
      ),
    );
    await (_db.update(_db.records)
          ..where((r) => r.id.isIn(taskIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  Future<void> _cancelPendingBillDueTasks(String billRecordId, DateTime now) async {
    final rows = await (_db.select(_db.tasks).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.tasks.taskKind.equals(TaskItem.billDueKind) &
                _db.tasks.linkedBillRecordId.equals(billRecordId) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();
    if (rows.isEmpty) return;

    final taskIds = rows.map((r) => r.readTable(_db.tasks).recordId).toList();
    await (_db.update(_db.tasks)..where((t) => t.recordId.isIn(taskIds))).write(
      const TasksCompanion(status: Value('cancelled')),
    );
    await (_db.update(_db.records)
          ..where((r) => r.id.isIn(taskIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  Future<void> _syncPendingBillDueTasks({
    required String billRecordId,
    required String previousBillTitle,
    required String newBillTitle,
    required DateTime newDueDate,
    required DateTime todayUtc,
    required DateTime now,
  }) async {
    final rows = await (_db.select(_db.tasks).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.tasks.taskKind.equals(TaskItem.billDueKind) &
                _db.tasks.linkedBillRecordId.equals(billRecordId) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();
    if (rows.isEmpty) return;

    final defaultOldTitle = 'Pay $previousBillTitle';
    final defaultNewTitle = 'Pay $newBillTitle';
    final newPriority = newDueDate.isBefore(todayUtc) ? 'high' : 'medium';

    for (final row in rows) {
      final taskRec = row.readTable(_db.records);
      await (_db.update(_db.tasks)..where((t) => t.recordId.equals(taskRec.id))).write(
        TasksCompanion(
          dueDate: Value(newDueDate),
          priority: Value(newPriority),
        ),
      );
      await (_db.update(_db.records)
            ..where((r) => r.id.equals(taskRec.id) & r.deletedAt.isNull()))
          .write(
        RecordsCompanion(
          title: taskRec.title == defaultOldTitle ? Value(defaultNewTitle) : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<int> _processSingleDueBill({
    required RecordEntity rec,
    required BillEntity billEntity,
    required BillRecurrenceCycle cycle,
    required DateTime referenceDay,
    required DateTime updatedAtUtc,
  }) async {
    var cycleDueDate = _calendarDate(billEntity.dueDate!.toUtc());
    if (cycleDueDate.isAfter(referenceDay)) return 0;

    final existingExpenses = await (_db.select(_db.expenses).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.expenses.recordId)),
    ])
          ..where(_db.expenses.linkedBillRecordId.equals(rec.id))
          ..where(_db.records.deletedAt.isNull()))
        .get();

    final loggedExpenseDays = [
      for (final r in existingExpenses)
        _calendarDate(r.readTable(_db.expenses).transactionDate.toUtc()),
    ];

    var periodStart = _normalizeCalendarDate(billEntity.billingPeriodStart?.toUtc());
    var periodEnd = _normalizeCalendarDate(billEntity.billingPeriodEnd?.toUtc());
    String? lastExpenseId;
    DateTime? lastLoggedDueDate;
    var cyclesProcessed = 0;
    var newlyLogged = 0;
    final expenseCategory = _expenseCategoryForUtilityType(billEntity.utilityType);

    while (!cycleDueDate.isAfter(referenceDay) && cyclesProcessed < maxAutoLogCyclesPerRun) {
      final dateKey = _formatIsoDate(cycleDueDate);
      final prevCycleDay = _calendarDate(cycle.previousDate(cycleDueDate));
      final alreadyPaidInCycle = loggedExpenseDays.any(
        (expDay) => expDay.isAfter(prevCycleDay) && !expDay.isAfter(cycleDueDate),
      );
      if (!alreadyPaidInCycle) {
        final expenseId = await _insertLinkedBillExpense(
          _BillPaymentExpense(
            workspaceId: rec.workspaceId,
            categoryId: rec.categoryId,
            billRecordId: rec.id,
            expenseTitle: 'Paid: ${rec.title}',
            description: 'Auto-logged payment for ${rec.title} (due $dateKey)',
            amountMinor: billEntity.amountDueMinor,
            currencyCode: billEntity.currencyCode,
            transactionDate: cycleDueDate,
            paymentMethod: 'auto_debit',
            expenseCategory: expenseCategory,
            linkedAssetRecordId: billEntity.linkedAssetRecordId,
          ),
        );
        loggedExpenseDays.add(cycleDueDate);
        lastExpenseId = expenseId;
        lastLoggedDueDate = cycleDueDate;
        newlyLogged++;
      }

      cycleDueDate = cycle.advanceDate(cycleDueDate);
      periodStart = periodStart != null ? cycle.advanceDate(periodStart) : null;
      periodEnd = periodEnd != null ? cycle.advanceDate(periodEnd) : null;
      cyclesProcessed++;
    }

    if (cyclesProcessed == 0) return 0;

    await (_db.update(_db.bills)..where((b) => b.recordId.equals(rec.id))).write(
      BillsCompanion(
        dueDate: Value(cycleDueDate),
        billingPeriodStart: Value(periodStart),
        billingPeriodEnd: Value(periodEnd),
        paymentStatus: const Value('unpaid'),
        paidAt: lastLoggedDueDate != null ? Value(lastLoggedDueDate) : const Value.absent(),
        linkedExpenseRecordId:
            lastExpenseId != null ? Value(lastExpenseId) : const Value.absent(),
      ),
    );
    await (_db.update(_db.records)..where((r) => r.id.equals(rec.id))).write(
      RecordsCompanion(updatedAt: Value(updatedAtUtc)),
    );
    await _completePendingBillDueTasks(rec.id, updatedAtUtc);

    return newlyLogged;
  }

  @override
  Future<RecordWithBill> pauseSubscription(String billRecordId) async {
    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) {
        throw ArgumentError('Bill with record ID $billRecordId not found');
      }
      final now = DateTime.now().toUtc();
      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(
        const BillsCompanion(paymentStatus: Value('paused')),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(now)),
      );
      await _cancelPendingBillDueTasks(billRecordId, now);
      return (await getBillById(billRecordId))!;
    });
  }

  @override
  Future<RecordWithBill> cancelSubscription(String billRecordId) async {
    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) {
        throw ArgumentError('Bill with record ID $billRecordId not found');
      }
      final now = DateTime.now().toUtc();
      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(
        const BillsCompanion(
          paymentStatus: Value('cancelled'),
          autoLogPayment: Value(false),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(now)),
      );
      await _cancelPendingBillDueTasks(billRecordId, now);
      return (await getBillById(billRecordId))!;
    });
  }

  @override
  Future<RecordWithBill> resumeSubscription({
    required String billRecordId,
    DateTime? nextDueDate,
    bool? autoLogPayment,
  }) async {
    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) {
        throw ArgumentError('Bill with record ID $billRecordId not found');
      }
      final nowLocal = DateTime.now();
      final nowUtc = nowLocal.toUtc();
      final today = _calendarDate(nowLocal);

      DateTime? resolvedDueDate = _normalizeCalendarDate(nextDueDate) ?? existing.bill.dueDate;
      if (nextDueDate == null &&
          resolvedDueDate != null &&
          _calendarDate(resolvedDueDate).isBefore(today)) {
        // Advance forward from today so paused/cancelled months are never back-charged.
        resolvedDueDate = existing.bill.isRecurring
            ? existing.bill.recurrenceCycleEnum.advanceDate(today)
            : today;
      }

      final dueDateChanged = resolvedDueDate != existing.bill.dueDate;
      final effectiveAutoLog = autoLogPayment == null
          ? (resolvedDueDate == null ? const Value(false) : const Value<bool>.absent())
          : Value(existing.bill.isRecurring && resolvedDueDate != null && autoLogPayment);

      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(
        BillsCompanion(
          paymentStatus: const Value('unpaid'),
          dueDate: Value(resolvedDueDate),
          billingPeriodStart: dueDateChanged ? const Value(null) : const Value.absent(),
          billingPeriodEnd: dueDateChanged ? const Value(null) : const Value.absent(),
          autoLogPayment: effectiveAutoLog,
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(nowUtc)),
      );
      return (await getBillById(billRecordId))!;
    });
  }

  @override
  Stream<List<RecordWithExpense>> watchPaymentHistoryForBill(String billRecordId) {
    final query = _db.select(_db.records).join([
      innerJoin(_db.expenses, _db.expenses.recordId.equalsExp(_db.records.id)),
    ])
      ..where(_db.records.recordType.equals('expense'))
      ..where(_db.records.deletedAt.isNull())
      ..where(_db.expenses.linkedBillRecordId.equals(billRecordId))
      ..orderBy([
        OrderingTerm(expression: _db.expenses.transactionDate, mode: OrderingMode.desc),
        OrderingTerm(expression: _db.records.createdAt, mode: OrderingMode.desc),
      ]);

    return query.watch().map((rows) {
      return rows.map((row) {
        final rec = row.readTable(_db.records);
        final exp = row.readTable(_db.expenses);
        return RecordWithExpense(
          record: Record(
            id: rec.id,
            workspaceId: rec.workspaceId,
            categoryId: rec.categoryId,
            recordType: rec.recordType,
            title: rec.title,
            description: rec.description,
            status: rec.status,
            createdAt: rec.createdAt.toUtc(),
            updatedAt: rec.updatedAt.toUtc(),
            archivedAt: rec.archivedAt?.toUtc(),
            deletedAt: rec.deletedAt?.toUtc(),
          ),
          expense: ExpenseItem(
            recordId: exp.recordId,
            amountMinor: exp.amountMinor,
            currencyCode: exp.currencyCode,
            transactionDate: exp.transactionDate.toUtc(),
            paymentMethod: exp.paymentMethod,
            expenseCategory: exp.expenseCategory,
            linkedAssetRecordId: exp.linkedAssetRecordId,
            linkedTaskRecordId: exp.linkedTaskRecordId,
            linkedBillRecordId: exp.linkedBillRecordId,
            odometerReading: exp.odometerReading,
          ),
        );
      }).toList();
    });
  }

  @override
  Future<RecordWithBill?> deleteBillPaymentLog({
    required String billRecordId,
    required String expenseRecordId,
  }) async {
    return _db.transaction(() async {
      final existing = await getBillById(billRecordId);
      if (existing == null) return null;

      final targetRow = await (_db.select(_db.records).join([
        innerJoin(_db.expenses, _db.expenses.recordId.equalsExp(_db.records.id)),
      ])
            ..where(_db.records.id.equals(expenseRecordId))
            ..where(_db.records.recordType.equals('expense'))
            ..where(_db.records.deletedAt.isNull())
            ..where(_db.expenses.linkedBillRecordId.equals(billRecordId))
            ..limit(1))
          .getSingleOrNull();

      if (targetRow == null) return existing;

      final deletedExpense = targetRow.readTable(_db.expenses);
      final nowUtc = DateTime.now().toUtc();

      await (_db.update(_db.records)..where((r) => r.id.equals(expenseRecordId))).write(
        RecordsCompanion(
          deletedAt: Value(nowUtc),
          updatedAt: Value(nowUtc),
        ),
      );

      final remainingLatest = await _getLatestLinkedExpense(billRecordId);
      final bill = existing.bill;

      DateTime? updatedDueDate = bill.dueDate;
      DateTime? updatedPeriodStart = bill.billingPeriodStart;
      DateTime? updatedPeriodEnd = bill.billingPeriodEnd;

      if (bill.isRecurring && bill.dueDate != null) {
        final cycle = bill.recurrenceCycleEnum;
        final deletedDay = _calendarDate(deletedExpense.transactionDate.toUtc());
        final dueDay = _calendarDate(bill.dueDate!);
        final prevDueDay = _calendarDate(cycle.previousDate(dueDay));
        final prevPrevDueDay = _calendarDate(cycle.previousDate(prevDueDay));

        final shouldRollbackCycle = remainingLatest == null
            ? deletedDay.isAfter(prevPrevDueDay)
            : () {
                final remainingDay = _calendarDate(remainingLatest.transactionDate.toUtc());
                return deletedDay.isAfter(remainingDay) && !remainingDay.isAfter(prevPrevDueDay);
              }();

        if (shouldRollbackCycle) {
          updatedDueDate = cycle.previousDate(bill.dueDate!);
          updatedPeriodStart = bill.billingPeriodStart != null
              ? cycle.previousDate(bill.billingPeriodStart!)
              : null;
          updatedPeriodEnd = bill.billingPeriodEnd != null
              ? cycle.previousDate(bill.billingPeriodEnd!)
              : null;
        }
      }

      final shouldRevertOneTimeToUnpaid = !bill.isRecurring &&
          !bill.isPaused &&
          !bill.isCancelled &&
          (remainingLatest == null ||
              (bill.paymentStatus == BillPaymentStatus.paid.value &&
                  deletedExpense.recordId == bill.linkedExpenseRecordId));

      await (_db.update(_db.bills)..where((b) => b.recordId.equals(billRecordId))).write(
        BillsCompanion(
          paymentStatus: shouldRevertOneTimeToUnpaid
              ? const Value('unpaid')
              : const Value.absent(),
          dueDate: Value(updatedDueDate),
          billingPeriodStart: Value(updatedPeriodStart),
          billingPeriodEnd: Value(updatedPeriodEnd),
          paidAt: Value(remainingLatest?.transactionDate.toUtc()),
          linkedExpenseRecordId: Value(remainingLatest?.recordId),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(billRecordId))).write(
        RecordsCompanion(updatedAt: Value(nowUtc)),
      );

      return getBillById(billRecordId);
    });
  }

  @override
  Future<RecordWithBill?> getBillById(String recordId) async {
    final assetRecordTable = _db.alias(_db.records, 'asset_rec');
    final expenseRecordTable = _db.alias(_db.records, 'expense_rec');

    final query = _db.select(_db.records).join([
      innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
      leftOuterJoin(_db.categories, _db.categories.id.equalsExp(_db.records.categoryId)),
      leftOuterJoin(
        assetRecordTable,
        assetRecordTable.id.equalsExp(_db.bills.linkedAssetRecordId) &
            assetRecordTable.deletedAt.isNull(),
      ),
      leftOuterJoin(
        expenseRecordTable,
        expenseRecordTable.id.equalsExp(_db.bills.linkedExpenseRecordId) &
            expenseRecordTable.deletedAt.isNull(),
      ),
    ])
      ..where(_db.records.id.equals(recordId))
      ..where(_db.records.deletedAt.isNull());

    final row = await query.getSingleOrNull();
    if (row == null) return null;

    return _mapRowToRecordWithBill(row, assetRecordTable, expenseRecordTable);
  }

  @override
  Stream<List<RecordWithBill>> watchBillsByWorkspace(
    String workspaceId, {
    String? paymentStatus,
    String? utilityType,
  }) {
    final assetRecordTable = _db.alias(_db.records, 'asset_rec');
    final expenseRecordTable = _db.alias(_db.records, 'expense_rec');

    final query = _db.select(_db.records).join([
      innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
      leftOuterJoin(_db.categories, _db.categories.id.equalsExp(_db.records.categoryId)),
      leftOuterJoin(
        assetRecordTable,
        assetRecordTable.id.equalsExp(_db.bills.linkedAssetRecordId) &
            assetRecordTable.deletedAt.isNull(),
      ),
      leftOuterJoin(
        expenseRecordTable,
        expenseRecordTable.id.equalsExp(_db.bills.linkedExpenseRecordId) &
            expenseRecordTable.deletedAt.isNull(),
      ),
    ])
      ..where(_db.records.workspaceId.equals(workspaceId))
      ..where(_db.records.recordType.equals('bill'))
      ..where(_db.records.deletedAt.isNull());

    if (paymentStatus != null) {
      query.where(_db.bills.paymentStatus.equals(paymentStatus));
    }

    if (utilityType != null) {
      query.where(_db.bills.utilityType.equals(utilityType));
    }

    query.orderBy([
      OrderingTerm(expression: _db.bills.dueDate, mode: OrderingMode.asc),
      OrderingTerm(expression: _db.records.createdAt, mode: OrderingMode.desc),
    ]);

    return query.watch().map((rows) =>
        rows.map((row) => _mapRowToRecordWithBill(row, assetRecordTable, expenseRecordTable)).toList());
  }

  @override
  Stream<List<RecordWithBill>> watchUpcomingBillsByWorkspace(
    String workspaceId, {
    Duration window = const Duration(days: 30),
  }) {
    final assetRecordTable = _db.alias(_db.records, 'asset_rec');
    final expenseRecordTable = _db.alias(_db.records, 'expense_rec');
    final cutoff = _calendarDate(DateTime.now()).add(window);

    final query = _db.select(_db.records).join([
      innerJoin(_db.bills, _db.bills.recordId.equalsExp(_db.records.id)),
      leftOuterJoin(_db.categories, _db.categories.id.equalsExp(_db.records.categoryId)),
      leftOuterJoin(
        assetRecordTable,
        assetRecordTable.id.equalsExp(_db.bills.linkedAssetRecordId) &
            assetRecordTable.deletedAt.isNull(),
      ),
      leftOuterJoin(
        expenseRecordTable,
        expenseRecordTable.id.equalsExp(_db.bills.linkedExpenseRecordId) &
            expenseRecordTable.deletedAt.isNull(),
      ),
    ])
      ..where(_db.records.workspaceId.equals(workspaceId))
      ..where(_db.records.recordType.equals('bill'))
      ..where(_db.records.deletedAt.isNull())
      ..where(_db.bills.paymentStatus.isIn(['unpaid', 'overdue']))
      ..where(_db.bills.dueDate.isNull() | _db.bills.dueDate.isSmallerOrEqualValue(cutoff));

    query.orderBy([
      OrderingTerm(expression: _db.bills.dueDate, mode: OrderingMode.asc),
    ]);

    return query.watch().map((rows) =>
        rows.map((row) => _mapRowToRecordWithBill(row, assetRecordTable, expenseRecordTable)).toList());
  }

  @override
  Stream<int> watchTotalUnpaidBillsAmount(String workspaceId) {
    final billsTable = _db.bills;
    final recordsTable = _db.records;

    final query = _db.selectOnly(billsTable).join([
      innerJoin(recordsTable, recordsTable.id.equalsExp(billsTable.recordId)),
    ]);

    final sumAmount = billsTable.amountDueMinor.sum();
    query.addColumns([sumAmount]);
    query.where(
      recordsTable.workspaceId.equals(workspaceId) &
          recordsTable.recordType.equals('bill') &
          recordsTable.deletedAt.isNull() &
          billsTable.paymentStatus.isIn(['unpaid', 'overdue']),
    );

    return query.watchSingleOrNull().map((row) {
      if (row == null) return 0;
      return row.read(sumAmount) ?? 0;
    });
  }

  @override
  Stream<Map<String, int>> watchTotalUnpaidBillsByCurrency(String workspaceId) {
    final billsTable = _db.bills;
    final recordsTable = _db.records;

    final query = _db.selectOnly(billsTable).join([
      innerJoin(recordsTable, recordsTable.id.equalsExp(billsTable.recordId)),
    ]);

    final sumAmount = billsTable.amountDueMinor.sum();
    query
      ..addColumns([billsTable.currencyCode, sumAmount])
      ..where(
        recordsTable.workspaceId.equals(workspaceId) &
            recordsTable.recordType.equals('bill') &
            recordsTable.deletedAt.isNull() &
            billsTable.paymentStatus.isIn(['unpaid', 'overdue']),
      )
      ..groupBy([billsTable.currencyCode]);

    return query.watch().map(
          (rows) => CurrencyFormatter.sumByCurrency(
            rows.map(
              (row) => (
                currencyCode: row.read(billsTable.currencyCode),
                amountMinor: row.read(sumAmount) ?? 0,
              ),
            ),
          ),
        );
  }

  @override
  Future<void> softDeleteBillRecord(String recordId) async {
    await _db.transaction(() async {
      final now = DateTime.now().toUtc();
      await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
        RecordsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      await _cancelPendingBillDueTasks(recordId, now);
    });
  }

  RecordWithBill _mapRowToRecordWithBill(
    TypedResult row,
    $RecordsTable assetRecordTable,
    $RecordsTable expenseRecordTable,
  ) {
    final rec = row.readTable(_db.records);
    final billEntity = row.readTable(_db.bills);
    final categoryEntity = row.readTableOrNull(_db.categories);
    final assetRecordEntity = row.readTableOrNull(assetRecordTable);
    final expenseRecordEntity = row.readTableOrNull(expenseRecordTable);

    return RecordWithBill(
      record: Record(
        id: rec.id,
        workspaceId: rec.workspaceId,
        categoryId: rec.categoryId,
        recordType: rec.recordType,
        title: rec.title,
        description: rec.description,
        status: rec.status,
        createdAt: rec.createdAt,
        updatedAt: rec.updatedAt,
        archivedAt: rec.archivedAt,
        deletedAt: rec.deletedAt,
      ),
      bill: BillItem(
        recordId: billEntity.recordId,
        utilityType: billEntity.utilityType,
        providerName: billEntity.providerName,
        accountNumber: billEntity.accountNumber,
        billingPeriodStart: billEntity.billingPeriodStart?.toUtc(),
        billingPeriodEnd: billEntity.billingPeriodEnd?.toUtc(),
        dueDate: billEntity.dueDate?.toUtc(),
        amountDueMinor: billEntity.amountDueMinor,
        currencyCode: billEntity.currencyCode,
        paymentStatus: billEntity.paymentStatus,
        paidAt: billEntity.paidAt?.toUtc(),
        recurrenceCycle: billEntity.recurrenceCycle,
        autoLogPayment: billEntity.autoLogPayment,
        taskReminderEnabled: billEntity.taskReminderEnabled,
        taskReminderDaysBefore: billEntity.taskReminderDaysBefore,
        linkedAssetRecordId: billEntity.linkedAssetRecordId,
        linkedExpenseRecordId: billEntity.linkedExpenseRecordId,
      ),
      category: categoryEntity != null
          ? Category(
              id: categoryEntity.id,
              workspaceId: categoryEntity.workspaceId,
              name: categoryEntity.name,
              iconKey: categoryEntity.iconKey,
              colorHex: categoryEntity.colorHex,
              isSystem: categoryEntity.isSystem,
              parentCategoryId: categoryEntity.parentCategoryId,
              createdAt: categoryEntity.createdAt.toUtc(),
              archivedAt: categoryEntity.archivedAt?.toUtc(),
            )
          : null,
      linkedAssetRecord: assetRecordEntity != null
          ? Record(
              id: assetRecordEntity.id,
              workspaceId: assetRecordEntity.workspaceId,
              categoryId: assetRecordEntity.categoryId,
              recordType: assetRecordEntity.recordType,
              title: assetRecordEntity.title,
              description: assetRecordEntity.description,
              status: assetRecordEntity.status,
              createdAt: assetRecordEntity.createdAt,
              updatedAt: assetRecordEntity.updatedAt,
              archivedAt: assetRecordEntity.archivedAt,
              deletedAt: assetRecordEntity.deletedAt,
            )
          : null,
      linkedExpenseRecord: expenseRecordEntity != null
          ? Record(
              id: expenseRecordEntity.id,
              workspaceId: expenseRecordEntity.workspaceId,
              categoryId: expenseRecordEntity.categoryId,
              recordType: expenseRecordEntity.recordType,
              title: expenseRecordEntity.title,
              description: expenseRecordEntity.description,
              status: expenseRecordEntity.status,
              createdAt: expenseRecordEntity.createdAt,
              updatedAt: expenseRecordEntity.updatedAt,
              archivedAt: expenseRecordEntity.archivedAt,
              deletedAt: expenseRecordEntity.deletedAt,
            )
          : null,
    );
  }
}
