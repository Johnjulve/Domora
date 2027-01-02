import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/services/app_preferences.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/sanctuary_confirm_dialog.dart';
import '../../bills/presentation/bill_detail_sheet.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/asset_picker_sheet.dart';
import '../domain/task_item.dart';
import '../domain/task_reminder_helper.dart';
import 'pms_task_completion_helper.dart';

const List<String> _monthsShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

const List<String> _monthsFull = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String _formatShortDate(DateTime dt) => '${_monthsShort[dt.month - 1]} ${dt.day}, ${dt.year}';
String _formatShortMonthDay(DateTime dt) => '${_monthsShort[dt.month - 1]} ${dt.day}';
String _formatFullDate(DateTime dt) => '${_monthsFull[dt.month - 1]} ${dt.day}, ${dt.year}';

String _formatThousands(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return value < 0 ? '-${buffer.toString()}' : buffer.toString();
}

Color _semanticDangerColor(BuildContext context) =>
    context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;

Color _semanticWarningColor(BuildContext context) =>
    context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText;

final RegExp _pmsKmPattern = RegExp(
  r'\(\s*(?:at\s+)?([\d,]+)\s*km\s*\)',
  caseSensitive: false,
);

class _TaskDisplayInfo {
  final String primaryTitle;
  final String? secondaryLine;
  final String? tertiaryLine;
  final String? detailSubtitle;

  const _TaskDisplayInfo({
    required this.primaryTitle,
    this.secondaryLine,
    this.tertiaryLine,
    this.detailSubtitle,
  });
}

_TaskDisplayInfo _resolveTaskDisplay(
  RecordWithTask item, {
  int? assetNextPmsOdometerTarget,
}) {
  final record = item.record;
  final task = item.task;
  final assetLabel = item.linkedAssetTitle?.trim();
  final hasAssetLabel = assetLabel != null && assetLabel.isNotEmpty;

  if (task.isPmsTask && record.title.startsWith('Next PMS')) {
    final kmMatch = _pmsKmPattern.firstMatch(record.title);
    final parsedKm = kmMatch != null
        ? int.tryParse(kmMatch.group(1)!.replaceAll(',', ''))
        : null;
    final effectiveKm = assetNextPmsOdometerTarget ?? parsedKm;
    final hasCompositeTitle = kmMatch != null ||
        record.title.contains('—') ||
        record.title.contains('–') ||
        record.title.contains(' - ');

    if (hasCompositeTitle || effectiveKm != null) {
      final kmFormatted = effectiveKm != null ? _formatThousands(effectiveKm) : null;
      final subtitleParts = <String>[
        if (hasAssetLabel) assetLabel,
        if (kmFormatted != null) 'at $kmFormatted km',
      ];
      return _TaskDisplayInfo(
        primaryTitle: 'Next PMS',
        secondaryLine: hasAssetLabel ? assetLabel : null,
        tertiaryLine: kmFormatted != null ? 'At $kmFormatted km' : null,
        detailSubtitle: subtitleParts.isEmpty ? null : subtitleParts.join(' · '),
      );
    }
  }

  final recurrenceLabel =
      (task.recurrenceRule != null && task.recurrenceRule != 'none')
          ? _formatRecurrenceLabel(task.recurrenceRule!)
          : null;
  final subtitleParts = <String>[
    if (hasAssetLabel) assetLabel,
    ?recurrenceLabel,
  ];
  return _TaskDisplayInfo(
    primaryTitle: record.title,
    secondaryLine: hasAssetLabel ? assetLabel : null,
    tertiaryLine: recurrenceLabel,
    detailSubtitle: subtitleParts.isEmpty ? null : subtitleParts.join(' · '),
  );
}

