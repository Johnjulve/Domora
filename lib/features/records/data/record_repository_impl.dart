import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/record_link_guard.dart';
import '../../tasks/domain/task_item.dart';
import '../domain/record.dart';

/// Drift-backed implementation of [RecordRepository].
class RecordRepositoryImpl implements RecordRepository {
  final AppDatabase _db;

  const RecordRepositoryImpl(this._db);

  @override
  Future<Record> createRecord(Record record) async {
    final now = DateTime.now().toUtc();
    final stampedRecord = record.copyWith(
      createdAt: record.createdAt.toUtc(),
      updatedAt: now,
    );

    await _db.into(_db.records).insert(_toRecordCompanion(stampedRecord));
    return stampedRecord;
  }

  void _validateAssetMetrics(Asset asset) {
    requireNonNegativeInt(asset.purchaseAmountMinor, 'purchaseAmountMinor');
    requireNonNegativeInt(asset.odometerReading, 'odometerReading');
    requirePositiveInt(asset.pmsDistanceIntervalKm, 'pmsDistanceIntervalKm');
    requirePositiveInt(asset.pmsTimeIntervalMonths, 'pmsTimeIntervalMonths');
    requireNonNegativeInt(asset.nextPmsOdometerTarget, 'nextPmsOdometerTarget');
  }

  @override
  Future<RecordWithAsset> createAssetRecord({
    required Record record,
    required Asset asset,
    Map<String, String>? customFields,
  }) async {
    _validateAssetMetrics(asset);
    return _db.transaction(() async {
      final now = DateTime.now().toUtc();
      final stampedRecord = record.copyWith(
        recordType: 'asset',
        updatedAt: now,
      );
      final syncedAsset = asset.copyWith(recordId: record.id);

      await _db.into(_db.records).insert(_toRecordCompanion(stampedRecord));
      await _db.into(_db.assets).insert(_toAssetCompanion(syncedAsset));

      final customFieldEntries = <CustomFieldEntry>[];

      if (customFields != null && customFields.isNotEmpty) {
        for (final entry in customFields.entries) {
          final trimmedValue = entry.value.trim();
          if (trimmedValue.isEmpty) continue;

          final definition = await _getOrCreateFieldDefinitionInternal(
            workspaceId: record.workspaceId,
            categoryId: record.categoryId,
            fieldKey: entry.key,
            label: entry.key,
          );

          final valueId = const Uuid().v4();
          final valEntity = FieldValuesCompanion(
            id: Value(valueId),
            recordId: Value(record.id),
            fieldDefinitionId: Value(definition.id),
            valueText: Value(trimmedValue),
            createdAt: Value(now),
            updatedAt: Value(now),
          );

          await _db.into(_db.fieldValues).insert(valEntity);
          customFieldEntries.add(
            CustomFieldEntry(
              definition: definition,
              value: FieldValue(
                id: valueId,
                recordId: record.id,
                fieldDefinitionId: definition.id,
                valueText: trimmedValue,
                createdAt: now,
                updatedAt: now,
              ),
            ),
          );
        }
      }

      return RecordWithAsset(
        record: stampedRecord,
        asset: syncedAsset,
        customFields: customFieldEntries,
      );
    });
  }

  @override
  Future<RecordWithAsset?> getRecordWithAsset(String recordId) async {
    final query = _db.select(_db.records).join([
      leftOuterJoin(_db.assets, _db.assets.recordId.equalsExp(_db.records.id)),
    ])..where(_db.records.id.equals(recordId) & _db.records.deletedAt.isNull());

    final row = await query.getSingleOrNull();
    if (row == null) return null;

    final recordEntity = row.readTable(_db.records);
    final assetEntity = row.readTableOrNull(_db.assets);
    final customFields = await getCustomFieldsForRecord(recordId);

    return RecordWithAsset(
      record: _toDomainRecord(recordEntity),
      asset: assetEntity != null ? _toDomainAsset(assetEntity) : null,
      customFields: customFields,
    );
  }

