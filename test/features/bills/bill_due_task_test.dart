import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';

void main() {
  late AppDatabase db;
  late BillRepositoryImpl billRepo;
  late TaskRepositoryImpl taskRepo;
  late RecordRepositoryImpl recordRepo;
  late BackupRepositoryImpl backupRepo;

  const wsId = AppConstants.defaultWorkspaceId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    billRepo = BillRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    backupRepo = BackupRepositoryImpl(db);

    final now = DateTime.now().toUtc();
    await db.into(db.workspaces).insert(
          WorkspacesCompanion.insert(
            id: wsId,
            name: 'Personal',
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<RecordWithBill> createRecurringBill({
    required String id,
    required String title,
    required DateTime dueDate,
    String? recurrenceCycle = 'monthly',
    bool autoLogPayment = false,
    bool taskReminderEnabled = true,
    int taskReminderDaysBefore = 5,
    String paymentStatus = 'unpaid',
  }) {
    final now = DateTime.now().toUtc();
    return billRepo.createBillRecord(
      record: Record(
        id: id,
        workspaceId: wsId,
        recordType: 'bill',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      bill: BillItem(
        recordId: id,
        utilityType: UtilityType.electricity.value,
        dueDate: dueDate,
        amountDueMinor: 250000,
        paymentStatus: paymentStatus,
        recurrenceCycle: recurrenceCycle,
        autoLogPayment: autoLogPayment,
        taskReminderEnabled: taskReminderEnabled,
        taskReminderDaysBefore: taskReminderDaysBefore,
      ),
    );
  }

  group('Bill-due auto-created tasks', () {
    test('creates task within taskReminderDaysBefore and sets high priority when overdue', () async {
      final refNow = DateTime.utc(2026, 6, 10, 9, 0);
      await createRecurringBill(
        id: 'bill-upcoming',
        title: 'Meralco Electric',
        dueDate: DateTime.utc(2026, 6, 15), // 5 days away
        taskReminderDaysBefore: 5,
      );
      await createRecurringBill(
        id: 'bill-overdue',
        title: 'PLDT Fiber',
        dueDate: DateTime.utc(2026, 6, 8), // 2 days overdue
        taskReminderDaysBefore: 5,
      );

      await billRepo.processDueSubscriptions(wsId, now: refNow);

      final tasks = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(tasks.length, 2);

      final upcomingTask = tasks.firstWhere((t) => t.task.linkedBillRecordId == 'bill-upcoming');
      expect(upcomingTask.record.title, 'Pay Meralco Electric');
      expect(upcomingTask.task.taskKind, TaskItem.billDueKind);
      expect(upcomingTask.task.isBillDueTask, isTrue);
      expect(upcomingTask.task.priority, 'medium');

      final overdueTask = tasks.firstWhere((t) => t.task.linkedBillRecordId == 'bill-overdue');
      expect(overdueTask.record.title, 'Pay PLDT Fiber');
      expect(overdueTask.task.priority, 'high');

      await billRepo.processDueSubscriptions(wsId, now: DateTime.utc(2026, 6, 15));
      final onDueDate = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(onDueDate.singleWhere((t) => t.record.id == upcomingTask.record.id).task.priority, 'medium');

      await billRepo.processDueSubscriptions(wsId, now: DateTime.utc(2026, 6, 16));
      final afterDueDate = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(afterDueDate, hasLength(2));
      final escalated = afterDueDate.singleWhere((t) => t.task.linkedBillRecordId == 'bill-upcoming');
      expect(escalated.record.id, upcomingTask.record.id);
      expect(escalated.task.priority, 'high');
    });

    test('does not create task when beyond window, disabled, paused, cancelled, or one-time', () async {
      final refNow = DateTime.utc(2026, 6, 10);

      // Beyond 5-day window (6 days away)
      await createRecurringBill(
        id: 'bill-far',
        title: 'Far Bill',
        dueDate: DateTime.utc(2026, 6, 16),
        taskReminderDaysBefore: 5,
      );
      // Disabled
      await createRecurringBill(
        id: 'bill-disabled',
        title: 'Disabled Reminder Bill',
        dueDate: DateTime.utc(2026, 6, 12),
        taskReminderEnabled: false,
      );
      // Paused
      await createRecurringBill(
        id: 'bill-paused',
        title: 'Paused Bill',
        dueDate: DateTime.utc(2026, 6, 12),
        paymentStatus: 'paused',
      );
      // Cancelled
      await createRecurringBill(
        id: 'bill-cancelled',
        title: 'Cancelled Bill',
        dueDate: DateTime.utc(2026, 6, 12),
        paymentStatus: 'cancelled',
      );
      // One-time bill
      await createRecurringBill(
        id: 'bill-onetime',
        title: 'One-time Bill',
        dueDate: DateTime.utc(2026, 6, 12),
        recurrenceCycle: null,
      );

      await billRepo.processDueSubscriptions(wsId, now: refNow);

      final tasks = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'all');
      expect(tasks, isEmpty);
    });

    test('processDueSubscriptions is idempotent and does not duplicate bill_due tasks', () async {
      final refNow = DateTime.utc(2026, 6, 10);
      await createRecurringBill(
        id: 'bill-idem',
        title: 'Water Bill',
        dueDate: DateTime.utc(2026, 6, 12),
      );

      await billRepo.processDueSubscriptions(wsId, now: refNow);
      await billRepo.processDueSubscriptions(wsId, now: refNow);

      final tasks = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'all');
      expect(tasks.length, 1);
    });

    test('markBillAsPaid auto-completes linked bill_due task', () async {
      final refNow = DateTime.utc(2026, 6, 10);
      await createRecurringBill(
        id: 'bill-pay',
        title: 'Internet Bill',
        dueDate: DateTime.utc(2026, 6, 12),
      );

      await billRepo.processDueSubscriptions(wsId, now: refNow);
      final before = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(before.length, 1);

      await billRepo.markBillAsPaid(
        billRecordId: 'bill-pay',
        paidAt: DateTime.utc(2026, 6, 11),
        amountMinor: 275000,
      );

      final pendingAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(pendingAfter, isEmpty);

      final completedAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'completed');
      expect(completedAfter.length, 1);
      expect(completedAfter.first.task.linkedBillRecordId, 'bill-pay');
      expect(completedAfter.first.task.completedAt, isNotNull);
    });

    test('pause, cancel, disable, and soft-delete auto-cancel linked bill_due tasks', () async {
      final refNow = DateTime.utc(2026, 6, 10);
      await createRecurringBill(
        id: 'bill-pause',
        title: 'Pause Me',
        dueDate: DateTime.utc(2026, 6, 12),
      );
      await createRecurringBill(
        id: 'bill-cancel',
        title: 'Cancel Me',
        dueDate: DateTime.utc(2026, 6, 12),
      );
      final disableItem = await createRecurringBill(
        id: 'bill-disable',
        title: 'Disable Me',
        dueDate: DateTime.utc(2026, 6, 12),
      );
      await createRecurringBill(
        id: 'bill-delete-1',
        title: 'Delete Via BillRepo',
        dueDate: DateTime.utc(2026, 6, 12),
      );
      await createRecurringBill(
        id: 'bill-delete-2',
        title: 'Delete Via RecordRepo',
        dueDate: DateTime.utc(2026, 6, 12),
      );

      await billRepo.processDueSubscriptions(wsId, now: refNow);
      expect((await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending')).length, 5);

      await billRepo.pauseSubscription('bill-pause');
      await billRepo.cancelSubscription('bill-cancel');
      await billRepo.updateBillRecord(
        record: disableItem.record,
        bill: disableItem.bill.copyWith(taskReminderEnabled: false),
      );
      await billRepo.softDeleteBillRecord('bill-delete-1');
      await recordRepo.softDeleteRecord('bill-delete-2');

      final pendingAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(pendingAfter, isEmpty);

      final allAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'all');
      expect(allAfter.length, 5);
      for (final t in allAfter) {
        expect(t.task.status, 'cancelled');
      }
    });

    test('backup export and restore preserves bill reminder fields and linkedBillRecordId', () async {
      final refNow = DateTime.utc(2026, 6, 10);
      await createRecurringBill(
        id: 'bill-backup',
        title: 'Backup Bill',
        dueDate: DateTime.utc(2026, 6, 12),
        taskReminderEnabled: true,
        taskReminderDaysBefore: 3,
      );
      await billRepo.processDueSubscriptions(wsId, now: refNow);

      final payload = await backupRepo.createBackup(wsId);
      await backupRepo.restoreBackup(payload, clearExisting: true);

      final restoredBill = await billRepo.getBillById('bill-backup');
      expect(restoredBill, isNotNull);
      expect(restoredBill!.bill.taskReminderEnabled, isTrue);
      expect(restoredBill.bill.taskReminderDaysBefore, 3);

      final restoredTasks = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(restoredTasks.length, 1);
      expect(restoredTasks.first.task.linkedBillRecordId, 'bill-backup');
      expect(restoredTasks.first.task.isBillDueTask, isTrue);
    });

    test('auto-logged subscription payment auto-completes pending bill_due task', () async {
      await createRecurringBill(
        id: 'bill-autolog',
        title: 'Spotify Family',
        dueDate: DateTime.utc(2026, 6, 15),
        autoLogPayment: true,
        taskReminderEnabled: true,
        taskReminderDaysBefore: 5,
      );

      // 3 days before due: task is created
      await billRepo.processDueSubscriptions(wsId, now: DateTime.utc(2026, 6, 12));
      final pendingBefore = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(pendingBefore.length, 1);
      expect(pendingBefore.first.task.linkedBillRecordId, 'bill-autolog');

      // On due date: auto-log runs, advances dueDate to July 15, and completes the pending task
      final logged = await billRepo.processDueSubscriptions(wsId, now: DateTime.utc(2026, 6, 15));
      expect(logged, 1);

      final pendingAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'pending');
      expect(pendingAfter, isEmpty);

      final completedAfter = await taskRepo.getTasksByWorkspace(wsId, statusFilter: 'completed');
      expect(completedAfter.length, 1);
      expect(completedAfter.first.task.linkedBillRecordId, 'bill-autolog');
      expect(completedAfter.first.task.completedAt, isNotNull);
    });
  });
}
