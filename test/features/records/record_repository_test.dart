import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:domora/features/workspaces/domain/workspace.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late RecordRepository recordRepository;
  late WorkspaceRepository workspaceRepository;
  late CategoryRepositoryImpl categoryRepository;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    recordRepository = RecordRepositoryImpl(db);
    workspaceRepository = WorkspaceRepositoryImpl(db);
    categoryRepository = CategoryRepositoryImpl(db);

    // Bootstrap default personal workspace and system categories
    await workspaceRepository.getOrCreateDefaultWorkspace();
    await categoryRepository.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  group('RecordRepositoryImpl Tests', () {
    test('Can create standalone universal record and retrieve it', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);
      final record = Record(
        id: 'rec-generic-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'note',
        title: 'Meeting Notes',
        description: 'Discussion on household maintenance schedule',
        createdAt: now,
        updatedAt: now,
      );

      final created = await recordRepository.createRecord(record);
      expect(created.id, record.id);
      expect(created.title, 'Meeting Notes');

      final retrieved = await recordRepository.getRecordWithAsset('rec-generic-1');
      expect(retrieved, isNotNull);
      expect(retrieved!.record.title, 'Meeting Notes');
      expect(retrieved.asset, isNull);
    });

    test('Can atomically create Record with Asset details', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);
      const recordId = 'rec-asset-100';

      final record = Record(
        id: recordId,
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'asset',
        title: 'Sony Bravia 65" 4K OLED',
        createdAt: now,
        updatedAt: now,
      );

      final asset = Asset(
        recordId: recordId,
        brand: 'Sony',
        model: 'A80L',
        serialNumber: 'SN-998877',
        purchaseAmountMinor: 11000000, // 110,000.00 PHP
        purchaseCurrency: 'PHP',
        condition: 'Mint',
        locationDescription: 'Living Room',
      );

      final result = await recordRepository.createAssetRecord(
        record: record,
        asset: asset,
      );

      expect(result.record.id, recordId);
      expect(result.asset, isNotNull);
      expect(result.asset!.brand, 'Sony');
      expect(result.asset!.purchaseAmountMinor, 11000000);

      // Verify retrieval through getRecordWithAsset
      final retrieved = await recordRepository.getRecordWithAsset(recordId);
      expect(retrieved, isNotNull);
      expect(retrieved!.record.title, 'Sony Bravia 65" 4K OLED');
      expect(retrieved.asset!.model, 'A80L');
      expect(retrieved.asset!.locationDescription, 'Living Room');
    });

    test('Querying active records filters by workspace and recordType', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);

      // Create an asset record
      await recordRepository.createAssetRecord(
        record: Record(
          id: 'rec-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Dyson V15 Vacuum',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'rec-1', brand: 'Dyson'),
      );

      // Create a document record
      await recordRepository.createRecord(
        Record(
          id: 'rec-2',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'document',
          title: 'Insurance Policy PDF',
          createdAt: now.add(const Duration(minutes: 5)),
          updatedAt: now.add(const Duration(minutes: 5)),
        ),
      );

      // Query all records in workspace
      final all = await recordRepository.getActiveRecordsByWorkspace(AppConstants.defaultWorkspaceId);
      expect(all.length, 2);

      // Filter by recordType 'asset'
      final assetsOnly = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        recordType: 'asset',
      );
      expect(assetsOnly.length, 1);
      expect(assetsOnly.first.record.title, 'Dyson V15 Vacuum');
      expect(assetsOnly.first.asset, isNotNull);

      // Filter by recordType 'document'
      final docsOnly = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        recordType: 'document',
      );
      expect(docsOnly.length, 1);
      expect(docsOnly.first.record.title, 'Insurance Policy PDF');
      expect(docsOnly.first.asset, isNull);
    });

    test('Soft deleting a record excludes it from active queries and details', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);
      const recordId = 'rec-to-soft-delete';

      await recordRepository.createAssetRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Old Microwave',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: recordId, brand: 'Samsung'),
      );

      expect((await recordRepository.getActiveRecordsByWorkspace(AppConstants.defaultWorkspaceId)).length, 1);

      // Soft delete
      await recordRepository.softDeleteRecord(recordId);

      // Active records should now be empty
      final active = await recordRepository.getActiveRecordsByWorkspace(AppConstants.defaultWorkspaceId);
      expect(active.isEmpty, isTrue);

      // getRecordWithAsset should return null for soft-deleted record
      final detail = await recordRepository.getRecordWithAsset(recordId);
      expect(detail, isNull);
    });

    test('Can update Asset metadata and Record details independently', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);
      const recordId = 'rec-update-test';

      await recordRepository.createAssetRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Refrigerator',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(
          recordId: recordId,
          brand: 'LG',
          condition: 'Good',
          locationDescription: 'Kitchen',
        ),
      );

      // Update asset location and condition
      await recordRepository.updateAsset(
        const Asset(
          recordId: recordId,
          brand: 'LG',
          condition: 'Repaired',
          locationDescription: 'Basement Storage',
        ),
      );

      final updated = await recordRepository.getRecordWithAsset(recordId);
      expect(updated!.asset!.condition, 'Repaired');
      expect(updated.asset!.locationDescription, 'Basement Storage');
    });

    test('watchActiveRecordsByWorkspace emits changes reactively', () async {
      final stream = recordRepository.watchActiveRecordsByWorkspace(AppConstants.defaultWorkspaceId);

      expectLater(
        stream,
        emitsThrough(hasLength(1)),
      );

      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);
      await recordRepository.createRecord(
        Record(
          id: 'rec-stream-test',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Reactive TV',
          createdAt: now,
          updatedAt: now,
        ),
      );
    });

    test('Querying active records filters by categoryId', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);

      await recordRepository.createAssetRecord(
        record: Record(
          id: 'rec-cat-appliances',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-appliances',
          recordType: 'asset',
          title: 'Bosch Series 8 Dishwasher',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'rec-cat-appliances', brand: 'Bosch'),
      );

      await recordRepository.createAssetRecord(
        record: Record(
          id: 'rec-cat-vehicles',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-vehicles',
          recordType: 'asset',
          title: 'Mazda CX-5',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'rec-cat-vehicles', brand: 'Mazda'),
      );

      final appliances = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        categoryId: 'cat-appliances',
      );
      expect(appliances.length, 1);
      expect(appliances.first.record.title, 'Bosch Series 8 Dishwasher');

      final vehicles = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        categoryId: 'cat-vehicles',
      );
      expect(vehicles.length, 1);
      expect(vehicles.first.record.title, 'Mazda CX-5');
    });

    test('Querying active records searches across title, brand, model, and location', () async {
      final now = DateTime.utc(2026, 11, 4, 12, 0, 0);

      await recordRepository.createAssetRecord(
        record: Record(
          id: 'rec-search-1',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'asset',
          title: 'Workstation Laptop',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(
          recordId: 'rec-search-1',
          brand: 'Apple',
          model: 'MacBook Pro 16',
          serialNumber: 'C02XYZ999',
          locationDescription: 'Attic Office',
        ),
      );

      // Match by title
      final matchTitle = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'laptop',
      );
      expect(matchTitle.length, 1);

      // Match by brand
      final matchBrand = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'apple',
      );
      expect(matchBrand.length, 1);

      // Match by model
      final matchModel = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'macbook',
      );
      expect(matchModel.length, 1);

      // Match by serial number
      final matchSerial = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'XYZ999',
      );
      expect(matchSerial.length, 1);

      // Match by location
      final matchLoc = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'attic',
      );
      expect(matchLoc.length, 1);

      // Non-matching query returns empty
      final noMatch = await recordRepository.getActiveRecordsByWorkspace(
        AppConstants.defaultWorkspaceId,
        searchQuery: 'NonExistentThing',
      );
      expect(noMatch.isEmpty, isTrue);
    });

    test(
      'softDeleteRecord guardrails cancel pending/in-progress linked tasks and pause unpaid/overdue auto-log bills while preserving unaffected items',
      () async {
        final taskRepo = TaskRepositoryImpl(db);
        final billRepo = BillRepositoryImpl(db);
        final baseline = DateTime.utc(2026, 1, 10, 9, 0);

        await recordRepository.createAssetRecord(
          record: Record(
            id: 'asset-guardrail-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Honda Civic',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(recordId: 'asset-guardrail-1', brand: 'Honda'),
        );
        await recordRepository.createAssetRecord(
          record: Record(
            id: 'asset-other-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Other Vehicle',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(recordId: 'asset-other-1', brand: 'Toyota'),
        );

        // Tasks linked to asset-guardrail-1
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pending',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Oil Change',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: const TaskItem(
            recordId: 'task-pending',
            status: 'pending',
            assetRecordId: 'asset-guardrail-1',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-in-progress',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Tire Rotation',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: const TaskItem(
            recordId: 'task-in-progress',
            status: 'in_progress',
            assetRecordId: 'asset-guardrail-1',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-completed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Completed Inspection',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'task-completed',
            status: 'completed',
            completedAt: baseline,
            assetRecordId: 'asset-guardrail-1',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-other-asset',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Other Vehicle Task',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: const TaskItem(
            recordId: 'task-other-asset',
            status: 'pending',
            assetRecordId: 'asset-other-1',
          ),
        );

        // Bills linked to asset-guardrail-1
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-autolog-unpaid',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Car Insurance Auto',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          bill: BillItem(
            recordId: 'bill-autolog-unpaid',
            amountDueMinor: 250000,
            dueDate: DateTime.utc(2026, 2, 1),
            paymentStatus: 'unpaid',
            recurrenceCycle: 'monthly',
            autoLogPayment: true,
            linkedAssetRecordId: 'asset-guardrail-1',
          ),
        );
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-autolog-overdue',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Parking Pass Overdue',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          bill: BillItem(
            recordId: 'bill-autolog-overdue',
            amountDueMinor: 150000,
            dueDate: DateTime.utc(2026, 1, 1),
            paymentStatus: 'overdue',
            recurrenceCycle: 'monthly',
            autoLogPayment: true,
            linkedAssetRecordId: 'asset-guardrail-1',
          ),
        );
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-autolog-paid',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Paid Auto Bill',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          bill: BillItem(
            recordId: 'bill-autolog-paid',
            amountDueMinor: 100000,
            dueDate: DateTime.utc(2026, 1, 5),
            paymentStatus: 'paid',
            paidAt: baseline,
            recurrenceCycle: 'monthly',
            autoLogPayment: true,
            linkedAssetRecordId: 'asset-guardrail-1',
          ),
        );
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-manual-unpaid',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Manual Registration Bill',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          bill: BillItem(
            recordId: 'bill-manual-unpaid',
            amountDueMinor: 300000,
            dueDate: DateTime.utc(2026, 3, 1),
            paymentStatus: 'unpaid',
            recurrenceCycle: 'annual',
            autoLogPayment: false,
            linkedAssetRecordId: 'asset-guardrail-1',
          ),
        );

        // Stamp old updatedAt timestamps so we can verify updatedAt bumps reliably
        await (db.update(db.records)
              ..where(
                (r) => r.id.isIn(const [
                  'task-pending',
                  'task-in-progress',
                  'task-completed',
                  'task-other-asset',
                  'bill-autolog-unpaid',
                  'bill-autolog-overdue',
                  'bill-autolog-paid',
                  'bill-manual-unpaid',
                ]),
              ))
            .write(RecordsCompanion(updatedAt: Value(baseline)));

        await recordRepository.softDeleteRecord(
          'asset-guardrail-1',
          cancelLinkedPendingTasks: true,
          pauseLinkedAutoLogBills: true,
        );

        expect(await recordRepository.getRecordWithAsset('asset-guardrail-1'), isNull);

        Future<TaskEntity> readTask(String id) =>
            (db.select(db.tasks)..where((t) => t.recordId.equals(id))).getSingle();
        Future<BillEntity> readBill(String id) =>
            (db.select(db.bills)..where((b) => b.recordId.equals(id))).getSingle();
        Future<RecordEntity> readRec(String id) =>
            (db.select(db.records)..where((r) => r.id.equals(id))).getSingle();

        // Pending & in_progress linked tasks cancelled + updatedAt bumped; completedAt untouched
        final pendingTask = await readTask('task-pending');
        expect(pendingTask.status, 'cancelled');
        expect(pendingTask.completedAt, isNull);
        expect((await readRec('task-pending')).updatedAt.toUtc().isAfter(baseline), isTrue);

        final inProgressTask = await readTask('task-in-progress');
        expect(inProgressTask.status, 'cancelled');
        expect(inProgressTask.completedAt, isNull);
        expect((await readRec('task-in-progress')).updatedAt.toUtc().isAfter(baseline), isTrue);

        // Completed task & other-asset task untouched
        expect((await readTask('task-completed')).status, 'completed');
        expect((await readRec('task-completed')).updatedAt.toUtc(), baseline);
        expect((await readTask('task-other-asset')).status, 'pending');
        expect((await readRec('task-other-asset')).updatedAt.toUtc(), baseline);

        // Unpaid & overdue auto-log bills paused, autoLogPayment disabled, updatedAt bumped
        final unpaidAutoBill = await readBill('bill-autolog-unpaid');
        expect(unpaidAutoBill.paymentStatus, 'paused');
        expect(unpaidAutoBill.autoLogPayment, isFalse);
        expect((await readRec('bill-autolog-unpaid')).updatedAt.toUtc().isAfter(baseline), isTrue);

        final overdueAutoBill = await readBill('bill-autolog-overdue');
        expect(overdueAutoBill.paymentStatus, 'paused');
        expect(overdueAutoBill.autoLogPayment, isFalse);
        expect((await readRec('bill-autolog-overdue')).updatedAt.toUtc().isAfter(baseline), isTrue);

        // Paid auto-log bill & manual unpaid bill untouched
        final paidBill = await readBill('bill-autolog-paid');
        expect(paidBill.paymentStatus, 'paid');
        expect(paidBill.autoLogPayment, isTrue);
        expect((await readRec('bill-autolog-paid')).updatedAt.toUtc(), baseline);

        final manualBill = await readBill('bill-manual-unpaid');
        expect(manualBill.paymentStatus, 'unpaid');
        expect(manualBill.autoLogPayment, isFalse);
        expect((await readRec('bill-manual-unpaid')).updatedAt.toUtc(), baseline);

        // Second call is idempotent (no throw)
        await recordRepository.softDeleteRecord(
          'asset-guardrail-1',
          cancelLinkedPendingTasks: true,
          pauseLinkedAutoLogBills: true,
        );
      },
    );

    test(
      'softDeleteRecord default flags preserve prior behavior without altering linked tasks or bills',
      () async {
        final taskRepo = TaskRepositoryImpl(db);
        final billRepo = BillRepositoryImpl(db);
        final baseline = DateTime.utc(2026, 2, 1, 8, 0);

        await recordRepository.createAssetRecord(
          record: Record(
            id: 'asset-default-del',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Mazda 3',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(recordId: 'asset-default-del', brand: 'Mazda'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-keep-pending',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Inspect Brakes',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: const TaskItem(
            recordId: 'task-keep-pending',
            status: 'pending',
            assetRecordId: 'asset-default-del',
          ),
        );
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-keep-autolog',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Garage Lease',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          bill: BillItem(
            recordId: 'bill-keep-autolog',
            amountDueMinor: 500000,
            dueDate: DateTime.utc(2026, 3, 1),
            paymentStatus: 'unpaid',
            recurrenceCycle: 'monthly',
            autoLogPayment: true,
            linkedAssetRecordId: 'asset-default-del',
          ),
        );

        await recordRepository.softDeleteRecord('asset-default-del');

        final task = await (db.select(db.tasks)
              ..where((t) => t.recordId.equals('task-keep-pending')))
            .getSingle();
        final bill = await (db.select(db.bills)
              ..where((b) => b.recordId.equals('bill-keep-autolog')))
            .getSingle();
        expect(task.status, 'pending');
        expect(bill.paymentStatus, 'unpaid');
        expect(bill.autoLogPayment, isTrue);
      },
    );

    test(
      'updateAssetRecord syncs pending PMS tasks, preserves custom titles, ignores completed/deleted tasks, and no-ops when unchanged',
      () async {
        final taskRepo = TaskRepositoryImpl(db);
        final baseline = DateTime.utc(2026, 1, 1, 10, 0);
        final initialDue = DateTime.utc(2026, 7, 1);
        final updatedDue = DateTime.utc(2026, 9, 15);

        await recordRepository.createAssetRecord(
          record: Record(
            id: 'veh-sync-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Honda ADV 160',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: Asset(
            recordId: 'veh-sync-1',
            brand: 'Honda',
            model: 'ADV 160',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 1000,
            pmsTimeIntervalMonths: 6,
            nextPmsOdometerTarget: 2000,
            nextPmsDueDate: initialDue,
          ),
        );

        // 1. Default auto-titled pending PMS task
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'pms-auto-pending',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (2000 km) - Honda ADV 160',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'pms-auto-pending',
            dueDate: initialDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-sync-1',
          ),
        );

        // 2. Custom-titled in_progress PMS task (title must be preserved, dueDate synced)
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'pms-custom-in-progress',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Bring Scooter to Makati Service Center',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'pms-custom-in-progress',
            dueDate: initialDue,
            status: 'in_progress',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-sync-1',
          ),
        );

        // 3. Completed PMS task (must be ignored)
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'pms-completed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1000 km) - Honda ADV 160',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'pms-completed',
            dueDate: baseline,
            status: 'completed',
            completedAt: baseline,
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-sync-1',
          ),
        );

        // 4. Soft-deleted pending PMS task (must be ignored)
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'pms-deleted',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (2000 km) - Honda ADV 160',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'pms-deleted',
            dueDate: initialDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-sync-1',
          ),
        );
        await taskRepo.softDeleteTask('pms-deleted');

        // Re-set baseline updatedAt across all task records
        await (db.update(db.records)
              ..where(
                (r) => r.id.isIn(const [
                  'pms-auto-pending',
                  'pms-custom-in-progress',
                  'pms-completed',
                  'pms-deleted',
                ]),
              ))
            .write(RecordsCompanion(updatedAt: Value(baseline)));

        // Update vehicle title + PMS target & due date
        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-sync-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Honda ADV 160 Touring',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: Asset(
            recordId: 'veh-sync-1',
            brand: 'Honda',
            model: 'ADV 160',
            odometerReading: 1500,
            pmsDistanceIntervalKm: 1500,
            pmsTimeIntervalMonths: 3,
            nextPmsOdometerTarget: 3000,
            nextPmsDueDate: updatedDue,
          ),
        );

        Future<RecordEntity> readRec(String id) =>
            (db.select(db.records)..where((r) => r.id.equals(id))).getSingle();
        Future<TaskEntity> readTask(String id) =>
            (db.select(db.tasks)..where((t) => t.recordId.equals(id))).getSingle();

        // Auto-titled pending PMS task updated
        final autoRec = await readRec('pms-auto-pending');
        final autoTask = await readTask('pms-auto-pending');
        expect(autoRec.title, 'Next PMS (3000 km) - Honda ADV 160 Touring');
        expect(autoTask.dueDate?.toUtc(), updatedDue);
        expect(autoRec.updatedAt.toUtc().isAfter(baseline), isTrue);

        // Custom-titled in_progress PMS task keeps custom title, updates dueDate
        final customRec = await readRec('pms-custom-in-progress');
        final customTask = await readTask('pms-custom-in-progress');
        expect(customRec.title, 'Bring Scooter to Makati Service Center');
        expect(customTask.dueDate?.toUtc(), updatedDue);
        expect(customRec.updatedAt.toUtc().isAfter(baseline), isTrue);

        // Completed & soft-deleted PMS tasks remain completely untouched
        expect((await readRec('pms-completed')).title, 'Next PMS (1000 km) - Honda ADV 160');
        expect((await readTask('pms-completed')).dueDate?.toUtc(), baseline);
        expect((await readRec('pms-completed')).updatedAt.toUtc(), baseline);

        expect((await readRec('pms-deleted')).title, 'Next PMS (2000 km) - Honda ADV 160');
        expect((await readTask('pms-deleted')).dueDate?.toUtc(), initialDue);
        expect((await readRec('pms-deleted')).updatedAt.toUtc(), baseline);

        // No-op guard: re-saving with identical PMS target, dueDate, and title does not bump task updatedAt
        await (db.update(db.records)
              ..where(
                (r) => r.id.isIn(const ['pms-auto-pending', 'pms-custom-in-progress']),
              ))
            .write(RecordsCompanion(updatedAt: Value(baseline)));

        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-sync-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Honda ADV 160 Touring',
            description: 'Only notes changed',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: Asset(
            recordId: 'veh-sync-1',
            brand: 'Honda',
            model: 'ADV 160',
            odometerReading: 1500,
            pmsDistanceIntervalKm: 1500,
            pmsTimeIntervalMonths: 3,
            nextPmsOdometerTarget: 3000,
            nextPmsDueDate: updatedDue,
          ),
        );

        expect((await readRec('pms-auto-pending')).updatedAt.toUtc(), baseline);
        expect((await readRec('pms-custom-in-progress')).updatedAt.toUtc(), baseline);
      },
    );

    test(
      'updateAssetRecord preserves manually snoozed PMS task dueDate on distance-only vehicles, handles sub-second precision, clears dueDate only when explicitly cleared, and leaves non-PMS tasks untouched',
      () async {
        final taskRepo = TaskRepositoryImpl(db);
        final baseline = DateTime.utc(2026, 1, 1, 10, 0);
        final snoozedDue = DateTime.utc(2026, 10, 20, 8, 0);
        final nonPmsDue = DateTime.utc(2026, 6, 15, 9, 0);

        // Distance-only vehicle: nextPmsDueDate is null, nextPmsOdometerTarget is 5000
        await recordRepository.createAssetRecord(
          record: Record(
            id: 'veh-dist-only',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(
            recordId: 'veh-dist-only',
            brand: 'Toyota',
            model: 'Wigo',
            locationDescription: 'Garage Slot A1',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 4000,
            nextPmsOdometerTarget: 5000,
            nextPmsDueDate: null,
          ),
        );

        // Manually snoozed pending PMS task (dueDate != null despite asset having no nextPmsDueDate)
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'pms-snoozed',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (5000 km) - Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'pms-snoozed',
            dueDate: snoozedDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-dist-only',
          ),
        );

        // Non-PMS task (taskKind == null) linked to the same vehicle
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'non-pms-linked',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (5000 km) - Renew LTO Sticker',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          task: TaskItem(
            recordId: 'non-pms-linked',
            dueDate: nonPmsDue,
            status: 'pending',
            taskKind: null,
            assetRecordId: 'veh-dist-only',
          ),
        );

        await (db.update(db.records)
              ..where((r) => r.id.isIn(const ['pms-snoozed', 'non-pms-linked'])))
            .write(RecordsCompanion(updatedAt: Value(baseline)));

        Future<RecordEntity> readRec(String id) =>
            (db.select(db.records)..where((r) => r.id.equals(id))).getSingle();
        Future<TaskEntity> readTask(String id) =>
            (db.select(db.tasks)..where((t) => t.recordId.equals(id))).getSingle();

        // 1. Editing unrelated field (locationDescription) must preserve snoozed dueDate & updatedAt
        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-dist-only',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(
            recordId: 'veh-dist-only',
            brand: 'Toyota',
            model: 'Wigo',
            locationDescription: 'Garage Slot B2',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 4000,
            nextPmsOdometerTarget: 5000,
            nextPmsDueDate: null,
          ),
        );

        expect((await readTask('pms-snoozed')).dueDate?.toUtc(), snoozedDue);
        expect((await readRec('pms-snoozed')).updatedAt.toUtc(), baseline);
        expect((await readTask('non-pms-linked')).dueDate?.toUtc(), nonPmsDue);
        expect((await readRec('non-pms-linked')).updatedAt.toUtc(), baseline);

        // 2. Setting nextPmsDueDate to a non-null date syncs the PMS task (and leaves non-PMS untouched)
        final explicitDue = DateTime.utc(2026, 11, 1, 0, 0, 0);
        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-dist-only',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: Asset(
            recordId: 'veh-dist-only',
            brand: 'Toyota',
            model: 'Wigo',
            locationDescription: 'Garage Slot B2',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 4000,
            pmsTimeIntervalMonths: 6,
            nextPmsOdometerTarget: 5000,
            nextPmsDueDate: explicitDue,
          ),
        );

        expect((await readTask('pms-snoozed')).dueDate?.toUtc(), explicitDue);
        expect((await readRec('pms-snoozed')).updatedAt.toUtc().isAfter(baseline), isTrue);
        expect((await readRec('non-pms-linked')).title, 'Next PMS (5000 km) - Renew LTO Sticker');
        expect((await readTask('non-pms-linked')).dueDate?.toUtc(), nonPmsDue);
        expect((await readRec('non-pms-linked')).updatedAt.toUtc(), baseline);

        // 3. Re-saving with only sub-second difference in nextPmsDueDate must NOT bump updatedAt
        await (db.update(db.records)..where((r) => r.id.equals('pms-snoozed')))
            .write(RecordsCompanion(updatedAt: Value(baseline)));

        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-dist-only',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: Asset(
            recordId: 'veh-dist-only',
            brand: 'Toyota',
            model: 'Wigo',
            locationDescription: 'Garage Slot B2',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 4000,
            pmsTimeIntervalMonths: 6,
            nextPmsOdometerTarget: 5000,
            nextPmsDueDate: explicitDue.add(const Duration(milliseconds: 750)),
          ),
        );

        expect((await readRec('pms-snoozed')).updatedAt.toUtc(), baseline);

        // 4. Explicitly clearing a previously non-null nextPmsDueDate to null clears tasks.dueDate
        await recordRepository.updateAssetRecord(
          record: Record(
            id: 'veh-dist-only',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Toyota Wigo',
            createdAt: baseline,
            updatedAt: baseline,
          ),
          asset: const Asset(
            recordId: 'veh-dist-only',
            brand: 'Toyota',
            model: 'Wigo',
            locationDescription: 'Garage Slot B2',
            odometerReading: 1000,
            pmsDistanceIntervalKm: 4000,
            pmsTimeIntervalMonths: null,
            nextPmsOdometerTarget: 5000,
            nextPmsDueDate: null,
          ),
        );

        expect((await readTask('pms-snoozed')).dueDate, isNull);
        expect((await readRec('pms-snoozed')).updatedAt.toUtc().isAfter(baseline), isTrue);
        // Non-PMS task remains completely untouched
        expect((await readRec('non-pms-linked')).title, 'Next PMS (5000 km) - Renew LTO Sticker');
        expect((await readTask('non-pms-linked')).dueDate?.toUtc(), nonPmsDue);
        expect((await readRec('non-pms-linked')).updatedAt.toUtc(), baseline);
      },
    );
  });
}