  @override
  Future<List<RecordWithAsset>> getActiveRecordsByWorkspace(
    String workspaceId, {
    String? recordType,
    String? categoryId,
    String? searchQuery,
  }) async {
    final query = _buildActiveWorkspaceQuery(
      workspaceId,
      recordType: recordType,
      categoryId: categoryId,
      searchQuery: searchQuery,
    );
    final rows = await query.get();

    return rows.map((row) {
      final recordEntity = row.readTable(_db.records);
      final assetEntity = row.readTableOrNull(_db.assets);
      return RecordWithAsset(
        record: _toDomainRecord(recordEntity),
        asset: assetEntity != null ? _toDomainAsset(assetEntity) : null,
      );
    }).toList();
  }

  @override
  Stream<List<RecordWithAsset>> watchActiveRecordsByWorkspace(
    String workspaceId, {
    String? recordType,
    String? categoryId,
    String? searchQuery,
  }) {
    final query = _buildActiveWorkspaceQuery(
      workspaceId,
      recordType: recordType,
      categoryId: categoryId,
      searchQuery: searchQuery,
    );

    return query.watch().map((rows) {
      return rows.map((row) {
        final recordEntity = row.readTable(_db.records);
        final assetEntity = row.readTableOrNull(_db.assets);
        return RecordWithAsset(
          record: _toDomainRecord(recordEntity),
          asset: assetEntity != null ? _toDomainAsset(assetEntity) : null,
        );
      }).toList();
    });
  }

  @override
  Future<void> updateRecord(Record record) async {
    final now = DateTime.now().toUtc();
    final stampedRecord = record.copyWith(updatedAt: now);
    await (_db.update(_db.records)..where((r) => r.id.equals(record.id) & r.deletedAt.isNull()))
        .write(_toRecordCompanion(stampedRecord));
  }

  @override
  Future<void> updateAsset(Asset asset) async {
    _validateAssetMetrics(asset);
    await _db.transaction(() async {
      final now = DateTime.now().toUtc();
      await (_db.update(_db.assets)..where((a) => a.recordId.equals(asset.recordId)))
          .write(_toAssetCompanion(asset));
      // Bump parent record's updatedAt so sync and audit engines reliably track the asset mutation
      await (_db.update(_db.records)..where((r) => r.id.equals(asset.recordId) & r.deletedAt.isNull()))
          .write(RecordsCompanion(updatedAt: Value(now)));
    });
  }

