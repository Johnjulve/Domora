import 'dart:io';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/google_auth_service.dart';
import 'package:domora/core/services/notification_service.dart';
import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/records/presentation/trash_screen.dart';
import 'package:domora/features/settings/presentation/settings_profile_screen.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  final String testPath;
  _FakePathProviderPlatform(this.testPath);

  @override
  Future<String?> getTemporaryPath() async => testPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => testPath;

  @override
  Future<String?> getApplicationSupportPath() async => testPath;

  @override
  Future<String?> getApplicationCachePath() async => testPath;
}

class _FakeGoogleAuthService extends GoogleAuthService {
  @override
  Future<void> signOut() async {}
}

class _RecordingNotificationService extends LocalNotificationService {
  final List<({int id, String title, String body, DateTime scheduledDate})>
      scheduledCalls = [];
  final List<int> cancelledIds = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> scheduleTaskDueReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
  }) async {
    scheduledCalls.add((
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
    ));
  }

  @override
  Future<void> cancel(int id) async {
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAll() async {}
}

Future<void> _seedWorkspace(AppDatabase db, String workspaceId) async {
  final now = DateTime.utc(2026, 5, 1, 10, 0);
  await db.into(db.workspaces).insertOnConflictUpdate(
        WorkspacesCompanion.insert(
          id: workspaceId,
          name: 'Workspace $workspaceId',
          createdAt: now,
          updatedAt: now,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late RecordRepositoryImpl recordRepo;
  late TaskRepositoryImpl taskRepo;
  late BillRepositoryImpl billRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late DocumentRepositoryImpl docRepo;
  late Directory tempDir;

  const wsId = AppConstants.defaultWorkspaceId;
  const otherWsId = 'ws-other-household';

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('domora_trash_test_');
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);

    db = AppDatabase.forTesting(NativeDatabase.memory());
    await _seedWorkspace(db, wsId);
    await _seedWorkspace(db, otherWsId);

    recordRepo = RecordRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    docRepo = DocumentRepositoryImpl(db);
  });

  tearDown(() async {
    await db.close();
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('RecordRepositoryImpl Trash & Restore Operations', () {
    test('watchDeletedRecordsByWorkspace returns only target workspace soft-deleted records ordered newest-deleted first', () async {
      final t1 = DateTime.utc(2026, 5, 1, 8, 0);
      final t2 = DateTime.utc(2026, 5, 2, 8, 0);
      final t3 = DateTime.utc(2026, 5, 3, 8, 0);

      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'active-1',
              workspaceId: wsId,
              recordType: 'asset',
              title: 'Active Asset',
              createdAt: t1,
              updatedAt: t1,
            ),
          );
      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'trashed-old',
              workspaceId: wsId,
              recordType: 'asset',
              title: 'Older Trashed Asset',
              createdAt: t1,
              updatedAt: t1,
              deletedAt: Value(t1),
            ),
          );
      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'trashed-tie-older-upd',
              workspaceId: wsId,
              recordType: 'task',
              title: 'Same DeletedAt Older Update',
              createdAt: t1,
              updatedAt: t1,
              deletedAt: Value(t2),
            ),
          );
      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'trashed-tie-newer-upd',
              workspaceId: wsId,
              recordType: 'bill',
              title: 'Same DeletedAt Newer Update',
              createdAt: t1,
              updatedAt: t3,
              deletedAt: Value(t2),
            ),
          );
      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'trashed-newest',
              workspaceId: wsId,
              recordType: 'document',
              title: 'Newest Trashed Doc',
              createdAt: t1,
              updatedAt: t3,
              deletedAt: Value(t3),
            ),
          );
      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'other-ws-trashed',
              workspaceId: otherWsId,
              recordType: 'asset',
              title: 'Other Workspace Trashed',
              createdAt: t1,
              updatedAt: t3,
              deletedAt: Value(t3),
            ),
          );

      final deleted = await recordRepo.watchDeletedRecordsByWorkspace(wsId).first;
      expect(
        deleted.map((r) => r.id).toList(),
        [
          'trashed-newest',
          'trashed-tie-newer-upd',
          'trashed-tie-older-upd',
          'trashed-old',
        ],
      );
    });

    test('restoreRecord restores asset, task, bill, and document and is idempotent on active or missing IDs', () async {
      final now = DateTime.utc(2026, 5, 1, 9, 0);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-r1',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Kitchen Fridge',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-r1', brand: 'LG'),
      );
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-r1',
          workspaceId: wsId,
          recordType: 'task',
          title: 'Clean Filters',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(recordId: 'task-r1', status: 'pending'),
      );
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-r1',
          workspaceId: wsId,
          recordType: 'bill',
          title: 'Water Utility',
          createdAt: now,
          updatedAt: now,
        ),
        bill: const BillItem(recordId: 'bill-r1', amountDueMinor: 85000),
      );
      await docRepo.createDocumentRecord(
        record: Record(
          id: 'doc-r1',
          workspaceId: wsId,
          recordType: 'document',
          title: 'Fridge Warranty',
          createdAt: now,
          updatedAt: now,
        ),
        document: const DocumentItem(recordId: 'doc-r1', fileName: 'warranty.pdf'),
      );

      // Idempotent on active and missing before deletion
      expect(await recordRepo.restoreRecord('asset-r1'), isFalse);
      expect(await recordRepo.restoreRecord('does-not-exist'), isFalse);

      // Soft-delete all four
      await recordRepo.softDeleteRecord('asset-r1');
      await taskRepo.softDeleteTask('task-r1');
      await recordRepo.softDeleteRecord('bill-r1');
      await docRepo.softDeleteDocument('doc-r1');

      expect(await recordRepo.getRecordWithAsset('asset-r1'), isNull);
      expect(await taskRepo.getTasksByWorkspace(wsId), isEmpty);
      expect(await billRepo.getBillById('bill-r1'), isNull);
      expect(await docRepo.getDocumentsByWorkspace(wsId), isEmpty);

      // Restore all four
      expect(await recordRepo.restoreRecord('asset-r1'), isTrue);
      expect(await recordRepo.restoreRecord('task-r1'), isTrue);
      expect(await recordRepo.restoreRecord('bill-r1'), isTrue);
      expect(await recordRepo.restoreRecord('doc-r1'), isTrue);

      // Second restore is idempotent -> returns false
      expect(await recordRepo.restoreRecord('asset-r1'), isFalse);

      expect((await recordRepo.getRecordWithAsset('asset-r1'))?.record.title, 'Kitchen Fridge');
      expect((await taskRepo.getTasksByWorkspace(wsId)).map((t) => t.record.id), ['task-r1']);
      expect((await billRepo.getBillById('bill-r1'))?.record.title, 'Water Utility');
      expect((await docRepo.getDocumentsByWorkspace(wsId)).map((d) => d.record.id), ['doc-r1']);
    });

    test('restoreRecord advances active asset odometer monotonically when restoring an expense', () async {
      final now = DateTime.utc(2026, 5, 1, 9, 0);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'car-1',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Toyota Corolla',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'car-1', odometerReading: 10000),
      );

      // Expense 1 advances odometer to 15000, then soft-delete rolls back to null
      // (no other active expense logs exist)
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-high',
          workspaceId: wsId,
          recordType: 'expense',
          title: '15k PMS',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-high',
          amountMinor: 450000,
          transactionDate: DateTime.utc(2026, 5, 10),
          linkedAssetRecordId: 'car-1',
          odometerReading: 15000,
        ),
      );
      await expenseRepo.softDeleteExpense('exp-high');
      expect((await recordRepo.getRecordWithAsset('car-1'))?.asset?.odometerReading, isNull);

      // Restore exp-high -> odometer advances from null to 15000
      expect(await recordRepo.restoreRecord('exp-high'), isTrue);
      expect((await recordRepo.getRecordWithAsset('car-1'))?.asset?.odometerReading, 15000);

      // Set odometer to 14000 and restore a 18000 trashed expense -> advances 14000 -> 18000
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-higher',
          workspaceId: wsId,
          recordType: 'expense',
          title: '18k PMS',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-higher',
          amountMinor: 480000,
          transactionDate: DateTime.utc(2026, 5, 20),
          linkedAssetRecordId: 'car-1',
          odometerReading: 18000,
        ),
      );
      await recordRepo.softDeleteRecord('exp-higher');
      await (db.update(db.assets)..where((a) => a.recordId.equals('car-1')))
          .write(const AssetsCompanion(odometerReading: Value(14000)));
      expect(await recordRepo.restoreRecord('exp-higher'), isTrue);
      expect((await recordRepo.getRecordWithAsset('car-1'))?.asset?.odometerReading, 18000);

      // Insert lower historical trashed expense (12000) -> restore must NOT regress 18000
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-low',
          workspaceId: wsId,
          recordType: 'expense',
          title: 'Old 12k Service',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-low',
          amountMinor: 200000,
          transactionDate: DateTime.utc(2026, 4, 1),
          linkedAssetRecordId: 'car-1',
          odometerReading: 12000,
        ),
      );
      await recordRepo.softDeleteRecord('exp-low');
      expect(await recordRepo.restoreRecord('exp-low'), isTrue);
      expect((await recordRepo.getRecordWithAsset('car-1'))?.asset?.odometerReading, 18000);
    });

    test('restoreRecord reconciles one-time and recurring bill links without advancing recurring dueDate', () async {
      final now = DateTime.utc(2026, 5, 1, 9, 0);

      // 1) One-time bill paid -> payment expense soft-deleted -> restored
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-onetime',
          workspaceId: wsId,
          recordType: 'bill',
          title: 'Annual Property Tax',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-onetime',
          amountDueMinor: 1200000,
          dueDate: DateTime.utc(2026, 5, 20),
          paymentStatus: 'unpaid',
        ),
      );
      final paidOneTime = await billRepo.markBillAsPaid(
        billRecordId: 'bill-onetime',
        paidAt: DateTime.utc(2026, 5, 15, 12, 0),
      );
      final oneTimeExpId = paidOneTime.bill.linkedExpenseRecordId!;

      await expenseRepo.softDeleteExpense(oneTimeExpId);
      final rolledBackOneTime = (await billRepo.getBillById('bill-onetime'))!;
      expect(rolledBackOneTime.bill.paymentStatus, 'unpaid');
      expect(rolledBackOneTime.bill.linkedExpenseRecordId, isNull);

      expect(await recordRepo.restoreRecord(oneTimeExpId), isTrue);
      final reconciledOneTime = (await billRepo.getBillById('bill-onetime'))!;
      expect(reconciledOneTime.bill.paymentStatus, 'paid');
      expect(reconciledOneTime.bill.linkedExpenseRecordId, oneTimeExpId);
      expect(reconciledOneTime.bill.paidAt, DateTime.utc(2026, 5, 15, 12, 0));

      // 2) Recurring bill: restore newer expense updates paidAt & linkedExpenseRecordId WITHOUT changing dueDate
      final originalDueDate = DateTime.utc(2026, 6, 15);
      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-recurring',
          workspaceId: wsId,
          recordType: 'bill',
          title: 'Fiber Internet',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-recurring',
          amountDueMinor: 189900,
          dueDate: originalDueDate,
          paymentStatus: 'unpaid',
          recurrenceCycle: 'monthly',
          paidAt: DateTime.utc(2026, 5, 10),
        ),
      );

      // Trashed newer payment expense (2026-05-20)
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-rec-newer',
          workspaceId: wsId,
          recordType: 'expense',
          title: 'Paid: Fiber Internet (May 20)',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-rec-newer',
          amountMinor: 189900,
          transactionDate: DateTime.utc(2026, 5, 20),
          linkedBillRecordId: 'bill-recurring',
        ),
      );
      await recordRepo.softDeleteRecord('exp-rec-newer');

      // Trashed older payment expense (2026-04-05)
      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'exp-rec-older',
          workspaceId: wsId,
          recordType: 'expense',
          title: 'Paid: Fiber Internet (Apr 5)',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'exp-rec-older',
          amountMinor: 189900,
          transactionDate: DateTime.utc(2026, 4, 5),
          linkedBillRecordId: 'bill-recurring',
        ),
      );
      await recordRepo.softDeleteRecord('exp-rec-older');

      // Restore newer expense -> paidAt & linkedExpenseRecordId update, dueDate stays untouched
      expect(await recordRepo.restoreRecord('exp-rec-newer'), isTrue);
      final afterNewerRestore = (await billRepo.getBillById('bill-recurring'))!;
      expect(afterNewerRestore.bill.dueDate, originalDueDate);
      expect(afterNewerRestore.bill.paidAt, DateTime.utc(2026, 5, 20));
      expect(afterNewerRestore.bill.linkedExpenseRecordId, 'exp-rec-newer');

      // Restore older expense -> must NOT overwrite newer paidAt or linkedExpenseRecordId
      expect(await recordRepo.restoreRecord('exp-rec-older'), isTrue);
      final afterOlderRestore = (await billRepo.getBillById('bill-recurring'))!;
      expect(afterOlderRestore.bill.dueDate, originalDueDate);
      expect(afterOlderRestore.bill.paidAt, DateTime.utc(2026, 5, 20));
      expect(afterOlderRestore.bill.linkedExpenseRecordId, 'exp-rec-newer');
    });

    test('permanentlyDeleteRecord rejects active and missing records with StateError and hard-deletes trashed records with cascade', () async {
      final now = DateTime.utc(2026, 5, 1, 9, 0);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-perm',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Old Router',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-perm', brand: 'TP-Link'),
        customFields: const {'Location': 'Living Room'},
      );
      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-linked',
          workspaceId: wsId,
          recordType: 'task',
          title: 'Firmware Update',
          createdAt: now,
          updatedAt: now,
        ),
        task: const TaskItem(
          recordId: 'task-linked',
          assetRecordId: 'asset-perm',
        ),
      );
      await docRepo.createDocumentRecord(
        record: Record(
          id: 'doc-perm',
          workspaceId: wsId,
          recordType: 'document',
          title: 'Router Manual',
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: 'doc-perm',
          fileName: 'manual.pdf',
          filePath: p.join(tempDir.path, 'vault', 'manual.pdf'),
        ),
      );

      // Guard: active record throws StateError and stays in DB
      await expectLater(
        recordRepo.permanentlyDeleteRecord('asset-perm'),
        throwsStateError,
      );
      expect(await recordRepo.getRecordWithAsset('asset-perm'), isNotNull);

      // Guard: missing record throws StateError
      await expectLater(
        recordRepo.permanentlyDeleteRecord('non-existent-id'),
        throwsStateError,
      );

      // Soft-delete then permanently delete asset
      await recordRepo.softDeleteRecord('asset-perm');
      final assetReturnPath = await recordRepo.permanentlyDeleteRecord('asset-perm');
      expect(assetReturnPath, isNull);

      // Parent & child tables cascaded; linked active task assetRecordId nulled
      expect(
        await (db.select(db.records)..where((r) => r.id.equals('asset-perm'))).getSingleOrNull(),
        isNull,
      );
      expect(
        await (db.select(db.assets)..where((a) => a.recordId.equals('asset-perm'))).getSingleOrNull(),
        isNull,
      );
      expect(
        await (db.select(db.fieldValues)..where((v) => v.recordId.equals('asset-perm'))).get(),
        isEmpty,
      );
      final linkedTask = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-linked'))).getSingle();
      expect(linkedTask.assetRecordId, isNull);

      // Soft-delete then permanently delete document returns filePath and cascades documents row
      await docRepo.softDeleteDocument('doc-perm');
      final docReturnPath = await recordRepo.permanentlyDeleteRecord('doc-perm');
      expect(docReturnPath, p.join(tempDir.path, 'vault', 'manual.pdf'));
      expect(
        await (db.select(db.documents)..where((d) => d.recordId.equals('doc-perm'))).getSingleOrNull(),
        isNull,
      );
    });

    test('emptyTrash deletes only soft-deleted records in target workspace and returns document file paths', () async {
      final now = DateTime.utc(2026, 5, 1, 9, 0);
      final docAPath = p.join(tempDir.path, 'vault', 'ws_a_doc.pdf');
      final docBPath = p.join(tempDir.path, 'vault', 'ws_b_doc.pdf');

      // Active asset in wsId (must survive)
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'active-ws-a',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Active Sofa',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'active-ws-a'),
      );

      // Trashed asset & document in wsId (must be hard-deleted)
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'trash-asset-a',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Broken Lamp',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'trash-asset-a'),
      );
      await recordRepo.softDeleteRecord('trash-asset-a');

      await docRepo.createDocumentRecord(
        record: Record(
          id: 'trash-doc-a',
          workspaceId: wsId,
          recordType: 'document',
          title: 'Old Receipt',
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: 'trash-doc-a',
          fileName: 'ws_a_doc.pdf',
          filePath: docAPath,
        ),
      );
      await docRepo.softDeleteDocument('trash-doc-a');

      // Trashed document in OTHER workspace (must survive!)
      await docRepo.createDocumentRecord(
        record: Record(
          id: 'trash-doc-b',
          workspaceId: otherWsId,
          recordType: 'document',
          title: 'Other Workspace Doc',
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: 'trash-doc-b',
          fileName: 'ws_b_doc.pdf',
          filePath: docBPath,
        ),
      );
      await docRepo.softDeleteDocument('trash-doc-b');

      final removedPaths = await recordRepo.emptyTrash(wsId);
      expect(removedPaths, [docAPath]);

      // wsId trash is empty; active record preserved
      expect(await recordRepo.watchDeletedRecordsByWorkspace(wsId).first, isEmpty);
      expect(await recordRepo.getRecordWithAsset('active-ws-a'), isNotNull);

      // otherWsId trash is completely untouched
      final otherTrash = await recordRepo.watchDeletedRecordsByWorkspace(otherWsId).first;
      expect(otherTrash.map((r) => r.id).toList(), ['trash-doc-b']);
    });
  });

  group('deleteOwnedVaultFiles Safety Guard', () {
    test('deletes files strictly inside appDocsDir/vault and refuses outside or traversal paths', () async {
      final docsDir = await Directory(p.join(tempDir.path, 'docs')).create();
      final vaultDir = await Directory(p.join(docsDir.path, 'vault')).create();
      final siblingDir = await Directory(p.join(docsDir.path, 'vault_other')).create();

      final ownedFile1 = File(p.join(vaultDir.path, 'receipt.pdf'));
      final ownedFile2 = File(p.join(vaultDir.path, 'nested', 'warranty.pdf'));
      final outsideFile = File(p.join(docsDir.path, 'outside.pdf'));
      final siblingFile = File(p.join(siblingDir.path, 'sibling.pdf'));

      await ownedFile1.writeAsString('owned-1');
      await ownedFile2.create(recursive: true);
      await ownedFile2.writeAsString('owned-2');
      await outsideFile.writeAsString('keep-outside');
      await siblingFile.writeAsString('keep-sibling');

      final traversalAbsolute = p.join(vaultDir.path, '..', 'outside.pdf');
      final missingVaultFile = p.join(vaultDir.path, 'does_not_exist.pdf');

      await deleteOwnedVaultFiles(
        [
          ownedFile1.path,
          ownedFile2.path,
          outsideFile.path,
          siblingFile.path,
          traversalAbsolute,
          '../outside.pdf',
          missingVaultFile,
          vaultDir.path,
        ],
        appDocsDir: docsDir,
      );

      expect(ownedFile1.existsSync(), isFalse);
      expect(ownedFile2.existsSync(), isFalse);
      expect(outsideFile.existsSync(), isTrue);
      expect(siblingFile.existsSync(), isTrue);
      expect(vaultDir.existsSync(), isTrue);
    });
  });

  group('TrashScreen & SettingsProfileScreen Widget Tests', () {
    Widget buildTrashApp({
      ThemeData? theme,
      NotificationService? notificationService,
      AppPreferences? prefs,
    }) {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(
            prefs ?? AppPreferences.forTesting(),
          ),
          notificationServiceProvider.overrideWithValue(
            notificationService ?? _RecordingNotificationService(),
          ),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.lightTheme,
          home: const TrashScreen(),
        ),
      );
    }

    Widget buildSettingsApp({
      ThemeData? theme,
      NotificationService? notificationService,
    }) {
      final keyStore = InMemorySecureKeyStore();
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(AppPreferences.forTesting()),
          secureKeyStoreProvider.overrideWithValue(keyStore),
          pinLockServiceProvider.overrideWithValue(
            PinLockService(keyStore, pbkdf2Iterations: 1000),
          ),
          recoveryKeyServiceProvider.overrideWithValue(
            RecoveryKeyService(keyStore),
          ),
          googleAuthServiceProvider.overrideWithValue(_FakeGoogleAuthService()),
          notificationServiceProvider.overrideWithValue(
            notificationService ?? _RecordingNotificationService(),
          ),
          workspaceRepositoryProvider.overrideWithValue(
            WorkspaceRepositoryImpl(db),
          ),
          categoryRepositoryProvider.overrideWithValue(
            CategoryRepositoryImpl(db),
          ),
          backupRepositoryProvider.overrideWithValue(BackupRepositoryImpl(db)),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.lightTheme,
          home: const SettingsProfileScreen(),
        ),
      );
    }

    Future<void> flush(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('TrashScreen renders empty state and hides Empty Trash button', (tester) async {
      await tester.pumpWidget(buildTrashApp());
      await tester.pumpAndSettle();

      expect(find.text('Recently Deleted'), findsOneWidget);
      expect(find.text('Trash is Empty'), findsOneWidget);
      expect(find.byKey(const Key('empty_trash_button')), findsNothing);
      await flush(tester);
    });

    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      testWidgets('TrashScreen renders all 5 trashed record types at 360x800 in ${theme.brightness}', (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final now = DateTime.utc(2026, 5, 10, 9, 0);
        await recordRepo.createAssetRecord(
          record: Record(
            id: 't-asset',
            workspaceId: wsId,
            recordType: 'asset',
            title: 'Honda Civic',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: 't-asset'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 't-task',
            workspaceId: wsId,
            recordType: 'task',
            title: 'Replace Air Filter',
            createdAt: now,
            updatedAt: now,
          ),
          task: const TaskItem(recordId: 't-task'),
        );
        await billRepo.createBillRecord(
          record: Record(
            id: 't-bill',
            workspaceId: wsId,
            recordType: 'bill',
            title: 'Electricity Bill',
            createdAt: now,
            updatedAt: now,
          ),
          bill: const BillItem(recordId: 't-bill', amountDueMinor: 350000),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 't-expense',
            workspaceId: wsId,
            recordType: 'expense',
            title: 'Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 't-expense',
            amountMinor: 120000,
            transactionDate: now,
          ),
        );
        await docRepo.createDocumentRecord(
          record: Record(
            id: 't-doc',
            workspaceId: wsId,
            recordType: 'document',
            title: 'OR/CR Copy',
            createdAt: now,
            updatedAt: now,
          ),
          document: const DocumentItem(recordId: 't-doc', fileName: 'orcr.pdf'),
        );

        await recordRepo.softDeleteRecord('t-asset');
        await taskRepo.softDeleteTask('t-task');
        await recordRepo.softDeleteRecord('t-bill');
        await expenseRepo.softDeleteExpense('t-expense');
        await docRepo.softDeleteDocument('t-doc');

        await tester.pumpWidget(buildTrashApp(theme: theme));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('empty_trash_button')), findsOneWidget);
        expect(find.text('Honda Civic'), findsOneWidget);

        // Filter by Documents
        await tester.ensureVisible(find.byKey(const Key('trash_filter_document')));
        await tester.tap(find.byKey(const Key('trash_filter_document')));
        await tester.pumpAndSettle();

        expect(find.text('OR/CR Copy'), findsOneWidget);
        expect(find.text('Honda Civic'), findsNothing);
        expect(tester.takeException(), isNull);
        await flush(tester);
      });
    }

    testWidgets('TrashScreen restores a trashed pending task and reschedules its due reminder', (tester) async {
      final now = DateTime.now().toUtc();
      final futureDue = DateTime.now().add(const Duration(days: 3));
      final fakeNotifications = _RecordingNotificationService();

      await taskRepo.createTaskRecord(
        record: Record(
          id: 'restore-task-1',
          workspaceId: wsId,
          recordType: 'task',
          title: 'Inspect Smoke Detectors',
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: 'restore-task-1',
          dueDate: futureDue,
          status: 'pending',
        ),
      );
      await taskRepo.softDeleteTask('restore-task-1');

      await tester.pumpWidget(
        buildTrashApp(notificationService: fakeNotifications),
      );
      await tester.pumpAndSettle();

      expect(find.text('Inspect Smoke Detectors'), findsOneWidget);

      await tester.tap(find.byKey(const Key('trash_restore_restore-task-1')));
      await tester.pumpAndSettle();

      expect(find.text('Trash is Empty'), findsOneWidget);
      expect(find.text('Restored "Inspect Smoke Detectors"'), findsOneWidget);

      final activeTasks = await taskRepo.getTasksByWorkspace(wsId);
      expect(activeTasks.map((t) => t.record.id), ['restore-task-1']);
      expect(fakeNotifications.scheduledCalls.length, 1);
      expect(
        fakeNotifications.scheduledCalls.single.id,
        NotificationService.taskReminderNotificationId('restore-task-1'),
      );
      await flush(tester);
    });

    testWidgets('TrashScreen permanently deletes a trashed document with confirmation and removes its vault file', (tester) async {
      final now = DateTime.utc(2026, 5, 10, 9, 0);
      final vaultDir = Directory(p.join(tempDir.path, 'vault'))..createSync(recursive: true);
      final vaultFile = File(p.join(vaultDir.path, 'old_receipt.pdf'))
        ..writeAsStringSync('receipt-bytes');

      await docRepo.createDocumentRecord(
        record: Record(
          id: 'perm-doc-1',
          workspaceId: wsId,
          recordType: 'document',
          title: 'Old Receipt PDF',
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: 'perm-doc-1',
          fileName: 'old_receipt.pdf',
          filePath: vaultFile.path,
        ),
      );
      await docRepo.softDeleteDocument('perm-doc-1');

      await tester.pumpWidget(buildTrashApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('trash_delete_forever_perm-doc-1')));
      await tester.pumpAndSettle();

      expect(find.text('Delete Forever?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_delete_forever_button')));
      for (int i = 0;
          i < 25 &&
              find.text('Permanently deleted "Old Receipt PDF"').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('Trash is Empty'), findsOneWidget);
      expect(find.text('Permanently deleted "Old Receipt PDF"'), findsOneWidget);
      expect(
        await (db.select(db.records)..where((r) => r.id.equals('perm-doc-1'))).getSingleOrNull(),
        isNull,
      );
      expect(vaultFile.existsSync(), isFalse);
      await flush(tester);
    });

    testWidgets('TrashScreen empties all trashed records with confirmation dialog and deletes owned vault files', (tester) async {
      final now = DateTime.utc(2026, 5, 10, 9, 0);
      final vaultDir = Directory(p.join(tempDir.path, 'vault'))..createSync(recursive: true);
      final docFile = File(p.join(vaultDir.path, 'empty_me.pdf'))
        ..writeAsStringSync('pdf');

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'empty-asset-1',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Old Chair',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'empty-asset-1'),
      );
      await docRepo.createDocumentRecord(
        record: Record(
          id: 'empty-doc-1',
          workspaceId: wsId,
          recordType: 'document',
          title: 'Expired Policy',
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: 'empty-doc-1',
          fileName: 'empty_me.pdf',
          filePath: docFile.path,
        ),
      );
      await recordRepo.softDeleteRecord('empty-asset-1');
      await docRepo.softDeleteDocument('empty-doc-1');

      await tester.pumpWidget(buildTrashApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('empty_trash_button')));
      await tester.pumpAndSettle();

      expect(find.text('Empty Trash?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_empty_trash_button')));
      for (int i = 0;
          i < 25 && find.text('Trash emptied').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('Trash is Empty'), findsOneWidget);
      expect(find.text('Trash emptied'), findsOneWidget);
      expect(
        await (db.select(db.records)
              ..where((r) => r.workspaceId.equals(wsId) & r.deletedAt.isNotNull()))
            .get(),
        isEmpty,
      );
      expect(docFile.existsSync(), isFalse);
      await flush(tester);
    });

    testWidgets('SettingsProfileScreen shows live Recently Deleted count and navigates to TrashScreen', (tester) async {
      final now = DateTime.utc(2026, 5, 10, 9, 0);

      await tester.pumpWidget(buildSettingsApp());
      await tester.pumpAndSettle();

      final trashRow = find.byKey(const Key('open_trash_screen_row'));
      await tester.ensureVisible(trashRow);
      await tester.pumpAndSettle();

      expect(trashRow, findsOneWidget);
      expect(find.descendant(of: trashRow, matching: find.text('Recently Deleted')), findsOneWidget);
      expect(find.descendant(of: trashRow, matching: find.text('Empty')), findsOneWidget);

      // Soft-delete two records and verify live count updates
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'settings-trash-1',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Spare Monitor',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'settings-trash-1'),
      );
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'settings-trash-2',
          workspaceId: wsId,
          recordType: 'asset',
          title: 'Desk Lamp',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'settings-trash-2'),
      );
      await recordRepo.softDeleteRecord('settings-trash-1');
      await recordRepo.softDeleteRecord('settings-trash-2');

      await tester.pumpAndSettle();
      expect(find.descendant(of: trashRow, matching: find.text('2 items')), findsOneWidget);

      // Tap row to navigate to TrashScreen
      await tester.tap(trashRow);
      await tester.pumpAndSettle();

      expect(find.byType(TrashScreen), findsOneWidget);
      expect(find.text('Spare Monitor'), findsOneWidget);
      expect(find.text('Desk Lamp'), findsOneWidget);
      await flush(tester);
    });
  });
}
