import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/notification_service.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/tasks/presentation/tasks_screen.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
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
    final prefs = AppPreferences.forTesting({'reminder_time': '8:30 AM'});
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
        notificationServiceProvider.overrideWithValue(LocalNotificationService()),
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

  group('TasksScreen & TaskDetailSheet Sanctuary Archival Redesign', () {
    testWidgets(
      'renders header, 3-segment filter bar with Pending count, clean PMS task card, footer, and redesigned TaskDetailSheet',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now();
        final dueIn6Days = DateTime(now.year, now.month, now.day + 6);
        final created = now.toUtc().subtract(const Duration(days: 5));

        await recordRepo.createAssetRecord(
          record: Record(
            id: 'veh-click-v4',
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-vehicles',
            recordType: 'asset',
            title: 'Honda Click V4',
            createdAt: created,
            updatedAt: created,
          ),
          asset: Asset(
            recordId: 'veh-click-v4',
            brand: 'Honda',
            model: 'Click V4',
            odometerReading: 729,
            pmsDistanceIntervalKm: 1000,
            pmsTimeIntervalMonths: 6,
            nextPmsOdometerTarget: 1729,
            nextPmsDueDate: dueIn6Days,
          ),
        );

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-pms-click',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Next PMS (1729 km) - Honda Click V4',
            description: 'Change engine oil and inspect drive belt.',
            createdAt: created,
            updatedAt: created,
          ),
          task: TaskItem(
            recordId: 'task-pms-click',
            dueDate: dueIn6Days,
            priority: 'medium',
            status: 'pending',
            taskKind: TaskItem.pmsKind,
            assetRecordId: 'veh-click-v4',
          ),
        );

        await tester.pumpWidget(buildApp(const TasksScreen()));
        await tester.pumpAndSettle();

        // Header
        expect(find.text('Tasks & Cadence'), findsOneWidget);
        expect(find.text('Saved in your local vault'), findsOneWidget);
        expect(find.byKey(const Key('tasks_add_button')), findsOneWidget);

        // 3-Segment Filter Bar
        expect(find.text('Pending · 1'), findsOneWidget);
        expect(find.text('Completed'), findsOneWidget);
        expect(find.text('All'), findsOneWidget);

        // Clean PMS Task Card
        expect(find.text('Next PMS'), findsOneWidget);
        expect(find.text('Honda Click V4'), findsOneWidget);
        expect(find.text('At 1,729 km'), findsOneWidget);
        expect(find.text('Medium'), findsOneWidget);
        expect(
          find.text('Recurring seasonal routines stay queued until their active cycle.'),
          findsOneWidget,
        );

        // Tap card to open redesigned TaskDetailSheet
        await tester.tap(find.text('Next PMS'));
        await tester.pumpAndSettle();

        expect(find.text('Honda Click V4 · at 1,729 km'), findsOneWidget);
        expect(find.text('Due date'), findsOneWidget);
        expect(find.text('In 6 days'), findsOneWidget);
        expect(find.text('Pending'), findsOneWidget);
        expect(find.text('Notes'), findsOneWidget);
        expect(find.text('Change engine oil and inspect drive belt.'), findsOneWidget);
        expect(find.text('Mark as completed'), findsOneWidget);
        expect(find.text('Snooze'), findsOneWidget);
        expect(find.text('Move to Trash'), findsOneWidget);

        // Close sheet and verify switching to Completed keeps Pending · 1 visible
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Completed'));
        await tester.pumpAndSettle();

        expect(find.text('Pending · 1'), findsOneWidget);
        expect(find.text('No Completed Tasks'), findsOneWidget);

        await flush(tester);
      },
    );

    testWidgets(
      'renders regular recurring task and completed task state in detail sheet (dark theme)',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        await taskRepo.createTaskRecord(
          record: Record(
            id: 'task-filter-clean',
            workspaceId: AppConstants.defaultWorkspaceId,
            recordType: 'task',
            title: 'Replace AC Air Filter',
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
          ),
          task: TaskItem(
            recordId: 'task-filter-clean',
            dueDate: today,
            priority: 'high',
            status: 'completed',
            completedAt: now.toUtc(),
            recurrenceRule: 'quarterly',
          ),
        );

        await tester.pumpWidget(
          buildApp(const TasksScreen(), themeMode: ThemeMode.dark),
        );
        await tester.pumpAndSettle();

        // 0 pending tasks -> shows 'Pending' without dot count
        expect(find.text('Pending'), findsOneWidget);
        expect(find.text('All Caught Up'), findsOneWidget);

        // Switch to All to see the completed task
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        expect(find.text('Replace AC Air Filter'), findsOneWidget);
        expect(find.text('Every 3 mos'), findsOneWidget);
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('High'), findsOneWidget);

        // Open detail sheet for completed task
        await tester.tap(find.text('Replace AC Air Filter'));
        await tester.pumpAndSettle();

        expect(find.text('Due date'), findsOneWidget);
        expect(find.text('Mark as pending'), findsOneWidget);
        expect(find.text('Snooze'), findsNothing);
        expect(find.text('Move to Trash'), findsOneWidget);

        await flush(tester);
      },
    );
  });
}
