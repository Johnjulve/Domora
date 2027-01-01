import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/database/record_link_guard.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late RecordRepositoryImpl recordRepo;
  late DocumentRepositoryImpl docRepo;
  late TaskRepositoryImpl taskRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late BillRepositoryImpl billRepo;

  const wsA = AppConstants.defaultWorkspaceId;
  const wsB = 'ws-other';
  final baseTime = DateTime.utc(2026, 12, 1, 10, 0);

  Record makeRecord({
    required String id,
    String workspaceId = wsA,
    required String recordType,
    String title = 'Test Record',
  }) {
    return Record(
      id: id,
      workspaceId: workspaceId,
      recordType: recordType,
      title: title,
      createdAt: baseTime,
      updatedAt: baseTime,
    );
  }

  Future<Map<String, int>> tableCounts() async {
    return {
      'records': (await db.select(db.records).get()).length,
      'assets': (await db.select(db.assets).get()).length,
      'documents': (await db.select(db.documents).get()).length,
      'tasks': (await db.select(db.tasks).get()).length,
      'expenses': (await db.select(db.expenses).get()).length,
      'bills': (await db.select(db.bills).get()).length,
    };
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await WorkspaceRepositoryImpl(db).getOrCreateDefaultWorkspace();
    await db.into(db.workspaces).insert(
          WorkspacesCompanion.insert(
            id: wsB,
            name: 'Second Home',
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );

    recordRepo = RecordRepositoryImpl(db);
    docRepo = DocumentRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);

    // Seed baseline records in wsA and wsB
    await recordRepo.createAssetRecord(
      record: makeRecord(id: 'asset-a', workspaceId: wsA, recordType: 'asset', title: 'Asset A'),
      asset: const Asset(recordId: 'asset-a', odometerReading: 5000),
    );
    await recordRepo.createAssetRecord(
      record: makeRecord(id: 'asset-b', workspaceId: wsB, recordType: 'asset', title: 'Asset B'),
      asset: const Asset(recordId: 'asset-b', odometerReading: 1000),
    );
    await recordRepo.createAssetRecord(
      record: makeRecord(id: 'asset-deleted', workspaceId: wsA, recordType: 'asset', title: 'Deleted Asset'),
      asset: const Asset(recordId: 'asset-deleted'),
    );
    await recordRepo.softDeleteRecord('asset-deleted');

    await taskRepo.createTaskRecord(
      record: makeRecord(id: 'task-a', workspaceId: wsA, recordType: 'task', title: 'Task A'),
      task: const TaskItem(recordId: 'task-a'),
    );
    await taskRepo.createTaskRecord(
      record: makeRecord(id: 'task-b', workspaceId: wsB, recordType: 'task', title: 'Task B'),
      task: const TaskItem(recordId: 'task-b'),
    );
    await taskRepo.createTaskRecord(
      record: makeRecord(id: 'task-deleted', workspaceId: wsA, recordType: 'task', title: 'Deleted Task'),
      task: const TaskItem(recordId: 'task-deleted'),
    );
    await taskRepo.softDeleteTask('task-deleted');

    await billRepo.createBillRecord(
      record: makeRecord(id: 'bill-a', workspaceId: wsA, recordType: 'bill', title: 'Bill A'),
      bill: const BillItem(recordId: 'bill-a', utilityType: 'electricity', amountDueMinor: 10000),
    );
    await billRepo.createBillRecord(
      record: makeRecord(id: 'bill-b', workspaceId: wsB, recordType: 'bill', title: 'Bill B'),
      bill: const BillItem(recordId: 'bill-b', utilityType: 'water', amountDueMinor: 5000),
    );
    await billRepo.createBillRecord(
      record: makeRecord(id: 'bill-deleted', workspaceId: wsA, recordType: 'bill', title: 'Deleted Bill'),
      bill: const BillItem(recordId: 'bill-deleted', utilityType: 'internet', amountDueMinor: 2000),
    );
    await recordRepo.softDeleteRecord('bill-deleted');

    await expenseRepo.createExpenseRecord(
      record: makeRecord(id: 'exp-a', workspaceId: wsA, recordType: 'expense', title: 'Expense A'),
      expense: ExpenseItem(recordId: 'exp-a', amountMinor: 5000, transactionDate: baseTime),
    );
    await expenseRepo.createExpenseRecord(
      record: makeRecord(id: 'exp-b', workspaceId: wsB, recordType: 'expense', title: 'Expense B'),
      expense: ExpenseItem(recordId: 'exp-b', amountMinor: 6000, transactionDate: baseTime),
    );
    await expenseRepo.createExpenseRecord(
      record: makeRecord(id: 'exp-deleted', workspaceId: wsA, recordType: 'expense', title: 'Deleted Expense'),
      expense: ExpenseItem(recordId: 'exp-deleted', amountMinor: 7000, transactionDate: baseTime),
    );
    await expenseRepo.softDeleteExpense('exp-deleted');

    await docRepo.createDocumentRecord(
      record: makeRecord(id: 'doc-a', workspaceId: wsA, recordType: 'document', title: 'Doc A'),
      document: const DocumentItem(recordId: 'doc-a', fileName: 'doc_a.pdf', fileSizeBytes: 1024),
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('record_link_guard primitives', () {
    test('requireNonNegativeInt allows null, 0, positive and rejects negative', () {
      expect(() => requireNonNegativeInt(null, 'amount'), returnsNormally);
      expect(() => requireNonNegativeInt(0, 'amount'), returnsNormally);
      expect(() => requireNonNegativeInt(42, 'amount'), returnsNormally);
      expect(
        () => requireNonNegativeInt(-1, 'amount'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'amount')
              .having((e) => e.message, 'message', contains('amount must be non-negative')),
        ),
      );
    });

    test('requirePositiveInt allows null and positive, rejects 0 and negative', () {
      expect(() => requirePositiveInt(null, 'interval'), returnsNormally);
      expect(() => requirePositiveInt(1, 'interval'), returnsNormally);
      expect(
        () => requirePositiveInt(0, 'interval'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'interval')
              .having((e) => e.message, 'message', contains('interval must be greater than zero')),
        ),
      );
      expect(
        () => requirePositiveInt(-5, 'interval'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('requireActiveLinkedRecord validates workspace, recordType, and active status', () async {
      await expectLater(
        requireActiveLinkedRecord(
          db,
          recordId: 'asset-a',
          expectedWorkspaceId: wsA,
          expectedRecordType: 'asset',
          fieldName: 'linkedAssetRecordId',
        ),
        completes,
      );

      for (final badId in ['asset-b', 'task-a', 'asset-deleted', 'non-existent']) {
        await expectLater(
          requireActiveLinkedRecord(
            db,
            recordId: badId,
            expectedWorkspaceId: wsA,
            expectedRecordType: 'asset',
            fieldName: 'linkedAssetRecordId',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('linkedAssetRecordId'),
                contains('asset'),
                contains(badId),
              ),
            ),
          ),
        );
      }
    });
  });

  group('DocumentRepositoryImpl boundary guardrails', () {
    test('createDocumentRecord rejects negative fileSizeBytes and invalid asset links without DB writes', () async {
      final before = await tableCounts();

      await expectLater(
        docRepo.createDocumentRecord(
          record: makeRecord(id: 'doc-neg', recordType: 'document'),
          document: const DocumentItem(recordId: 'doc-neg', fileName: 'neg.pdf', fileSizeBytes: -1),
        ),
        throwsA(isA<ArgumentError>()),
      );

      for (final badAssetId in ['asset-b', 'task-a', 'asset-deleted', 'missing-asset']) {
        await expectLater(
          docRepo.createDocumentRecord(
            record: makeRecord(id: 'doc-bad-$badAssetId', recordType: 'document'),
            document: DocumentItem(
              recordId: 'doc-bad-$badAssetId',
              fileName: 'bad.pdf',
              linkedAssetRecordId: badAssetId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      expect(await tableCounts(), equals(before));

      // Valid zero-byte document linked to active same-workspace asset succeeds
      await docRepo.createDocumentRecord(
        record: makeRecord(id: 'doc-ok', recordType: 'document'),
        document: const DocumentItem(
          recordId: 'doc-ok',
          fileName: 'empty.txt',
          fileSizeBytes: 0,
          linkedAssetRecordId: 'asset-a',
        ),
      );
      final docs = await docRepo.getDocumentsByWorkspace(wsA, linkedAssetRecordId: 'asset-a');
      expect(docs.map((d) => d.record.id), contains('doc-ok'));
    });

    test('updateDocumentAssetLink rejects soft-deleted, wrong-type, and cross-workspace assets without modifying row', () async {
      await docRepo.updateDocumentAssetLink(
        documentRecordId: 'doc-a',
        linkedAssetRecordId: 'asset-a',
      );

      for (final badAssetId in ['asset-b', 'task-a', 'asset-deleted']) {
        await expectLater(
          docRepo.updateDocumentAssetLink(
            documentRecordId: 'doc-a',
            linkedAssetRecordId: badAssetId,
          ),
          throwsA(isA<StateError>()),
        );
      }

      final docRow = await (db.select(db.documents)..where((d) => d.recordId.equals('doc-a'))).getSingle();
      expect(docRow.linkedAssetRecordId, 'asset-a');
    });

    test('updateDocumentFileAttachment rejects negative fileSizeBytes without modifying row', () async {
      await expectLater(
        docRepo.updateDocumentFileAttachment(
          documentRecordId: 'doc-a',
          fileName: 'corrupt.pdf',
          filePath: '/tmp/corrupt.pdf',
          fileSizeBytes: -10,
        ),
        throwsA(isA<ArgumentError>()),
      );

      final docRow = await (db.select(db.documents)..where((d) => d.recordId.equals('doc-a'))).getSingle();
      expect(docRow.fileName, 'doc_a.pdf');
      expect(docRow.fileSizeBytes, 1024);
    });
  });

  group('TaskRepositoryImpl boundary guardrails', () {
    test('createTaskRecord rejects cross-workspace, wrong-type, and soft-deleted assetRecordId without DB writes', () async {
      final before = await tableCounts();

      for (final badAssetId in ['asset-b', 'doc-a', 'asset-deleted', 'missing-asset']) {
        await expectLater(
          taskRepo.createTaskRecord(
            record: makeRecord(id: 'task-bad-$badAssetId', recordType: 'task'),
            task: TaskItem(recordId: 'task-bad-$badAssetId', assetRecordId: badAssetId),
          ),
          throwsA(isA<StateError>()),
        );
      }

      expect(await tableCounts(), equals(before));

      // Active same-workspace asset succeeds
      await taskRepo.createTaskRecord(
        record: makeRecord(id: 'task-ok', recordType: 'task'),
        task: const TaskItem(recordId: 'task-ok', assetRecordId: 'asset-a'),
      );
      final tasks = await taskRepo.getTasksByWorkspace(wsA, assetRecordId: 'asset-a');
      expect(tasks.map((t) => t.record.id), contains('task-ok'));
    });
  });

  group('ExpenseRepositoryImpl boundary guardrails', () {
    test('createExpenseRecord rejects negative numbers and invalid linked records without DB writes or odometer change', () async {
      final before = await tableCounts();

      await expectLater(
        expenseRepo.createExpenseRecord(
          record: makeRecord(id: 'exp-neg-amt', recordType: 'expense'),
          expense: ExpenseItem(
            recordId: 'exp-neg-amt',
            amountMinor: -1,
            transactionDate: baseTime,
            linkedAssetRecordId: 'asset-a',
            odometerReading: 9999,
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );

      await expectLater(
        expenseRepo.createExpenseRecord(
          record: makeRecord(id: 'exp-neg-odo', recordType: 'expense'),
          expense: ExpenseItem(
            recordId: 'exp-neg-odo',
            amountMinor: 100,
            transactionDate: baseTime,
            linkedAssetRecordId: 'asset-a',
            odometerReading: -5,
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );

      // Invalid linkedAssetRecordId
      for (final badId in ['asset-b', 'task-a', 'asset-deleted']) {
        await expectLater(
          expenseRepo.createExpenseRecord(
            record: makeRecord(id: 'exp-bad-asset-$badId', recordType: 'expense'),
            expense: ExpenseItem(
              recordId: 'exp-bad-asset-$badId',
              amountMinor: 100,
              transactionDate: baseTime,
              linkedAssetRecordId: badId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      // Invalid linkedTaskRecordId
      for (final badId in ['task-b', 'asset-a', 'task-deleted']) {
        await expectLater(
          expenseRepo.createExpenseRecord(
            record: makeRecord(id: 'exp-bad-task-$badId', recordType: 'expense'),
            expense: ExpenseItem(
              recordId: 'exp-bad-task-$badId',
              amountMinor: 100,
              transactionDate: baseTime,
              linkedTaskRecordId: badId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      // Invalid linkedBillRecordId
      for (final badId in ['bill-b', 'asset-a', 'bill-deleted']) {
        await expectLater(
          expenseRepo.createExpenseRecord(
            record: makeRecord(id: 'exp-bad-bill-$badId', recordType: 'expense'),
            expense: ExpenseItem(
              recordId: 'exp-bad-bill-$badId',
              amountMinor: 100,
              transactionDate: baseTime,
              linkedBillRecordId: badId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      expect(await tableCounts(), equals(before));
      final assetA = await (db.select(db.assets)..where((a) => a.recordId.equals('asset-a'))).getSingle();
      expect(assetA.odometerReading, 5000);

      // Valid zero amount & zero odometer with valid links succeeds
      await expenseRepo.createExpenseRecord(
        record: makeRecord(id: 'exp-ok', recordType: 'expense'),
        expense: ExpenseItem(
          recordId: 'exp-ok',
          amountMinor: 0,
          odometerReading: 0,
          transactionDate: baseTime,
          linkedAssetRecordId: 'asset-a',
          linkedTaskRecordId: 'task-a',
          linkedBillRecordId: 'bill-a',
        ),
      );
      final expenses = await expenseRepo.getExpensesByWorkspace(wsA, linkedAssetRecordId: 'asset-a');
      expect(expenses.map((e) => e.record.id), contains('exp-ok'));
    });
  });

  group('BillRepositoryImpl boundary guardrails', () {
    test('createBillRecord rejects negative amountDueMinor and invalid links without DB writes', () async {
      final before = await tableCounts();

      await expectLater(
        billRepo.createBillRecord(
          record: makeRecord(id: 'bill-neg', recordType: 'bill'),
          bill: const BillItem(recordId: 'bill-neg', utilityType: 'water', amountDueMinor: -50),
        ),
        throwsA(isA<ArgumentError>()),
      );

      for (final badAssetId in ['asset-b', 'task-a', 'asset-deleted']) {
        await expectLater(
          billRepo.createBillRecord(
            record: makeRecord(id: 'bill-bad-asset-$badAssetId', recordType: 'bill'),
            bill: BillItem(
              recordId: 'bill-bad-asset-$badAssetId',
              utilityType: 'water',
              amountDueMinor: 500,
              linkedAssetRecordId: badAssetId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      for (final badExpId in ['exp-b', 'asset-a', 'exp-deleted']) {
        await expectLater(
          billRepo.createBillRecord(
            record: makeRecord(id: 'bill-bad-exp-$badExpId', recordType: 'bill'),
            bill: BillItem(
              recordId: 'bill-bad-exp-$badExpId',
              utilityType: 'water',
              amountDueMinor: 500,
              linkedExpenseRecordId: badExpId,
            ),
          ),
          throwsA(isA<StateError>()),
        );
      }

      expect(await tableCounts(), equals(before));

      // Valid zero amountDueMinor + valid same-workspace links succeeds
      final created = await billRepo.createBillRecord(
        record: makeRecord(id: 'bill-ok', recordType: 'bill'),
        bill: const BillItem(
          recordId: 'bill-ok',
          utilityType: 'water',
          amountDueMinor: 0,
          linkedAssetRecordId: 'asset-a',
          linkedExpenseRecordId: 'exp-a',
        ),
      );
      expect(created.bill.amountDueMinor, 0);
      expect(created.bill.linkedAssetRecordId, 'asset-a');
      expect(created.bill.linkedExpenseRecordId, 'exp-a');
    });

    test('updateBillRecord rejects negative amount, missing/deleted/non-bill targets, and cross-workspace spoofed links without modifying row', () async {
      final existing = (await billRepo.getBillById('bill-a'))!;

      // Negative amount
      await expectLater(
        billRepo.updateBillRecord(
          record: existing.record,
          bill: existing.bill.copyWith(amountDueMinor: -1),
        ),
        throwsA(isA<ArgumentError>()),
      );

      // Missing bill record
      await expectLater(
        billRepo.updateBillRecord(
          record: makeRecord(id: 'missing-bill', recordType: 'bill'),
          bill: const BillItem(recordId: 'missing-bill', utilityType: 'water', amountDueMinor: 100),
        ),
        throwsA(isA<StateError>()),
      );

      // Soft-deleted bill record
      await expectLater(
        billRepo.updateBillRecord(
          record: makeRecord(id: 'bill-deleted', recordType: 'bill'),
          bill: const BillItem(recordId: 'bill-deleted', utilityType: 'internet', amountDueMinor: 100),
        ),
        throwsA(isA<StateError>()),
      );

      // Non-bill record ID
      await expectLater(
        billRepo.updateBillRecord(
          record: makeRecord(id: 'asset-a', recordType: 'bill'),
          bill: const BillItem(recordId: 'asset-a', utilityType: 'water', amountDueMinor: 100),
        ),
        throwsA(isA<StateError>()),
      );

      // Cross-workspace spoofing: caller passes record.workspaceId = wsB while bill-a actually belongs to wsA
      await expectLater(
        billRepo.updateBillRecord(
          record: existing.record.copyWith(workspaceId: wsB, title: 'Spoofed'),
          bill: existing.bill.copyWith(linkedAssetRecordId: 'asset-b'),
        ),
        throwsA(isA<StateError>()),
      );

      // Wrong type & soft-deleted targets
      for (final badAssetId in ['asset-b', 'task-a', 'asset-deleted']) {
        await expectLater(
          billRepo.updateBillRecord(
            record: existing.record.copyWith(title: 'Should Not Persist'),
            bill: existing.bill.copyWith(linkedAssetRecordId: badAssetId),
          ),
          throwsA(isA<StateError>()),
        );
      }

      for (final badExpId in ['exp-b', 'asset-a', 'exp-deleted']) {
        await expectLater(
          billRepo.updateBillRecord(
            record: existing.record.copyWith(title: 'Should Not Persist'),
            bill: existing.bill.copyWith(linkedExpenseRecordId: badExpId),
          ),
          throwsA(isA<StateError>()),
        );
      }

      final unchanged = (await billRepo.getBillById('bill-a'))!;
      expect(unchanged.record.title, 'Bill A');
      expect(unchanged.bill.amountDueMinor, 10000);
      expect(unchanged.bill.linkedAssetRecordId, isNull);
      expect(unchanged.bill.linkedExpenseRecordId, isNull);
    });

    test('updateBillRecord rejects mismatched bill.recordId and record.id leaving both bills unchanged', () async {
      final billA = (await billRepo.getBillById('bill-a'))!;
      final billB = (await billRepo.getBillById('bill-b'))!;

      await expectLater(
        billRepo.updateBillRecord(
          record: billA.record.copyWith(title: 'Hijacked Bill A'),
          bill: billB.bill.copyWith(
            amountDueMinor: 99999,
            linkedAssetRecordId: 'asset-a',
          ),
        ),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'bill.recordId')
              .having((e) => e.invalidValue, 'invalidValue', 'bill-b'),
        ),
      );

      final unchangedA = (await billRepo.getBillById('bill-a'))!;
      expect(unchangedA.record.title, 'Bill A');
      expect(unchangedA.bill.amountDueMinor, 10000);
      expect(unchangedA.bill.linkedAssetRecordId, isNull);

      final unchangedB = (await billRepo.getBillById('bill-b'))!;
      expect(unchangedB.record.title, 'Bill B');
      expect(unchangedB.bill.amountDueMinor, 5000);
      expect(unchangedB.bill.linkedAssetRecordId, isNull);
    });
  });

  group('RecordRepositoryImpl asset numeric guardrails', () {
    test('createAssetRecord rejects negative/zero invalid metrics without DB writes', () async {
      final before = await tableCounts();

      final invalidAssets = <String, Asset>{
        'neg-purchase': const Asset(recordId: 'a1', purchaseAmountMinor: -1),
        'neg-odo': const Asset(recordId: 'a2', odometerReading: -1),
        'zero-pms-dist': const Asset(recordId: 'a3', pmsDistanceIntervalKm: 0),
        'neg-pms-dist': const Asset(recordId: 'a4', pmsDistanceIntervalKm: -100),
        'zero-pms-time': const Asset(recordId: 'a5', pmsTimeIntervalMonths: 0),
        'neg-pms-time': const Asset(recordId: 'a6', pmsTimeIntervalMonths: -3),
        'neg-next-pms': const Asset(recordId: 'a7', nextPmsOdometerTarget: -1),
      };

      for (final entry in invalidAssets.entries) {
        await expectLater(
          recordRepo.createAssetRecord(
            record: makeRecord(id: entry.value.recordId, recordType: 'asset', title: entry.key),
            asset: entry.value,
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'Expected ArgumentError for ${entry.key}',
        );
      }

      expect(await tableCounts(), equals(before));

      // Boundary valid values (0 for non-negative fields, 1 for positive intervals) succeed
      final created = await recordRepo.createAssetRecord(
        record: makeRecord(id: 'asset-boundary-ok', recordType: 'asset', title: 'Boundary Vehicle'),
        asset: const Asset(
          recordId: 'asset-boundary-ok',
          purchaseAmountMinor: 0,
          odometerReading: 0,
          pmsDistanceIntervalKm: 1,
          pmsTimeIntervalMonths: 1,
          nextPmsOdometerTarget: 0,
        ),
      );
      expect(created.asset?.odometerReading, 0);
      expect(created.asset?.pmsDistanceIntervalKm, 1);
    });

    test('updateAssetRecord rejects negative/zero invalid metrics without modifying row', () async {
      final existing = (await recordRepo.getRecordWithAsset('asset-a'))!;

      final invalidUpdates = <Asset>[
        existing.asset!.copyWith(purchaseAmountMinor: -100),
        existing.asset!.copyWith(odometerReading: -1),
        existing.asset!.copyWith(pmsDistanceIntervalKm: 0),
        existing.asset!.copyWith(pmsDistanceIntervalKm: -500),
        existing.asset!.copyWith(pmsTimeIntervalMonths: 0),
        existing.asset!.copyWith(pmsTimeIntervalMonths: -1),
        existing.asset!.copyWith(nextPmsOdometerTarget: -10),
      ];

      for (final badAsset in invalidUpdates) {
        await expectLater(
          recordRepo.updateAssetRecord(
            record: existing.record.copyWith(title: 'Should Not Persist'),
            asset: badAsset,
          ),
          throwsA(isA<ArgumentError>()),
        );
      }

      final unchanged = (await recordRepo.getRecordWithAsset('asset-a'))!;
      expect(unchanged.record.title, 'Asset A');
      expect(unchanged.asset!.odometerReading, 5000);
      expect(unchanged.asset!.purchaseAmountMinor, isNull);
      expect(unchanged.asset!.pmsDistanceIntervalKm, isNull);
    });

    test('updateAsset rejects negative/zero invalid metrics without modifying row', () async {
      final existing = (await recordRepo.getRecordWithAsset('asset-a'))!;
      final originalUpdatedAt = existing.record.updatedAt;

      final invalidUpdates = <Asset>[
        existing.asset!.copyWith(purchaseAmountMinor: -100),
        existing.asset!.copyWith(odometerReading: -1),
        existing.asset!.copyWith(pmsDistanceIntervalKm: 0),
        existing.asset!.copyWith(pmsDistanceIntervalKm: -500),
        existing.asset!.copyWith(pmsTimeIntervalMonths: 0),
        existing.asset!.copyWith(pmsTimeIntervalMonths: -1),
        existing.asset!.copyWith(nextPmsOdometerTarget: -10),
      ];

      for (final badAsset in invalidUpdates) {
        await expectLater(
          recordRepo.updateAsset(badAsset),
          throwsA(isA<ArgumentError>()),
        );
      }

      final unchanged = (await recordRepo.getRecordWithAsset('asset-a'))!;
      expect(unchanged.record.updatedAt, originalUpdatedAt);
      expect(unchanged.asset!.odometerReading, 5000);
      expect(unchanged.asset!.purchaseAmountMinor, isNull);
      expect(unchanged.asset!.pmsDistanceIntervalKm, isNull);
      expect(unchanged.asset!.pmsTimeIntervalMonths, isNull);
      expect(unchanged.asset!.nextPmsOdometerTarget, isNull);
    });
  });
}
