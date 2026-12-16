import '../../records/domain/record.dart';
import 'expense_item.dart';

typedef PmsSchedule = ({int targetMileage, DateTime dueDate});

/// Keep the reminder and vehicle targets together. A historical service or
/// a proposal that moves either target backwards cannot replace the schedule.
PmsSchedule? nextPmsForService(Asset asset, int mileage, DateTime serviceDate) {
  if (asset.odometerReading != null && mileage < asset.odometerReading!) return null;

  final targetMileage = mileage + (asset.pmsDistanceIntervalKm ?? 5000);
  final dueDate = _addCalendarMonths(serviceDate, asset.pmsTimeIntervalMonths ?? 6);
  final previousMileage = asset.nextPmsOdometerTarget;
  final previousDate = asset.nextPmsDueDate;
  if ((previousMileage != null && targetMileage < previousMileage) ||
      (previousDate != null && dueDate.isBefore(previousDate)) ||
      (previousMileage == targetMileage && previousDate?.isAtSameMomentAs(dueDate) == true)) {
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

  /// Creates and links a reminder and advances the vehicle targets atomically.
  /// Returns false if the confirmed schedule is stale or already applied.
  Future<bool> scheduleNextPms(String expenseRecordId, PmsSchedule confirmed);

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
  Stream<int> watchTotalExpensesByAsset(String assetRecordId);

  /// Watches total accumulated expenses in minor units across the entire workspace.
  Stream<int> watchTotalWorkspaceExpenses(String workspaceId);
}
