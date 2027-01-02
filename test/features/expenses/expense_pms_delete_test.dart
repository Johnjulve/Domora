import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/expenses/domain/expense_repository.dart';
import 'package:domora/features/expenses/presentation/add_expense_sheet.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/tasks/presentation/pms_task_completion_helper.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late CategoryRepositoryImpl categoryRepo;
  late RecordRepositoryImpl recordRepo;
  late BillRepositoryImpl billRepo;
  late ExpenseRepositoryImpl expenseRepo;
  late TaskRepositoryImpl taskRepo;
  late DocumentRepositoryImpl documentRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final wsRepo = WorkspaceRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    documentRepo = DocumentRepositoryImpl(db);

    await wsRepo.getOrCreateDefaultWorkspace();
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp(Widget home, {ThemeMode themeMode = ThemeMode.light}) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(db)),
        categoryRepositoryProvider.overrideWithValue(categoryRepo),
        recordRepositoryProvider.overrideWithValue(recordRepo),
        billRepositoryProvider.overrideWithValue(billRepo),
        expenseRepositoryProvider.overrideWithValue(expenseRepo),
        taskRepositoryProvider.overrideWithValue(taskRepo),
        documentRepositoryProvider.overrideWithValue(documentRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: home,
      ),
    );
  }

  Future<void> flush(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<RecordWithAsset> seedVehicle({
    String id = 'veh-honda-v4',
    String title = 'Honda V4',
    int odometer = 729,
    int pmsDistance = 1000,
    int pmsMonths = 6,
    int? nextPmsOdo,
    DateTime? nextPmsDue,
  }) async {
    final now = DateTime.utc(2026, 5, 1);
    return recordRepo.createAssetRecord(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: 'cat-vehicles',
        recordType: 'asset',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      asset: Asset(
        recordId: id,
        brand: 'Honda',
        model: 'V4',
        condition: 'Good',
        odometerReading: odometer,
        pmsDistanceIntervalKm: pmsDistance,
        pmsTimeIntervalMonths: pmsMonths,
        nextPmsOdometerTarget: nextPmsOdo,
        nextPmsDueDate: nextPmsDue,
      ),
    );
  }

  Future<void> openExpenseDetailModal(
    WidgetTester tester,
    RecordWithExpense item, {
    ThemeMode themeMode = ThemeMode.light,
  }) async {
    await tester.pumpWidget(
      buildApp(
        Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: ctx,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => ExpenseDetailSheet(item: item),
                  );
                },
                child: const Text('Open Expense'),
              ),
            ),
          ),
        ),
        themeMode: themeMode,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Expense'));
    await tester.pumpAndSettle();
  }

  Future<void> logMaintenance(
    WidgetTester tester,
    int odometer, {
    ThemeMode themeMode = ThemeMode.light,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      buildApp(
        Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: ctx,
                    isScrollControlled: true,
                    builder: (_) => const AddExpenseSheet(
                      initialAssetRecordId: 'veh-honda-v4',
                      initialExpenseCategory: 'maintenance',
                      prioritizeAssetLink: true,
                    ),
                  );
                },
                child: const Text('Log Maintenance'),
              ),
            ),
          ),
        ),
        themeMode: themeMode,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log Maintenance'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'What was done (required)'),
      '1k Engine Oil Change',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cost in PHP (required)'),
      '850.00',
    );
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Odometer in km'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Odometer in km'),
      '$odometer',
    );

    await tester.ensureVisible(find.text('Save maintenance'));
    await tester.tap(find.text('Save maintenance'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> seedMaintenanceLog({
    required String id,
    String vehicleId = 'veh-honda-v4',
    String title = 'Prior PMS Service',
    required int odometer,
    required DateTime transactionDate,
    String? linkedTaskRecordId,
  }) async {
    final now = transactionDate.toUtc();
    await expenseRepo.createExpenseRecord(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: title,
        createdAt: now,
        updatedAt: now,
      ),
      expense: ExpenseItem(
        recordId: id,
        amountMinor: 85000,
        transactionDate: transactionDate,
        expenseCategory: ExpenseCategory.maintenance.value,
        linkedAssetRecordId: vehicleId,
        linkedTaskRecordId: linkedTaskRecordId,
        odometerReading: odometer,
      ),
    );
  }

  group('Pass 3E: Link Next PMS Task & Optional Cascade-Delete', () {
    testWidgets(
      'first maintenance log adapts Next PMS from unlogged baseline while preserving higher current odometer',
      (tester) async {
        final baselineDue = DateTime(DateTime.now().year + 2, 6, 1);
        await seedVehicle(
          odometer: 1345,
          pmsDistance: 1000,
          pmsMonths: 6,
          nextPmsOdo: 2345,
          nextPmsDue: baselineDue,
        );

        await logMaintenance(tester, 729);

        expect(find.text('Schedule Next PMS?'), findsOneWidget);
        expect(find.textContaining('1729 km'), findsOneWidget);
        await tester.tap(find.text('Schedule Next PMS'));
        await tester.pumpAndSettle();

        final asset = await db.select(db.assets).getSingle();
        expect(asset.odometerReading, 1345);
        expect(asset.nextPmsOdometerTarget, 1729);
        expect(asset.nextPmsDueDate, isNotNull);
        expect(asset.nextPmsDueDate!.isBefore(baselineDue), isTrue);

        final tasks = await db.select(db.tasks).get();
        expect(tasks, hasLength(1));
        final taskRecord = await (db.select(db.records)
              ..where((r) => r.id.equals(tasks.single.recordId)))
            .getSingle();
        expect(taskRecord.title, 'Next PMS (1729 km) - Honda V4');
        expect(tasks.single.taskKind, TaskItem.pmsKind);
        expect(asset.nextPmsDueDate, tasks.single.dueDate);

        final expense = await db.select(db.expenses).getSingle();
        expect(expense.odometerReading, 729);
        expect(expense.linkedTaskRecordId, tasks.single.recordId);

        await flush(tester);
      },
    );

    test(
      'first maintenance log on Oct 8 at 729 km adapts Dec 1 baseline (1345 km -> 2345 km / Jun 1) to 1729 km / Apr 8',
      () async {
        final baselineDue = DateTime(2026, 6, 1);
        await seedVehicle(
          odometer: 1345,
          pmsDistance: 1000,
          pmsMonths: 6,
          nextPmsOdo: 2345,
          nextPmsDue: baselineDue,
        );

        final serviceDate = DateTime(2025, 10, 8);
        await seedMaintenanceLog(
          id: 'exp-first-pms',
          title: '1st PMS',
          odometer: 729,
          transactionDate: serviceDate,
        );

        final vehicle = (await recordRepo.getRecordWithAsset('veh-honda-v4'))!;
        final latestBefore = await expenseRepo.getLatestMaintenanceAnchor(
          'veh-honda-v4',
          excludeExpenseRecordId: 'exp-first-pms',
        );
        expect(latestBefore, isNull);

        final proposal = nextPmsForService(
          vehicle.asset!,
          729,
          serviceDate,
          latestMaintenanceLog: latestBefore,
        );
        expect(proposal, isNotNull);
        expect(proposal!.targetMileage, 1729);
        expect(proposal.dueDate, DateTime(2026, 4, 8));

        final scheduled = await expenseRepo.scheduleNextPms(
          'exp-first-pms',
          proposal,
          expectedAssetNextPmsOdometerTarget: 2345,
          expectedAssetNextPmsDueDate: baselineDue,
          checkConcurrentAssetTargetChange: true,
        );
        expect(scheduled, isTrue);

        final updated = (await recordRepo.getRecordWithAsset('veh-honda-v4'))!.asset!;
        expect(updated.odometerReading, 1345);
        expect(updated.nextPmsOdometerTarget, 1729);
        expect(updated.nextPmsDueDate!.toLocal(), DateTime(2026, 4, 8));

        final tasks = await db.select(db.tasks).get();
        expect(tasks, hasLength(1));
        expect(tasks.single.dueDate!.toLocal(), DateTime(2026, 4, 8));
      },
    );

    test(
      'getLatestMaintenanceAnchor prefers higher odometer on same local calendar day regardless of time-of-day',
      () async {
        await seedVehicle(odometer: 1500);
        await seedMaintenanceLog(
          id: 'exp-same-day-afternoon',
          title: 'Morning/Afternoon Log',
          odometer: 729,
          transactionDate: DateTime(2025, 10, 8, 14, 30),
        );
        await seedMaintenanceLog(
          id: 'exp-same-day-picker',
          title: 'Date Picker Midnight Log',
          odometer: 1000,
          transactionDate: DateTime(2025, 10, 8, 0, 0),
        );

        final latest = await expenseRepo.getLatestMaintenanceAnchor('veh-honda-v4');
        expect(latest, isNotNull);
        expect(latest!.odometerReading, 1000);
        expect(
          DateTime(latest.serviceDate.year, latest.serviceDate.month, latest.serviceDate.day),
          DateTime(2025, 10, 8),
        );
      },
    );

    test(
      'getLatestMaintenanceAnchor ignores soft-deleted maintenance logs and logs without odometer reading',
      () async {
        await seedVehicle(odometer: 2000);
        await seedMaintenanceLog(
          id: 'exp-valid-729',
          title: 'Valid 1st PMS',
          odometer: 729,
          transactionDate: DateTime(2025, 10, 8),
        );
        await seedMaintenanceLog(
          id: 'exp-deleted-1500',
          title: 'Soft-Deleted Newer PMS',
          odometer: 1500,
          transactionDate: DateTime(2025, 12, 1),
        );
        await expenseRepo.softDeleteExpense('exp-deleted-1500');

        final noOdoDate = DateTime(2025, 12, 15);
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-no-odometer',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Car Wash / Tire Patch',
            createdAt: noOdoDate.toUtc(),
            updatedAt: noOdoDate.toUtc(),
          ),
          expense: ExpenseItem(
            recordId: 'exp-no-odometer',
            amountMinor: 25000,
            transactionDate: noOdoDate,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-honda-v4',
            odometerReading: null,
          ),
        );

        final latest = await expenseRepo.getLatestMaintenanceAnchor('veh-honda-v4');
        expect(latest, isNotNull);
        expect(latest!.odometerReading, 729);
        expect(
          DateTime(latest.serviceDate.year, latest.serviceDate.month, latest.serviceDate.day),
          DateTime(2025, 10, 8),
        );
      },
    );

    testWidgets('backfilled maintenance keeps current mileage and both PMS targets', (tester) async {
      final later = DateTime(DateTime.now().year + 2);
      await seedVehicle(odometer: 3000, nextPmsOdo: 4000, nextPmsDue: later);
      await seedMaintenanceLog(
        id: 'exp-latest-3000',
        odometer: 3000,
        transactionDate: DateTime.now(),
      );

      await logMaintenance(tester, 729, themeMode: ThemeMode.dark);
      await tester.pumpAndSettle();

      expect(find.text('Schedule Next PMS?'), findsNothing);
      expect(find.textContaining('PMS schedule unchanged'), findsOneWidget);
      final asset = await db.select(db.assets).getSingle();
      expect(asset.odometerReading, 3000);
      expect(asset.nextPmsOdometerTarget, 4000);
      expect(asset.nextPmsDueDate, later);
      final expenses = await db.select(db.expenses).get();
      expect(expenses, hasLength(2));
      final backfilled = expenses.firstWhere((e) => e.odometerReading == 729);
      expect(backfilled.linkedTaskRecordId, isNull);
      expect(await db.select(db.tasks).get(), isEmpty);
      await flush(tester);
    });

    test(
      'maintenance log with earlier service date than latest log is saved in history without moving Next PMS',
      () async {
        final nextDue = DateTime(2026, 4, 8);
        await seedVehicle(
          odometer: 1345,
          pmsDistance: 1000,
          pmsMonths: 6,
          nextPmsOdo: 1729,
          nextPmsDue: nextDue,
        );
        await seedMaintenanceLog(
          id: 'exp-oct-8',
          odometer: 729,
          transactionDate: DateTime(2025, 10, 8),
        );

        final earlierDate = DateTime(2025, 9, 15);
        await seedMaintenanceLog(
          id: 'exp-older-date',
          title: 'Earlier Brake Check',
          odometer: 800,
          transactionDate: earlierDate,
        );

        final vehicle = (await recordRepo.getRecordWithAsset('veh-honda-v4'))!;
        final latestLog = await expenseRepo.getLatestMaintenanceAnchor(
          'veh-honda-v4',
          excludeExpenseRecordId: 'exp-older-date',
        );
        expect(latestLog, isNotNull);
        expect(latestLog!.odometerReading, 729);

        final proposal = nextPmsForService(
          vehicle.asset!,
          800,
          earlierDate,
          latestMaintenanceLog: latestLog,
        );
        expect(proposal, isNull);

        final scheduled = await expenseRepo.scheduleNextPms(
          'exp-older-date',
          (targetMileage: 1800, dueDate: DateTime(2026, 3, 15)),
        );
        expect(scheduled, isFalse);

        final updated = (await recordRepo.getRecordWithAsset('veh-honda-v4'))!.asset!;
        expect(updated.odometerReading, 1345);
        expect(updated.nextPmsOdometerTarget, 1729);
        expect(updated.nextPmsDueDate!.toLocal(), nextDue);
        expect(await db.select(db.expenses).get(), hasLength(2));
        expect(await db.select(db.tasks).get(), isEmpty);
      },
    );

    testWidgets(
      'newer maintenance log above latest log but below current vehicle odometer advances Next PMS while keeping higher odometer',
      (tester) async {
        final firstDue = DateTime.now().subtract(const Duration(days: 5));
        await seedVehicle(
          odometer: 2000,
          pmsDistance: 1000,
          pmsMonths: 6,
          nextPmsOdo: 1729,
          nextPmsDue: firstDue,
        );
        await seedMaintenanceLog(
          id: 'exp-first-729',
          odometer: 729,
          transactionDate: DateTime.now().subtract(const Duration(days: 180)),
        );

        await logMaintenance(tester, 1500);

        expect(find.text('Schedule Next PMS?'), findsOneWidget);
        expect(find.textContaining('2500 km'), findsOneWidget);
        await tester.tap(find.text('Schedule Next PMS'));
        await tester.pumpAndSettle();

        final asset = await db.select(db.assets).getSingle();
        expect(asset.odometerReading, 2000);
        expect(asset.nextPmsOdometerTarget, 2500);
        expect(asset.nextPmsDueDate!.isAfter(firstDue), isTrue);
        expect(await db.select(db.tasks).get(), hasLength(1));

        await flush(tester);
      },
    );

    testWidgets('higher service mileage cannot lower an existing PMS target', (tester) async {
      await seedVehicle(odometer: 700, nextPmsOdo: 2500);
      await seedMaintenanceLog(
        id: 'exp-prior-700',
        odometer: 700,
        transactionDate: DateTime.now().subtract(const Duration(days: 30)),
      );

      await logMaintenance(tester, 900);
      await tester.pumpAndSettle();

      expect(find.text('Schedule Next PMS?'), findsNothing);
      expect(find.textContaining('PMS schedule unchanged'), findsOneWidget);
      final asset = await db.select(db.assets).getSingle();
      expect(asset.odometerReading, 900);
      expect(asset.nextPmsOdometerTarget, 2500);
      expect(asset.nextPmsDueDate, isNull);
      expect(await db.select(db.tasks).get(), isEmpty);
      await flush(tester);
    });

    testWidgets('a newer target saved while the PMS dialog is open wins', (tester) async {
      await seedVehicle();
      await logMaintenance(tester, 900);
      expect(find.text('Schedule Next PMS?'), findsOneWidget);

      final current = (await recordRepo.getRecordWithAsset('veh-honda-v4'))!.asset!;
      final later = DateTime(DateTime.now().year + 2);
      await recordRepo.updateAsset(current.copyWith(nextPmsDueDate: later));
      await tester.tap(find.text('Schedule Next PMS'));
      await tester.pumpAndSettle();

      expect(find.textContaining('PMS schedule unchanged'), findsOneWidget);
      final asset = await db.select(db.assets).getSingle();
      expect(asset.odometerReading, 900);
      expect(asset.nextPmsOdometerTarget, isNull);
      expect(asset.nextPmsDueDate, later);
      expect((await db.select(db.expenses).getSingle()).linkedTaskRecordId, isNull);
      expect(await db.select(db.tasks).get(), isEmpty);
      await flush(tester);
    });

    testWidgets(
      'a newer service advances mileage and both PMS targets and links the reminder',
      (tester) async {
        final earlier = DateTime.now().subtract(const Duration(days: 1));
        await seedVehicle(odometer: 500, nextPmsOdo: 1500, nextPmsDue: earlier);
        await logMaintenance(tester, 729);

        // Schedule Next PMS prompt appears
        expect(find.text('Schedule Next PMS?'), findsOneWidget);
        await tester.tap(find.text('Schedule Next PMS'));
        await tester.pumpAndSettle();

        final expenses = await db.select(db.expenses).get();
        final tasks = await db.select(db.tasks).get();
        expect(expenses, hasLength(1));
        expect(tasks, hasLength(1));
        expect(expenses.first.linkedTaskRecordId, equals(tasks.first.recordId));

        final taskRecord = await (db.select(db.records)
              ..where((r) => r.id.equals(tasks.first.recordId)))
            .getSingle();
        expect(taskRecord.title, 'Next PMS (1729 km) - Honda V4');
        final asset = await db.select(db.assets).getSingle();
        expect(asset.odometerReading, 729);
        expect(asset.nextPmsOdometerTarget, 1729);
        expect(asset.nextPmsDueDate!.isAfter(earlier), isTrue);
        expect(asset.nextPmsDueDate, tasks.single.dueDate);

        final repeated = await expenseRepo.scheduleNextPms(
          expenses.single.recordId,
          (targetMileage: 1729, dueDate: tasks.single.dueDate!.toUtc()),
        );
        expect(repeated, isFalse);
        expect(await db.select(db.tasks).get(), hasLength(1));

        await flush(tester);
      },
    );

    testWidgets(
      'deleting linked maintenance expense with checkbox checked soft-deletes both expense and Next PMS task and clears vehicle Next Target PMS',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final now = DateTime.utc(2026, 5, 1);
        await seedVehicle(
          nextPmsOdo: 1729,
          nextPmsDue: DateTime.utc(2026, 11, 1),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1729 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-1',
            dueDate: DateTime.utc(2026, 11, 1),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-maint-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '1k Engine Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-maint-1',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-1',
            odometerReading: 729,
          ),
        );

        final loaded = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        await openExpenseDetailModal(tester, loaded.first, themeMode: ThemeMode.dark);

        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_linked_pms_checkbox')), findsOneWidget);
        expect(
          tester
              .widget<CheckboxListTile>(find.byKey(const Key('delete_linked_pms_checkbox')))
              .value,
          isTrue,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('delete_linked_pms_checkbox')),
            matching: find.textContaining('Next PMS (1729 km) - Honda V4'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        // Both expense and Next PMS task soft-deleted
        final expRec =
            await (db.select(db.records)..where((r) => r.id.equals('exp-maint-1'))).getSingle();
        final taskRec =
            await (db.select(db.records)..where((r) => r.id.equals('task-pms-1'))).getSingle();
        expect(expRec.deletedAt, isNotNull);
        expect(taskRec.deletedAt, isNotNull);

        // Vehicle Next Target PMS cleared
        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, isNull);
        expect(vehicle?.asset?.nextPmsDueDate, isNull);

        await flush(tester);
      },
    );

    testWidgets(
      'deleting linked maintenance expense with checkbox unchecked preserves Next PMS task and vehicle Next Target PMS',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final now = DateTime.utc(2026, 5, 1);
        final nextDue = DateTime.utc(2026, 11, 1);
        await seedVehicle(nextPmsOdo: 1729, nextPmsDue: nextDue);
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-keep',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1729 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-keep',
            dueDate: nextDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-maint-keep',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '1k Engine Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-maint-keep',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-keep',
            odometerReading: 729,
          ),
        );

        final loaded = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        await openExpenseDetailModal(tester, loaded.first);

        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        // Uncheck the Next PMS cascade checkbox
        await tester.tap(find.byKey(const Key('delete_linked_pms_checkbox')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CheckboxListTile>(find.byKey(const Key('delete_linked_pms_checkbox')))
              .value,
          isFalse,
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        // Expense deleted, Next PMS task & vehicle targets preserved
        final expRec = await (db.select(db.records)
              ..where((r) => r.id.equals('exp-maint-keep')))
            .getSingle();
        final taskRec = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-keep')))
            .getSingle();
        expect(expRec.deletedAt, isNotNull);
        expect(taskRec.deletedAt, isNull);

        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 1729);
        expect(vehicle?.asset?.nextPmsDueDate, nextDue);

        await flush(tester);
      },
    );

    testWidgets(
      'legacy unlinked maintenance expense detects pending Next PMS task on same vehicle and leaves non-PMS tasks untouched',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final now = DateTime.utc(2026, 5, 1);
        await seedVehicle(
          nextPmsOdo: 1729,
          nextPmsDue: DateTime.utc(2026, 11, 1),
        );

        // Pending Next PMS task (legacy unlinked) + unrelated pending task on same vehicle
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-legacy',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1729 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-legacy',
            dueDate: DateTime.utc(2026, 11, 1),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-non-pms',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Renew LTO Registration',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-non-pms',
            dueDate: DateTime.utc(2026, 9, 1),
            status: 'pending',
            assetRecordId: 'veh-honda-v4',
          ),
        );

        // Legacy maintenance expense with linkedTaskRecordId == null
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-legacy-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Legacy Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-legacy-1',
            amountMinor: 75000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: null,
          ),
        );

        final loaded = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        await openExpenseDetailModal(tester, loaded.first);

        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_linked_pms_checkbox')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('delete_linked_pms_checkbox')),
            matching: find.textContaining('Next PMS (1729 km) - Honda V4'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Renew LTO Registration'), findsNothing);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        // Expense + legacy Next PMS task deleted; non-PMS task preserved!
        final legacyTask = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-legacy')))
            .getSingle();
        final nonPmsTask = await (db.select(db.records)
              ..where((r) => r.id.equals('task-non-pms')))
            .getSingle();
        expect(legacyTask.deletedAt, isNotNull);
        expect(nonPmsTask.deletedAt, isNull);

        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, isNull);
        expect(vehicle?.asset?.nextPmsDueDate, isNull);

        await flush(tester);
      },
    );

    test(
      'softDeleteExpense preserves vehicle Next Target PMS when another active pending Next PMS task remains',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final laterDue = DateTime.utc(2027, 2, 1);
        await seedVehicle(nextPmsOdo: 3000, nextPmsDue: laterDue);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-old',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (2000 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-old',
            dueDate: DateTime.utc(2026, 11, 1),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-newer',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (3000 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-newer',
            dueDate: laterDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-old-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Earlier Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-old-1',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-old',
          ),
        );

        await expenseRepo.softDeleteExpense(
          'exp-old-1',
          linkedTaskRecordIdsToDelete: const ['task-pms-old'],
          clearAssetNextPmsTarget: true,
        );

        final oldTask = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-old')))
            .getSingle();
        final newerTask = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-newer')))
            .getSingle();
        expect(oldTask.deletedAt, isNotNull);
        expect(newerTask.deletedAt, isNull);

        // Because task-pms-newer is still pending, vehicle's Next Target PMS stays intact
        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 3000);
        expect(vehicle?.asset?.nextPmsDueDate, laterDue);
      },
    );

    testWidgets(
      'unlinked maintenance expense does NOT offer or delete a Next PMS task already claimed by another active expense',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final now = DateTime.utc(2026, 5, 1);
        final nextDue = DateTime.utc(2026, 11, 1);
        await seedVehicle(nextPmsOdo: 2729, nextPmsDue: nextDue);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-owned-by-b',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (2729 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-owned-by-b',
            dueDate: nextDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        // Active expense B explicitly owns task-pms-owned-by-b
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-b',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '2k Maintenance',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-b',
            amountMinor: 95000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-owned-by-b',
          ),
        );
        // Unlinked expense A on the same vehicle
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-a-unlinked',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Unlinked Tire Patch',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-a-unlinked',
            amountMinor: 25000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: null,
          ),
        );

        final allExpenses = await expenseRepo.getExpensesByWorkspace(AppConstants.defaultWorkspaceId);
        final expenseA = allExpenses.firstWhere((e) => e.record.id == 'exp-a-unlinked');
        await openExpenseDetailModal(tester, expenseA);

        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        // Checkbox must NOT appear because the pending Next PMS task is claimed by exp-b
        expect(find.byKey(const Key('delete_linked_pms_checkbox')), findsNothing);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        final taskB = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-owned-by-b')))
            .getSingle();
        expect(taskB.deletedAt, isNull);

        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 2729);
        expect(vehicle?.asset?.nextPmsDueDate, nextDue);

        await flush(tester);
      },
    );

    test(
      'softDeleteExpense on missing or already-deleted expense is a no-op that preserves tasks and vehicle PMS targets',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final nextDue = DateTime.utc(2026, 11, 1);
        await seedVehicle(nextPmsOdo: 1729, nextPmsDue: nextDue);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-safe',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1729 km) - Honda V4',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-safe',
            dueDate: nextDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-already-deleted',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-already-deleted',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-safe',
          ),
        );

        // First delete without cascade
        await expenseRepo.softDeleteExpense('exp-already-deleted');

        // Second stale/concurrent call with cascade flags must NOT touch task or vehicle
        await expenseRepo.softDeleteExpense(
          'exp-already-deleted',
          linkedTaskRecordIdsToDelete: const ['task-pms-safe'],
          clearAssetNextPmsTarget: true,
        );
        await expenseRepo.softDeleteExpense(
          'non-existent-expense',
          linkedTaskRecordIdsToDelete: const ['task-pms-safe'],
          clearAssetNextPmsTarget: true,
        );

        final taskRec = await (db.select(db.records)
              ..where((r) => r.id.equals('task-pms-safe')))
            .getSingle();
        expect(taskRec.deletedAt, isNull);

        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 1729);
        expect(vehicle?.asset?.nextPmsDueDate, nextDue);
      },
    );

    test(
      'renamed PMS task retains taskKind guard for isNextPmsTask and softDeleteExpense',
      () async {
        final now = DateTime.utc(2026, 5, 1);
        final laterDue = DateTime.utc(2027, 2, 1);
        await seedVehicle(nextPmsOdo: 3000, nextPmsDue: laterDue);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-renamed-old',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: '2k Service Reminder',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-renamed-old',
            dueDate: DateTime.utc(2026, 11, 1),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-renamed-active',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Custom Renamed Motorcycle Checkup',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-pms-renamed-active',
            dueDate: laterDue,
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-honda-v4',
          ),
        );
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-renamed-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: 'Earlier Oil Change',
            createdAt: now,
            updatedAt: now,
          ),
          expense: ExpenseItem(
            recordId: 'exp-renamed-1',
            amountMinor: 85000,
            transactionDate: now,
            expenseCategory: 'maintenance',
            linkedAssetRecordId: 'veh-honda-v4',
            linkedTaskRecordId: 'task-pms-renamed-old',
          ),
        );

        final tasks = await taskRepo.getTasksByWorkspace(AppConstants.defaultWorkspaceId);
        final renamedActive = tasks.firstWhere((t) => t.record.id == 'task-pms-renamed-active');
        expect(isNextPmsTask(renamedActive), isTrue);

        await expenseRepo.softDeleteExpense(
          'exp-renamed-1',
          linkedTaskRecordIdsToDelete: const ['task-pms-renamed-old'],
          clearAssetNextPmsTarget: true,
        );

        // Even though the remaining PMS task was renamed (no 'Next PMS' prefix),
        // taskKind == 'pms' keeps the guard active so vehicle targets are preserved.
        final vehicle = await recordRepo.getRecordWithAsset('veh-honda-v4');
        expect(vehicle?.asset?.nextPmsOdometerTarget, 3000);
        expect(vehicle?.asset?.nextPmsDueDate, laterDue);
      },
    );

    testWidgets(
      'deleting a bill-linked expense via ExpenseDetailSheet warns user, rolls back parent bill, and refreshes bill providers',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final now = DateTime.utc(2026, 5, 1);
        await billRepo.createBillRecord(
          record: Record(
            id: 'bill-electric-sheet',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'bill',
            title: 'Meralco Electric',
            createdAt: now,
            updatedAt: now,
          ),
          bill: BillItem(
            recordId: 'bill-electric-sheet',
            utilityType: 'electricity',
            amountDueMinor: 350000,
            dueDate: DateTime.utc(2026, 5, 20),
          ),
        );
        final paidBill = await billRepo.markBillAsPaid(
          billRecordId: 'bill-electric-sheet',
          paidAt: DateTime.utc(2026, 5, 10),
        );
        final linkedExpenseId = paidBill.bill.linkedExpenseRecordId!;
        final loadedExpenses = await expenseRepo.getExpensesByWorkspace(
          AppConstants.defaultWorkspaceId,
        );
        final billExpenseItem = loadedExpenses.firstWhere((e) => e.record.id == linkedExpenseId);

        await tester.pumpWidget(
          buildApp(
            Consumer(
              builder: (ctx, ref, _) {
                final bills = ref.watch(dashboardBillsStreamProvider).value ?? const [];
                final history =
                    ref.watch(billPaymentHistoryStreamProvider('bill-electric-sheet')).value ??
                        const [];
                final unpaidTotal = ref.watch(workspaceTotalUnpaidBillsProvider).value ?? -1;
                final currentBill =
                    bills.where((b) => b.record.id == 'bill-electric-sheet').firstOrNull;
                return Scaffold(
                  body: Column(
                    children: [
                      Text('bill_status:${currentBill?.bill.paymentStatus ?? 'none'}'),
                      Text('history_count:${history.length}'),
                      Text('unpaid_total:$unpaidTotal'),
                      ElevatedButton(
                        onPressed: () {
                          showModalBottomSheet<void>(
                            context: ctx,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => ExpenseDetailSheet(item: billExpenseItem),
                          );
                        },
                        child: const Text('Open Bill Expense'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('bill_status:paid'), findsOneWidget);
        expect(find.text('history_count:1'), findsOneWidget);
        expect(find.text('unpaid_total:0'), findsOneWidget);

        await tester.tap(find.text('Open Bill Expense'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('delete_bill_linked_expense_notice')), findsOneWidget);
        expect(
          find.textContaining('linked to a bill payment'),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        final updatedBill = await billRepo.getBillById('bill-electric-sheet');
        expect(updatedBill?.bill.paymentStatus, 'unpaid');
        expect(updatedBill?.bill.paidAt, isNull);
        expect(updatedBill?.bill.linkedExpenseRecordId, isNull);

        expect(find.text('bill_status:unpaid'), findsOneWidget);
        expect(find.text('history_count:0'), findsOneWidget);
        expect(find.text('unpaid_total:350000'), findsOneWidget);

        await flush(tester);
      },
    );
  });
}
