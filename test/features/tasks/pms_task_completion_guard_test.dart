import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/notification_service.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/tasks/presentation/tasks_screen.dart';
import 'package:domora/features/today/presentation/today_screen.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingNotificationService extends LocalNotificationService {
  final List<int> cancelledIds = [];
  bool throwOnCancel = false;

  @override
  Future<void> cancel(int id) async {
    cancelledIds.add(id);
    if (throwOnCancel) {
      throw StateError('Simulated notification cancel failure');
    }
    await super.cancel(id);
  }
}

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
  late _RecordingNotificationService notificationService;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final wsRepo = WorkspaceRepositoryImpl(db);
    categoryRepo = CategoryRepositoryImpl(db);
    recordRepo = RecordRepositoryImpl(db);
    billRepo = BillRepositoryImpl(db);
    expenseRepo = ExpenseRepositoryImpl(db);
    taskRepo = TaskRepositoryImpl(db);
    documentRepo = DocumentRepositoryImpl(db);
    notificationService = _RecordingNotificationService();

    await wsRepo.getOrCreateDefaultWorkspace();
    await categoryRepo.seedDefaultCategories(AppConstants.defaultWorkspaceId);
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp(
    Widget home, {
    ThemeMode themeMode = ThemeMode.light,
    String reminderTime = '8:30 AM',
  }) {
    final prefs = AppPreferences.forTesting({'reminder_time': reminderTime});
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
        notificationServiceProvider.overrideWithValue(notificationService),
        appPreferencesProvider.overrideWithValue(prefs),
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

  Future<void> seedVehicleAndNextPmsTask({
    String vehicleId = 'veh-adv-160',
    String taskId = 'task-pms-1',
    DateTime? taskCreatedAt,
    DateTime? dueDate,
  }) async {
    final created = taskCreatedAt ?? DateTime.now().toUtc().subtract(const Duration(days: 30));
    final taskDue = dueDate ?? DateTime.now().toUtc();

    await recordRepo.createAssetRecord(
      record: Record(
        id: vehicleId,
        workspaceId: AppConstants.defaultWorkspaceId,
        categoryId: 'cat-vehicles',
        recordType: 'asset',
        title: 'Honda ADV 160',
        createdAt: created.subtract(const Duration(days: 60)),
        updatedAt: created.subtract(const Duration(days: 60)),
      ),
      asset: Asset(
        recordId: vehicleId,
        brand: 'Honda',
        model: 'ADV 160',
        condition: 'Good',
        odometerReading: 1345,
        pmsDistanceIntervalKm: 1000,
        pmsTimeIntervalMonths: 6,
        nextPmsOdometerTarget: 1729,
        nextPmsDueDate: taskDue,
      ),
    );

    await taskRepo.createTaskRecord(
      record: Record(
        id: taskId,
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'task',
        title: 'Next PMS (1729 km) - Honda ADV 160',
        createdAt: created,
        updatedAt: created,
      ),
      task: TaskItem(
        recordId: taskId,
        dueDate: taskDue,
        status: 'pending',
        taskKind: TaskItem.pmsKind,
        assetRecordId: vehicleId,
      ),
    );

    // Originating maintenance log that scheduled this Next PMS reminder
    await expenseRepo.createExpenseRecord(
      record: Record(
        id: 'exp-origin-1',
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'expense',
        title: '1st PMS Oil Change',
        createdAt: created.subtract(const Duration(seconds: 5)),
        updatedAt: created.subtract(const Duration(seconds: 5)),
      ),
      expense: ExpenseItem(
        recordId: 'exp-origin-1',
        amountMinor: 85000,
        transactionDate: created.subtract(const Duration(seconds: 5)),
        expenseCategory: ExpenseCategory.maintenance.value,
        linkedAssetRecordId: vehicleId,
        linkedTaskRecordId: taskId,
        odometerReading: 729,
      ),
    );
  }

  group('Next PMS Task Completion Guard', () {
    testWidgets(
      'completing Next PMS task with only originating log prompts dialog and Cancel leaves task pending',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await seedVehicleAndNextPmsTask();

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Next PMS'), findsOneWidget);
        expect(find.text('Honda ADV 160'), findsOneWidget);
        expect(find.text('At 1,729 km'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsOneWidget);
        expect(find.text('Log Maintenance'), findsOneWidget);
        expect(find.text('Complete Anyway'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(task.status, 'pending');
        expect(task.completedAt, isNull);

        await flush(tester);
      },
    );

    testWidgets(
      'tapping Log Maintenance opens AddExpenseSheet with Notes expanded and saving marks Next PMS task completed',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await seedVehicleAndNextPmsTask();

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsOneWidget);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Log Maintenance'));
        await tester.pumpAndSettle();

        // AddExpenseSheet opens pre-linked with Notes expanded
        expect(find.widgetWithText(TextFormField, 'What was done (required)'), findsOneWidget);
        expect(find.widgetWithText(TextFormField, 'Cost in PHP (required)'), findsOneWidget);
        expect(find.widgetWithText(TextFormField, 'Odometer in km'), findsOneWidget);
        expect(find.widgetWithText(TextFormField, 'Notes / Description (Optional)'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'What was done (required)'),
          '2nd PMS Oil & CVT Service',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cost in PHP (required)'),
          '1200.00',
        );
        await tester.ensureVisible(
          find.widgetWithText(TextFormField, 'Odometer in km'),
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Odometer in km'),
          '1750',
        );
        await tester.ensureVisible(
          find.widgetWithText(TextFormField, 'Notes / Description (Optional)'),
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Notes / Description (Optional)'),
          'Replaced engine oil, gear oil, and cleaned CVT',
        );

        await tester.ensureVisible(find.text('Save maintenance'));
        await tester.tap(find.text('Save maintenance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Next PMS prompt for the new service appears; confirm it
        expect(find.text('Schedule Next PMS?'), findsOneWidget);
        await tester.tap(find.text('Schedule Next PMS'));
        await tester.pumpAndSettle();

        // Original PMS task is automatically marked completed
        final originalTask = await (db.select(db.tasks)
              ..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(originalTask.status, 'completed');
        expect(originalTask.completedAt, isNotNull);

        // New maintenance log + new Next PMS task both saved
        final expenses = await db.select(db.expenses).get();
        expect(expenses, hasLength(2));
        final tasks = await db.select(db.tasks).get();
        expect(tasks, hasLength(2));

        await flush(tester);
      },
    );

    testWidgets(
      'tapping Log Maintenance and dismissing AddExpenseSheet without saving leaves Next PMS task pending',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await seedVehicleAndNextPmsTask();

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Log Maintenance'));
        await tester.pumpAndSettle();

        // Close sheet without saving
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();

        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(task.status, 'pending');
        expect(task.completedAt, isNull);
        expect(await db.select(db.expenses).get(), hasLength(1));

        await flush(tester);
      },
    );

    testWidgets(
      'tapping Complete Anyway marks Next PMS task completed without creating an expense (via detail sheet)',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await seedVehicleAndNextPmsTask();

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        // Open Task Detail Sheet and tap Mark as completed
        await tester.tap(find.text('Next PMS'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mark as completed'));
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsOneWidget);
        await tester.tap(find.text('Complete Anyway'));
        await tester.pumpAndSettle();

        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(task.status, 'completed');
        expect(task.completedAt, isNotNull);
        expect(await db.select(db.expenses).get(), hasLength(1));

        await flush(tester);
      },
    );

    testWidgets(
      'when a maintenance log already exists after task creation, completing Next PMS succeeds directly without dialog (including TodayScreen)',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final taskCreated = DateTime.now().toUtc().subtract(const Duration(days: 10));
        await seedVehicleAndNextPmsTask(
          taskCreatedAt: taskCreated,
          dueDate: DateTime.now().toUtc(),
        );

        // Log a subsequent maintenance expense after taskCreated
        final logTime = DateTime.now().toUtc().subtract(const Duration(hours: 2));
        await expenseRepo.createExpenseRecord(
          record: Record(
            id: 'exp-subsequent-pms',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'expense',
            title: '2nd PMS Done',
            createdAt: logTime,
            updatedAt: logTime,
          ),
          expense: ExpenseItem(
            recordId: 'exp-subsequent-pms',
            amountMinor: 110000,
            transactionDate: logTime,
            expenseCategory: ExpenseCategory.maintenance.value,
            linkedAssetRecordId: 'veh-adv-160',
            odometerReading: 1750,
          ),
        );

        await tester.pumpWidget(buildApp(const TodayScreen()));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Next PMS (1729 km) - Honda ADV 160').first);
        await tester.tap(find.byTooltip('Mark as completed').first);
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsNothing);
        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(task.status, 'completed');
        expect(task.completedAt, isNotNull);

        await flush(tester);
      },
    );

    testWidgets(
      'completing a regular non-PMS task succeeds directly without showing the dialog',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-regular-1',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Clean Aircon Filter',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: 'task-regular-1',
            dueDate: now,
            status: 'pending',
          ),
        );

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsNothing);
        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-regular-1')))
            .getSingle();
        expect(task.status, 'completed');
        expect(task.completedAt, isNotNull);

        await flush(tester);
      },
    );

    testWidgets(
      'completing a Next PMS task whose linked vehicle was soft-deleted completes directly without maintenance prompt',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await seedVehicleAndNextPmsTask();
        await recordRepo.softDeleteRecord('veh-adv-160');

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Next PMS'), findsOneWidget);
        expect(find.text('At 1,729 km'), findsOneWidget);
        // Linked vehicle title is also hidden because the vehicle was soft-deleted
        expect(find.text('Honda ADV 160'), findsNothing);

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        expect(find.text('Log Maintenance First?'), findsNothing);
        expect(find.widgetWithText(TextFormField, 'Expense Title *'), findsNothing);

        final task = await (db.select(db.tasks)..where((t) => t.recordId.equals('task-pms-1')))
            .getSingle();
        expect(task.status, 'completed');
        expect(task.completedAt, isNotNull);

        await flush(tester);
      },
    );

    testWidgets(
      'completing a task cancels its deterministic notification ID, and reopening with a future due date reschedules it',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const taskId = 'task-notif-complete-1';
        final now = DateTime.now();
        final futureDue = DateTime(now.year, now.month, now.day + 3);
        await taskRepo.createTaskRecord(
          record: Record(
            id: taskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Check Fire Extinguisher',
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
          ),
          task: TaskItem(
            recordId: taskId,
            dueDate: futureDue,
            status: 'pending',
          ),
        );

        await tester.pumpWidget(
          buildApp(const TasksScreen(), reminderTime: '9:00 AM'),
        );
        await tester.pumpAndSettle();

        final expectedId = NotificationService.taskReminderNotificationId(taskId);

        // Complete task -> cancels taskReminderNotificationId(taskId)
        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        expect(notificationService.cancelledIds, equals([expectedId]));
        expect(notificationService.scheduledTasks.containsKey(expectedId), isFalse);

        // Switch to Completed tab and reopen -> schedules future reminder without cancelling again
        await tester.tap(find.text('Completed'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.check_circle).first);
        await tester.pumpAndSettle();

        expect(notificationService.cancelledIds, hasLength(1));
        final rescheduled = notificationService.scheduledTasks[expectedId];
        expect(rescheduled, isNotNull);
        expect(rescheduled!.title, 'Task Due: Check Fire Extinguisher');
        expect(
          rescheduled.scheduledDate,
          DateTime(futureDue.year, futureDue.month, futureDue.day, 9, 0),
        );
        final reopened = await (db.select(db.tasks)..where((t) => t.recordId.equals(taskId)))
            .getSingle();
        expect(reopened.status, 'pending');

        await flush(tester);
      },
    );

    testWidgets(
      'completing a recurring task cancels the old reminder and schedules the spawned next occurrence reminder',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const taskId = 'task-recurring-notif-1';
        final now = DateTime.now();
        final todayLocal = DateTime(now.year, now.month, now.day);
        await taskRepo.createTaskRecord(
          record: Record(
            id: taskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Water Indoor Plants',
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
          ),
          task: TaskItem(
            recordId: taskId,
            dueDate: todayLocal,
            status: 'pending',
            recurrenceRule: 'weekly',
          ),
        );

        await tester.pumpWidget(
          buildApp(const TasksScreen(), reminderTime: '8:15 AM'),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        final oldNotifId = NotificationService.taskReminderNotificationId(taskId);
        expect(notificationService.cancelledIds, equals([oldNotifId]));

        final pendingTasks = await taskRepo.getTasksByWorkspace(
          AppConstants.defaultWorkspaceId,
          statusFilter: 'pending',
        );
        expect(pendingTasks, hasLength(1));
        final spawned = pendingTasks.single;
        expect(spawned.record.id, isNot(taskId));
        expect(spawned.record.title, 'Water Indoor Plants');

        final nextNotifId = NotificationService.taskReminderNotificationId(spawned.record.id);
        final expectedDue = DateTime(now.year, now.month, now.day + 7);
        final scheduledNext = notificationService.scheduledTasks[nextNotifId];
        expect(scheduledNext, isNotNull);
        expect(scheduledNext!.title, 'Task Due: Water Indoor Plants');
        expect(
          scheduledNext.scheduledDate,
          DateTime(expectedDue.year, expectedDue.month, expectedDue.day, 8, 15),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'deleting a task via TaskDetailSheet cancels its deterministic notification ID even when cancel throws',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const taskId = 'task-notif-delete-1';
        final now = DateTime.now().toUtc();
        await taskRepo.createTaskRecord(
          record: Record(
            id: taskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Inspect Sump Pump',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: taskId,
            dueDate: now,
            status: 'pending',
          ),
        );
        notificationService.throwOnCancel = true;

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Inspect Sump Pump'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Move to Trash'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          equals([NotificationService.taskReminderNotificationId(taskId)]),
        );
        final deletedRecord = await (db.select(db.records)..where((r) => r.id.equals(taskId)))
            .getSingle();
        expect(deletedRecord.deletedAt, isNotNull);

        await flush(tester);
      },
    );

    testWidgets(
      'completing a recurring task with null dueDate cancels the old reminder and schedules the spawned next occurrence reminder',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const taskId = 'task-recurring-null-due';
        final now = DateTime.now();
        await taskRepo.createTaskRecord(
          record: Record(
            id: taskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Review Household Budget',
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
          ),
          task: const TaskItem(
            recordId: taskId,
            dueDate: null,
            status: 'pending',
            recurrenceRule: 'weekly',
          ),
        );

        await tester.pumpWidget(
          buildApp(const TasksScreen(), reminderTime: '8:15 AM'),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        final oldNotifId = NotificationService.taskReminderNotificationId(taskId);
        expect(notificationService.cancelledIds, equals([oldNotifId]));

        final pendingTasks = await taskRepo.getTasksByWorkspace(
          AppConstants.defaultWorkspaceId,
          statusFilter: 'pending',
        );
        expect(pendingTasks, hasLength(1));
        final spawned = pendingTasks.single;
        expect(spawned.record.id, isNot(taskId));
        expect(spawned.record.title, 'Review Household Budget');

        final expectedDue = DateTime(now.year, now.month, now.day + 7);
        expect(spawned.task.dueDate, isNotNull);
        expect(spawned.task.dueDate!.toLocal(), expectedDue);

        final nextNotifId = NotificationService.taskReminderNotificationId(spawned.record.id);
        final scheduledNext = notificationService.scheduledTasks[nextNotifId];
        expect(scheduledNext, isNotNull);
        expect(scheduledNext!.title, 'Task Due: Review Household Budget');
        expect(
          scheduledNext.scheduledDate,
          DateTime(expectedDue.year, expectedDue.month, expectedDue.day, 8, 15),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'completing a recurring task disambiguates same-day pending tasks with different times-of-day when scheduling the spawned reminder',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const existingMidnightTaskId = 'task-same-day-midnight';
        const completingAfternoonTaskId = 'task-same-day-afternoon';
        final now = DateTime.now();
        final todayAfternoon = DateTime(now.year, now.month, now.day, 14, 30);
        final targetDayMidnight = DateTime(now.year, now.month, now.day + 7, 0, 0);

        await taskRepo.createTaskRecord(
          record: Record(
            id: existingMidnightTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Test Backup Generator',
            createdAt: now.toUtc().subtract(const Duration(hours: 2)),
            updatedAt: now.toUtc().subtract(const Duration(hours: 2)),
          ),
          task: TaskItem(
            recordId: existingMidnightTaskId,
            dueDate: targetDayMidnight,
            status: 'pending',
            recurrenceRule: 'weekly',
          ),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: completingAfternoonTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Test Backup Generator',
            createdAt: now.toUtc().subtract(const Duration(hours: 1)),
            updatedAt: now.toUtc().subtract(const Duration(hours: 1)),
          ),
          task: TaskItem(
            recordId: completingAfternoonTaskId,
            dueDate: todayAfternoon,
            status: 'pending',
            recurrenceRule: 'weekly',
          ),
        );

        await tester.pumpWidget(
          buildApp(const TasksScreen(), reminderTime: '8:45 AM'),
        );
        await tester.pumpAndSettle();

        // Tasks are ordered by dueDate ascending, so today's 14:30 task is first.
        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pumpAndSettle();

        final completedRow = await (db.select(db.tasks)
              ..where((t) => t.recordId.equals(completingAfternoonTaskId)))
            .getSingle();
        expect(completedRow.status, 'completed');

        expect(
          notificationService.cancelledIds,
          equals([
            NotificationService.taskReminderNotificationId(completingAfternoonTaskId),
          ]),
        );

        final pendingTasks = await taskRepo.getTasksByWorkspace(
          AppConstants.defaultWorkspaceId,
          statusFilter: 'pending',
        );
        expect(pendingTasks, hasLength(2));
        final spawned = pendingTasks.singleWhere(
          (t) => t.record.id != existingMidnightTaskId,
        );
        final expectedSpawnedDue = DateTime(now.year, now.month, now.day + 7, 14, 30);
        expect(spawned.task.dueDate!.toLocal(), expectedSpawnedDue);

        final existingNotifId = NotificationService.taskReminderNotificationId(
          existingMidnightTaskId,
        );
        final spawnedNotifId = NotificationService.taskReminderNotificationId(
          spawned.record.id,
        );
        expect(notificationService.scheduledTasks.containsKey(existingNotifId), isFalse);

        final scheduledSpawned = notificationService.scheduledTasks[spawnedNotifId];
        expect(scheduledSpawned, isNotNull);
        expect(scheduledSpawned!.title, 'Task Due: Test Backup Generator');
        expect(
          scheduledSpawned.scheduledDate,
          DateTime(
            expectedSpawnedDue.year,
            expectedSpawnedDue.month,
            expectedSpawnedDue.day,
            8,
            45,
          ),
        );

        await flush(tester);
      },
    );
  });
}
