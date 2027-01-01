import '../../records/domain/record.dart';
import 'expense_item.dart';

typedef PmsSchedule = ({int targetMileage, DateTime dueDate});
typedef PmsMaintenanceAnchor = ({int odometerReading, DateTime serviceDate});

/// Keep the reminder and vehicle targets together.
/// When no prior maintenance log exists yet ([latestMaintenanceLog] is null),
/// the first recorded service establishes the schedule even if it is below the
/// vehicle's initial unlogged odometer or baseline targets.
/// Once at least one maintenance log exists, an older/lower-mileage log or a
/// proposal that moves either target backwards cannot replace the schedule.
PmsSchedule? nextPmsForService(
  Asset asset,
  int mileage,
  DateTime serviceDate, {
  PmsMaintenanceAnchor? latestMaintenanceLog,
}) {
  final targetMileage = mileage + (asset.pmsDistanceIntervalKm ?? 5000);
  final dueDate = _addCalendarMonths(serviceDate, asset.pmsTimeIntervalMonths ?? 6);

  if (latestMaintenanceLog == null) {
    return (targetMileage: targetMileage, dueDate: dueDate);
  }

  final localService = serviceDate.toLocal();
  final localLatest = latestMaintenanceLog.serviceDate.toLocal();
  final serviceDay = DateTime(localService.year, localService.month, localService.day);
  final latestDay = DateTime(localLatest.year, localLatest.month, localLatest.day);
  if (mileage < latestMaintenanceLog.odometerReading || serviceDay.isBefore(latestDay)) {
    return null;
  }

  final previousMileage = asset.nextPmsOdometerTarget;
  final previousDate = asset.nextPmsDueDate;
  final localDue = dueDate.toLocal();
  final dueDay = DateTime(localDue.year, localDue.month, localDue.day);
  final localPrev = previousDate?.toLocal();
  final prevDay = localPrev == null
      ? null
      : DateTime(localPrev.year, localPrev.month, localPrev.day);
  if ((previousMileage != null && targetMileage < previousMileage) ||
      (prevDay != null && dueDay.isBefore(prevDay)) ||
      (previousMileage == targetMileage && prevDay == dueDay)) {
    return null;
  }
  return (targetMileage: targetMileage, dueDate: dueDate);
}

DateTime _addCalendarMonths(DateTime from, int months) {
  final targetYear = from.year + (from.month + months - 1) ~/ 12;
  final targetMonth = (from.month + months - 1) % 12 + 1;
  final maxDays = DateTime(targetYear, targetMonth + 1, 0).day;
  final targetDay = from.day > maxDays ? maxDays : from.day;
  return DateTime(targetYear, targetMonth, targetDay, from.hour, from.minute, from.second);
}

/// Abstract contract for Expense persistence and aggregation operations.
abstract class ExpenseRepository {
  /// Atomically creates a universal record and its linked specialized expense.
  Future<void> createExpenseRecord({
    required Record record,
    required ExpenseItem expense,
  });

  /// Atomically updates an existing expense record and synchronizes any affected
  /// linked bills (payment history, paidAt, linkedExpenseRecordId, status) and
  /// linked vehicle odometer readings.
  Future<void> updateExpenseRecord({
    required Record record,
    required ExpenseItem expense,
  });

  /// Returns the latest active maintenance log with an odometer reading for [assetRecordId],
  /// optionally excluding [excludeExpenseRecordId].
  Future<PmsMaintenanceAnchor?> getLatestMaintenanceAnchor(
    String assetRecordId, {
    String? excludeExpenseRecordId,
  });

  /// Returns true if an active maintenance expense for [assetRecordId] was
  /// recorded after [taskCreatedAt], excluding any expense linked to
  /// [taskRecordId] as the originating log that created the reminder.
  Future<bool> hasMaintenanceLogForPmsTask({
    required String assetRecordId,
    required String taskRecordId,
    required DateTime taskCreatedAt,
  });

  /// Creates and links a reminder and advances the vehicle targets atomically.
  /// Returns false if the confirmed schedule is stale or already applied.
  Future<bool> scheduleNextPms(
    String expenseRecordId,
    PmsSchedule confirmed, {
    int? expectedAssetNextPmsOdometerTarget,
    DateTime? expectedAssetNextPmsDueDate,
    bool checkConcurrentAssetTargetChange = false,
  });

  /// Links an existing active task record to an active expense record atomically.
  Future<void> linkTaskToExpense({
    required String expenseRecordId,
    required String taskRecordId,
  });

  /// Soft deletes an expense record by setting its `deletedAt` timestamp.
  ///
  /// Optionally soft-deletes linked active task records ([linkedTaskRecordIdsToDelete])
  /// and clears the linked asset's `nextPmsOdometerTarget` / `nextPmsDueDate`
  /// ([clearAssetNextPmsTarget]) when no other active pending `Next PMS` tasks remain.
  Future<void> softDeleteExpense(
    String recordId, {
    List<String> linkedTaskRecordIdsToDelete = const [],
    bool clearAssetNextPmsTarget = false,
  });

  /// Watches expenses for a workspace reactively with optional category, asset, or task filters.
  Stream<List<RecordWithExpense>> watchExpensesByWorkspace(
    String workspaceId, {
    String? category,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
  });

  /// Retrieves active expenses for a workspace once with optional filters.
  Future<List<RecordWithExpense>> getExpensesByWorkspace(
    String workspaceId, {
    String? category,
    String? linkedAssetRecordId,
    String? linkedTaskRecordId,
  });

  /// Watches the total accumulated maintenance/expense amount in minor units for a specific asset.
  ///
  /// Warning: sums minor units directly across currencies if mixed; prefer
  /// [watchTotalExpensesByAssetByCurrency] for user-facing totals.
  Stream<int> watchTotalExpensesByAsset(String assetRecordId);

  /// Watches total accumulated maintenance/expense amounts grouped by normalized currency code
  /// for a specific asset.
  Stream<Map<String, int>> watchTotalExpensesByAssetByCurrency(String assetRecordId);

  /// Watches total accumulated expenses in minor units across the entire workspace.
  ///
  /// Warning: sums minor units directly across currencies if mixed; prefer
  /// [watchTotalWorkspaceExpensesByCurrency] for user-facing totals.
  Stream<int> watchTotalWorkspaceExpenses(String workspaceId);

  /// Watches total accumulated expenses grouped by normalized currency code
  /// across the entire workspace.
  Stream<Map<String, int>> watchTotalWorkspaceExpensesByCurrency(String workspaceId);
}