  @override
  Future<void> updateAssetRecord({
    required Record record,
    required Asset asset,
    Map<String, String>? customFields,
  }) async {
    _validateAssetMetrics(asset);
    await _db.transaction(() async {
      final existingRecord = await (_db.select(_db.records)
            ..where((r) => r.id.equals(record.id) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (existingRecord == null) {
        throw StateError('Active record not found for id: ${record.id}');
      }
      if (existingRecord.recordType != 'asset') {
        throw StateError(
          'Cannot update non-asset record "${record.id}" (type: ${existingRecord.recordType})',
        );
      }

      final existingAssetRow = await (_db.select(_db.assets)
            ..where((a) => a.recordId.equals(record.id)))
          .getSingleOrNull();

      final now = DateTime.now().toUtc();

      // Update only editable Record attributes; preserve locked categoryId & recordType.
      await (_db.update(_db.records)
            ..where((r) => r.id.equals(record.id) & r.deletedAt.isNull()))
          .write(
        RecordsCompanion(
          title: Value(record.title),
          description: Value(record.description),
          updatedAt: Value(now),
        ),
      );

      // Update only editable Asset columns; preserve locked brand, model & serialNumber.
      final updatedAssetRows = await (_db.update(_db.assets)
            ..where((a) => a.recordId.equals(record.id)))
          .write(
        AssetsCompanion(
          condition: Value(asset.condition),
          locationDescription: Value(asset.locationDescription),
          purchaseDate: Value(asset.purchaseDate?.toUtc()),
          purchaseAmountMinor: Value(asset.purchaseAmountMinor),
          purchaseCurrency: Value(asset.purchaseCurrency),
          warrantyExpiryDate: Value(asset.warrantyExpiryDate?.toUtc()),
          odometerReading: Value(asset.odometerReading),
          pmsDistanceIntervalKm: Value(asset.pmsDistanceIntervalKm),
          pmsTimeIntervalMonths: Value(asset.pmsTimeIntervalMonths),
          nextPmsOdometerTarget: Value(asset.nextPmsOdometerTarget),
          nextPmsDueDate: Value(asset.nextPmsDueDate?.toUtc()),
        ),
      );

      if (updatedAssetRows == 0) {
        await _db.into(_db.assets).insert(_toAssetCompanion(asset.copyWith(recordId: record.id)));
      }

      if (customFields != null) {
        await _syncCustomFieldValuesInternal(
          recordId: record.id,
          workspaceId: existingRecord.workspaceId,
          categoryId: existingRecord.categoryId,
          customFields: customFields,
          now: now,
        );
      }

      if (asset.nextPmsOdometerTarget != null ||
          asset.nextPmsDueDate != null ||
          existingAssetRow?.nextPmsDueDate != null) {
        await _syncPendingPmsTasksInternal(
          workspaceId: existingRecord.workspaceId,
          assetRecordId: record.id,
          assetTitle: record.title,
          nextPmsOdometerTarget: asset.nextPmsOdometerTarget,
          nextPmsDueDate: asset.nextPmsDueDate,
          previousNextPmsDueDate: existingAssetRow?.nextPmsDueDate,
          now: now,
        );
      }
    });
  }

  static int? _toEpochSeconds(DateTime? value) =>
      value == null ? null : value.toUtc().millisecondsSinceEpoch ~/ 1000;

  Future<void> _syncPendingPmsTasksInternal({
    required String workspaceId,
    required String assetRecordId,
    required String assetTitle,
    required int? nextPmsOdometerTarget,
    required DateTime? nextPmsDueDate,
    required DateTime? previousNextPmsDueDate,
    required DateTime now,
  }) async {
    final pendingPmsRows = await (_db.select(_db.records).join([
      innerJoin(_db.tasks, _db.tasks.recordId.equalsExp(_db.records.id)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.records.workspaceId.equals(workspaceId) &
                _db.tasks.assetRecordId.equals(assetRecordId) &
                _db.tasks.taskKind.equals(TaskItem.pmsKind) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();

    if (pendingPmsRows.isEmpty) return;

    final targetDueDate = nextPmsDueDate?.toUtc();
    final targetDueSeconds = _toEpochSeconds(targetDueDate);
    final shouldSyncDueDate = targetDueDate != null || previousNextPmsDueDate != null;

    for (final row in pendingPmsRows) {
      final taskRecord = row.readTable(_db.records);
      final taskRow = row.readTable(_db.tasks);

      final targetTitle =
          taskRecord.title.startsWith('Next PMS') && nextPmsOdometerTarget != null
              ? 'Next PMS ($nextPmsOdometerTarget km) - $assetTitle'
              : taskRecord.title;

      final dueDateChanged =
          shouldSyncDueDate && _toEpochSeconds(taskRow.dueDate) != targetDueSeconds;
      final titleChanged = taskRecord.title != targetTitle;
      if (!dueDateChanged && !titleChanged) continue;

      if (dueDateChanged) {
        await (_db.update(_db.tasks)..where((t) => t.recordId.equals(taskRecord.id))).write(
          TasksCompanion(dueDate: Value(targetDueDate)),
        );
      }

      await (_db.update(_db.records)
            ..where((r) => r.id.equals(taskRecord.id) & r.deletedAt.isNull()))
          .write(
        RecordsCompanion(
          title: titleChanged ? Value(targetTitle) : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
    }
  }

  Future<String> _upsertCustomFieldValueInternal({
    required String recordId,
    required String workspaceId,
    required String? categoryId,
    required String fieldKey,
    required String valueText,
    required DateTime now,
  }) async {
    final definition = await _getOrCreateFieldDefinitionInternal(
      workspaceId: workspaceId,
      categoryId: categoryId,
      fieldKey: fieldKey,
      label: fieldKey,
    );

    final existingValue = await (_db.select(_db.fieldValues)
          ..where(
            (v) => v.recordId.equals(recordId) & v.fieldDefinitionId.equals(definition.id),
          ))
        .getSingleOrNull();

    if (existingValue != null) {
      await (_db.update(_db.fieldValues)..where((v) => v.id.equals(existingValue.id))).write(
        FieldValuesCompanion(
          valueText: Value(valueText),
          updatedAt: Value(now),
        ),
      );
    } else {
      await _db.into(_db.fieldValues).insert(
            FieldValuesCompanion.insert(
              id: const Uuid().v4(),
              recordId: recordId,
              fieldDefinitionId: definition.id,
              valueText: valueText,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
    return definition.id;
  }

  Future<void> _syncCustomFieldValuesInternal({
    required String recordId,
    required String workspaceId,
    required String? categoryId,
    required Map<String, String> customFields,
    required DateTime now,
  }) async {
    final retainedDefIds = <String>[];

    for (final entry in customFields.entries) {
      final trimmedKey = entry.key.trim();
      final trimmedValue = entry.value.trim();
      if (trimmedKey.isEmpty || trimmedValue.isEmpty) continue;

      final definitionId = await _upsertCustomFieldValueInternal(
        recordId: recordId,
        workspaceId: workspaceId,
        categoryId: categoryId,
        fieldKey: trimmedKey,
        valueText: trimmedValue,
        now: now,
      );
      retainedDefIds.add(definitionId);
    }

    if (retainedDefIds.isEmpty) {
      await (_db.delete(_db.fieldValues)..where((v) => v.recordId.equals(recordId))).go();
    } else {
      await (_db.delete(_db.fieldValues)
            ..where(
              (v) => v.recordId.equals(recordId) & v.fieldDefinitionId.isNotIn(retainedDefIds),
            ))
          .go();
    }
  }

  @override
  Future<void> softDeleteRecord(
    String recordId, {
    bool cancelLinkedPendingTasks = false,
    bool pauseLinkedAutoLogBills = false,
  }) async {
    await _db.transaction(() async {
      final activeRecord = await (_db.select(_db.records)
            ..where((r) => r.id.equals(recordId) & r.deletedAt.isNull()))
          .getSingleOrNull();
      if (activeRecord == null) return;

      final now = DateTime.now().toUtc();
      await (_db.update(_db.records)..where((r) => r.id.equals(recordId))).write(
        RecordsCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
        ),
      );

      if (activeRecord.recordType == 'bill') {
        await _cancelLinkedBillDueTasksInternal(
          billRecordId: recordId,
          now: now,
        );
        return;
      }

      if (activeRecord.recordType != 'asset') return;

      if (cancelLinkedPendingTasks) {
        await _cancelLinkedPendingTasksInternal(
          workspaceId: activeRecord.workspaceId,
          assetRecordId: recordId,
          now: now,
        );
      }

      if (pauseLinkedAutoLogBills) {
        await _pauseLinkedAutoLogBillsInternal(
          workspaceId: activeRecord.workspaceId,
          assetRecordId: recordId,
          now: now,
        );
      }
    });
  }

  Future<void> _cancelLinkedBillDueTasksInternal({
    required String billRecordId,
    required DateTime now,
  }) async {
    final linkedTaskRows = await (_db.select(_db.tasks).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.tasks.linkedBillRecordId.equals(billRecordId) &
                _db.tasks.taskKind.equals(TaskItem.billDueKind) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();

    if (linkedTaskRows.isEmpty) return;

    final taskIds =
        linkedTaskRows.map((row) => row.readTable(_db.tasks).recordId).toList();
    await (_db.update(_db.tasks)..where((t) => t.recordId.isIn(taskIds)))
        .write(const TasksCompanion(status: Value('cancelled')));
    await (_db.update(_db.records)
          ..where((r) => r.id.isIn(taskIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  Future<void> _cancelLinkedPendingTasksInternal({
    required String workspaceId,
    required String assetRecordId,
    required DateTime now,
  }) async {
    final linkedTaskRows = await (_db.select(_db.tasks).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.tasks.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('task') &
                _db.records.deletedAt.isNull() &
                _db.records.workspaceId.equals(workspaceId) &
                _db.tasks.assetRecordId.equals(assetRecordId) &
                _db.tasks.status.isIn(const ['pending', 'in_progress']),
          ))
        .get();

    if (linkedTaskRows.isEmpty) return;

    final taskIds =
        linkedTaskRows.map((row) => row.readTable(_db.tasks).recordId).toList();
    await (_db.update(_db.tasks)..where((t) => t.recordId.isIn(taskIds)))
        .write(const TasksCompanion(status: Value('cancelled')));
    await (_db.update(_db.records)
          ..where((r) => r.id.isIn(taskIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  Future<void> _pauseLinkedAutoLogBillsInternal({
    required String workspaceId,
    required String assetRecordId,
    required DateTime now,
  }) async {
    final linkedBillRows = await (_db.select(_db.bills).join([
      innerJoin(_db.records, _db.records.id.equalsExp(_db.bills.recordId)),
    ])
          ..where(
            _db.records.recordType.equals('bill') &
                _db.records.deletedAt.isNull() &
                _db.records.workspaceId.equals(workspaceId) &
                _db.bills.linkedAssetRecordId.equals(assetRecordId) &
                _db.bills.autoLogPayment.equals(true) &
                _db.bills.paymentStatus.isIn(const ['unpaid', 'overdue']),
          ))
        .get();

    if (linkedBillRows.isEmpty) return;

    final billIds =
        linkedBillRows.map((row) => row.readTable(_db.bills).recordId).toList();
    await (_db.update(_db.bills)..where((b) => b.recordId.isIn(billIds))).write(
      const BillsCompanion(
        paymentStatus: Value('paused'),
        autoLogPayment: Value(false),
      ),
    );
    await (_db.update(_db.records)
          ..where((r) => r.id.isIn(billIds) & r.deletedAt.isNull()))
        .write(RecordsCompanion(updatedAt: Value(now)));
  }

  @override
  Stream<List<Record>> watchDeletedRecordsByWorkspace(String workspaceId) {
    final query = _db.select(_db.records)
      ..where((r) => r.workspaceId.equals(workspaceId) & r.deletedAt.isNotNull())
      ..orderBy([
        (r) => OrderingTerm.desc(r.deletedAt),
        (r) => OrderingTerm.desc(r.updatedAt),
      ]);

    return query.watch().map((rows) => rows.map(_toDomainRecord).toList());
  }

  @override
  Future<bool> restoreRecord(String recordId) async {
    return _db.transaction(() async {
      final trashedRecord = await (_db.select(_db.records)
            ..where((r) => r.id.equals(recordId) & r.deletedAt.isNotNull()))
          .getSingleOrNull();
      if (trashedRecord == null) return false;

      final now = DateTime.now().toUtc();
      await (_db.update(_db.records)
            ..where((r) => r.id.equals(recordId) & r.deletedAt.isNotNull()))
          .write(
        RecordsCompanion(
          deletedAt: const Value(null),
          updatedAt: Value(now),
        ),
      );

      if (trashedRecord.recordType == 'expense') {
        await _reconcileRestoredExpenseInternal(recordId: recordId, now: now);
      }

      return true;
    });
  }

  Future<void> _reconcileRestoredExpenseInternal({
    required String recordId,
    required DateTime now,
  }) async {
    final expenseRow = await (_db.select(_db.expenses)
          ..where((e) => e.recordId.equals(recordId)))
        .getSingleOrNull();
    if (expenseRow == null) return;

    final linkedAssetId = expenseRow.linkedAssetRecordId;
    final expenseOdometer = expenseRow.odometerReading;
    if (linkedAssetId != null && expenseOdometer != null) {
      final activeAssetJoined = await (_db.select(_db.assets).join([
        innerJoin(_db.records, _db.records.id.equalsExp(_db.assets.recordId)),
      ])
            ..where(
              _db.records.id.equals(linkedAssetId) &
                  _db.records.recordType.equals('asset') &
                  _db.records.deletedAt.isNull(),
            ))
          .getSingleOrNull();

      if (activeAssetJoined != null) {
        final assetRow = activeAssetJoined.readTable(_db.assets);
        if (assetRow.odometerReading == null ||
            expenseOdometer > assetRow.odometerReading!) {
          await (_db.update(_db.assets)
                ..where((a) => a.recordId.equals(linkedAssetId)))
              .write(AssetsCompanion(odometerReading: Value(expenseOdometer)));
          await (_db.update(_db.records)
                ..where((r) => r.id.equals(linkedAssetId) & r.deletedAt.isNull()))
              .write(RecordsCompanion(updatedAt: Value(now)));
        }
      }
    }

    final linkedBillId = expenseRow.linkedBillRecordId;
    if (linkedBillId != null) {
      final activeBillJoined = await (_db.select(_db.bills).join([
        innerJoin(_db.records, _db.records.id.equalsExp(_db.bills.recordId)),
      ])
            ..where(
              _db.records.id.equals(linkedBillId) &
                  _db.records.recordType.equals('bill') &
                  _db.records.deletedAt.isNull(),
            ))
          .getSingleOrNull();

      if (activeBillJoined != null) {
        final billRow = activeBillJoined.readTable(_db.bills);
        final txDateUtc = expenseRow.transactionDate.toUtc();
        final isOneTimeBill = billRow.recurrenceCycle == null;

        if (isOneTimeBill) {
          if (billRow.paymentStatus == 'unpaid' &&
              billRow.linkedExpenseRecordId == null) {
            await (_db.update(_db.bills)
                  ..where((b) => b.recordId.equals(linkedBillId)))
                .write(
              BillsCompanion(
                paymentStatus: const Value('paid'),
                paidAt: Value(txDateUtc),
                linkedExpenseRecordId: Value(recordId),
              ),
            );
            await (_db.update(_db.records)
                  ..where((r) => r.id.equals(linkedBillId) & r.deletedAt.isNull()))
                .write(RecordsCompanion(updatedAt: Value(now)));
          }
        } else {
          if (billRow.paidAt == null || txDateUtc.isAfter(billRow.paidAt!.toUtc())) {
            await (_db.update(_db.bills)
                  ..where((b) => b.recordId.equals(linkedBillId)))
                .write(
              BillsCompanion(
                paidAt: Value(txDateUtc),
                linkedExpenseRecordId: Value(recordId),
              ),
            );
            await (_db.update(_db.records)
                  ..where((r) => r.id.equals(linkedBillId) & r.deletedAt.isNull()))
                .write(RecordsCompanion(updatedAt: Value(now)));
          }
        }
      }
    }
  }

  @override
  Future<String?> permanentlyDeleteRecord(String recordId) async {
    return _db.transaction(() async {
      final trashedRecord = await (_db.select(_db.records)
            ..where((r) => r.id.equals(recordId) & r.deletedAt.isNotNull()))
          .getSingleOrNull();
      if (trashedRecord == null) {
        throw StateError('Cannot permanently delete active or missing record: $recordId');
      }

      String? documentFilePath;
      if (trashedRecord.recordType == 'document') {
        final docRow = await (_db.select(_db.documents)
              ..where((d) => d.recordId.equals(recordId)))
            .getSingleOrNull();
        final candidate = docRow?.filePath?.trim();
        if (candidate != null && candidate.isNotEmpty) {
          documentFilePath = candidate;
        }
      }

      await (_db.delete(_db.records)
            ..where((r) => r.id.equals(recordId) & r.deletedAt.isNotNull()))
          .go();

      return documentFilePath;
    });
  }

  @override
  Future<List<String>> emptyTrash(String workspaceId) async {
    return _db.transaction(() async {
      final trashedDocRows = await (_db.select(_db.documents).join([
        innerJoin(_db.records, _db.records.id.equalsExp(_db.documents.recordId)),
      ])
            ..where(
              _db.records.workspaceId.equals(workspaceId) &
                  _db.records.recordType.equals('document') &
                  _db.records.deletedAt.isNotNull() &
                  _db.documents.filePath.isNotNull(),
            ))
          .get();

      final filePaths = <String>[];
      for (final row in trashedDocRows) {
        final candidate = row.readTable(_db.documents).filePath?.trim();
        if (candidate != null && candidate.isNotEmpty) {
          filePaths.add(candidate);
        }
      }

      await (_db.delete(_db.records)
            ..where((r) => r.workspaceId.equals(workspaceId) & r.deletedAt.isNotNull()))
          .go();

      return filePaths;
    });
  }

  @override
  Future<FieldDefinition> getOrCreateFieldDefinition({
    required String workspaceId,
    String? categoryId,
    required String fieldKey,
    required String label,
    String dataType = 'text',
    int displayOrder = 0,
  }) async {
    return _getOrCreateFieldDefinitionInternal(
      workspaceId: workspaceId,
      categoryId: categoryId,
      fieldKey: fieldKey,
      label: label,
      dataType: dataType,
      displayOrder: displayOrder,
    );
  }

  Future<FieldDefinition> _getOrCreateFieldDefinitionInternal({
    required String workspaceId,
    String? categoryId,
    required String fieldKey,
    required String label,
    String dataType = 'text',
    int displayOrder = 0,
  }) async {
    final query = _db.select(_db.fieldDefinitions)
      ..where((f) {
        var expr = f.workspaceId.equals(workspaceId) & f.fieldKey.equals(fieldKey);
        if (categoryId != null) {
          expr = expr & f.categoryId.equals(categoryId);
        } else {
          expr = expr & f.categoryId.isNull();
        }
        return expr;
      });

    final existing = await query.getSingleOrNull();
    if (existing != null) {
      return _toDomainFieldDefinition(existing);
    }

    final now = DateTime.now().toUtc();
    final id = const Uuid().v4();
    final companion = FieldDefinitionsCompanion.insert(
      id: id,
      workspaceId: workspaceId,
      categoryId: Value(categoryId),
      fieldKey: fieldKey,
      label: label,
      dataType: Value(dataType),
      displayOrder: Value(displayOrder),
      createdAt: now,
    );

    await _db.into(_db.fieldDefinitions).insert(companion);

    return FieldDefinition(
      id: id,
      workspaceId: workspaceId,
      categoryId: categoryId,
      fieldKey: fieldKey,
      label: label,
      dataType: dataType,
      displayOrder: displayOrder,
      createdAt: now,
    );
  }

  @override
  Future<List<FieldDefinition>> getFieldDefinitions(
    String workspaceId, {
    String? categoryId,
  }) async {
    final query = _db.select(_db.fieldDefinitions)
      ..where((f) {
        var expr = f.workspaceId.equals(workspaceId);
        if (categoryId != null) {
          expr = expr & (f.categoryId.equals(categoryId) | f.categoryId.isNull());
        }
        return expr;
      })
      ..orderBy([(f) => OrderingTerm.asc(f.displayOrder), (f) => OrderingTerm.asc(f.label)]);

    final rows = await query.get();
    return rows.map(_toDomainFieldDefinition).toList();
  }

  @override
  Future<List<CustomFieldEntry>> getCustomFieldsForRecord(String recordId) async {
    final query = _db.select(_db.fieldValues).join([
      innerJoin(
        _db.fieldDefinitions,
        _db.fieldDefinitions.id.equalsExp(_db.fieldValues.fieldDefinitionId),
      ),
    ])..where(_db.fieldValues.recordId.equals(recordId));

    final rows = await query.get();
    return rows.map((row) {
      final def = row.readTable(_db.fieldDefinitions);
      final val = row.readTable(_db.fieldValues);
      return CustomFieldEntry(
        definition: _toDomainFieldDefinition(def),
        value: _toDomainFieldValue(val),
      );
    }).toList();
  }

  @override
  Future<void> saveCustomFieldValues({
    required String recordId,
    required String workspaceId,
    required Map<String, String> fieldValues,
    String? categoryId,
  }) async {
    await _db.transaction(() async {
      final now = DateTime.now().toUtc();
      for (final entry in fieldValues.entries) {
        final trimmed = entry.value.trim();
        if (trimmed.isEmpty) continue;

        await _upsertCustomFieldValueInternal(
          recordId: recordId,
          workspaceId: workspaceId,
          categoryId: categoryId,
          fieldKey: entry.key,
          valueText: trimmed,
          now: now,
        );
      }
    });
  }

  @override
  Stream<Map<String, String>> watchLicensePlatesByWorkspace(String workspaceId) {
    final query = _db.select(_db.fieldValues).join([
      innerJoin(
        _db.fieldDefinitions,
        _db.fieldDefinitions.id.equalsExp(_db.fieldValues.fieldDefinitionId),
      ),
      innerJoin(
        _db.records,
        _db.records.id.equalsExp(_db.fieldValues.recordId),
      ),
    ])
      ..where(
        _db.records.workspaceId.equals(workspaceId) &
            _db.records.deletedAt.isNull() &
            _db.fieldDefinitions.fieldKey.equals('License Plate'),
      );

    return query.watch().map((rows) {
      final result = <String, String>{};
      for (final row in rows) {
        final fieldValue = row.readTable(_db.fieldValues);
        final trimmed = fieldValue.valueText.trim();
        if (trimmed.isNotEmpty) {
          result[fieldValue.recordId] = trimmed;
        }
      }
      return result;
    });
  }

  JoinedSelectStatement _buildActiveWorkspaceQuery(
    String workspaceId, {
    String? recordType,
    String? categoryId,
    String? searchQuery,
  }) {
    final query = _db.select(_db.records).join([
      leftOuterJoin(_db.assets, _db.assets.recordId.equalsExp(_db.records.id)),
    ]);

    var filter = _db.records.workspaceId.equals(workspaceId) & _db.records.deletedAt.isNull();
    if (recordType != null) {
      filter = filter & _db.records.recordType.equals(recordType);
    }
    if (categoryId != null) {
      filter = filter & _db.records.categoryId.equals(categoryId);
    }
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final term = '%${searchQuery.trim().toLowerCase()}%';
      final searchExp = _db.records.title.lower().like(term) |
          _db.records.description.lower().like(term) |
          _db.assets.brand.lower().like(term) |
          _db.assets.model.lower().like(term) |
          _db.assets.serialNumber.lower().like(term) |
          _db.assets.locationDescription.lower().like(term);
      filter = filter & searchExp;
    }

    query
      ..where(filter)
      ..orderBy([OrderingTerm.desc(_db.records.createdAt)]);

    return query;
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
      createdAt: entity.createdAt.toUtc(),
      updatedAt: entity.updatedAt.toUtc(),
      archivedAt: entity.archivedAt?.toUtc(),
      deletedAt: entity.deletedAt?.toUtc(),
    );
  }

  Asset _toDomainAsset(AssetEntity entity) {
    return Asset(
      recordId: entity.recordId,
      purchaseDate: entity.purchaseDate?.toUtc(),
      purchaseAmountMinor: entity.purchaseAmountMinor,
      purchaseCurrency: entity.purchaseCurrency ?? 'PHP',
      brand: entity.brand,
      model: entity.model,
      serialNumber: entity.serialNumber,
      condition: entity.condition,
      locationDescription: entity.locationDescription,
      acquiredFrom: entity.acquiredFrom,
      disposedAt: entity.disposedAt?.toUtc(),
      odometerReading: entity.odometerReading,
      pmsDistanceIntervalKm: entity.pmsDistanceIntervalKm,
      pmsTimeIntervalMonths: entity.pmsTimeIntervalMonths,
      nextPmsDueDate: entity.nextPmsDueDate?.toUtc(),
      nextPmsOdometerTarget: entity.nextPmsOdometerTarget,
      warrantyExpiryDate: entity.warrantyExpiryDate?.toUtc(),
    );
  }

  FieldDefinition _toDomainFieldDefinition(FieldDefinitionEntity entity) {
    return FieldDefinition(
      id: entity.id,
      workspaceId: entity.workspaceId,
      categoryId: entity.categoryId,
      fieldKey: entity.fieldKey,
      label: entity.label,
      dataType: entity.dataType,
      displayOrder: entity.displayOrder,
      createdAt: entity.createdAt.toUtc(),
    );
  }

  FieldValue _toDomainFieldValue(FieldValueEntity entity) {
    return FieldValue(
      id: entity.id,
      recordId: entity.recordId,
      fieldDefinitionId: entity.fieldDefinitionId,
      valueText: entity.valueText,
      createdAt: entity.createdAt.toUtc(),
      updatedAt: entity.updatedAt.toUtc(),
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
      createdAt: Value(record.createdAt.toUtc()),
      updatedAt: Value(record.updatedAt.toUtc()),
      archivedAt: Value(record.archivedAt?.toUtc()),
      deletedAt: Value(record.deletedAt?.toUtc()),
    );
  }

  AssetsCompanion _toAssetCompanion(Asset asset) {
    return AssetsCompanion(
      recordId: Value(asset.recordId),
      purchaseDate: Value(asset.purchaseDate?.toUtc()),
      purchaseAmountMinor: Value(asset.purchaseAmountMinor),
      purchaseCurrency: Value(asset.purchaseCurrency),
      brand: Value(asset.brand),
      model: Value(asset.model),
      serialNumber: Value(asset.serialNumber),
      condition: Value(asset.condition),
      locationDescription: Value(asset.locationDescription),
      acquiredFrom: Value(asset.acquiredFrom),
      disposedAt: Value(asset.disposedAt?.toUtc()),
      odometerReading: Value(asset.odometerReading),
      pmsDistanceIntervalKm: Value(asset.pmsDistanceIntervalKm),
      pmsTimeIntervalMonths: Value(asset.pmsTimeIntervalMonths),
      nextPmsDueDate: Value(asset.nextPmsDueDate?.toUtc()),
      nextPmsOdometerTarget: Value(asset.nextPmsOdometerTarget),
      warrantyExpiryDate: Value(asset.warrantyExpiryDate?.toUtc()),
    );
  }
}