Future<bool> _toggleTaskCompletion({
  required BuildContext context,
  required WidgetRef ref,
  required RecordWithTask item,
}) async {
  final messenger = ScaffoldMessenger.of(context);

  if (!item.task.isCompleted &&
      item.task.isBillDueTask &&
      item.task.linkedBillRecordId != null) {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        title: Text(
          'Complete Bill Reminder?',
          style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
        ),
        content: Text(
          'Open the linked bill to enter the exact amount and log payment (which automatically completes this task), or mark only the task done.',
          style: AppTypography.bodyPrimary.copyWith(color: ctx.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: ctx.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('done_only'),
            child: Text('Mark Task Done Only', style: TextStyle(color: ctx.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.primary,
              foregroundColor: Theme.of(ctx).colorScheme.onPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop('open_bill'),
            child: const Text('Open Bill to Pay'),
          ),
        ],
      ),
    );

    if (action == 'open_bill') {
      final billItem = await ref
          .read(billRepositoryProvider)
          .getBillById(item.task.linkedBillRecordId!);
      if (!context.mounted) return false;
      if (billItem == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Linked bill could not be found.')),
        );
        return false;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => BillDetailSheet(item: billItem),
      );
      return false;
    }
    if (action != 'done_only') return false;
  }

  try {
    if (!context.mounted) return false;
    return await completeTaskWithPmsGuard(context: context, ref: ref, item: item);
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('Failed to update task: $e'),
        backgroundColor: AppColors.statusDangerStroke,
      ),
    );
    return false;
  }
}

Future<void> _rescheduleSnoozedTask({
  required BuildContext context,
  required BuildContext sheetContext,
  required WidgetRef ref,
  required RecordWithTask item,
  required int daysToAdd,
  VoidCallback? onSnoozed,
}) async {
  final taskRepo = ref.read(taskRepositoryProvider);
  final notifications = ref.read(notificationServiceProvider);
  final reminderTime = ref.read(appPreferencesProvider).reminderTime;
  final messenger = ScaffoldMessenger.of(context);
  Navigator.of(sheetContext).pop();
  try {
    final now = DateTime.now();
    final newDueDate = DateTime(now.year, now.month, now.day + daysToAdd);
    await taskRepo.rescheduleTask(
      recordId: item.record.id,
      newDueDate: newDueDate,
    );
    await syncTaskDueReminder(
      notifications: notifications,
      taskRecordId: item.record.id,
      title: item.record.title,
      dueDate: newDueDate,
      reminderTime: reminderTime,
      isActivePending: true,
    );
    onSnoozed?.call();
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('Failed to reschedule task: $e'),
        backgroundColor: AppColors.statusDangerStroke,
      ),
    );
  }
}

