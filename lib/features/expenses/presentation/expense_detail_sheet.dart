import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../bills/domain/bill_item.dart';
import '../../bills/presentation/bill_detail_sheet.dart';
import '../../tasks/domain/task_item.dart';
import '../../tasks/domain/task_reminder_helper.dart';
import '../domain/expense_item.dart';
import 'add_expense_sheet.dart';

class ExpenseDetailSheet extends ConsumerStatefulWidget {
  final RecordWithExpense item;

  const ExpenseDetailSheet({super.key, required this.item});

  @override
  ConsumerState<ExpenseDetailSheet> createState() => _ExpenseDetailSheetState();
}

class _ExpenseDetailSheetState extends ConsumerState<ExpenseDetailSheet> {
  bool _isDeleting = false;
  bool _isDialogOpen = false;

  Future<List<RecordWithTask>> _findCandidatePmsTasks(RecordWithExpense currentItem) async {
    final record = currentItem.record;
    final expense = currentItem.expense;
    final taskRepo = ref.read(taskRepositoryProvider);
    final byId = <String, RecordWithTask>{};

    if (expense.linkedTaskRecordId != null) {
      final pendingTasks = await taskRepo.getTasksByWorkspace(
        record.workspaceId,
        statusFilter: 'pending',
      );
      for (final t in pendingTasks) {
        if (t.record.id == expense.linkedTaskRecordId && t.task.isPmsTask) {
          byId[t.record.id] = t;
        }
      }
      return byId.values.toList();
    }

    if (expense.linkedAssetRecordId != null &&
        expense.expenseCategory == ExpenseCategory.maintenance.value) {
      final assetPendingTasks = await taskRepo.getTasksByWorkspace(
        record.workspaceId,
        statusFilter: 'pending',
        assetRecordId: expense.linkedAssetRecordId,
      );
      final assetExpenses = await ref.read(expenseRepositoryProvider).getExpensesByWorkspace(
            record.workspaceId,
            linkedAssetRecordId: expense.linkedAssetRecordId,
          );
      final claimedTaskIds = {
        for (final e in assetExpenses)
          if (e.record.id != record.id && e.expense.linkedTaskRecordId != null)
            e.expense.linkedTaskRecordId!,
      };
      for (final t in assetPendingTasks) {
        if (t.task.isPmsTask && !claimedTaskIds.contains(t.record.id)) {
          byId[t.record.id] = t;
        }
      }
    }

    return byId.values.toList();
  }

  void _invalidateAfterDelete(
    ProviderContainer container,
    String? linkedAssetRecordId,
    String? linkedBillRecordId,
  ) {
    container.invalidate(activeTasksStreamProvider);
    container.invalidate(dashboardTasksStreamProvider);
    container.invalidate(activeRecordsStreamProvider);
    container.invalidate(dashboardRecordsStreamProvider);
    container.invalidate(activeAssetsStreamProvider);
    container.invalidate(activeExpensesStreamProvider);
    container.invalidate(dashboardExpensesStreamProvider);
    container.invalidate(workspaceTotalExpensesProvider);
    container.invalidate(workspaceTotalExpensesByCurrencyProvider);
    if (linkedAssetRecordId != null) {
      container.invalidate(assetExpensesStreamProvider(linkedAssetRecordId));
      container.invalidate(assetTotalExpensesProvider(linkedAssetRecordId));
      container.invalidate(assetTotalExpensesByCurrencyProvider(linkedAssetRecordId));
    }
    if (linkedBillRecordId != null) {
      container.invalidate(activeBillsStreamProvider);
      container.invalidate(dashboardBillsStreamProvider);
      container.invalidate(upcomingBillsStreamProvider);
      container.invalidate(workspaceTotalUnpaidBillsProvider);
      container.invalidate(workspaceTotalUnpaidBillsByCurrencyProvider);
      container.invalidate(billPaymentHistoryStreamProvider(linkedBillRecordId));
    }
  }

