import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/services/app_preferences.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/presentation/add_expense_sheet.dart';
import '../domain/task_item.dart';
import '../domain/task_reminder_helper.dart';

bool isNextPmsTask(RecordWithTask item) =>
    item.task.assetRecordId != null && item.task.isPmsTask;

Future<bool> completeTaskWithPmsGuard({
  required BuildContext context,
  required WidgetRef ref,
  required RecordWithTask item,
}) async {
  final taskRepo = ref.read(taskRepositoryProvider);
  final recordRepo = ref.read(recordRepositoryProvider);
  final expenseRepo = ref.read(expenseRepositoryProvider);
  final notificationService = ref.read(notificationServiceProvider);
  final reminderTime = ref.read(appPreferencesProvider).reminderTime;

  if (item.task.isCompleted) {
    await taskRepo.updateTaskStatus(
      recordId: item.record.id,
      status: 'pending',
      completedAt: null,
    );
    await syncTaskDueReminder(
      notifications: notificationService,
      taskRecordId: item.record.id,
      title: item.record.title,
      dueDate: item.task.dueDate,
      reminderTime: reminderTime,
      isActivePending: true,
    );
    return true;
  }

  if (isNextPmsTask(item)) {
    final activeAsset = await recordRepo.getRecordWithAsset(item.task.assetRecordId!);
    final requiresLogPrompt = activeAsset != null &&
        activeAsset.asset != null &&
        !await expenseRepo.hasMaintenanceLogForPmsTask(
          assetRecordId: item.task.assetRecordId!,
          taskRecordId: item.record.id,
          taskCreatedAt: item.record.createdAt,
        );

    if (requiresLogPrompt) {
      if (!context.mounted) return false;
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          backgroundColor: ctx.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            side: BorderSide(color: ctx.borderSubtle),
          ),
          title: Text(
            'Log Maintenance First?',
            style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
          ),
          content: Text(
            'No maintenance log has been recorded for "${item.record.title}" yet.\n\n'
            'Record the service details, amount paid, and odometer reading before marking this PMS complete.',
            style: AppTypography.bodyPrimary.copyWith(color: ctx.textPrimary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Cancel', style: TextStyle(color: ctx.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('complete_anyway'),
              child: Text('Complete Anyway', style: TextStyle(color: ctx.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.primary,
                foregroundColor: Theme.of(ctx).colorScheme.onPrimary,
              ),
              onPressed: () => Navigator.of(ctx).pop('log_maintenance'),
              child: const Text('Log Maintenance'),
            ),
          ],
        ),
      );

      if (action == 'log_maintenance') {
        if (!context.mounted) return false;
        final saved = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => AddExpenseSheet(
            initialAssetRecordId: item.task.assetRecordId,
            initialExpenseCategory: ExpenseCategory.maintenance.value,
            prioritizeAssetLink: true,
            expandNotesByDefault: true,
          ),
        );
        if (saved != true) return false;
      } else if (action != 'complete_anyway') {
        return false;
      }
    }
  }

  final completedAt = DateTime.now().toUtc();
  await taskRepo.updateTaskStatus(
    recordId: item.record.id,
    status: 'completed',
    completedAt: completedAt,
  );
  await syncTaskDueReminder(
    notifications: notificationService,
    taskRecordId: item.record.id,
    title: item.record.title,
    dueDate: item.task.dueDate,
    reminderTime: reminderTime,
    isActivePending: false,
  );

  if (!item.task.isPmsTask) {
    final DateTime anchor;
    if (item.task.dueDate != null) {
      anchor = item.task.dueDate!;
    } else {
      final local = completedAt.toLocal();
      anchor = DateTime(local.year, local.month, local.day);
    }
    final expectedNextDueDate = TaskItem.advanceRecurrenceDate(
      anchor,
      item.task.recurrenceRule,
    );
    if (expectedNextDueDate != null) {
      try {
        final pendingTasks = await taskRepo.getTasksByWorkspace(
          item.record.workspaceId,
          statusFilter: 'pending',
        );
        final nextOccurrence = _findSpawnedNextOccurrence(
          pendingTasks: pendingTasks,
          completedItem: item,
          expectedNextDueDate: expectedNextDueDate,
        );
        if (nextOccurrence != null) {
          await syncTaskDueReminder(
            notifications: notificationService,
            taskRecordId: nextOccurrence.record.id,
            title: nextOccurrence.record.title,
            dueDate: nextOccurrence.task.dueDate,
            reminderTime: reminderTime,
            isActivePending: true,
          );
        }
      } catch (e) {
        debugPrint('Failed to schedule reminder for next recurring task: $e');
      }
    }
  }
  return true;
}

RecordWithTask? _findSpawnedNextOccurrence({
  required List<RecordWithTask> pendingTasks,
  required RecordWithTask completedItem,
  required DateTime expectedNextDueDate,
}) {
  final expectedRule = completedItem.task.recurrenceRule?.trim().toLowerCase();
  final expectedAssetId = completedItem.task.assetRecordId;
  final expectedEpochSeconds =
      expectedNextDueDate.toUtc().millisecondsSinceEpoch ~/ 1000;
  RecordWithTask? fallbackMatch;

  for (final candidate in pendingTasks) {
    if (candidate.record.id == completedItem.record.id) continue;
    if (candidate.record.title != completedItem.record.title) continue;
    if (candidate.task.recurrenceRule?.trim().toLowerCase() != expectedRule) {
      continue;
    }
    final candidateDue = candidate.task.dueDate;
    if (candidateDue == null) continue;
    if (candidateDue.toUtc().millisecondsSinceEpoch ~/ 1000 !=
        expectedEpochSeconds) {
      continue;
    }

    if (candidate.task.assetRecordId == expectedAssetId) {
      return candidate;
    }
    if (expectedAssetId != null && candidate.task.assetRecordId == null) {
      fallbackMatch ??= candidate;
    }
  }
  return fallbackMatch;
}
