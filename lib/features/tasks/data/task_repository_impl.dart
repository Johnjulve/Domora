import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/record_link_guard.dart';
import '../../records/domain/record.dart';
import '../domain/task_item.dart';
import '../domain/task_repository.dart';

/// Drift-backed implementation of [TaskRepository].
class TaskRepositoryImpl implements TaskRepository {
  final AppDatabase _db;
  final Uuid _uuid;

  const TaskRepositoryImpl(this._db, [Uuid? uuid]) : _uuid = uuid ?? const Uuid();

  @override
  Future<void> createTaskRecord({
    required Record record,
    required TaskItem task,
  }) async {
    return _db.transaction(() async {
      if (task.assetRecordId != null) {
        await requireActiveLinkedRecord(
          _db,
          recordId: task.assetRecordId!,
          expectedWorkspaceId: record.workspaceId,
          expectedRecordType: 'asset',
          fieldName: 'assetRecordId',
        );
      }

      final now = DateTime.now().toUtc();
      final stampedRecord = record.copyWith(
        recordType: 'task',
        updatedAt: now,
      );
      final syncedTask = task.copyWith(recordId: record.id);

      await _db.into(_db.records).insert(_toRecordCompanion(stampedRecord));
      await _db.into(_db.tasks).insert(_toTaskCompanion(syncedTask));
    });
  }

