import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';

void main() {
  late AppDatabase db;
  late TaskRepositoryImpl taskRepo;
  late RecordRepositoryImpl recordRepo;
  late WorkspaceRepositoryImpl workspaceRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    taskRepo = TaskRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    workspaceRepo = WorkspaceRepositoryImpl(db);

    await workspaceRepo.getOrCreateDefaultWorkspace();
  });

  tearDown(() async {
    await db.close();
  });

  group('TaskRepositoryImpl Tests', () {
    test('Can create a task record linked to an asset and retrieve it', () async {
      final now = DateTime.now().toUtc();

      // Create an asset record first
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-car',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Honda Civic',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-car', brand: 'Honda', model: 'Civic'),
      );

      // Create a task linked to the asset
      final taskDueDate = now.add(const Duration(days: 7));
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-oil-change',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Engine Oil Change',
          description: 'Synthetic 0W-20 oil with OEM filter',
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: 'task-oil-change',
          dueDate: taskDueDate,
          priority: 'high',
          status: 'pending',
          assetRecordId: 'asset-car',
        ),
      );

      final tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(tasks.length, 1);
      final item = tasks.first;
      expect(item.record.title, 'Engine Oil Change');
      expect(item.task.priority, 'high');
      expect(item.task.status, 'pending');
      expect(item.task.assetRecordId, 'asset-car');
      expect(item.linkedAssetTitle, 'Honda Civic');
      expect(item.task.isCompleted, isFalse);
      expect(item.task.isPending, isTrue);
    });

    test('toggleTaskStatus updates status and completedAt accurately', () async {
      final now = DateTime.now().toUtc();
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Pay Water Bill',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(
          recordId: 'task-1',
          priority: 'urgent',
          status: 'pending',
        ),
      );

      // Mark complete
      final completionTime = DateTime.now().toUtc();
      await taskRepo.updateTaskStatus(
        recordId: 'task-1',
        status: 'completed',
        completedAt: completionTime,
      );

      var tasks = await taskRepo.getTasksByWorkspace(
        AppConstants.defaultWorkspaceId,
        statusFilter: 'completed',
      );
      expect(tasks.length, 1);
      expect(tasks.first.task.isCompleted, isTrue);
      expect(tasks.first.task.completedAt, isNotNull);

      // Re-open task to pending
      await taskRepo.updateTaskStatus(
        recordId: 'task-1',
        status: 'pending',
      );

      tasks = await taskRepo.getTasksByWorkspace(
        AppConstants.defaultWorkspaceId,
        statusFilter: 'pending',
      );
      expect(tasks.length, 1);
      expect(tasks.first.task.isCompleted, isFalse);
      expect(tasks.first.task.completedAt, isNull);
    });

    test('softDeleteTask sets deletedAt and excludes task from active queries', () async {
      final now = DateTime.now().toUtc();
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-del',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Temporary Task',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(recordId: 'task-del'),
      );

      expect((await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId)).length, 1);

      await taskRepo.softDeleteTask('task-del');

      // Excluded from query
      expect((await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId)).length, 0);

      // Still in database with deletedAt set
      final rawRecord = await (db.select(db.records)..where((r) => r.id.equals('task-del'))).getSingle();
      expect(rawRecord.deletedAt, isNotNull);
    });

    test('Deleting an asset cascades setNull on linked task assetRecordId', () async {
      final now = DateTime.now().toUtc();

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'parent-asset',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Kitchen Refrigerator',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'parent-asset', brand: 'LG'),
      );

      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-filter',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Replace Water Filter',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(
          recordId: 'task-filter',
          assetRecordId: 'parent-asset',
        ),
      );

      // Verify link initially
      var tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(tasks.first.linkedAssetTitle, 'Kitchen Refrigerator');

      // Hard delete parent asset record
      await (db.delete(db.records)..where((r) => r.id.equals('parent-asset'))).go();

      // Task still exists, but assetRecordId is cleanly set to NULL
      tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(tasks.length, 1);
      expect(tasks.first.task.assetRecordId, isNull);
      expect(tasks.first.linkedAssetTitle, isNull);
    });

    test('watchTasksByWorkspace emits updates reactively', () async {
      final stream = taskRepo.watchTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(
        stream,
        emitsInOrder([
          isEmpty,
          hasLength(1),
        ]),
      );

      final now = DateTime.now().toUtc();
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'stream-task',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Reactive Test Task',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(recordId: 'stream-task'),
      );
    });

    test('isDueToday and isOverdue correctly distinguish same-day deadlines', () {
      final now = DateTime(2026, 11, 4, 15, 30);
      final todayMidnight = DateTime(2026, 11, 4, 0, 0);
      final yesterday = DateTime(2026, 11, 3, 23, 59);
      final tomorrow = DateTime(2026, 11, 5, 10, 0);

      final taskToday = TaskItem(recordId: 't1', dueDate: todayMidnight);
      expect(taskToday.isDueToday(now), isTrue);
      expect(taskToday.isOverdue(now), isFalse);

      final taskYesterday = TaskItem(recordId: 't2', dueDate: yesterday);
      expect(taskYesterday.isDueToday(now), isFalse);
      expect(taskYesterday.isOverdue(now), isTrue);

      final taskTomorrow = TaskItem(recordId: 't3', dueDate: tomorrow);
      expect(taskTomorrow.isDueToday(now), isFalse);
      expect(taskTomorrow.isOverdue(now), isFalse);

      final taskCompleted = TaskItem(recordId: 't4', dueDate: yesterday, status: 'completed');
      expect(taskCompleted.isOverdue(now), isFalse);
    });

    test('rescheduleTask updates dueDate and updatedAt in transaction', () async {
      final now = DateTime(2026, 11, 1, 10, 0);
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'reschedule-task-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Reschedule Me',
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: 'reschedule-task-1',
          dueDate: now,
        ),
      );

      final newDueDate = DateTime(2026, 11, 10, 12, 0);
      await taskRepo.rescheduleTask(
        recordId: 'reschedule-task-1',
        newDueDate: newDueDate,
      );

      final tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      final updated = tasks.firstWhere((t) => t.record.id == 'reschedule-task-1');
      expect(updated.task.dueDate, newDueDate);
      expect(updated.record.updatedAt.isAfter(now), isTrue);
    });

    test('Soft-deleting an asset immediately clears linkedAssetTitle from active task query', () async {
      final now = DateTime.utc(2026, 5, 1);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'soft-del-vehicle',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Honda ADV 160',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'soft-del-vehicle', brand: 'Honda'),
      );

      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-linked-soft-del',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Next PMS (2000 km) - Honda ADV 160',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(
          recordId: 'task-linked-soft-del',
          taskKind: TaskItem.pmsKind,
          assetRecordId: 'soft-del-vehicle',
        ),
      );

      var tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(tasks.single.linkedAssetTitle, 'Honda ADV 160');

      await recordRepo.softDeleteRecord('soft-del-vehicle');

      tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
      expect(tasks, hasLength(1));
      expect(tasks.single.linkedAssetTitle, isNull);
    });

    test(
      'softDeleteTask on PMS task clears originating expense linkedTaskRecordId and clears/preserves asset Next PMS targets accurately',
      () async {
        final expenseRepo = ExpenseRepositoryImpl(db);
        final now = DateTime.utc(2026, 5, 1);
        final due1 = DateTime.utc(2026, 11, 1);
        final due2 = DateTime.utc(2027, 5, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-pms-direct-del',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Toyota Corolla',
            createdAt: now,
            updatedAt: now,
          ),
          asset: Asset(
            recordId: 'veh-pms-direct-del',
            brand: 'Toyota',
            odometerReading: 10000,
            nextPmsOdometerTarget: 20000,
            nextPmsDueDate: due2,
          ),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-first',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (15000 km) - Toyota Corolla',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-first',
            dueDate: due1,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-pms-direct-del',
          ),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-second',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (20000 km) - Toyota Corolla',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-second',
            dueDate: due2,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-pms-direct-del',
          ),
        );

        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-pms-origin',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '10k Service',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-pms-origin',
            amountMinor: 350000,
            transactionDate: now,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-pms-direct-del',
            linkedTaskRecordId: 'task-pms-first',
            odometerReading: 10000,
          ),
        );

        // Deleting first PMS task clears dangling linkedTaskRecordId on expense,
        // while preserving asset Next PMS targets because task-pms-second is still pending.
        await taskRepo.softDeleteTask('task-pms-first');

        final originExpense = await (db.select(db.expenses)
              ..where((e) => e.recordId.equals('exp-pms-origin')))
            .getSingle();
        expect(originExpense.linkedTaskRecordId, isNull);

        var vehicle = await recordRepo.getRecordWithAsset('veh-pms-direct-del');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 20000);
        expect(vehicle?.asset?.nextPmsDueDate, due2);

        // Deleting the last remaining pending PMS task clears asset Next PMS targets.
        await taskRepo.softDeleteTask('task-pms-second');

        vehicle = await recordRepo.getRecordWithAsset('veh-pms-direct-del');
        expect(vehicle?.asset?.nextPmsOdometerTarget, isNull);
        expect(vehicle?.asset?.nextPmsDueDate, isNull);
      },
    );

    test(
      'softDeleteTask on completed PMS task preserves asset Next PMS targets and updatedAt',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final nextDue = DateTime.utc(2026, 11, 1);
        final baselineUpdatedAt = DateTime.utc(2026, 1, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-pms-completed-del',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Honda Civic',
            createdAt: now,
            updatedAt: now,
          ),
          asset: Asset(
            recordId: 'veh-pms-completed-del',
            brand: 'Honda',
            odometerReading: 10000,
            nextPmsOdometerTarget: 15000,
            nextPmsDueDate: nextDue,
          ),
        );

        await (db.update(db.records)..where((r) => r.id.equals('veh-pms-completed-del')))
            .write(RecordsCompanion(updatedAt: Value(baselineUpdatedAt)));

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-completed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (10000 km) - Honda Civic',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-completed',
            dueDate: now,
            status: 'completed',
            completedAt: now,
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-pms-completed-del',
          ),
        );

        await taskRepo.softDeleteTask('task-pms-completed');

        final vehicle = await recordRepo.getRecordWithAsset('veh-pms-completed-del');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 15000);
        expect(vehicle?.asset?.nextPmsDueDate, nextDue);
        expect(vehicle?.record.updatedAt, baselineUpdatedAt);
      },
    );

    test(
      'softDeleteTask on pending PMS task linked to soft-deleted asset does not mutate trashed asset or bump updatedAt',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final nextDue = DateTime.utc(2026, 11, 1);
        final trashedUpdatedAt = DateTime.utc(2026, 1, 1);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-pms-trashed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Mazda 3',
            createdAt: now,
            updatedAt: now,
          ),
          asset: Asset(
            recordId: 'veh-pms-trashed',
            brand: 'Mazda',
            odometerReading: 12000,
            nextPmsOdometerTarget: 17000,
            nextPmsDueDate: nextDue,
          ),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-trashed-asset',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (17000 km) - Mazda 3',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-trashed-asset',
            dueDate: nextDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-pms-trashed',
          ),
        );

        await recordRepo.softDeleteRecord('veh-pms-trashed');
        await (db.update(db.records)..where((r) => r.id.equals('veh-pms-trashed')))
            .write(RecordsCompanion(updatedAt: Value(trashedUpdatedAt)));

        await taskRepo.softDeleteTask('task-pms-trashed-asset');

        final rawAsset = await (db.select(db.assets)
              ..where((a) => a.recordId.equals('veh-pms-trashed')))
            .getSingle();
        final rawRecord = await (db.select(db.records)
              ..where((r) => r.id.equals('veh-pms-trashed')))
            .getSingle();
        expect(rawAsset.nextPmsOdometerTarget, 17000);
        expect(rawAsset.nextPmsDueDate?.toUtc(), nextDue);
        expect(rawRecord.updatedAt.toUtc(), trashedUpdatedAt);
      },
    );
  });

  group('TaskItem.advanceRecurrenceDate', () {
    test('advances daily, weekly, monthly (with month-end clamping), quarterly, and yearly', () {
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2026, 1, 31, 9, 30, 15), 'daily'),
        DateTime.utc(2026, 2, 1, 9, 30, 15),
      );
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2026, 1, 31, 9, 30, 15), 'weekly'),
        DateTime.utc(2026, 2, 7, 9, 30, 15),
      );
      // Non-leap year Jan 31 -> Feb 28
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2026, 1, 31, 14, 45), 'monthly'),
        DateTime.utc(2026, 2, 28, 14, 45),
      );
      // Leap year Jan 31 -> Feb 29
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2028, 1, 31, 14, 45), '  Monthly '),
        DateTime.utc(2028, 2, 29, 14, 45),
      );
      // Quarterly with month-end clamping (Nov 30 -> Feb 28)
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2026, 11, 30, 8, 0), 'quarterly'),
        DateTime.utc(2027, 2, 28, 8, 0),
      );
      // Semi-annual with month-end clamping (non-leap Aug 31 -> Feb 28, leap Aug 31 -> Feb 29)
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2026, 8, 31, 9, 15), 'semi_annual'),
        DateTime.utc(2027, 2, 28, 9, 15),
      );
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2027, 8, 31, 9, 15), '  Semi_Annual '),
        DateTime.utc(2028, 2, 29, 9, 15),
      );
      // Yearly leap day clamping (Feb 29, 2028 -> Feb 28, 2029)
      expect(
        TaskItem.advanceRecurrenceDate(DateTime.utc(2028, 2, 29, 12, 15, 30), 'yearly'),
        DateTime.utc(2029, 2, 28, 12, 15, 30),
      );
    });

    test('returns null for none, null, empty, or unsupported rules', () {
      final anchor = DateTime.utc(2026, 5, 1, 10, 0);
      expect(TaskItem.advanceRecurrenceDate(anchor, null), isNull);
      expect(TaskItem.advanceRecurrenceDate(anchor, ''), isNull);
      expect(TaskItem.advanceRecurrenceDate(anchor, '   '), isNull);
      expect(TaskItem.advanceRecurrenceDate(anchor, 'none'), isNull);
      expect(TaskItem.advanceRecurrenceDate(anchor, 'NONE'), isNull);
      expect(TaskItem.advanceRecurrenceDate(anchor, 'biweekly'), isNull);
    });

    test('preserves UTC/local kind and sub-second time components', () {
      final utcAnchor = DateTime.utc(2026, 3, 15, 11, 22, 33, 444, 555);
      final nextUtc = TaskItem.advanceRecurrenceDate(utcAnchor, 'monthly');
      expect(nextUtc, DateTime.utc(2026, 4, 15, 11, 22, 33, 444, 555));
      expect(nextUtc!.isUtc, isTrue);

      final localAnchor = DateTime(2026, 3, 15, 11, 22, 33, 444, 555);
      final nextLocal = TaskItem.advanceRecurrenceDate(localAnchor, 'monthly');
      expect(nextLocal, DateTime(2026, 4, 15, 11, 22, 33, 444, 555));
      expect(nextLocal!.isUtc, isFalse);
    });
  });

  group('Recurring Task Completion', () {
    test(
      'completing a recurring task spawns next pending occurrence and guards against duplicates on repeat/reopen',
      () async {
        final now = DateTime.utc(2026, 1, 15, 9, 0);
        final due = DateTime(2026, 1, 31, 9, 0);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'asset-ac-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Living Room AC',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 'asset-ac-1', brand: 'Daikin'),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-rec-monthly',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Clean AC Filter',
            description: 'Rinse mesh filters',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-rec-monthly',
            dueDate: due,
            priority: 'high',
            status: 'pending',
            recurrenceRule: 'monthly',
            assetRecordId: 'asset-ac-1',
          ),
        );

        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-monthly',
          status: 'completed',
          completedAt: DateTime.utc(2026, 1, 31, 10, 0),
        );

        var allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));

        final completed = allTasks.firstWhere((t) => t.record.id == 'task-rec-monthly');
        final spawned = allTasks.firstWhere((t) => t.record.id != 'task-rec-monthly');
        expect(completed.task.status, 'completed');
        expect(spawned.record.title, 'Clean AC Filter');
        expect(spawned.record.description, 'Rinse mesh filters');
        expect(spawned.task.status, 'pending');
        expect(spawned.task.completedAt, isNull);
        expect(spawned.task.priority, 'high');
        expect(spawned.task.recurrenceRule, 'monthly');
        expect(spawned.task.assetRecordId, 'asset-ac-1');
        expect(spawned.task.dueDate, DateTime(2026, 2, 28, 9, 0));

        // Completing an already-completed task does not spawn another occurrence
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-monthly',
          status: 'completed',
          completedAt: DateTime.utc(2026, 1, 31, 11, 0),
        );
        expect(await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId), hasLength(2));

        // Re-opening and re-completing does NOT spawn a duplicate (idempotency guard)
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-monthly',
          status: 'pending',
        );
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-monthly',
          status: 'completed',
          completedAt: DateTime.utc(2026, 1, 31, 12, 0),
        );
        allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
      },
    );

    test(
      'completing a recurring task linked to a soft-deleted asset unlinks assetRecordId on the spawned task',
      () async {
        final now = DateTime.utc(2026, 5, 1, 8, 0);
        final due = DateTime(2026, 5, 10, 9, 0);

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'asset-trashed-rec',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'asset',
            title: 'Old Water Purifier',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 'asset-trashed-rec'),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-rec-trashed-asset',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Replace Purifier Cartridge',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-rec-trashed-asset',
            dueDate: due,
            status: 'pending',
            recurrenceRule: 'weekly',
            assetRecordId: 'asset-trashed-rec',
          ),
        );

        await recordRepo.softDeleteRecord('asset-trashed-rec');

        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-trashed-asset',
          status: 'completed',
        );

        final allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
        final spawned = allTasks.firstWhere((t) => t.record.id != 'task-rec-trashed-asset');
        expect(spawned.task.assetRecordId, isNull);
        expect(spawned.task.dueDate, DateTime(2026, 5, 17, 9, 0));
      },
    );

    test(
      'completing a Next PMS task does NOT spawn a duplicate even when recurrenceRule is set',
      () async {
        final now = DateTime.utc(2026, 5, 1, 8, 0);
        final due = DateTime(2026, 11, 1, 9, 0);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-with-rule',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (5000 km) - Honda ADV 160',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-with-rule',
            dueDate: due,
            status: 'pending',
            recurrenceRule: 'monthly',
            taskKind: TaskItem.pmsKind,
          ),
        );

        await taskRepo.updateTaskStatus(
          recordId: 'task-pms-with-rule',
          status: 'completed',
        );

        final allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(1));
        expect(allTasks.single.task.status, 'completed');
      },
    );

    test(
      'completing a semi_annual recurring task spawns next occurrence 6 months later with month-end clamping',
      () async {
        final now = DateTime.utc(2026, 8, 1, 8, 0);
        final due = DateTime(2026, 8, 31, 9, 0);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-rec-semiannual',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Biannual HVAC Inspection',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-rec-semiannual',
            dueDate: due,
            priority: 'medium',
            status: 'pending',
            recurrenceRule: 'semi_annual',
          ),
        );

        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-semiannual',
          status: 'completed',
          completedAt: DateTime.utc(2026, 8, 31, 10, 0),
        );

        final allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
        final spawned = allTasks.firstWhere((t) => t.record.id != 'task-rec-semiannual');
        expect(spawned.task.status, 'pending');
        expect(spawned.task.recurrenceRule, 'semi_annual');
        expect(spawned.task.dueDate, DateTime(2027, 2, 28, 9, 0));
      },
    );

    test(
      'completing a recurring task with null dueDate normalizes anchor to local midnight and stays idempotent on reopen/re-complete same local day',
      () async {
        final now = DateTime.utc(2026, 5, 1, 8, 0);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-rec-null-due',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Check Smoke Detectors',
            createdAt: now,
            updatedAt: now,
          ),
          task: const TaskItem(
            recordId: 'task-rec-null-due',
            dueDate: null,
            priority: 'high',
            status: 'pending',
            recurrenceRule: 'monthly',
          ),
        );

        final firstCompletedAt = DateTime(2026, 5, 10, 9, 15, 30);
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-null-due',
          status: 'completed',
          completedAt: firstCompletedAt,
        );

        var allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
        final spawned = allTasks.firstWhere((t) => t.record.id != 'task-rec-null-due');
        expect(spawned.task.status, 'pending');
        expect(spawned.task.dueDate, DateTime(2026, 6, 10));

        // Reopen and re-complete later on the same local calendar day
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-null-due',
          status: 'pending',
        );
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-null-due',
          status: 'completed',
          completedAt: DateTime(2026, 5, 10, 18, 45, 59),
        );

        allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
        final pendingTasks = allTasks.where((t) => t.task.status == 'pending').toList();
        expect(pendingTasks, hasLength(1));
        expect(pendingTasks.single.task.dueDate, DateTime(2026, 6, 10));
      },
    );

    test(
      'standalone recurring task (assetRecordId == null) stays idempotent across reopen and re-complete',
      () async {
        final now = DateTime.utc(2026, 3, 1, 8, 0);
        final due = DateTime(2026, 3, 15, 8, 0);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-rec-no-asset',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Water Indoor Plants',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-rec-no-asset',
            dueDate: due,
            status: 'pending',
            recurrenceRule: 'weekly',
            assetRecordId: null,
          ),
        );

        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-no-asset',
          status: 'completed',
          completedAt: DateTime.utc(2026, 3, 15, 9, 0),
        );

        var allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
        final spawned = allTasks.firstWhere((t) => t.record.id != 'task-rec-no-asset');
        expect(spawned.task.assetRecordId, isNull);
        expect(spawned.task.dueDate, DateTime(2026, 3, 22, 8, 0));

        // Reopen and re-complete should match via assetRecordId.isNull() and avoid duplicating
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-no-asset',
          status: 'pending',
        );
        await taskRepo.updateTaskStatus(
          recordId: 'task-rec-no-asset',
          status: 'completed',
          completedAt: DateTime.utc(2026, 3, 15, 14, 0),
        );

        allTasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        expect(allTasks, hasLength(2));
      },
    );
  });
}
