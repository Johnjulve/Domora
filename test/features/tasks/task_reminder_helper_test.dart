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
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/records/presentation/records_screen.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/tasks/domain/task_reminder_helper.dart';
import 'package:domora/features/tasks/presentation/tasks_screen.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingNotificationService extends LocalNotificationService {
  final List<int> cancelledIds = [];
  final List<ScheduledNotification> scheduledCalls = [];
  final Set<int> throwOnCancelIds = {};
  bool throwOnSchedule = false;
  bool throwOnCancelAll = false;

  @override
  Future<void> scheduleTaskDueReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
  }) async {
    if (throwOnSchedule) {
      throw StateError('Simulated schedule failure for $id');
    }
    scheduledCalls.add(
      ScheduledNotification(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
      ),
    );
    await super.scheduleTaskDueReminder(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
    );
  }

  @override
  Future<void> cancel(int id) async {
    cancelledIds.add(id);
    if (throwOnCancelAll || throwOnCancelIds.contains(id)) {
      throw StateError('Simulated cancel failure for $id');
    }
    await super.cancel(id);
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('parseReminderTimeOfDay', () {
    test('parses 12-hour AM/PM formats including noon and midnight', () {
      expect(parseReminderTimeOfDay('8:30 AM'), (hour: 8, minute: 30));
      expect(parseReminderTimeOfDay('12:00 AM'), (hour: 0, minute: 0));
      expect(parseReminderTimeOfDay('12:15 am'), (hour: 0, minute: 15));
      expect(parseReminderTimeOfDay('12:00 PM'), (hour: 12, minute: 0));
      expect(parseReminderTimeOfDay('12:45 pm'), (hour: 12, minute: 45));
      expect(parseReminderTimeOfDay('7:45 PM'), (hour: 19, minute: 45));
      expect(parseReminderTimeOfDay('8:30\u202FAM'), (hour: 8, minute: 30));
    });

    test('parses 24-hour formats cleanly', () {
      expect(parseReminderTimeOfDay('08:30'), (hour: 8, minute: 30));
      expect(parseReminderTimeOfDay('21:15'), (hour: 21, minute: 15));
      expect(parseReminderTimeOfDay('00:00'), (hour: 0, minute: 0));
      expect(parseReminderTimeOfDay('23:59'), (hour: 23, minute: 59));
    });

    test('falls back to 8:30 on malformed or out-of-range values', () {
      const fallback = (hour: 8, minute: 30);
      expect(parseReminderTimeOfDay(''), fallback);
      expect(parseReminderTimeOfDay('invalid'), fallback);
      expect(parseReminderTimeOfDay('0:30 AM'), fallback);
      expect(parseReminderTimeOfDay('13:00 PM'), fallback);
      expect(parseReminderTimeOfDay('13:00 AM'), fallback);
      expect(parseReminderTimeOfDay('24:00'), fallback);
      expect(parseReminderTimeOfDay('08:60'), fallback);
      expect(parseReminderTimeOfDay('9:5 AM'), fallback);
    });
  });

  group('computeTaskReminderScheduleDate', () {
    test('returns null when dueDate is null', () {
      final result = computeTaskReminderScheduleDate(
        null,
        reminderTime: '8:30 AM',
        now: DateTime(2026, 6, 1, 7, 0),
      );
      expect(result, isNull);
    });

    test('returns local reminder DateTime when scheduled instant is in the future', () {
      final due = DateTime(2026, 6, 10, 23, 59);
      final now = DateTime(2026, 6, 10, 8, 0);

      final result = computeTaskReminderScheduleDate(
        due,
        reminderTime: '8:30 AM',
        now: now,
      );

      expect(result, DateTime(2026, 6, 10, 8, 30));
    });

    test('returns null when scheduled instant is in the past or equal to now', () {
      final due = DateTime(2026, 6, 10);
      expect(
        computeTaskReminderScheduleDate(
          due,
          reminderTime: '8:30 AM',
          now: DateTime(2026, 6, 10, 8, 30),
        ),
        isNull,
      );
      expect(
        computeTaskReminderScheduleDate(
          due,
          reminderTime: '8:30 AM',
          now: DateTime(2026, 6, 10, 9, 0),
        ),
        isNull,
      );
      expect(
        computeTaskReminderScheduleDate(
          DateTime(2026, 6, 9),
          reminderTime: '8:30 AM',
          now: DateTime(2026, 6, 10, 7, 0),
        ),
        isNull,
      );
    });
  });

  group('syncTaskDueReminder & cancelTaskDueReminders', () {
    late _RecordingNotificationService notifications;

    setUp(() {
      notifications = _RecordingNotificationService();
    });

    test('schedules reminder for active pending task with future due date', () async {
      final now = DateTime(2026, 6, 1, 8, 0);
      final due = DateTime(2026, 6, 5);
      const taskId = 'task-sync-future';

      await syncTaskDueReminder(
        notifications: notifications,
        taskRecordId: taskId,
        title: 'Replace Air Filter',
        dueDate: due,
        reminderTime: '9:15 AM',
        isActivePending: true,
        now: now,
      );

      final expectedId = NotificationService.taskReminderNotificationId(taskId);
      expect(notifications.cancelledIds, isEmpty);
      expect(notifications.scheduledCalls, hasLength(1));
      final scheduled = notifications.scheduledTasks[expectedId];
      expect(scheduled, isNotNull);
      expect(scheduled!.title, 'Task Due: Replace Air Filter');
      expect(scheduled.body, 'Scheduled reminder for "Replace Air Filter".');
      expect(scheduled.scheduledDate, DateTime(2026, 6, 5, 9, 15));
    });

    test('cancels reminder when inactive, null dueDate, or past dueDate', () async {
      final now = DateTime(2026, 6, 10, 10, 0);
      const inactiveId = 'task-inactive';
      const nullDueId = 'task-null-due';
      const pastDueId = 'task-past-due';

      await syncTaskDueReminder(
        notifications: notifications,
        taskRecordId: inactiveId,
        title: 'Completed Task',
        dueDate: DateTime(2026, 6, 15),
        reminderTime: '8:30 AM',
        isActivePending: false,
        now: now,
      );
      await syncTaskDueReminder(
        notifications: notifications,
        taskRecordId: nullDueId,
        title: 'No Due Date Task',
        dueDate: null,
        reminderTime: '8:30 AM',
        isActivePending: true,
        now: now,
      );
      await syncTaskDueReminder(
        notifications: notifications,
        taskRecordId: pastDueId,
        title: 'Past Due Task',
        dueDate: DateTime(2026, 6, 10),
        reminderTime: '8:30 AM',
        isActivePending: true,
        now: now,
      );

      expect(notifications.scheduledCalls, isEmpty);
      expect(
        notifications.cancelledIds,
        equals([
          NotificationService.taskReminderNotificationId(inactiveId),
          NotificationService.taskReminderNotificationId(nullDueId),
          NotificationService.taskReminderNotificationId(pastDueId),
        ]),
      );
    });

    test('swallows errors from scheduleTaskDueReminder and cancel', () async {
      final now = DateTime(2026, 6, 1, 8, 0);
      notifications.throwOnSchedule = true;
      await expectLater(
        syncTaskDueReminder(
          notifications: notifications,
          taskRecordId: 'task-throw-schedule',
          title: 'Failing Schedule',
          dueDate: DateTime(2026, 6, 2),
          reminderTime: '8:30 AM',
          now: now,
        ),
        completes,
      );

      notifications.throwOnCancelAll = true;
      await expectLater(
        syncTaskDueReminder(
          notifications: notifications,
          taskRecordId: 'task-throw-cancel',
          title: 'Failing Cancel',
          dueDate: null,
          reminderTime: '8:30 AM',
          now: now,
        ),
        completes,
      );
    });

    test('cancelTaskDueReminders continues cancelling remaining IDs if one throws', () async {
      const id1 = 'task-batch-1';
      const id2 = 'task-batch-2';
      const id3 = 'task-batch-3';
      notifications.throwOnCancelIds.add(
        NotificationService.taskReminderNotificationId(id2),
      );

      await cancelTaskDueReminders(
        notifications: notifications,
        taskRecordIds: const [id1, id2, id3],
      );

      expect(
        notifications.cancelledIds,
        equals([
          NotificationService.taskReminderNotificationId(id1),
          NotificationService.taskReminderNotificationId(id2),
          NotificationService.taskReminderNotificationId(id3),
        ]),
      );
    });
  });

  group('Task Reminder UI Wiring', () {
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

    Widget buildApp(Widget home, {String reminderTime = '8:30 AM'}) {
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
          home: home,
        ),
      );
    }

    Future<void> flush(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets(
      'AddTaskSheet schedules a reminder when creating a task with a future due date',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          buildApp(
            const Scaffold(body: AddTaskSheet()),
            reminderTime: '9:15 AM',
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Task Title *'),
          'Service Kitchen Hood',
        );

        // Open date picker, advance to next month, and pick the 15th (always in the future)
        await tester.tap(find.text('Select date'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Next month'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('15'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Save Task'));
        await tester.tap(find.text('Save Task'));
        await tester.pumpAndSettle();

        final createdTasks = await taskRepo.getTasksByWorkspace(
          AppConstants.defaultWorkspaceId,
          statusFilter: 'pending',
        );
        expect(createdTasks, hasLength(1));
        final created = createdTasks.single;
        expect(created.record.title, 'Service Kitchen Hood');

        final now = DateTime.now();
        final nextMonth = DateTime(now.year, now.month + 1, 15);
        final expectedId = NotificationService.taskReminderNotificationId(created.record.id);
        final scheduled = notificationService.scheduledTasks[expectedId];
        expect(scheduled, isNotNull);
        expect(scheduled!.title, 'Task Due: Service Kitchen Hood');
        expect(scheduled.body, 'Scheduled reminder for "Service Kitchen Hood".');
        expect(
          scheduled.scheduledDate,
          DateTime(nextMonth.year, nextMonth.month, nextMonth.day, 9, 15),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'TasksScreen snooze modal reschedules reminder for tomorrow at configured reminderTime',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const taskId = 'task-overdue-snooze';
        final now = DateTime.now();
        final twoDaysAgo = DateTime(now.year, now.month, now.day - 2);
        await taskRepo.createTaskRecord(
          record: Record(
            id: taskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Flush Water Heater',
            createdAt: twoDaysAgo.toUtc(),
            updatedAt: twoDaysAgo.toUtc(),
          ),
          task: TaskItem(
            recordId: taskId,
            dueDate: twoDaysAgo,
            status: 'pending',
          ),
        );

        await tester.pumpWidget(
          buildApp(
            const TasksScreen(),
            reminderTime: '7:45 PM',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Flush Water Heater'), findsOneWidget);
        await tester.tap(find.text('Flush Water Heater'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Snooze'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tomorrow (+1 Day)'));
        await tester.pumpAndSettle();

        final tomorrow = DateTime(now.year, now.month, now.day + 1);
        final expectedId = NotificationService.taskReminderNotificationId(taskId);
        final scheduled = notificationService.scheduledTasks[expectedId];
        expect(scheduled, isNotNull);
        expect(scheduled!.title, 'Task Due: Flush Water Heater');
        expect(
          scheduled.scheduledDate,
          DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 19, 45),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'AssetDetailSheet soft delete cancels reminders for cancelled linked pending tasks',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        const assetId = 'asset-delete-notif';
        const linkedTaskId = 'task-linked-to-asset';

        final createdAsset = await recordRepo.createAssetRecord(
          record: Record(
            id: assetId,
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Family SUV',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: assetId, brand: 'Toyota', model: 'RAV4'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: linkedTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Rotate Tires',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: linkedTaskId,
            dueDate: now.add(const Duration(days: 5)),
            status: 'pending',
            assetRecordId: assetId,
          ),
        );

        await tester.pumpWidget(
          buildApp(Scaffold(body: AssetDetailSheet(item: createdAsset))),
        );
        await tester.pumpAndSettle();

        final moveToTrashBtn = find.text('Move to Trash');
        await tester.ensureVisible(moveToTrashBtn);
        await tester.pumpAndSettle();
        await tester.tap(moveToTrashBtn);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          contains(NotificationService.taskReminderNotificationId(linkedTaskId)),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'ExpenseDetailSheet cascade-deleting linked PMS task cancels its reminder',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        const vehicleId = 'veh-exp-delete-notif';
        const pmsTaskId = 'task-pms-exp-delete';
        const expenseId = 'exp-pms-origin';

        await recordRepo.createAssetRecord(
          record: Record(
            id: vehicleId,
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'City Scooter',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: vehicleId, brand: 'Yamaha', model: 'NMAX'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: pmsTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS - City Scooter',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: pmsTaskId,
            dueDate: now.add(const Duration(days: 30)),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: vehicleId,
          ),
        );
        final expenseRecord = Record(
          id: expenseId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Scooter Oil Change',
          createdAt: now,
          updatedAt: now,
        );
        final expenseItem = ExpenseItem(
          recordId: expenseId,
          amountMinor: 50000,
          transactionDate: now,
          expenseCategory: ExpenseCategory.maintenance.value,
          linkedAssetRecordId: vehicleId,
          linkedTaskRecordId: pmsTaskId,
        );
        await expenseRepo.createExpenseRecord(
          record: expenseRecord,
          expense: expenseItem,
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(
                item: RecordWithExpense(
                  record: expenseRecord,
                  expense: expenseItem,
                  linkedAssetTitle: 'City Scooter',
                  linkedTaskTitle: 'Next PMS - City Scooter',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('expense_delete_button')));
        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          contains(NotificationService.taskReminderNotificationId(pmsTaskId)),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'AssetDetailSheet soft delete leaves linked task reminder uncancelled when cancel-tasks checkbox is unchecked',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        const assetId = 'asset-delete-keep-task-notif';
        const linkedTaskId = 'task-linked-keep-notif';

        final createdAsset = await recordRepo.createAssetRecord(
          record: Record(
            id: assetId,
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Weekend Hatchback',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: assetId, brand: 'Honda', model: 'Jazz'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: linkedTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Inspect Brake Pads',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: linkedTaskId,
            dueDate: now.add(const Duration(days: 5)),
            status: 'pending',
            assetRecordId: assetId,
          ),
        );

        await tester.pumpWidget(
          buildApp(Scaffold(body: AssetDetailSheet(item: createdAsset))),
        );
        await tester.pumpAndSettle();

        final moveToTrashBtn = find.text('Move to Trash');
        await tester.ensureVisible(moveToTrashBtn);
        await tester.pumpAndSettle();
        await tester.tap(moveToTrashBtn);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();

        final cancelTasksCheckbox = find.byKey(
          const Key('asset_delete_cancel_tasks_checkbox'),
        );
        expect(cancelTasksCheckbox, findsOneWidget);
        await tester.tap(cancelTasksCheckbox);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          isNot(contains(NotificationService.taskReminderNotificationId(linkedTaskId))),
        );
        final remainingTask = await (db.select(db.tasks)
              ..where((t) => t.recordId.equals(linkedTaskId)))
            .getSingle();
        expect(remainingTask.status, 'pending');

        await flush(tester);
      },
    );

    testWidgets(
      'ExpenseDetailSheet soft delete leaves linked PMS task reminder uncancelled when checkbox is unchecked',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        const vehicleId = 'veh-exp-delete-keep-pms';
        const pmsTaskId = 'task-pms-keep-notif';
        const expenseId = 'exp-pms-keep-origin';

        await recordRepo.createAssetRecord(
          record: Record(
            id: vehicleId,
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Commuter Bike',
            createdAt: now,
            updatedAt: now,
          ),
          asset: const Asset(recordId: vehicleId, brand: 'Honda', model: 'Click'),
        );
        await taskRepo.createTaskRecord(
          record: Record(
            id: pmsTaskId,
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS - Commuter Bike',
            createdAt: now,
            updatedAt: now,
          ),
          task: TaskItem(
            recordId: pmsTaskId,
            dueDate: now.add(const Duration(days: 30)),
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: vehicleId,
          ),
        );
        final expenseRecord = Record(
          id: expenseId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'Bike Oil Change',
          createdAt: now,
          updatedAt: now,
        );
        final expenseItem = ExpenseItem(
          recordId: expenseId,
          amountMinor: 45000,
          transactionDate: now,
          expenseCategory: ExpenseCategory.maintenance.value,
          linkedAssetRecordId: vehicleId,
          linkedTaskRecordId: pmsTaskId,
        );
        await expenseRepo.createExpenseRecord(
          record: expenseRecord,
          expense: expenseItem,
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: ExpenseDetailSheet(
                item: RecordWithExpense(
                  record: expenseRecord,
                  expense: expenseItem,
                  linkedAssetTitle: 'Commuter Bike',
                  linkedTaskTitle: 'Next PMS - Commuter Bike',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('expense_delete_button')));
        await tester.tap(find.byKey(const Key('expense_delete_button')));
        await tester.pumpAndSettle();

        final pmsCheckbox = find.byKey(const Key('delete_linked_pms_checkbox'));
        expect(pmsCheckbox, findsOneWidget);
        await tester.tap(pmsCheckbox);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          isNot(contains(NotificationService.taskReminderNotificationId(pmsTaskId))),
        );
        final pmsRecord = await (db.select(db.records)
              ..where((r) => r.id.equals(pmsTaskId)))
            .getSingle();
        expect(pmsRecord.deletedAt, isNull);

        await flush(tester);
      },
    );

    testWidgets(
      'AssetDetailSheet soft delete of a task record directly cancels its task reminder',
      (tester) async {
        tester.view.physicalSize = const Size(600, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now().toUtc();
        const taskId = 'task-direct-asset-sheet-delete';
        final taskRecord = Record(
          id: taskId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Descale Espresso Machine',
          createdAt: now,
          updatedAt: now,
        );
        await taskRepo.createTaskRecord(
          record: taskRecord,
          task: TaskItem(
            recordId: taskId,
            dueDate: now.add(const Duration(days: 4)),
            status: 'pending',
          ),
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: AssetDetailSheet(
                item: RecordWithAsset(record: taskRecord, asset: null),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final moveToTrashBtn = find.text('Move to Trash');
        await tester.ensureVisible(moveToTrashBtn);
        await tester.pumpAndSettle();
        await tester.tap(moveToTrashBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(ElevatedButton, 'Move to Trash'));
        await tester.pumpAndSettle();

        expect(
          notificationService.cancelledIds,
          equals([NotificationService.taskReminderNotificationId(taskId)]),
        );
        final deletedRecord = await (db.select(db.records)
              ..where((r) => r.id.equals(taskId)))
            .getSingle();
        expect(deletedRecord.deletedAt, isNotNull);

        await flush(tester);
      },
    );
  });
}
