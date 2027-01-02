import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/sanctuary_confirm_dialog.dart';
import '../../bills/domain/bill_item.dart';
import '../../bills/presentation/bill_detail_sheet.dart';
import '../../categories/domain/category.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/record_section_card.dart';
import '../../tasks/domain/task_item.dart';
import '../../tasks/domain/task_reminder_helper.dart';
import '../domain/expense_item.dart';
import 'add_expense_sheet.dart';

String _formatIsoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _formatDisplayDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.day}, ${date.year}';
}

String _formatPaymentMethodLabel(String raw) {
  final words = raw
      .replaceAll('_', ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '';
  return words
      .map((w) => '${w[0].toUpperCase()}${w.length > 1 ? w.substring(1).toLowerCase() : ''}')
      .join(' ');
}

class ExpenseDetailSheet extends ConsumerStatefulWidget {
  final RecordWithExpense item;

  const ExpenseDetailSheet({super.key, required this.item});

  @override
  ConsumerState<ExpenseDetailSheet> createState() => _ExpenseDetailSheetState();
}

class _ExpenseDetailSheetState extends ConsumerState<ExpenseDetailSheet> {
  late RecordWithExpense _selectedItem;
  bool _isDeleting = false;
  bool _isLoggingRepeat = false;
  bool _isDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _selectedItem = widget.item;
  }

  @override
  void didUpdateWidget(covariant ExpenseDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.record.id != widget.item.record.id) {
      _selectedItem = widget.item;
    }
  }

  bool get _isBusy => _isDeleting || _isLoggingRepeat || _isDialogOpen;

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

  void _invalidateAfterRepeatLog(
    ProviderContainer container,
    String? linkedAssetRecordId,
  ) {
    container.invalidate(activeRecordsStreamProvider);
    container.invalidate(dashboardRecordsStreamProvider);
    container.invalidate(activeExpensesStreamProvider);
    container.invalidate(dashboardExpensesStreamProvider);
    container.invalidate(workspaceTotalExpensesProvider);
    container.invalidate(workspaceTotalExpensesByCurrencyProvider);
    if (linkedAssetRecordId != null) {
      container.invalidate(activeAssetsStreamProvider);
      container.invalidate(assetExpensesStreamProvider(linkedAssetRecordId));
      container.invalidate(assetTotalExpensesProvider(linkedAssetRecordId));
      container.invalidate(assetTotalExpensesByCurrencyProvider(linkedAssetRecordId));
    }
  }

  Future<void> _handleLogAgain(
    RecordWithExpense currentItem, {
    required Set<String> activeAssetIds,
    required bool hasLoadedAssets,
  }) async {
    if (_isBusy) return;
    setState(() => _isDialogOpen = true);

    final selection = await showDialog<
        ({int amountMinor, DateTime transactionDate, String? notes})>(
      context: context,
      builder: (_) => _QuickLogRepeatExpenseDialog(item: currentItem),
    );
    if (selection == null || !mounted) {
      if (mounted) setState(() => _isDialogOpen = false);
      return;
    }

    setState(() => _isLoggingRepeat = true);
    final container = ProviderScope.containerOf(context, listen: false);
    final colorScheme = Theme.of(context).colorScheme;
    final now = DateTime.now().toUtc();
    final recordId = const Uuid().v4();
    final rawLinkedAssetId = currentItem.expense.linkedAssetRecordId;
    final effectiveLinkedAssetId = rawLinkedAssetId != null &&
            (!hasLoadedAssets || activeAssetIds.contains(rawLinkedAssetId))
        ? rawLinkedAssetId
        : null;

    try {
      await container.read(expenseRepositoryProvider).createExpenseRecord(
            record: Record(
              id: recordId,
              workspaceId: currentItem.record.workspaceId,
              categoryId: currentItem.record.categoryId,
              recordType: 'expense',
              title: currentItem.record.title,
              description: selection.notes,
              createdAt: now,
              updatedAt: now,
            ),
            expense: ExpenseItem(
              recordId: recordId,
              amountMinor: selection.amountMinor,
              currencyCode: currentItem.expense.currencyCode,
              transactionDate: selection.transactionDate,
              paymentMethod: currentItem.expense.paymentMethod,
              expenseCategory: currentItem.expense.expenseCategory,
              linkedAssetRecordId: effectiveLinkedAssetId,
            ),
          );
      _invalidateAfterRepeatLog(container, effectiveLinkedAssetId);

      if (!mounted) return;
      setState(() {
        _isLoggingRepeat = false;
        _isDialogOpen = false;
      });
      final formattedAmount = CurrencyFormatter.formatMinor(
        selection.amountMinor,
        currencyCode: currentItem.expense.currencyCode,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Logged $formattedAmount for "${currentItem.record.title}"',
            style: TextStyle(color: colorScheme.onPrimary),
          ),
          backgroundColor: colorScheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoggingRepeat = false;
        _isDialogOpen = false;
      });
      _showDangerSnackBar('Failed to log expense: $e');
    }
  }

  List<RecordWithExpense> _findMatchingLogs(
    RecordWithExpense currentItem,
    List<RecordWithExpense>? liveExpenses, {
    required List<Category> billsExpensesSubCategories,
    required Set<String> activeAssetIds,
    required bool hasLoadedAssets,
  }) {
    final targetKey = expenseRepeatGroupKey(
      currentItem,
      billsExpensesSubCategories: billsExpensesSubCategories,
      activeAssetIds: activeAssetIds,
      hasLoadedAssets: hasLoadedAssets,
    );
    if (targetKey == null) return const [];

    final source = liveExpenses ?? [currentItem];
    final matching = source.where((e) {
      return expenseRepeatGroupKey(
            e,
            billsExpensesSubCategories: billsExpensesSubCategories,
            activeAssetIds: activeAssetIds,
            hasLoadedAssets: hasLoadedAssets,
          ) ==
          targetKey;
    }).toList();

    matching.sort((a, b) {
      final dateCmp = b.expense.transactionDate.compareTo(a.expense.transactionDate);
      if (dateCmp != 0) return dateCmp;
      return b.record.createdAt.compareTo(a.record.createdAt);
    });
    return matching;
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

  Future<void> _handleDeleteTap(
    RecordWithExpense targetItem, {
    required RecordWithExpense currentItem,
    required List<RecordWithExpense> matchingLogs,
  }) async {
    if (_isBusy) return;
    setState(() => _isDialogOpen = true);

    List<RecordWithTask> candidatePmsTasks;
    try {
      candidatePmsTasks = await _findCandidatePmsTasks(targetItem);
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
        expenseTitle: targetItem.record.title,
        candidatePmsTasks: candidatePmsTasks,
        isBillLinked: targetItem.expense.linkedBillRecordId != null,
      ),
    );

    if (decision == null || !mounted) {
      if (mounted) setState(() => _isDialogOpen = false);
      return;
    }

    final candidateIds = candidatePmsTasks.map((t) => t.record.id).toList();
    final isDeletingCurrent = targetItem.record.id == currentItem.record.id;
    final remainingLogs =
        matchingLogs.where((e) => e.record.id != targetItem.record.id).toList();
    final nextRemainingLog =
        isDeletingCurrent && remainingLogs.isNotEmpty ? remainingLogs.first : null;
    final shouldPop = isDeletingCurrent && remainingLogs.isEmpty;

    await _executeDelete(
      targetItem: targetItem,
      candidateTaskIds: candidateIds,
      removePms: decision.removePms && candidateIds.isNotEmpty,
      nextRemainingLog: nextRemainingLog,
      shouldPop: shouldPop,
    );
  }

  Future<void> _executeDelete({
    required RecordWithExpense targetItem,
    required List<String> candidateTaskIds,
    required bool removePms,
    required RecordWithExpense? nextRemainingLog,
    required bool shouldPop,
  }) async {
    setState(() => _isDeleting = true);
    final container = ProviderScope.containerOf(context, listen: false);
    final notifications = container.read(notificationServiceProvider);
    final colorScheme = Theme.of(context).colorScheme;

    try {
      await container.read(expenseRepositoryProvider).softDeleteExpense(
            targetItem.record.id,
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
        targetItem.expense.linkedAssetRecordId,
        targetItem.expense.linkedBillRecordId,
      );

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      if (shouldPop) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          if (nextRemainingLog != null) {
            _selectedItem = nextRemainingLog;
          }
          _isDeleting = false;
          _isDialogOpen = false;
        });
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            removePms
                ? 'Moved "${targetItem.record.title}" and scheduled Next PMS to trash'
                : 'Moved "${targetItem.record.title}" to trash',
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
    final billsSubCategories =
        ref.watch(billsExpensesSubCategoriesStreamProvider).asData?.value ?? const [];
    final activeAssetsAsync = ref.watch(activeAssetsStreamProvider);
    final hasLoadedAssets = activeAssetsAsync.hasValue;
    final activeAssetIds = {
      for (final a in activeAssetsAsync.asData?.value ?? const <RecordWithAsset>[]) a.record.id,
    };
    final currentItem = liveExpenses
            ?.where((e) => e.record.id == _selectedItem.record.id)
            .firstOrNull ??
        _selectedItem;
    final record = currentItem.record;
    final expense = currentItem.expense;
    final isBillLinked = expense.linkedBillRecordId != null;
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

    final matchingLogs = _findMatchingLogs(
      currentItem,
      liveExpenses,
      billsExpensesSubCategories: billsSubCategories,
      activeAssetIds: activeAssetIds,
      hasLoadedAssets: hasLoadedAssets,
    );
    final displayDate = isBillLinked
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
          top: 20,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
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
                    icon: Icon(Icons.edit_outlined, color: context.textSecondary),
                    onPressed: _isBusy ? null : () => _handleEditExpense(currentItem),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textSecondary),
                    onPressed: _isDeleting ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildHeroSummaryCard(
                context: context,
                currentItem: currentItem,
                category: category,
                displayDate: displayDate,
              ),
              if (linkedBill != null || currentItem.linkedBillTitle != null) ...[
                const SizedBox(height: 12),
                _buildLinkedBillCard(
                  context: context,
                  linkedBill: linkedBill,
                  fallbackTitle: currentItem.linkedBillTitle,
                ),
              ],
              if (!isBillLinked && matchingLogs.length >= 2) ...[
                const SizedBox(height: 14),
                _ExpenseLogHistorySection(
                  entries: matchingLogs,
                  currentRecordId: currentItem.record.id,
                  fallbackCurrency: expense.currencyCode,
                  onEditEntry: _isBusy ? null : _handleEditExpense,
                  onDeleteEntry: _isBusy
                      ? null
                      : (entry) => _handleDeleteTap(
                            entry,
                            currentItem: currentItem,
                            matchingLogs: matchingLogs,
                          ),
                ),
              ],
              if (!isBillLinked) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 50,
                  child: FilledButton.icon(
                    key: const Key('expense_log_again_button'),
                    onPressed: _isBusy
                        ? null
                        : () => _handleLogAgain(
                              currentItem,
                              activeAssetIds: activeAssetIds,
                              hasLoadedAssets: hasLoadedAssets,
                            ),
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _isLoggingRepeat
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          )
                        : const Icon(Icons.add, size: 20),
                    label: const Text(
                      'Log again',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  key: const Key('expense_delete_button'),
                  style: TextButton.styleFrom(
                    foregroundColor: dangerForeground,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  onPressed: _isBusy
                      ? null
                      : () => _handleDeleteTap(
                            currentItem,
                            currentItem: currentItem,
                            matchingLogs: matchingLogs,
                          ),
                  child: _isDeleting
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: dangerForeground,
                          ),
                        )
                      : const Text(
                          'Move to Trash',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeroSummaryCard({
    required BuildContext context,
    required RecordWithExpense currentItem,
    required ExpenseCategory category,
    required DateTime displayDate,
  }) {
    final record = currentItem.record;
    final expense = currentItem.expense;
    final paymentLabel = expense.paymentMethod != null
        ? _formatPaymentMethodLabel(expense.paymentMethod!)
        : '';
    final notes = record.description?.trim();
    final extraMeta = <String>[
      if (expense.odometerReading != null) '${expense.odometerReading} km',
      if (currentItem.linkedAssetTitle != null) currentItem.linkedAssetTitle!,
      if (currentItem.linkedTaskTitle != null) currentItem.linkedTaskTitle!,
    ];

    return Container(
      key: const Key('expense_hero_summary_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _formatDisplayDate(displayDate),
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  category.label,
                  style: AppTypography.bodySecondary.copyWith(
                    color: context.textSecondary,
                  ),
                ),
                if (extraMeta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    extraMeta.join(' · '),
                    style: AppTypography.caption.copyWith(
                      color: context.textSecondary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (notes != null && notes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    notes,
                    style: AppTypography.caption.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                expense.formattedAmount,
                style: AppTypography.cardTitle.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: context.brandAccent,
                ),
              ),
              if (paymentLabel.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: context.surfaceCard,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: context.borderSubtle),
                  ),
                  child: Text(
                    paymentLabel,
                    style: AppTypography.badge.copyWith(
                      color: context.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLinkedBillCard({
    required BuildContext context,
    required RecordWithBill? linkedBill,
    required String? fallbackTitle,
  }) {
    final title = linkedBill?.record.title ?? fallbackTitle ?? '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Linked Bill',
            style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
          ),
          const SizedBox(width: 12),
          if (linkedBill != null)
            Flexible(
              child: InkWell(
                key: const Key('expense_linked_bill_link'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => _openLinkedBill(linkedBill),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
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
            )
          else
            Flexible(
              child: Text(
                title,
                style: AppTypography.bodyPrimary.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }
}

class _ExpenseLogHistorySection extends StatelessWidget {
  final List<RecordWithExpense> entries;
  final String currentRecordId;
  final String fallbackCurrency;
  final ValueChanged<RecordWithExpense>? onEditEntry;
  final ValueChanged<RecordWithExpense>? onDeleteEntry;

  const _ExpenseLogHistorySection({
    required this.entries,
    required this.currentRecordId,
    required this.fallbackCurrency,
    required this.onEditEntry,
    required this.onDeleteEntry,
  });

  @override
  Widget build(BuildContext context) {
    final totalsByCurrency = CurrencyFormatter.sumByCurrency(
      entries.map(
        (e) => (
          currencyCode: e.expense.currencyCode,
          amountMinor: e.expense.amountMinor,
        ),
      ),
    );
    final totalLabel = CurrencyFormatter.formatTotalsByCurrency(
      totalsByCurrency,
      fallbackCurrency: fallbackCurrency,
    );

    return Container(
      key: const Key('expense_log_history_section'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${entries.length} logs',
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Total $totalLabel',
                  key: const Key('expense_log_history_total'),
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.brandAccent,
                  ),
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) Divider(height: 12, color: context.borderSubtle),
            _ExpenseLogHistoryRow(
              entry: entries[i],
              isCurrent: entries[i].record.id == currentRecordId,
              onEdit: onEditEntry == null ? null : () => onEditEntry!(entries[i]),
              onDelete: onDeleteEntry == null ? null : () => onDeleteEntry!(entries[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _ExpenseLogHistoryRow extends StatelessWidget {
  final RecordWithExpense entry;
  final bool isCurrent;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _ExpenseLogHistoryRow({
    required this.entry,
    required this.isCurrent,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final expense = entry.expense;
    final localDate = expense.transactionDate.toLocal();
    final paymentLabel = expense.paymentMethod != null
        ? _formatPaymentMethodLabel(expense.paymentMethod!)
        : '';
    final subtitleParts = <String>[
      if (paymentLabel.isNotEmpty) paymentLabel,
      if (isCurrent) 'Current',
    ];
    final subtitle = subtitleParts.join(' · ');
    final notes = entry.record.description?.trim();
    final dangerForeground =
        context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;

    return InkWell(
      key: Key('expense_history_row_${entry.record.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _formatDisplayDate(localDate),
                        style: AppTypography.bodySecondary.copyWith(
                          fontWeight: FontWeight.w700,
                          color: context.textPrimary,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: AppTypography.caption.copyWith(color: context.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  expense.formattedAmount,
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.brandAccent,
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('expense_history_menu_${entry.record.id}'),
                  tooltip: 'Log actions',
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.more_vert,
                    size: 18,
                    color: context.textSecondary,
                  ),
                  enabled: onEdit != null || onDelete != null,
                  onSelected: (value) {
                    if (value == 'edit') {
                      onEdit?.call();
                    } else if (value == 'delete') {
                      onDelete?.call();
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem<String>(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, size: 18, color: context.textPrimary),
                          const SizedBox(width: 8),
                          const Text('Edit'),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 18, color: dangerForeground),
                          const SizedBox(width: 8),
                          Text('Delete', style: TextStyle(color: dangerForeground)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (notes != null && notes.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                notes,
                key: Key('expense_history_notes_${entry.record.id}'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.caption.copyWith(color: context.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickLogRepeatExpenseDialog extends StatefulWidget {
  final RecordWithExpense item;

  const _QuickLogRepeatExpenseDialog({required this.item});

  @override
  State<_QuickLogRepeatExpenseDialog> createState() => _QuickLogRepeatExpenseDialogState();
}

class _QuickLogRepeatExpenseDialogState extends State<_QuickLogRepeatExpenseDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  final _notesController = TextEditingController();
  late DateTime _selectedDate;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _amountController = TextEditingController(
      text: CurrencyFormatter.formatMinorNumber(widget.item.expense.amountMinor),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final defaultLast = today.add(const Duration(days: 365));
    final lastDate = _selectedDate.isAfter(defaultLast) ? _selectedDate : defaultLast;
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: lastDate,
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = DateTime(picked.year, picked.month, picked.day));
    }
  }

  @override
  Widget build(BuildContext context) {
    final expense = widget.item.expense;
    final record = widget.item.record;

    return AlertDialog(
      backgroundColor: context.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.sheetRadius),
        side: BorderSide(color: context.borderSubtle),
      ),
      title: Text(
        'Log Again',
        style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
      ),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add a new "${record.title}" entry.',
                style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const Key('repeat_expense_amount_field'),
                controller: _amountController,
                style: TextStyle(color: context.textPrimary),
                inputFormatters: const [ThousandsSeparatorInputFormatter()],
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Amount (${expense.currencyCode})',
                  filled: true,
                  fillColor: context.surfaceContainerLow,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Amount is required';
                  }
                  final minor = CurrencyFormatter.parseMajorToMinor(val);
                  if (minor == null || minor <= 0) {
                    return 'Enter a positive amount';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('repeat_expense_date_picker'),
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 46),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: context.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: context.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.event_available_outlined, size: 18, color: context.brandAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Date: ${_formatIsoDate(_selectedDate)}',
                          style: AppTypography.bodySecondary.copyWith(
                            fontWeight: FontWeight.w600,
                            color: context.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('repeat_expense_notes_field'),
                controller: _notesController,
                style: TextStyle(color: context.textPrimary),
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'Notes (optional)',
                  filled: true,
                  fillColor: context.surfaceContainerLow,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('repeat_expense_confirm_button'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.primary,
            foregroundColor: Theme.of(context).colorScheme.onPrimary,
            minimumSize: Size.zero,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final amountMinor = CurrencyFormatter.parseMajorToMinor(_amountController.text);
            if (amountMinor == null || amountMinor <= 0) return;
            final trimmedNotes = _notesController.text.trim();
            Navigator.of(context).pop((
              amountMinor: amountMinor,
              transactionDate: DateTime(
                _selectedDate.year,
                _selectedDate.month,
                _selectedDate.day,
              ),
              notes: trimmedNotes.isEmpty ? null : trimmedNotes,
            ));
          },
          child: const Text('Log Expense'),
        ),
      ],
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

    return SanctuaryConfirmDialog(
      title: 'Move to Trash?',
      cancelLabel: 'Cancel',
      confirmLabel: 'Move to Trash',
      onCancel: () => Navigator.of(context).pop(),
      onConfirm: () => Navigator.of(context).pop((removePms: hasPms && _removeLinkedPms)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Are you sure you want to remove "${widget.expenseTitle}"?',
              style: AppTypography.bodyPrimary.copyWith(color: context.textSecondary),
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
    );
  }
}
