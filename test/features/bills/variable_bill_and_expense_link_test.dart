import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/bills/presentation/add_bill_sheet.dart';
import 'package:domora/features/bills/presentation/bill_detail_sheet.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/presentation/add_expense_sheet.dart';
import 'package:domora/features/expenses/presentation/expense_detail_sheet.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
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

  Future<RecordWithBill> seedBill({
    required String id,
    required String title,
    String utilityType = 'electricity',
    String? providerName,
    String? accountNumber,
    String? description,
    DateTime? dueDate,
    int amountDueMinor = 250000,
    String currencyCode = 'PHP',
    String paymentStatus = 'unpaid',
    String? recurrenceCycle,
    bool autoLogPayment = false,
  }) async {
    final now = DateTime.now().toUtc();
    return billRepo.createBillRecord(
      record: Record(
        id: id,
        workspaceId: AppConstants.defaultWorkspaceId,
        recordType: 'bill',
        title: title,
        description: description,
        createdAt: now,
        updatedAt: now,
      ),
      bill: BillItem(
        recordId: id,
        utilityType: utilityType,
        providerName: providerName,
        accountNumber: accountNumber,
        dueDate: dueDate ?? DateTime.utc(now.year, now.month, now.day).add(const Duration(days: 5)),
        amountDueMinor: amountDueMinor,
        currencyCode: currencyCode,
        paymentStatus: paymentStatus,
        recurrenceCycle: recurrenceCycle,
        autoLogPayment: autoLogPayment,
      ),
    );
  }

  group('Variable Utility Bill Cycles & BillDetailSheet Upgrades', () {
    testWidgets(
      'allows editing payment amount on mark paid, opens linked ExpenseDetailSheet, shows honest delete copy, and starts a new variable cycle preserving history',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final seeded = await seedBill(
          id: 'bill-surneco-ui',
          title: 'Surneco Electricity',
          utilityType: 'electricity',
          providerName: 'Surneco',
          amountDueMinor: 240000,
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => BillDetailSheet(item: seeded),
                    ),
                    child: const Text('Open Bill'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open BillDetailSheet
        await tester.tap(find.text('Open Bill'));
        await tester.pumpAndSettle();

        expect(find.text('Due date'), findsOneWidget);
        expect(find.byKey(const Key('bill_new_cycle_button')), findsNothing);

        // Tap Mark as Paid and override the payment amount in Confirm Payment dialog
        await tester.ensureVisible(find.byKey(const Key('bill_log_payment_button')));
        await tester.tap(find.byKey(const Key('bill_log_payment_button')));
        await tester.pumpAndSettle();

        final amountField = find.byKey(const Key('bill_payment_amount_field'));
        expect(amountField, findsOneWidget);
        await tester.enterText(amountField, '2850.75');
        await tester.pumpAndSettle();

        // Confirmation summary updates dynamically
        expect(find.textContaining('PHP 2,850.75'), findsOneWidget);

        await tester.tap(find.text('Mark Paid & Log Expense'));
        await tester.pumpAndSettle();

        // Re-open BillDetailSheet with updated paid bill
        final paidBill = (await billRepo.getBillById('bill-surneco-ui'))!;
        expect(paidBill.bill.paymentStatus, equals('paid'));
        expect(paidBill.bill.amountDueMinor, equals(285075));

        await tester.pumpWidget(
          buildApp(
            Scaffold(body: BillDetailSheet(item: paidBill)),
          ),
        );
        await tester.pumpAndSettle();

        // Paid one-time bill shows Paid pill and Add new cycle button
        expect(
          find.descendant(
            of: find.byKey(const Key('bill_detail_status_pill')),
            matching: find.text('Paid'),
          ),
          findsOneWidget,
        );
        expect(find.text('PHP 2,850.75'), findsAtLeastNWidgets(2));
        expect(find.byKey(const Key('bill_new_cycle_button')), findsOneWidget);

        // Linked Expense Log is tappable and opens ExpenseDetailSheet
        final linkedLink = find.byKey(const Key('bill_linked_expense_link'));
        expect(linkedLink, findsOneWidget);
        await tester.ensureVisible(linkedLink);
        await tester.tap(linkedLink);
        await tester.pumpAndSettle();

        expect(find.byType(ExpenseDetailSheet), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(ExpenseDetailSheet),
            matching: find.byIcon(Icons.close),
          ),
        );
        await tester.pumpAndSettle();

        // Delete dialog mentions past logged payments remain in expense history
        await tester.ensureVisible(find.text('Move to Trash'));
        await tester.tap(find.text('Move to Trash'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Past logged payments will remain in your expense history.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Tap Add New Cycle to reopen with a new variable amount
        await tester.ensureVisible(find.byKey(const Key('bill_new_cycle_button')));
        await tester.tap(find.byKey(const Key('bill_new_cycle_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('new_cycle_amount_field')), findsOneWidget);
        expect(find.byKey(const Key('new_cycle_due_date_picker')), findsOneWidget);

        await tester.enterText(find.byKey(const Key('new_cycle_amount_field')), '3120.50');
        await tester.tap(find.byKey(const Key('new_cycle_confirm_button')));
        await tester.pumpAndSettle();

        // Sheet stays open, flips back to Unpaid with new amount, and preserves Payment History
        expect(
          find.descendant(
            of: find.byKey(const Key('bill_detail_status_pill')),
            matching: find.text('Unpaid'),
          ),
          findsOneWidget,
        );
        expect(find.text('PHP 3,120.50'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('bill_payment_history_section')),
            matching: find.text('PHP 2,850.75'),
          ),
          findsOneWidget,
        );

        await flush(tester);
      },
    );

    testWidgets(
      'in-place Edit from BillDetailSheet pre-fills existing fields including custom currency and preserves payment state',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final seeded = await seedBill(
          id: 'bill-edit-ui',
          title: 'Surneco Meter A',
          providerName: 'Surneco',
          accountNumber: 'ACC-1122',
          description: 'Meter near gate',
          amountDueMinor: 199900,
          currencyCode: 'KRW',
        );
        final paid = await billRepo.markBillAsPaid(
          billRecordId: seeded.record.id,
          paidAt: DateTime.utc(2026, 5, 10),
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(body: BillDetailSheet(item: paid)),
          ),
        );
        await tester.pumpAndSettle();

        // Open Edit Bill sheet via header edit button
        await tester.tap(find.byKey(const Key('bill_detail_edit_button')));
        await tester.pumpAndSettle();

        expect(find.text('Edit bill'), findsOneWidget);
        expect(find.text('Save changes'), findsOneWidget);
        // Optional details drawer auto-expanded because provider/account/notes are present
        expect(find.widgetWithText(TextFormField, 'Provider / Issuer'), findsOneWidget);
        expect(find.text('KRW'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Title (required)'),
          'Surneco Main House',
        );
        await tester.enterText(
          find.byKey(const Key('bill_amount_due_field')),
          '2150.00',
        );
        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        // BillDetailSheet updates reactively while preserving paid state & linked expense
        expect(find.text('Surneco Main House'), findsOneWidget);
        expect(find.text('KRW 2,150.00'), findsOneWidget);
        final updated = (await billRepo.getBillById('bill-edit-ui'))!;
        expect(updated.bill.paymentStatus, equals('paid'));
        expect(updated.bill.paidAt, equals(DateTime.utc(2026, 5, 10)));
        expect(updated.bill.linkedExpenseRecordId, equals(paid.bill.linkedExpenseRecordId));

        await flush(tester);
      },
    );
  });

  group('AddExpenseSheet Bill Linking & Handoff', () {
    testWidgets(
      'hides stray Bill category, links Utility/Subscription expenses to active or paid bills, excludes paused/cancelled, and logs payment under bill history',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final unpaidBill = await seedBill(
          id: 'bill-usd-sub',
          title: 'Cloud Storage USD',
          utilityType: 'subscription',
          amountDueMinor: 999,
          currencyCode: 'USD',
          recurrenceCycle: 'monthly',
        );
        await seedBill(
          id: 'bill-paid-elec',
          title: 'Surneco Paid',
          utilityType: 'electricity',
          amountDueMinor: 210000,
          paymentStatus: 'paid',
        );
        await seedBill(
          id: 'bill-paused-gym',
          title: 'Paused Gym',
          utilityType: 'subscription',
          paymentStatus: 'paused',
          recurrenceCycle: 'monthly',
        );
        await seedBill(
          id: 'bill-cancelled-tv',
          title: 'Cancelled TV',
          utilityType: 'subscription',
          paymentStatus: 'cancelled',
          recurrenceCycle: 'monthly',
        );

        await tester.pumpWidget(
          buildApp(
            const Scaffold(body: AddExpenseSheet()),
          ),
        );
        await tester.pumpAndSettle();

        // Initially Maintenance -> bill dropdown hidden
        expect(find.byKey(const Key('expense_link_bill_dropdown')), findsNothing);

        // Open Category dropdown -> stray "Bill" option must not exist
        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        expect(find.text('Bill'), findsNothing);

        // Select Utility & Energy -> expand Payment method and notes drawer -> bill link dropdown + helper appear
        await tester.tap(find.text('Utility & Energy').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('expense_more_details_toggle')));
        await tester.tap(find.byKey(const Key('expense_more_details_toggle')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('expense_link_bill_dropdown')), findsOneWidget);
        expect(find.byKey(const Key('expense_switch_to_bill_button')), findsOneWidget);

        // Open bill link dropdown -> active unpaid & paid bills listed, paused/cancelled excluded
        await tester.ensureVisible(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.tap(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.pumpAndSettle();
        expect(find.text('None (Standalone Expense)'), findsWidgets);
        expect(find.text('Cloud Storage USD (UNPAID)'), findsWidgets);
        expect(find.text('Surneco Paid (PAID)'), findsWidgets);
        expect(find.textContaining('Paused Gym'), findsNothing);
        expect(find.textContaining('Cancelled TV'), findsNothing);

        // Select USD bill -> prefills title, amount, and updates currency label to USD; hides helper
        await tester.tap(find.text('Cloud Storage USD (UNPAID)').last);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('expense_switch_to_bill_button')), findsNothing);
        expect(find.text('Amount in USD (required)'), findsOneWidget);
        expect(find.text('Paid: Cloud Storage USD'), findsOneWidget);
        expect(find.text('9.99'), findsOneWidget);

        // Submit -> logs payment via billRepo.markBillAsPaid
        await tester.ensureVisible(find.text('Save expense'));
        await tester.tap(find.text('Save expense'));
        await tester.pumpAndSettle();

        final rows = await (db.select(db.records).join([
          innerJoin(db.expenses, db.expenses.recordId.equalsExp(db.records.id)),
        ])
              ..where(db.records.deletedAt.isNull())
              ..where(db.expenses.linkedBillRecordId.equals(unpaidBill.record.id)))
            .get();
        expect(rows, hasLength(1));
        final savedRecord = rows.single.readTable(db.records);
        final savedExpense = rows.single.readTable(db.expenses);
        expect(savedRecord.title, equals('Paid: Cloud Storage USD'));
        expect(savedExpense.amountMinor, equals(999));
        expect(savedExpense.currencyCode, equals('USD'));
        expect(savedExpense.linkedBillRecordId, equals(unpaidBill.record.id));

        await flush(tester);
      },
    );

    testWidgets(
      'tapping Add as Bill hands off title, amount, and matching utility type into AddBillSheet',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => const AddExpenseSheet(),
                    ),
                    child: const Text('Open Expense'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Expense'));
        await tester.pumpAndSettle();

        // Enter title and amount, switch to Subscription & Dues
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Title (required)'),
          'Spotify Duo',
        );
        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Subscription & Dues').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount in PHP (required)'),
          '219.00',
        );
        await tester.pumpAndSettle();

        // Expand Payment method and notes drawer to reveal Add as Bill
        await tester.ensureVisible(find.byKey(const Key('expense_more_details_toggle')));
        await tester.tap(find.byKey(const Key('expense_more_details_toggle')));
        await tester.pumpAndSettle();

        // Tap Add as Bill
        await tester.ensureVisible(find.byKey(const Key('expense_switch_to_bill_button')));
        await tester.tap(find.byKey(const Key('expense_switch_to_bill_button')));
        await tester.pumpAndSettle();

        // AddExpenseSheet replaced by AddBillSheet with pre-filled values
        expect(find.byType(AddExpenseSheet), findsNothing);
        expect(find.byType(AddBillSheet), findsOneWidget);
        expect(find.text('Spotify Duo'), findsOneWidget);
        expect(find.text('219.00'), findsOneWidget);
        expect(
          tester
              .state<FormFieldState<String>>(find.byKey(const Key('bill_type_dropdown')))
              .value,
          UtilityType.subscription.value,
        );

        await flush(tester);
      },
    );

    testWidgets(
      'normalizes bill-linked expense date to UTC midnight and resets bill link and currency when switching to a non-bill category',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final usdBill = await seedBill(
          id: 'bill-utc-reset',
          title: 'Domain Renewal',
          utilityType: 'subscription',
          amountDueMinor: 1200,
          currencyCode: 'usd',
          dueDate: DateTime.utc(2020, 1, 1), // Overdue
          recurrenceCycle: 'annual',
        );

        await tester.pumpWidget(
          buildApp(
            const Scaffold(body: AddExpenseSheet()),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Subscription & Dues
        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Subscription & Dues').last);
        await tester.pumpAndSettle();

        // Expand Payment method and notes drawer
        await tester.ensureVisible(find.byKey(const Key('expense_more_details_toggle')));
        await tester.tap(find.byKey(const Key('expense_more_details_toggle')));
        await tester.pumpAndSettle();

        // Verify overdue bill shows OVERDUE label in dropdown and normalized USD currency
        await tester.ensureVisible(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.tap(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.pumpAndSettle();
        expect(find.text('Domain Renewal (OVERDUE)'), findsWidgets);
        await tester.tap(find.text('Domain Renewal (OVERDUE)').last);
        await tester.pumpAndSettle();
        expect(find.text('Amount in USD (required)'), findsOneWidget);

        // Switching to a non-bill category clears bill link and restores default PHP label
        await tester.ensureVisible(find.byKey(const Key('expense_category_dropdown')));
        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Maintenance & Repairs').last);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('expense_link_bill_dropdown')), findsNothing);
        expect(find.text('Amount in PHP (required)'), findsOneWidget);

        // Switch back to Subscription & Dues, link the USD bill, and submit
        await tester.ensureVisible(find.byKey(const Key('expense_category_dropdown')));
        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Subscription & Dues').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.tap(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Domain Renewal (OVERDUE)').last);
        await tester.pumpAndSettle();

        final nowLocal = DateTime.now();
        await tester.ensureVisible(find.text('Save expense'));
        await tester.tap(find.text('Save expense'));
        await tester.pumpAndSettle();

        final rows = await (db.select(db.records).join([
          innerJoin(db.expenses, db.expenses.recordId.equalsExp(db.records.id)),
        ])
              ..where(db.records.deletedAt.isNull())
              ..where(db.expenses.linkedBillRecordId.equals(usdBill.record.id)))
            .get();
        expect(rows, hasLength(1));
        expect(
          rows.single.readTable(db.expenses).transactionDate.toUtc(),
          equals(DateTime.utc(nowLocal.year, nowLocal.month, nowLocal.day)),
        );

        await flush(tester);
      },
    );

    testWidgets(
      'logging an additional expense onto an already-paid one-time bill appears in Payment History without Paid late',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final pastDue = DateTime.utc(2026, 1, 10);
        final seeded = await seedBill(
          id: 'bill-paid-extra-ui',
          title: 'Water Co',
          utilityType: 'water',
          dueDate: pastDue,
          amountDueMinor: 60000,
        );
        await billRepo.markBillAsPaid(
          billRecordId: seeded.record.id,
          paidAt: DateTime.utc(2026, 1, 10),
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => const AddExpenseSheet(),
                    ),
                    child: const Text('Open Expense'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Expense'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('expense_category_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Utility & Energy').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('expense_more_details_toggle')));
        await tester.tap(find.byKey(const Key('expense_more_details_toggle')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.tap(find.byKey(const Key('expense_link_bill_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Water Co (PAID)').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Title (required)'),
          'Water Reconnection Fee',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount in PHP (required)'),
          '150.00',
        );
        await tester.ensureVisible(find.text('Save expense'));
        await tester.tap(find.text('Save expense'));
        await tester.pumpAndSettle();

        final rows = await (db.select(db.records).join([
          innerJoin(db.expenses, db.expenses.recordId.equalsExp(db.records.id)),
        ])
              ..where(db.records.deletedAt.isNull())
              ..where(db.expenses.linkedBillRecordId.equals('bill-paid-extra-ui'))
              ..orderBy([
                OrderingTerm(expression: db.expenses.transactionDate, mode: OrderingMode.desc),
                OrderingTerm(expression: db.records.createdAt, mode: OrderingMode.desc),
              ]))
            .get();
        expect(rows, hasLength(2));
        expect(rows.first.readTable(db.records).title, equals('Water Reconnection Fee'));
        expect(rows.first.readTable(db.records).description, isNot(contains('Paid late')));

        // Render BillDetailSheet and confirm payment appears in history without 'Paid late'
        final refreshed = (await billRepo.getBillById('bill-paid-extra-ui'))!;
        await flush(tester);
        await tester.pumpWidget(
          buildApp(Scaffold(body: BillDetailSheet(item: refreshed))),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('bill_payment_history_section')),
            matching: find.text('PHP 150.00'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('bill_payment_history_section')),
            matching: find.text('Paid late'),
          ),
          findsNothing,
        );

        await flush(tester);
      },
    );
  });

  group('Edit Lifecycle Transitions & Inverted Period Validation', () {
    testWidgets(
      'edit mode normalizes paid one-time -> recurring and paused recurring -> one-time to active unpaid',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        // 1. Paid one-time bill -> convert to Monthly recurring
        final paidOneTime = await seedBill(
          id: 'bill-edit-paid-to-rec',
          title: 'Paid Utility',
          utilityType: 'electricity',
          amountDueMinor: 100000,
          paymentStatus: 'paid',
        );

        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => AddBillSheet(existingItem: paidOneTime),
                    ),
                    child: const Text('Edit Paid'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Paid'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bill_recurrence_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Monthly').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        final afterRec = (await billRepo.getBillById('bill-edit-paid-to-rec'))!;
        expect(afterRec.bill.paymentStatus, equals('unpaid'));
        expect(afterRec.bill.recurrenceCycle, equals('monthly'));

        // 2. Paused recurring bill -> convert to One-time
        final pausedRec = await seedBill(
          id: 'bill-edit-paused-to-onetime',
          title: 'Paused Sub',
          utilityType: 'subscription',
          amountDueMinor: 50000,
          paymentStatus: 'paused',
          recurrenceCycle: 'monthly',
          autoLogPayment: true,
        );

        await flush(tester);
        await tester.pumpWidget(
          buildApp(
            Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => AddBillSheet(existingItem: pausedRec),
                    ),
                    child: const Text('Edit Paused'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Paused'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('bill_recurrence_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('One-time').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Save changes'));
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();

        final afterOneTime = (await billRepo.getBillById('bill-edit-paused-to-onetime'))!;
        expect(afterOneTime.bill.paymentStatus, equals('unpaid'));
        expect(afterOneTime.bill.recurrenceCycle, isNull);
        expect(afterOneTime.bill.autoLogPayment, isFalse);

        await flush(tester);
      },
    );

    testWidgets(
      'NewBillCycleDialog blocks submission and shows inline error when billingPeriodStart is after billingPeriodEnd',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final paid = await seedBill(
          id: 'bill-new-cycle-inv',
          title: 'Variable Electric',
          utilityType: 'electricity',
          amountDueMinor: 250000,
          paymentStatus: 'paid',
        );

        await tester.pumpWidget(
          buildApp(Scaffold(body: BillDetailSheet(item: paid))),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('bill_new_cycle_button')));
        await tester.tap(find.byKey(const Key('bill_new_cycle_button')));
        await tester.pumpAndSettle();

        // Pick Period Start = 06/20/2026 via input mode
        await tester.tap(find.byKey(const Key('new_cycle_period_start_picker')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Switch to input'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(InputDatePickerFormField), '06/20/2026');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        // Pick Period End = 06/10/2026 (before start!) via input mode
        await tester.tap(find.byKey(const Key('new_cycle_period_end_picker')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Switch to input'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(InputDatePickerFormField), '06/10/2026');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        // Inline error is visible and Start Cycle does not dismiss dialog or mutate bill
        expect(find.byKey(const Key('new_cycle_period_error')), findsOneWidget);
        await tester.tap(find.byKey(const Key('new_cycle_confirm_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('new_cycle_confirm_button')), findsOneWidget);
        final unchanged = (await billRepo.getBillById('bill-new-cycle-inv'))!;
        expect(unchanged.bill.paymentStatus, equals('paid'));

        await flush(tester);
      },
    );
  });
}
