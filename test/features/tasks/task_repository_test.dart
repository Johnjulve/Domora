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
}
