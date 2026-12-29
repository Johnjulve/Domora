import 'package:drift/drift.dart';

import 'app_database.dart';

/// Ensures [recordId] refers to an active (non-deleted) record of
/// [expectedRecordType] in [expectedWorkspaceId].
///
/// Throws [StateError] when the target record does not exist, has been
/// soft-deleted, has a different `recordType`, or belongs to another workspace.
Future<void> requireActiveLinkedRecord(
  AppDatabase db, {
  required String recordId,
  required String expectedWorkspaceId,
  required String expectedRecordType,
  required String fieldName,
}) async {
  final target = await (db.select(db.records)
        ..where(
          (r) =>
              r.id.equals(recordId) &
              r.recordType.equals(expectedRecordType) &
              r.workspaceId.equals(expectedWorkspaceId) &
              r.deletedAt.isNull(),
        ))
      .getSingleOrNull();
  if (target == null) {
    throw StateError(
      'Invalid $fieldName: active $expectedRecordType record not found in workspace ($recordId)',
    );
  }
}

/// Ensures [value], when provided, is non-negative (`>= 0`).
void requireNonNegativeInt(int? value, String fieldName) {
  if (value != null && value < 0) {
    throw ArgumentError.value(value, fieldName, '$fieldName must be non-negative');
  }
}

/// Ensures [value], when provided, is strictly positive (`> 0`).
void requirePositiveInt(int? value, String fieldName) {
  if (value != null && value <= 0) {
    throw ArgumentError.value(value, fieldName, '$fieldName must be greater than zero');
  }
}