void _showSnoozeTaskModal({
  required BuildContext context,
  required WidgetRef ref,
  required RecordWithTask item,
  VoidCallback? onSnoozed,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(ctx).bottomSheetTheme.backgroundColor ?? ctx.surfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
        border: Border(
          top: BorderSide(color: ctx.borderSubtle),
          left: BorderSide(color: ctx.borderSubtle),
          right: BorderSide(color: ctx.borderSubtle),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.snooze, color: ctx.brandAccent),
                    const SizedBox(width: 8),
                    Text(
                      'Snooze Task',
                      style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close, color: ctx.textPrimary),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.record.title,
              style: AppTypography.bodySecondary.copyWith(
                fontWeight: FontWeight.w600,
                color: ctx.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            ListTile(
              leading: Icon(Icons.today, color: ctx.brandAccent),
              title: Text('Tomorrow (+1 Day)', style: TextStyle(color: ctx.textPrimary)),
              onTap: () => _rescheduleSnoozedTask(
                context: context,
                sheetContext: ctx,
                ref: ref,
                item: item,
                daysToAdd: 1,
                onSnoozed: onSnoozed,
              ),
            ),
            ListTile(
              leading: Icon(Icons.date_range, color: ctx.brandAccent),
              title: Text('In 3 Days (+3 Days)', style: TextStyle(color: ctx.textPrimary)),
              onTap: () => _rescheduleSnoozedTask(
                context: context,
                sheetContext: ctx,
                ref: ref,
                item: item,
                daysToAdd: 3,
                onSnoozed: onSnoozed,
              ),
            ),
            ListTile(
              leading: Icon(Icons.next_week, color: ctx.brandAccent),
              title: Text('Next Week (+7 Days)', style: TextStyle(color: ctx.textPrimary)),
              onTap: () => _rescheduleSnoozedTask(
                context: context,
                sheetContext: ctx,
                ref: ref,
                item: item,
                daysToAdd: 7,
                onSnoozed: onSnoozed,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _buildPriorityPill(BuildContext context, String priority) {
  final parsed = TaskPriority.fromString(priority);
  Color bg;
  Color fg;

  switch (parsed) {
    case TaskPriority.urgent:
      bg = context.isDarkMode
          ? AppColors.statusDangerStroke.withValues(alpha: 0.18)
          : AppColors.statusDangerFill;
      fg = _semanticDangerColor(context);
      break;
    case TaskPriority.high:
      bg = context.isDarkMode
          ? AppColors.statusWarningStroke.withValues(alpha: 0.18)
          : AppColors.statusWarningFill;
      fg = _semanticWarningColor(context);
      break;
    case TaskPriority.low:
      bg = context.surfaceContainerLow;
      fg = context.textSecondary;
      break;
    case TaskPriority.medium:
      bg = context.isDarkMode
          ? AppTheme.darkBrandSecondary.withValues(alpha: 0.16)
          : AppColors.brandAccentSage;
      fg = context.brandAccent;
      break;
  }

  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      parsed.label,
      style: AppTypography.badge.copyWith(
        color: fg,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

String _formatRecurrenceLabel(String rule) {
  switch (rule.toLowerCase()) {
    case 'daily':
      return 'Daily';
    case 'weekly':
      return 'Weekly';
    case 'monthly':
      return 'Monthly';
    case 'quarterly':
      return 'Every 3 mos';
    case 'semi_annual':
      return 'Every 6 mos';
    case 'yearly':
      return 'Annual';
    default:
      return rule;
  }
}

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(activeTasksStreamProvider);
    final allTasks = ref.watch(dashboardTasksStreamProvider).asData?.value;
    final activeAssets = ref.watch(activeAssetsStreamProvider).asData?.value;
    final selectedFilter = ref.watch(selectedTaskFilterProvider);
    final now = DateTime.now();

    final pendingCount = allTasks != null
        ? allTasks.where((t) => t.task.isPending).length
        : (selectedFilter == 'pending'
            ? (tasksAsync.asData?.value.where((t) => t.task.isPending).length ?? 0)
            : 0);

    final assetPmsTargets = <String, int?>{
      if (activeAssets != null)
        for (final a in activeAssets) a.record.id: a.asset?.nextPmsOdometerTarget,
    };

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Crisp Sanctuary Archival Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Tasks & Cadence',
                          style: AppTypography.pageHeader.copyWith(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Saved in your local vault',
                          style: AppTypography.caption.copyWith(
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Tooltip(
                    message: 'Add Task',
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: context.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: context.borderSubtle),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('tasks_add_button'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _openAddTaskModal(context),
                          child: Icon(
                            Icons.add,
                            color: context.brandAccent,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 3-Segment Filter Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildSegmentItem(
                        label: pendingCount > 0 ? 'Pending · $pendingCount' : 'Pending',
                        semanticsLabel: 'Pending tasks filter',
                        isSelected: selectedFilter == 'pending',
                        onTap: () => ref.read(selectedTaskFilterProvider.notifier).setFilter('pending'),
                      ),
                    ),
                    Expanded(
                      child: _buildSegmentItem(
                        label: 'Completed',
                        semanticsLabel: 'Completed tasks filter',
                        isSelected: selectedFilter == 'completed',
                        onTap: () => ref.read(selectedTaskFilterProvider.notifier).setFilter('completed'),
                      ),
                    ),
                    Expanded(
                      child: _buildSegmentItem(
                        label: 'All',
                        semanticsLabel: 'All tasks filter',
                        isSelected: selectedFilter == 'all',
                        onTap: () => ref.read(selectedTaskFilterProvider.notifier).setFilter('all'),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Tasks Content
            Expanded(
              child: tasksAsync.when(
                loading: () => Center(
                  child: CircularProgressIndicator(color: context.brandAccent),
                ),
                error: (err, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, color: AppColors.statusDangerStroke, size: 48),
                        const SizedBox(height: 12),
                        const Text('Failed to load tasks', style: AppTypography.cardTitle),
                        const SizedBox(height: 8),
                        Text(err.toString(), style: AppTypography.bodySecondary, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
                data: (tasks) {
                  if (tasks.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Card(
                          color: context.surfaceCard,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
                            side: BorderSide(color: context.borderSubtle),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(32.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: context.isDarkMode
                                        ? AppTheme.darkBrandSecondary.withValues(alpha: 0.2)
                                        : AppColors.brandAccentSage,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(Icons.check_circle_outline, color: context.brandAccent, size: 36),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  selectedFilter == 'completed'
                                      ? 'No Completed Tasks'
                                      : 'All Caught Up',
                                  style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  selectedFilter == 'completed'
                                      ? 'Completed tasks will show up here once checked off.'
                                      : 'Keep your domestic maintenance, filter replacements, and household bills on schedule.',
                                  style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 24),
                                if (selectedFilter != 'completed')
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                                      foregroundColor: AppColors.brandOnPrimary,
                                    ),
                                    onPressed: () => _openAddTaskModal(context),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add First Task'),
                                  )
                                else
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: context.textPrimary,
                                      side: BorderSide(color: context.borderSubtle),
                                    ),
                                    onPressed: () => ref.read(selectedTaskFilterProvider.notifier).setFilter('pending'),
                                    child: const Text('View Pending Tasks'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    itemCount: tasks.length + 1,
                    separatorBuilder: (_, index) =>
                        SizedBox(height: index == tasks.length - 1 ? 20 : 12),
                    itemBuilder: (ctx, index) {
                      if (index == tasks.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'Recurring seasonal routines stay queued until their active cycle.',
                            style: AppTypography.caption.copyWith(
                              color: context.textTertiary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        );
                      }
                      final item = tasks[index];
                      final assetTarget = item.task.assetRecordId != null
                          ? assetPmsTargets[item.task.assetRecordId!]
                          : null;
                      return _TaskCard(
                        item: item,
                        now: now,
                        assetNextPmsOdometerTarget: assetTarget,
                        onToggleCompletion: () => _toggleTaskCompletion(
                          context: context,
                          ref: ref,
                          item: item,
                        ),
                        onTap: () => _openTaskDetailModal(context, item),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentItem({
    required String label,
    required String semanticsLabel,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: isSelected,
      label: semanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? colorScheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption.copyWith(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected ? colorScheme.onPrimary : context.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  void _openAddTaskModal(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const AddTaskSheet(),
    );
  }

  void _openTaskDetailModal(BuildContext context, RecordWithTask item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TaskDetailSheet(item: item),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final RecordWithTask item;
  final DateTime now;
  final int? assetNextPmsOdometerTarget;
  final VoidCallback onToggleCompletion;
  final VoidCallback onTap;

  const _TaskCard({
    required this.item,
    required this.now,
    this.assetNextPmsOdometerTarget,
    required this.onToggleCompletion,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final isCompleted = task.isCompleted;
    final isOverdue = task.isOverdue(now);
    final display = _resolveTaskDisplay(
      item,
      assetNextPmsOdometerTarget: assetNextPmsOdometerTarget,
    );

    String? dueLabel;
    Color dueColor = context.textSecondary;
    if (task.dueDate != null) {
      final dueLocal = task.dueDate!.toLocal();
      final dueDay = DateTime(dueLocal.year, dueLocal.month, dueLocal.day);
      final todayDay = DateTime(now.year, now.month, now.day);
      final diffDays = dueDay.difference(todayDay).inDays;

      dueLabel = diffDays == 0 ? 'Today' : _formatShortMonthDay(dueLocal);
      if (isCompleted) {
        dueColor = context.textTertiary;
      } else if (diffDays < 0) {
        dueColor = _semanticDangerColor(context);
      } else if (diffDays <= 7) {
        dueColor = _semanticWarningColor(context);
      } else {
        dueColor = context.textSecondary;
      }
    }

    return Card(
      color: context.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(color: context.borderSubtle),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 36,
                height: 36,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  tooltip: isCompleted ? 'Mark as pending' : 'Mark as completed',
                  icon: Icon(
                    isCompleted ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: isCompleted
                        ? context.brandAccent
                        : isOverdue
                            ? AppColors.statusDangerStroke
                            : context.textTertiary,
                    size: 24,
                  ),
                  onPressed: onToggleCompletion,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        display.primaryTitle,
                        style: AppTypography.cardTitle.copyWith(
                          fontSize: 16,
                          decoration: isCompleted ? TextDecoration.lineThrough : null,
                          color: isCompleted ? context.textTertiary : context.textPrimary,
                        ),
                      ),
                      if (display.secondaryLine != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          display.secondaryLine!,
                          style: AppTypography.bodySecondary.copyWith(
                            fontSize: 13,
                            color: context.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (display.tertiaryLine != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          display.tertiaryLine!,
                          style: AppTypography.caption.copyWith(
                            color: context.textTertiary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dueLabel != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        dueLabel,
                        style: AppTypography.caption.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: dueColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _buildPriorityPill(context, task.priority),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AddTaskSheet extends ConsumerStatefulWidget {
  const AddTaskSheet({super.key});

  @override
  ConsumerState<AddTaskSheet> createState() => _AddTaskSheetState();
}

class _AddTaskSheetState extends ConsumerState<AddTaskSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  String _priority = 'medium';
  String _recurrenceRule = 'none';
  DateTime? _selectedDueDate;
  String? _selectedAssetRecordId;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDueDate ?? now,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 5)),
    );
    if (mounted && picked != null) {
      setState(() => _selectedDueDate = picked);
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    try {
      final repo = ref.read(taskRepositoryProvider);
      final notifications = ref.read(notificationServiceProvider);
      final reminderTime = ref.read(appPreferencesProvider).reminderTime;
      final recordId = const Uuid().v4();
      final title = _titleController.text.trim();
      final dueDate = _selectedDueDate;
      final now = DateTime.now().toUtc();

      await repo.createTaskRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: title,
          description: _descriptionController.text.trim().isEmpty ? null : _descriptionController.text.trim(),
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: recordId,
          dueDate: dueDate,
          priority: _priority,
          status: 'pending',
          recurrenceRule: _recurrenceRule == 'none' ? null : _recurrenceRule,
          assetRecordId: _selectedAssetRecordId,
        ),
      );

      await syncTaskDueReminder(
        notifications: notifications,
        taskRecordId: recordId,
        title: title,
        dueDate: dueDate,
        reminderTime: reminderTime,
        isActivePending: true,
      );

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save task: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
        border: Border(
          top: BorderSide(color: context.borderSubtle),
          left: BorderSide(color: context.borderSubtle),
          right: BorderSide(color: context.borderSubtle),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 24,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Form(
          key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('New Task / Responsibility', style: AppTypography.sectionTitle.copyWith(color: context.textPrimary)),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textPrimary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _titleController,
                style: TextStyle(color: context.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Task Title *',
                  hintText: 'e.g. Replace AC Air Filter',
                  filled: true,
                  fillColor: context.surfaceContainerLow,
                ),
                autofocus: true,
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Task title is required';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _descriptionController,
                style: TextStyle(color: context.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Notes / Specifications',
                  hintText: 'e.g. Use 20x25x1 MERV 11 filter',
                  filled: true,
                  fillColor: context.surfaceContainerLow,
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      dropdownColor: context.surfaceCard,
                      style: TextStyle(color: context.textPrimary),
                      initialValue: _priority,
                      decoration: InputDecoration(
                        labelText: 'Priority',
                        filled: true,
                        fillColor: context.surfaceContainerLow,
                      ),
                      items: [
                        DropdownMenuItem(value: 'low', child: Text('Low', style: TextStyle(color: context.textPrimary))),
                        DropdownMenuItem(value: 'medium', child: Text('Medium', style: TextStyle(color: context.textPrimary))),
                        DropdownMenuItem(value: 'high', child: Text('High', style: TextStyle(color: context.textPrimary))),
                        DropdownMenuItem(value: 'urgent', child: Text('Urgent', style: TextStyle(color: context.textPrimary))),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _priority = val);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: _pickDueDate,
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'Due Date',
                          suffixIcon: Icon(Icons.calendar_today, size: 18, color: context.textSecondary),
                          filled: true,
                          fillColor: context.surfaceContainerLow,
                        ),
                        child: Text(
                          _selectedDueDate != null
                              ? _formatShortDate(_selectedDueDate!)
                              : 'Select date',
                          style: _selectedDueDate != null
                              ? AppTypography.bodyPrimary.copyWith(color: context.textPrimary)
                              : AppTypography.bodySecondary.copyWith(color: context.textSecondary),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Cadence / Recurrence selector
              DropdownButtonFormField<String>(
                dropdownColor: context.surfaceCard,
                style: TextStyle(color: context.textPrimary),
                initialValue: _recurrenceRule,
                decoration: InputDecoration(
                  labelText: 'Cadence / Routine',
                  prefixIcon: Icon(Icons.autorenew, size: 20, color: context.brandAccent),
                  filled: true,
                  fillColor: context.surfaceContainerLow,
                ),
                items: [
                  DropdownMenuItem(value: 'none', child: Text('None (One-time Task)', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'daily', child: Text('Daily Cadence', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'weekly', child: Text('Weekly Cadence', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'monthly', child: Text('Monthly Cadence', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'quarterly', child: Text('Every 3 Months (Quarterly)', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'semi_annual', child: Text('Every 6 Months (Biannual)', style: TextStyle(color: context.textPrimary))),
                  DropdownMenuItem(value: 'yearly', child: Text('Every 1 Year (Annual)', style: TextStyle(color: context.textPrimary))),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _recurrenceRule = val);
                },
              ),
              const SizedBox(height: 14),

              // Reusable AssetPickerTile eliminating popup dropdown misalignment
              AssetPickerTile(
                selectedAssetRecordId: _selectedAssetRecordId,
                onAssetChanged: (assetId) => setState(() => _selectedAssetRecordId = assetId),
                noneLabel: 'None (General Domestic Task)',
              ),

              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  foregroundColor: AppColors.brandOnPrimary,
                ),
                onPressed: _isSubmitting ? null : _submit,
                child: _isSubmitting
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brandOnPrimary),
                      )
                    : const Text('Save Task'),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class TaskDetailSheet extends ConsumerWidget {
  final RecordWithTask item;

  const TaskDetailSheet({super.key, required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = item.record;
    final task = item.task;
    final isCompleted = task.isCompleted;
    final now = DateTime.now();

    final activeAssets = ref.watch(activeAssetsStreamProvider).asData?.value;
    int? assetTarget;
    if (task.assetRecordId != null && activeAssets != null) {
      for (final a in activeAssets) {
        if (a.record.id == task.assetRecordId) {
          assetTarget = a.asset?.nextPmsOdometerTarget;
          break;
        }
      }
    }

    final display = _resolveTaskDisplay(
      item,
      assetNextPmsOdometerTarget: assetTarget,
    );

    final dueDateText =
        task.dueDate != null ? _formatFullDate(task.dueDate!.toLocal()) : 'No due date';

    String? relativeLabel;
    Color relativeColor = context.textSecondary;
    if (task.dueDate != null) {
      final dueLocal = task.dueDate!.toLocal();
      final dueDay = DateTime(dueLocal.year, dueLocal.month, dueLocal.day);
      final todayDay = DateTime(now.year, now.month, now.day);
      final diffDays = dueDay.difference(todayDay).inDays;

      if (isCompleted) {
        relativeLabel = task.completedAt != null
            ? 'Completed ${_formatShortMonthDay(task.completedAt!.toLocal())}'
            : 'Completed';
        relativeColor = context.brandAccent;
      } else if (diffDays < 0) {
        final overdue = -diffDays;
        relativeLabel = '$overdue ${overdue == 1 ? 'day' : 'days'} overdue';
        relativeColor = _semanticDangerColor(context);
      } else if (diffDays == 0) {
        relativeLabel = 'Due today';
        relativeColor = _semanticWarningColor(context);
      } else if (diffDays == 1) {
        relativeLabel = 'Tomorrow';
        relativeColor = _semanticWarningColor(context);
      } else {
        relativeLabel = 'In $diffDays days';
        relativeColor = diffDays <= 7
            ? _semanticWarningColor(context)
            : context.textSecondary;
      }
    } else if (isCompleted && task.completedAt != null) {
      relativeLabel = 'Completed ${_formatShortMonthDay(task.completedAt!.toLocal())}';
      relativeColor = context.brandAccent;
    }

    final hasNotes = record.description != null && record.description!.trim().isNotEmpty;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
        border: Border(
          top: BorderSide(color: context.borderSubtle),
          left: BorderSide(color: context.borderSubtle),
          right: BorderSide(color: context.borderSubtle),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: context.borderSubtle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),

              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          display.primaryTitle,
                          style: AppTypography.pageHeader.copyWith(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                        ),
                        if (display.detailSubtitle != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            display.detailSubtitle!,
                            style: AppTypography.bodySecondary.copyWith(
                              color: context.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textPrimary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Due Date & Status Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.borderSubtle),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Due date',
                            style: AppTypography.caption.copyWith(
                              color: context.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            dueDateText,
                            style: AppTypography.cardTitle.copyWith(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: context.textPrimary,
                            ),
                          ),
                          if (relativeLabel != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              relativeLabel,
                              style: AppTypography.caption.copyWith(
                                fontWeight: FontWeight.w600,
                                color: relativeColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: isCompleted
                                ? (context.isDarkMode
                                    ? AppTheme.darkBrandSecondary.withValues(alpha: 0.16)
                                    : AppColors.brandAccentSage)
                                : context.surfaceCard,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: isCompleted
                                  ? Colors.transparent
                                  : context.borderSubtle,
                            ),
                          ),
                          child: Text(
                            isCompleted ? 'Completed' : 'Pending',
                            style: AppTypography.badge.copyWith(
                              color: isCompleted
                                  ? context.brandAccent
                                  : context.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _buildPriorityPill(context, task.priority),
                      ],
                    ),
                  ],
                ),
              ),

              // Notes Section
              if (hasNotes) ...[
                const SizedBox(height: 20),
                Text(
                  'Notes',
                  style: AppTypography.caption.copyWith(
                    color: context.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  record.description!.trim(),
                  style: AppTypography.bodyPrimary.copyWith(
                    color: context.textPrimary,
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // Primary Action Button
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () async {
                    final changed = await _toggleTaskCompletion(
                      context: context,
                      ref: ref,
                      item: item,
                    );
                    if (changed && context.mounted) {
                      Navigator.of(context).pop();
                    }
                  },
                  child: Text(isCompleted ? 'Mark as pending' : 'Mark as completed'),
                ),
              ),

              // Subtle Snooze Action when pending with due date
              if (!isCompleted && task.dueDate != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 44,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: context.textSecondary,
                      side: BorderSide(color: context.borderSubtle),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onPressed: () => _showSnoozeTaskModal(
                      context: context,
                      ref: ref,
                      item: item,
                      onSnoozed: () {
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    icon: const Icon(Icons.snooze_outlined, size: 18),
                    label: const Text('Snooze'),
                  ),
                ),
              ],

              const SizedBox(height: 10),

              // Centered Move to Trash danger text button
              Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: _semanticDangerColor(context),
                    textStyle: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () => _confirmDeleteTask(
                    context,
                    record.id,
                    record.title,
                    linkedAssetRecordId: task.assetRecordId,
                  ),
                  child: const Text('Move to Trash'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmDeleteTask(
    BuildContext context,
    String recordId,
    String taskTitle, {
    String? linkedAssetRecordId,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => SanctuaryConfirmDialog(
        title: 'Move to Trash?',
        highlightedSubject: taskTitle,
        message: ' will be moved to Trash.',
        cancelLabel: 'Cancel',
        confirmLabel: 'Move to Trash',
        onCancel: () => Navigator.of(ctx).pop(),
        onConfirm: () async {
          final container = ProviderScope.containerOf(context, listen: false);
          final notifications = container.read(notificationServiceProvider);
          final messenger = ScaffoldMessenger.of(context);
          Navigator.of(ctx).pop(); // Close dialog
          try {
            await container.read(taskRepositoryProvider).softDeleteTask(recordId);
            await cancelTaskDueReminders(
              notifications: notifications,
              taskRecordIds: [recordId],
            );
            container.invalidate(activeTasksStreamProvider);
            container.invalidate(dashboardTasksStreamProvider);
            container.invalidate(activeRecordsStreamProvider);
            container.invalidate(dashboardRecordsStreamProvider);
            container.invalidate(activeAssetsStreamProvider);
            container.invalidate(activeExpensesStreamProvider);
            container.invalidate(dashboardExpensesStreamProvider);
            if (linkedAssetRecordId != null) {
              container.invalidate(assetExpensesStreamProvider(linkedAssetRecordId));
            }
            if (context.mounted) Navigator.of(context).pop(); // Close detail sheet
            messenger.showSnackBar(
              SnackBar(content: Text('Moved "$taskTitle" to trash')),
            );
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text('Failed to delete task: $e'),
                backgroundColor: AppColors.statusDangerStroke,
              ),
            );
          }
        },
      ),
    );
  }
}
