import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/presentation/add_expense_sheet.dart';
import '../domain/task_item.dart';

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

  if (item.task.isCompleted) {
    await taskRepo.updateTaskStatus(
      recordId: item.record.id,
      status: 'pending',
      completedAt: null,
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

  await taskRepo.updateTaskStatus(
    recordId: item.record.id,
    status: 'completed',
    completedAt: DateTime.now().toUtc(),
  );
  try {
    await notificationService.cancel(
      NotificationService.taskReminderNotificationId(item.record.id),
    );
  } catch (_) {}
  return true;
}