  Future<void> _handleEditExpense(RecordWithExpense currentItem) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddExpenseSheet(existingItem: currentItem),
    );
  }

  Future<void> _openLinkedBill(RecordWithBill linkedBill) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BillDetailSheet(item: linkedBill),
    );
  }

  Future<void> _handleDeleteTap(RecordWithExpense currentItem) async {
    if (_isDeleting || _isDialogOpen) return;
    setState(() => _isDialogOpen = true);

    List<RecordWithTask> candidatePmsTasks;
    try {
      candidatePmsTasks = await _findCandidatePmsTasks(currentItem);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isDialogOpen = false);
      _showDangerSnackBar('Failed to check linked PMS tasks: $e');
      return;
    }

    if (!mounted) return;
    final decision = await showDialog<({bool removePms})>(
      context: context,
      builder: (_) => _ConfirmDeleteExpenseDialog(
        expenseTitle: currentItem.record.title,
        candidatePmsTasks: candidatePmsTasks,
        isBillLinked: currentItem.expense.linkedBillRecordId != null,
      ),
    );

    if (decision == null || !mounted) {
      if (mounted) setState(() => _isDialogOpen = false);
      return;
    }

    final candidateIds = candidatePmsTasks.map((t) => t.record.id).toList();
    await _executeDelete(
      currentItem: currentItem,
      candidateTaskIds: candidateIds,
      removePms: decision.removePms && candidateIds.isNotEmpty,
    );
  }

  Future<void> _executeDelete({
    required RecordWithExpense currentItem,
    required List<String> candidateTaskIds,
    required bool removePms,
  }) async {
    setState(() => _isDeleting = true);
    final container = ProviderScope.containerOf(context, listen: false);
    final notifications = container.read(notificationServiceProvider);
    final colorScheme = Theme.of(context).colorScheme;

    try {
      await container.read(expenseRepositoryProvider).softDeleteExpense(
            currentItem.record.id,
            linkedTaskRecordIdsToDelete: removePms ? candidateTaskIds : const [],
            clearAssetNextPmsTarget: removePms,
          );
      if (removePms && candidateTaskIds.isNotEmpty) {
        await cancelTaskDueReminders(
          notifications: notifications,
          taskRecordIds: candidateTaskIds,
        );
      }
      _invalidateAfterDelete(
        container,
        currentItem.expense.linkedAssetRecordId,
        currentItem.expense.linkedBillRecordId,
      );

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            removePms
                ? 'Moved "${currentItem.record.title}" and scheduled Next PMS to trash'
                : 'Moved "${currentItem.record.title}" to trash',
            style: TextStyle(color: colorScheme.onPrimary),
          ),
          backgroundColor: colorScheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDeleting = false;
        _isDialogOpen = false;
      });
      _showDangerSnackBar('Failed to delete expense: $e');
    }
  }

  void _showDangerSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(color: Colors.white)),
        backgroundColor: AppColors.statusDangerStroke,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final liveExpenses = ref.watch(dashboardExpensesStreamProvider).asData?.value;
    final currentItem = liveExpenses
            ?.where((e) => e.record.id == widget.item.record.id)
            .firstOrNull ??
        widget.item;
    final record = currentItem.record;
    final expense = currentItem.expense;
    final category = ExpenseCategory.fromString(expense.expenseCategory);
    final sheetBg = Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard;
    final dangerForeground =
        context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;

    final linkedBillId = expense.linkedBillRecordId;
    RecordWithBill? linkedBill;
    if (linkedBillId != null) {
      final allBills = ref.watch(dashboardBillsStreamProvider).asData?.value;
      linkedBill = allBills?.where((b) => b.record.id == linkedBillId).firstOrNull;
    }

    final displayDate = expense.linkedBillRecordId != null
        ? expense.transactionDate.toUtc()
        : expense.transactionDate.toLocal();

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 24,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      record.title,
                      style: AppTypography.pageHeader.copyWith(
                        fontSize: 22,
                        color: context.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('expense_detail_edit_button'),
                    tooltip: 'Edit expense',
                    icon: Icon(Icons.mode_edit_outlined, color: context.textSecondary),
                    onPressed: _isDeleting ? null : () => _handleEditExpense(currentItem),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textSecondary),
                    onPressed: _isDeleting ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      _buildDetailRow(context, 'Amount', expense.formattedAmount),
                      const Divider(),
                      _buildDetailRow(context, 'Category', category.label),
                      const Divider(),
                      _buildDetailRow(
                        context,
                        'Transaction Date',
                        '${displayDate.year}-${displayDate.month.toString().padLeft(2, '0')}-${displayDate.day.toString().padLeft(2, '0')}',
                      ),
                      if (expense.paymentMethod != null) ...[
                        const Divider(),
                        _buildDetailRow(
                          context,
                          'Payment Method',
                          expense.paymentMethod!.toUpperCase(),
                        ),
                      ],
                      if (expense.odometerReading != null) ...[
                        const Divider(),
                        _buildDetailRow(context, 'Odometer', '${expense.odometerReading} km'),
                      ],
                      if (linkedBill != null) ...[
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8.0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Linked Bill',
                                style: AppTypography.bodySecondary
                                    .copyWith(color: context.textSecondary),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: InkWell(
                                  key: const Key('expense_linked_bill_link'),
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () => _openLinkedBill(linkedBill!),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            linkedBill.record.title,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: context.brandAccent,
                                              decoration: TextDecoration.underline,
                                              decorationColor: context.brandAccent,
                                            ),
                                            textAlign: TextAlign.end,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                          color: context.brandAccent,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (currentItem.linkedBillTitle != null) ...[
                        const Divider(),
                        _buildDetailRow(context, 'Linked Bill', currentItem.linkedBillTitle!),
                      ],
                      if (currentItem.linkedAssetTitle != null) ...[
                        const Divider(),
                        _buildDetailRow(context, 'Linked Asset', currentItem.linkedAssetTitle!),
                      ],
                      if (currentItem.linkedTaskTitle != null) ...[
                        const Divider(),
                        _buildDetailRow(context, 'Linked Task', currentItem.linkedTaskTitle!),
                      ],
                      if (record.description != null && record.description!.isNotEmpty) ...[
                        const Divider(),
                        _buildDetailRow(context, 'Notes', record.description!),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                key: const Key('expense_delete_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: dangerForeground,
                  side: const BorderSide(color: AppColors.statusDangerStroke),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: (_isDeleting || _isDialogOpen)
                    ? null
                    : () => _handleDeleteTap(currentItem),
                icon: _isDeleting
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: dangerForeground,
                        ),
                      )
                    : const Icon(Icons.delete_outline),
                label: const Text('Move to Trash'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AppTypography.bodyPrimary.copyWith(
                fontWeight: FontWeight.w600,
                color: context.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfirmDeleteExpenseDialog extends StatefulWidget {
  final String expenseTitle;
  final List<RecordWithTask> candidatePmsTasks;
  final bool isBillLinked;

  const _ConfirmDeleteExpenseDialog({
    required this.expenseTitle,
    required this.candidatePmsTasks,
    this.isBillLinked = false,
  });

  @override
  State<_ConfirmDeleteExpenseDialog> createState() => _ConfirmDeleteExpenseDialogState();
}

class _ConfirmDeleteExpenseDialogState extends State<_ConfirmDeleteExpenseDialog> {
  bool _removeLinkedPms = true;

  @override
  Widget build(BuildContext context) {
    final hasPms = widget.candidatePmsTasks.isNotEmpty;
    final pmsTitles = widget.candidatePmsTasks.map((t) => t.record.title).join(', ');

    return AlertDialog(
      backgroundColor: context.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.sheetRadius),
        side: BorderSide(color: context.borderSubtle),
      ),
      title: Text(
        'Move to Trash?',
        style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Are you sure you want to remove "${widget.expenseTitle}"?',
              style: AppTypography.bodyPrimary.copyWith(color: context.textPrimary),
            ),
            if (widget.isBillLinked) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('delete_bill_linked_expense_notice'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: context.borderSubtle),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.receipt_long_outlined,
                      size: 18,
                      color: context.textSecondary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This expense is linked to a bill payment. Removing it will update the bill\'s payment history and status.',
                        style: AppTypography.caption.copyWith(color: context.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (hasPms) ...[
              const SizedBox(height: 14),
              Material(
                color: context.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: context.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: CheckboxListTile(
                  key: const Key('delete_linked_pms_checkbox'),
                  value: _removeLinkedPms,
                  onChanged: (val) => setState(() => _removeLinkedPms = val ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  activeColor: Theme.of(context).colorScheme.primary,
                  checkColor: Theme.of(context).colorScheme.onPrimary,
                  title: Text(
                    'Also remove scheduled Next PMS task',
                    style: AppTypography.bodySecondary.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.textPrimary,
                    ),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '$pmsTitles\nClears the pending PMS reminder and vehicle Next Target PMS',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.statusDangerStroke,
            foregroundColor: Colors.white,
            minimumSize: const Size(120, 44),
          ),
          onPressed: () => Navigator.of(context).pop((removePms: hasPms && _removeLinkedPms)),
          child: const Text('Move to Trash'),
        ),
      ],
    );
  }
}
