import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../constants/app_constants.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [
  Workspaces,
  Categories,
  Records,
  Assets,
  Tasks,
  Documents,
  Expenses,
  Bills,
  FieldDefinitions,
  FieldValues,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => AppConstants.schemaVersion;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: (Migrator m, int from, int to) async {
        if (from < 2) {
          await m.createTable(categories);
          await m.addColumn(records, records.categoryId);
        }
        if (from < 3) {
          await m.createTable(tasks);
        }
        if (from < 4) {
          await m.createTable(documents);
        }
        if (from < 5) {
          await m.createTable(expenses);
        }
        if (from < 6) {
          await m.createTable(bills);
          await m.addColumn(expenses, expenses.linkedBillRecordId);
        }
        if (from < 7) {
          await m.addColumn(assets, assets.odometerReading);
          await m.addColumn(assets, assets.pmsDistanceIntervalKm);
          await m.addColumn(assets, assets.pmsTimeIntervalMonths);
          await m.addColumn(assets, assets.nextPmsDueDate);
          await m.addColumn(assets, assets.nextPmsOdometerTarget);
          await m.addColumn(expenses, expenses.odometerReading);
        }
        if (from < 8) {
          await m.addColumn(assets, assets.warrantyExpiryDate);
          await m.addColumn(categories, categories.archivedAt);
          await m.createTable(fieldDefinitions);
          await m.createTable(fieldValues);
        }
        if (from < 9) {
          if (from >= 2) {
            await m.addColumn(categories, categories.parentCategoryId);
          }
          await m.createIndex(categoriesWorkspaceParentIdx);
        }
        if (from < 10 && from >= 6) {
          await m.addColumn(bills, bills.recurrenceCycle);
          await m.addColumn(bills, bills.autoLogPayment);
        }
        if (from < 11 && from >= 3) {
          await m.addColumn(tasks, tasks.taskKind);
          final taskColumns = await customSelect('PRAGMA table_info(tasks)').get();
          final hasAssetRecordId = taskColumns.any(
            (row) => row.read<String>('name') == 'asset_record_id',
          );
          if (hasAssetRecordId) {
            await customStatement(
              "UPDATE tasks SET task_kind = 'pms' "
              "WHERE asset_record_id IS NOT NULL "
              "AND record_id IN ("
              "SELECT id FROM records WHERE record_type = 'task' AND title LIKE 'Next PMS%'"
              ")",
            );
          } else {
            await customStatement(
              "UPDATE tasks SET task_kind = 'pms' "
              "WHERE record_id IN ("
              "SELECT id FROM records WHERE record_type = 'task' AND title LIKE 'Next PMS%'"
              ")",
            );
          }
        }
        if (from < 12) {
          if (from >= 6) {
            await m.addColumn(bills, bills.taskReminderEnabled);
            await m.addColumn(bills, bills.taskReminderDaysBefore);
          }
          if (from >= 3) {
            await m.addColumn(tasks, tasks.linkedBillRecordId);
          }
        }
      },
      beforeOpen: (details) async {
        // Enforce SQLite Foreign Key constraints and enable WAL mode for concurrent reliability
        await customStatement('PRAGMA foreign_keys = ON');
        await customStatement('PRAGMA journal_mode = WAL');
      },
    );
  }
}

QueryExecutor _openConnection() {
  return driftDatabase(
    name: 'domora',
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );
}