  @override
  Future<void> updateTaskStatus({
    required String recordId,
    required String status,
    DateTime? completedAt,
  }) async {
    final now = DateTime.now().toUtc();
    return _db.transaction(() async {
      final existingRow = await (_db.select(_db.records).join([
        innerJoin(_db.tasks, _db.tasks.recordId.equalsExp(_db.records.id)),
      ])
            ..where(
              _db.records.id.equals(recordId) &
                  _db.records.recordType.equals('task') &
                  _db.records.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (existingRow == null) return;

      final existingRecord = existingRow.readTable(_db.records);
      final existingTask = existingRow.readTable(_db.tasks);
      final effectiveCompletedAt = status == 'completed' ? (completedAt ?? now) : null;

      await (_db.update(_db.tasks)..where((t) => t.recordId.equals(recordId))).write(
        TasksCompanion(
          status: Value(status),
          completedAt: Value(effectiveCompletedAt),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
        RecordsCompanion(updatedAt: Value(now)),
      );

      if (existingTask.status != 'completed' &&
          status == 'completed' &&
          existingTask.taskKind != TaskItem.pmsKind &&
          existingTask.taskKind != TaskItem.billDueKind) {
        await _spawnNextRecurringOccurrenceIfNeeded(
          existingRecord: existingRecord,
          existingTask: existingTask,
          effectiveCompletedAt: effectiveCompletedAt!,
          now: now,
        );
      }
    });
  }

  Future<void> _spawnNextRecurringOccurrenceIfNeeded({
    required RecordEntity existingRecord,
    required TaskEntity existingTask,
    required DateTime effectiveCompletedAt,
    required DateTime now,
  }) async {
    final DateTime anchor;
    if (existingTask.dueDate != null) {
      anchor = existingTask.dueDate!;
    } else {
      final local = effectiveCompletedAt.toLocal();
      anchor = DateTime(local.year, local.month, local.day);
    }

    final recurrenceRule = existingTask.recurrenceRule;
    final nextDueDate = TaskItem.advanceRecurrenceDate(
      anchor,
      recurrenceRule,
    );
    if (nextDueDate == null || recurrenceRule == null) return;

    String? nextAssetId = existingTask.assetRecordId;
    if (nextAssetId != null) {
      final candidateAssetId = nextAssetId;
      final activeAsset = await (_db.select(_db.records)
            ..where((r) => r.id.equals(candidateAssetId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (activeAsset == null) {
        nextAssetId = null;
      }
    }

    var duplicatePredicate =
        _db.records.workspaceId.equals(existingRecord.workspaceId) &
            _db.records.recordType.equals('task') &
            _db.records.deletedAt.isNull() &
            _db.records.title.equals(existingRecord.title) &
            _db.tasks.status.isIn(const ['pending', 'in_progress']) &
            _db.tasks.dueDate.equals(nextDueDate) &
            _db.tasks.recurrenceRule.equals(recurrenceRule);

    if (nextAssetId != null) {
      duplicatePredicate = duplicatePredicate & _db.tasks.assetRecordId.equals(nextAssetId);
    } else {
      duplicatePredicate = duplicatePredicate & _db.tasks.assetRecordId.isNull();
    }

    final existingNext = await (_db.select(_db.records).join([
      innerJoin(_db.tasks, _db.tasks.recordId.equalsExp(_db.records.id)),
    ])
          ..where(duplicatePredicate))
        .get();

    if (existingNext.isNotEmpty) return;

    final nextRecordId = _uuid.v4();
    await _db.into(_db.records).insert(
          RecordsCompanion(
            id: Value(nextRecordId),
            workspaceId: Value(existingRecord.workspaceId),
            categoryId: Value(existingRecord.categoryId),
            recordType: const Value('task'),
            title: Value(existingRecord.title),
            description: Value(existingRecord.description),
            status: const Value('active'),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    await _db.into(_db.tasks).insert(
          TasksCompanion(
            recordId: Value(nextRecordId),
            dueDate: Value(nextDueDate),
            priority: Value(existingTask.priority),
            status: const Value('pending'),
            completedAt: const Value(null),
            recurrenceRule: Value(existingTask.recurrenceRule),
            taskKind: Value(existingTask.taskKind),
            assetRecordId: Value(nextAssetId),
          ),
        );
  }

  @override
  Future<void> rescheduleTask({
    required String recordId,
    required DateTime newDueDate,
  }) async {
    final now = DateTime.now().toUtc();
    return _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.recordId.equals(recordId))).write(
        TasksCompanion(
          dueDate: Value(newDueDate),
        ),
      );
      await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
        RecordsCompanion(updatedAt: Value(now)),
      );
    });
  }

  @override
  Future<void> softDeleteTask(String recordId) async {
    await _db.transaction(() async {
      final activeTaskRecord = await (_db.select(_db.records)
            ..where(
              (r) =>
                  r.id.equals(recordId) &
                  r.recordType.equals('task') &
                  r.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (activeTaskRecord == null) return;

      final taskRow = await (_db.select(_db.tasks)
            ..where((t) => t.recordId.equals(recordId)))
          .getSingleOrNull();

      final now = DateTime.now().toUtc();
      await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
        RecordsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
        ),
      );

      await clearExpensesLinkedToTasks(_db, [recordId], now);

      final assetId = taskRow?.assetRecordId;
      if (taskRow != null &&
          taskRow.taskKind == TaskItem.pmsKind &&
          assetId != null &&
          (taskRow.status == 'pending' || taskRow.status == 'in_progress')) {
        await clearAssetNextPmsIfNoneRemaining(_db, assetId, now);
      }
    });
  }

  /// Clears [Expenses.linkedTaskRecordId] on active expenses referencing any
  /// task in [taskRecordIds] and bumps their [Records.updatedAt].
  static Future<void> clearExpensesLinkedToTasks(
    AppDatabase db,
    List<String> taskRecordIds,
    DateTime now,
  ) async {
    if (taskRecordIds.isEmpty) return;

    final linkedExpenseRows = await (db.select(db.expenses).join([
      innerJoin(db.records, db.records.id.equalsExp(db.expenses.recordId)),
    ])
          ..where(
            db.records.recordType.equals('expense') &
                db.records.deletedAt.isNull() &
                db.expenses.linkedTaskRecordId.isIn(taskRecordIds),
          ))
        .get();
    if (linkedExpenseRows.isEmpty) return;

    final affectedExpenseIds =
        linkedExpenseRows.map((row) => row.readTable(db.expenses).recordId).toList();
    await (db.update(db.expenses)..where((e) => e.recordId.isIn(affectedExpenseIds)))
        .write(const ExpensesCompanion(linkedTaskRecordId: Value(null)));
    await (db.update(db.records)
          ..where((r) => r.id.isIn(affectedExpenseIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  /// Clears [Assets.nextPmsOdometerTarget] and [Assets.nextPmsDueDate] when no
  /// active pending PMS task remains for [assetRecordId].
  static Future<void> clearAssetNextPmsIfNoneRemaining(
    AppDatabase db,
    String assetRecordId,
    DateTime now,
  ) async {
    final activeAssetRow = await (db.select(db.assets).join([
      innerJoin(db.records, db.records.id.equalsExp(db.assets.recordId)),
    ])
          ..where(
            db.records.id.equals(assetRecordId) &
                db.records.recordType.equals('asset') &
                db.records.deletedAt.isNull(),
          ))
        .getSingleOrNull();
    if (activeAssetRow == null) return;

    final asset = activeAssetRow.readTable(db.assets);
    if (asset.nextPmsOdometerTarget == null && asset.nextPmsDueDate == null) {
      return;
    }

    final remainingPmsQuery = db.select(db.records).join([
      innerJoin(db.tasks, db.tasks.recordId.equalsExp(db.records.id)),
    ])
      ..where(
        db.records.recordType.equals('task') &
            db.records.deletedAt.isNull() &
            db.tasks.assetRecordId.equals(assetRecordId) &
            db.tasks.status.isIn(const ['pending', 'in_progress']) &
            db.tasks.taskKind.equals(TaskItem.pmsKind),
      );

    final remaining = await remainingPmsQuery.get();
    if (remaining.isNotEmpty) return;

    await (db.update(db.assets)..where((a) => a.recordId.equals(assetRecordId))).write(
      const AssetsCompanion(
        nextPmsOdometerTarget: Value(null),
        nextPmsDueDate: Value(null),
      ),
    );
    await (db.update(db.records)
          ..where((r) => r.id.equals(assetRecordId) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  @override
  Stream<List<RecordWithTask>> watchTasksByWorkspace(
    String workspaceId, {
    String? statusFilter,
    String? priorityFilter,
    String? assetRecordId,
  }) {
    final query = _buildTasksQuery(
      workspaceId,
      statusFilter: statusFilter,
      priorityFilter: priorityFilter,
      assetRecordId: assetRecordId,
    );
    return query.watch().map(_mapRowsToRecordsWithTasks);
  }

  @override
  Future<List<RecordWithTask>> getTasksByWorkspace(
    String workspaceId, {
    String? statusFilter,
    String? priorityFilter,
    String? assetRecordId,
  }) async {
    final query = _buildTasksQuery(
      workspaceId,
      statusFilter: statusFilter,
      priorityFilter: priorityFilter,
      assetRecordId: assetRecordId,
    );
    final rows = await query.get();
    return _mapRowsToRecordsWithTasks(rows);
  }

  JoinedSelectStatement<HasResultSet, dynamic> _buildTasksQuery(
    String workspaceId, {
    String? statusFilter,
    String? priorityFilter,
    String? assetRecordId,
  }) {
    final taskRecords = _db.records;
    final tasksTable = _db.tasks;
    final assetRecords = _db.alias(_db.records, 'asset_records');

    final query = _db.select(taskRecords).join([
      innerJoin(tasksTable, tasksTable.recordId.equalsExp(taskRecords.id)),
      leftOuterJoin(
        assetRecords,
        assetRecords.id.equalsExp(tasksTable.assetRecordId) &
            assetRecords.deletedAt.isNull(),
      ),
    ]);

    Expression<bool> predicate = taskRecords.workspaceId.equals(workspaceId) &
        taskRecords.deletedAt.isNull() &
        taskRecords.recordType.equals('task');

    if (statusFilter != null && statusFilter != 'all') {
      if (statusFilter == 'pending') {
        predicate = predicate &
            (tasksTable.status.equals('pending') | tasksTable.status.equals('in_progress'));
      } else if (statusFilter == 'completed') {
        predicate = predicate & tasksTable.status.equals('completed');
      } else {
        predicate = predicate & tasksTable.status.equals(statusFilter);
      }
    }

    if (priorityFilter != null && priorityFilter.isNotEmpty) {
      predicate = predicate & tasksTable.priority.equals(priorityFilter);
    }

    if (assetRecordId != null && assetRecordId.isNotEmpty) {
      predicate = predicate & tasksTable.assetRecordId.equals(assetRecordId);
    }

    query.where(predicate);

    query.orderBy([
      OrderingTerm(
        expression: tasksTable.status.equals('completed'),
        mode: OrderingMode.asc,
      ),
      OrderingTerm(
        expression: tasksTable.dueDate,
        mode: OrderingMode.asc,
        nulls: NullsOrder.last,
      ),
      OrderingTerm(
        expression: taskRecords.createdAt,
        mode: OrderingMode.desc,
      ),
    ]);

    return query;
  }

  List<RecordWithTask> _mapRowsToRecordsWithTasks(List<TypedResult> rows) {
    final assetRecords = _db.alias(_db.records, 'asset_records');
    return rows.map((row) {
      final recordEntity = row.readTable(_db.records);
      final taskEntity = row.readTable(_db.tasks);
      final linkedAssetEntity = row.readTableOrNull(assetRecords);

      return RecordWithTask(
        record: _toDomainRecord(recordEntity),
        task: _toDomainTask(taskEntity),
        linkedAssetTitle: linkedAssetEntity?.title,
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

  TaskItem _toDomainTask(TaskEntity entity) {
    return TaskItem(
      recordId: entity.recordId,
      dueDate: entity.dueDate,
      priority: entity.priority,
      status: entity.status,
      completedAt: entity.completedAt,
      recurrenceRule: entity.recurrenceRule,
      taskKind: entity.taskKind,
      assetRecordId: entity.assetRecordId,
      linkedBillRecordId: entity.linkedBillRecordId,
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

  TasksCompanion _toTaskCompanion(TaskItem task) {
    return TasksCompanion(
      recordId: Value(task.recordId),
      dueDate: Value(task.dueDate),
      priority: Value(task.priority),
      status: Value(task.status),
      completedAt: Value(task.completedAt),
      recurrenceRule: Value(task.recurrenceRule),
      taskKind: Value(task.taskKind),
      assetRecordId: Value(task.assetRecordId),
      linkedBillRecordId: Value(task.linkedBillRecordId),
    );
  }
}
