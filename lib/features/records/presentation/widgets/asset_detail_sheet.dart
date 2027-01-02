import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/database_providers.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/widgets/sanctuary_confirm_dialog.dart';
import '../../../bills/domain/bill_item.dart';
import '../../../expenses/presentation/add_expense_sheet.dart';
import '../../../expenses/presentation/expense_detail_sheet.dart';
import '../../../tasks/domain/task_item.dart';
import '../../../tasks/domain/task_reminder_helper.dart';
import '../../../vault/domain/document_item.dart';
import '../../../vault/domain/vault_asset_matcher.dart';
import '../../../vault/presentation/vault_screen.dart';
import '../../domain/record.dart';
import 'edit_asset_sheet.dart';
import 'record_section_card.dart';

final RegExp _wholeThousandsPattern = RegExp(r'\B(?=(\d{3})+(?!\d))');

String _formatWholeNumber(int value) {
  final s = value.toString();
  if (s.length <= 3) return s;
  return s.replaceAll(_wholeThousandsPattern, ',');
}

const _assetMonthAbbr = [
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

String _formatDate(DateTime d) {
  final monthStr = d.month.toString().padLeft(2, '0');
  final dayStr = d.day.toString().padLeft(2, '0');
  return '${d.year}-$monthStr-$dayStr';
}

String _formatReadableDate(DateTime d) =>
    '${_assetMonthAbbr[d.month - 1]} ${d.day}, ${d.year}';

String _formatShortMonthDay(DateTime d) =>
    '${_assetMonthAbbr[d.month - 1]} ${d.day}';

class AssetDetailSheet extends ConsumerStatefulWidget {
  final RecordWithAsset item;

  const AssetDetailSheet({super.key, required this.item});

  @override
  ConsumerState<AssetDetailSheet> createState() => _AssetDetailSheetState();
}

class _AssetDetailSheetState extends ConsumerState<AssetDetailSheet> {
  bool _isPreparingDelete = false;

  String _formatPmsInterval(int? distanceKm, int? months) {
    final parts = <String>[];
    if (distanceKm != null) {
      parts.add('${_formatWholeNumber(distanceKm)} km');
    }
    if (months != null) {
      parts.add('$months ${months == 1 ? 'month' : 'months'}');
    }
    return parts.join(' or ');
  }

  String _formatPmsTargetSummary(int? odoTarget, DateTime? dueDate) {
    final parts = <String>[];
    if (odoTarget != null) parts.add('${_formatWholeNumber(odoTarget)} km');
    if (dueDate != null) {
      parts.add('Due ${_formatDate(dueDate)}');
    }
    return parts.join(' • ');
  }

  Future<void> _openEditSheet(
    BuildContext context, {
    required RecordWithAsset currentItem,
    required List<CustomFieldEntry> customFields,
    required String? categoryName,
  }) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => EditAssetSheet(
        item: currentItem,
        initialCustomFields: customFields,
        categoryName: categoryName,
      ),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: const Text('Record updated.'),
          backgroundColor: Theme.of(context).colorScheme.primary,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveRecords = ref.watch(dashboardRecordsStreamProvider).asData?.value;
    final currentItem =
        liveRecords?.where((r) => r.record.id == widget.item.record.id).firstOrNull ?? widget.item;
    final record = currentItem.record;
    final asset = currentItem.asset;
    final totalExpensesAsync = ref.watch(assetTotalExpensesByCurrencyProvider(record.id));
    final assetExpensesAsync = ref.watch(assetExpensesStreamProvider(record.id));
    final hasExpenseError = totalExpensesAsync.hasError;
    final maintenanceTotalsByCurrency = totalExpensesAsync.value ?? const <String, int>{};
    final hasMaintenanceCosts = maintenanceTotalsByCurrency.values.any((v) => v != 0);
    final hasLinkedExpenses = assetExpensesAsync.asData?.value.isNotEmpty ?? false;
    final currency = asset?.purchaseCurrency ?? 'PHP';
    final hasPurchasePrice = asset?.purchaseAmountMinor != null;
    final purchasePriceMinor = asset?.purchaseAmountMinor ?? 0;
    final ownershipTotalsByCurrency = CurrencyFormatter.sumByCurrency([
      if (hasPurchasePrice) (currencyCode: currency, amountMinor: purchasePriceMinor),
      for (final entry in maintenanceTotalsByCurrency.entries)
        (currencyCode: entry.key, amountMinor: entry.value),
    ]);
    final theme = Theme.of(context);
    final sheetBg = theme.bottomSheetTheme.backgroundColor ?? theme.cardColor;

    final categoriesAsync = ref.watch(defaultCategoriesStreamProvider);
    final categoryName = categoriesAsync.when(
      data: (cats) {
        if (record.categoryId == null) return null;
        final match = cats.where((c) => c.id == record.categoryId);
        return match.isNotEmpty ? match.first.name : null;
      },
      loading: () => null,
      error: (_, _) => null,
    );

    final customFieldsAsync = ref.watch(recordCustomFieldsProvider(record.id));
    final customFields = customFieldsAsync.value ?? currentItem.customFields;

    final hasPmsConfig = asset?.nextPmsOdometerTarget != null ||
        asset?.nextPmsDueDate != null ||
        asset?.pmsDistanceIntervalKm != null ||
        asset?.pmsTimeIntervalMonths != null;

    final subtitleParts = <String>[
      if (asset?.brand != null && asset!.brand!.trim().isNotEmpty)
        if (asset.model != null && asset.model!.trim().isNotEmpty)
          '${asset.brand!.trim()} ${asset.model!.trim()}'
        else
          asset.brand!.trim()
      else if (asset?.model != null && asset!.model!.trim().isNotEmpty)
        asset.model!.trim(),
      if (categoryName != null && categoryName.trim().isNotEmpty) categoryName.trim(),
      if (asset?.condition != null && asset!.condition!.trim().isNotEmpty)
        asset.condition!.toLowerCase().contains('condition')
            ? asset.condition!.trim()
            : '${asset.condition!.trim()} condition',
    ];
    final subtitleText = subtitleParts.join(' · ');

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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record.title,
                          style: AppTypography.pageHeader.copyWith(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                        ),
                        if (subtitleText.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitleText,
                            style: AppTypography.bodySecondary.copyWith(
                              color: context.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (record.recordType == 'asset')
                    IconButton(
                      key: const Key('edit_asset_button'),
                      tooltip: 'Edit Record',
                      icon: Icon(Icons.edit_outlined, color: context.textSecondary),
                      onPressed: !customFieldsAsync.hasValue
                          ? null
                          : () => _openEditSheet(
                                context,
                                currentItem: currentItem,
                                customFields: customFields,
                                categoryName: categoryName,
                              ),
                    ),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (hasPmsConfig && asset != null) ...[
                const SizedBox(height: 16),
                _buildNextPmsHeroCard(context, asset),
              ],
              if (asset?.odometerReading != null ||
                  asset?.pmsDistanceIntervalKm != null ||
                  hasMaintenanceCosts ||
                  hasLinkedExpenses) ...[
                const SizedBox(height: 16),
                _AssetServiceHistorySection(
                  assetRecordId: record.id,
                  currency: currency,
                  maintenanceTotalsByCurrency: maintenanceTotalsByCurrency,
                ),
              ],
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    children: [
                      _buildDetailRow('Record Type', record.recordType.toUpperCase()),
                      if (categoryName != null) ...[
                        const Divider(),
                        _buildDetailRow('Category', categoryName),
                      ],
                      if (asset?.brand != null) ...[
                        const Divider(),
                        _buildDetailRow('Brand / Maker', asset!.brand!),
                      ],
                      if (asset?.model != null) ...[
                        const Divider(),
                        _buildDetailRow('Model / Type', asset!.model!),
                      ],
                      if (asset?.serialNumber != null) ...[
                        const Divider(),
                        _buildDetailRow('Serial Number', asset!.serialNumber!),
                      ],
                      if (asset?.condition != null) ...[
                        const Divider(),
                        _buildDetailRow('Condition', asset!.condition!),
                      ],
                      if (asset?.locationDescription != null) ...[
                        const Divider(),
                        _buildDetailRow('Location', asset!.locationDescription!),
                      ],
                      if (!hasPmsConfig && asset?.odometerReading != null) ...[
                        const Divider(),
                        _buildDetailRow(
                          'Latest Odometer',
                          '${_formatWholeNumber(asset!.odometerReading!)} km',
                        ),
                      ],
                      if (!hasPmsConfig &&
                          (asset?.pmsDistanceIntervalKm != null ||
                              asset?.pmsTimeIntervalMonths != null)) ...[
                        const Divider(),
                        _buildDetailRow(
                          'PMS Interval Limits',
                          _formatPmsInterval(
                            asset?.pmsDistanceIntervalKm,
                            asset?.pmsTimeIntervalMonths,
                          ),
                        ),
                      ],
                      if (!hasPmsConfig &&
                          (asset?.nextPmsOdometerTarget != null ||
                              asset?.nextPmsDueDate != null)) ...[
                        const Divider(),
                        _buildDetailRow(
                          'Next Target PMS',
                          _formatPmsTargetSummary(asset?.nextPmsOdometerTarget, asset?.nextPmsDueDate),
                        ),
                      ],
                      if (asset?.purchaseDate != null) ...[
                        const Divider(),
                        _buildDetailRow('Purchase Date', _formatDate(asset!.purchaseDate!)),
                      ],
                      if (asset?.warrantyExpiryDate != null) ...[
                        const Divider(),
                        _buildWarrantyExpiryRow(context, asset!.warrantyExpiryDate!),
                      ],
                      if (asset?.purchaseAmountMinor != null) ...[
                        const Divider(),
                        _buildDetailRow(
                          'Estimated Value',
                          CurrencyFormatter.formatMinor(
                            asset!.purchaseAmountMinor!,
                            currencyCode: currency,
                          ),
                        ),
                      ],
                      if (hasExpenseError) ...[
                        const Divider(),
                        _buildDetailRow(
                          'Maintenance Costs',
                          'Failed to load',
                        ),
                      ] else if (hasMaintenanceCosts) ...[
                        const Divider(),
                        _buildDetailRow(
                          'Maintenance Costs',
                          CurrencyFormatter.formatTotalsByCurrency(
                            maintenanceTotalsByCurrency,
                            fallbackCurrency: currency,
                          ),
                        ),
                        if (hasPurchasePrice) ...[
                          const Divider(),
                          _buildDetailRow(
                            'Total Ownership Cost',
                            CurrencyFormatter.formatTotalsByCurrency(
                              ownershipTotalsByCurrency,
                              fallbackCurrency: currency,
                            ),
                          ),
                        ],
                      ],
                      if (record.description != null &&
                          record.description!.trim().isNotEmpty &&
                          !customFields.any(
                            (cf) =>
                                cf.definition.label == 'Medical Notes & Allergies' &&
                                cf.value.valueText.trim() == record.description!.trim(),
                          )) ...[
                        const Divider(),
                        _buildDetailRow('Notes / Description', record.description!),
                      ],
                      if (customFieldsAsync.hasError) ...[
                        const Divider(),
                        _buildDetailRow('Custom Fields', 'Failed to load'),
                      ] else if (customFields.isNotEmpty) ...[
                        for (final cf in customFields) ...[
                          const Divider(),
                          _buildDetailRow(cf.definition.label, cf.value.valueText),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _AssetLinkedDocumentsSection(currentItem: currentItem),
              const SizedBox(height: 16),
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      isDismissible: false,
                      enableDrag: false,
                      builder: (_) => AddExpenseSheet(
                        initialAssetRecordId: record.id,
                        prioritizeAssetLink: true,
                      ),
                    );
                  },
                  child: const Text(
                    'Log maintenance or expense',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 48,
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor: context.surfaceContainerLow,
                    foregroundColor: context.textPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: context.borderSubtle),
                    ),
                  ),
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      isDismissible: false,
                      enableDrag: false,
                      builder: (_) => AddDocumentSheet(initialAssetRecordId: record.id),
                    );
                  },
                  child: const Text(
                    'Add document',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: context.isDarkMode
                        ? AppColors.statusDangerStroke
                        : AppColors.statusDangerText,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  onPressed: _isPreparingDelete ? null : () => _confirmSoftDelete(record),
                  child: const Text(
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

  Widget _buildNextPmsHeroCard(BuildContext context, Asset asset) {
    final odo = asset.odometerReading;
    final targetOdo = asset.nextPmsOdometerTarget;
    final intervalKm = asset.pmsDistanceIntervalKm;
    final dueDate = asset.nextPmsDueDate;

    int? remainingKm;
    if (targetOdo != null && odo != null) {
      remainingKm = targetOdo - odo;
    }

    double? progress;
    if (targetOdo != null && odo != null && intervalKm != null && intervalKm > 0) {
      final lastServiceOdo = targetOdo - intervalKm;
      progress = ((odo - lastServiceOdo) / intervalKm).clamp(0.0, 1.0);
    }

    String headlineText;
    bool isOverdueKm = false;
    if (remainingKm != null) {
      if (remainingKm < 0) {
        isOverdueKm = true;
        headlineText = 'Overdue by ${_formatWholeNumber(-remainingKm)} km';
      } else if (remainingKm == 0) {
        headlineText = 'Due now';
      } else {
        headlineText = '${_formatWholeNumber(remainingKm)} km left';
      }
    } else if (targetOdo != null) {
      headlineText = 'Target ${_formatWholeNumber(targetOdo)} km';
    } else if (dueDate != null) {
      headlineText = _formatReadableDate(dueDate);
    } else {
      headlineText = _formatPmsInterval(intervalKm, asset.pmsTimeIntervalMonths);
    }

    String? relativeDateLabel;
    bool isOverdueDate = false;
    if (dueDate != null) {
      final now = DateTime.now();
      final todayUtc = DateTime.utc(now.year, now.month, now.day);
      final dueUtc = DateTime.utc(dueDate.year, dueDate.month, dueDate.day);
      final delta = dueUtc.difference(todayUtc).inDays;
      if (delta < 0) {
        isOverdueDate = true;
        relativeDateLabel = 'Overdue by ${-delta} ${-delta == 1 ? 'day' : 'days'}';
      } else if (delta == 0) {
        relativeDateLabel = 'Due today';
      } else {
        relativeDateLabel = 'In $delta ${delta == 1 ? 'day' : 'days'}';
      }
    }

    final dangerColor =
        context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;
    final warningColor =
        context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText;
    final intervalSummary = _formatPmsInterval(intervalKm, asset.pmsTimeIntervalMonths);

    return Container(
      key: const Key('asset_next_pms_hero_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Next PMS',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      headlineText,
                      style: AppTypography.pageHeader.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: isOverdueKm ? dangerColor : context.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (dueDate != null) ...[
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatShortMonthDay(dueDate),
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    if (relativeDateLabel != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        relativeDateLabel,
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: isOverdueDate ? dangerColor : warningColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: context.borderSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(
                  isOverdueKm ? dangerColor : context.brandAccent,
                ),
              ),
            ),
          ],
          if (odo != null || targetOdo != null) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (odo != null)
                  Flexible(
                    child: Text(
                      'Odometer ${_formatWholeNumber(odo)} km',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (odo != null && targetOdo != null) const SizedBox(width: 8),
                if (targetOdo != null)
                  Flexible(
                    child: Text(
                      'Target ${_formatWholeNumber(targetOdo)} km',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                    ),
                  ),
              ],
            ),
          ],
          if (intervalSummary.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Every $intervalSummary',
              style: AppTypography.caption.copyWith(color: context.textTertiary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWarrantyExpiryRow(BuildContext context, DateTime expiryDate) {
    final dateStr = _formatDate(expiryDate);
    final isExpired = expiryDate.isBefore(DateTime.now());
    final badgeColor = isExpired ? AppColors.statusDangerStroke : AppColors.brandPrimary;
    final badgeText = isExpired ? 'Expired' : 'Active';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('Warranty Expiry', style: AppTypography.bodySecondary),
          const SizedBox(width: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                dateStr,
                style: AppTypography.bodyPrimary.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: isExpired ? AppColors.statusDangerFill : context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: badgeColor),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isExpired ? AppColors.statusDangerText : context.brandAccent,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppTypography.bodySecondary),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AppTypography.bodyPrimary.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmSoftDelete(Record record) async {
    if (_isPreparingDelete) return;
    setState(() => _isPreparingDelete = true);

    final container = ProviderScope.containerOf(context, listen: false);
    final notifications = container.read(notificationServiceProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final recordRepo = ref.read(recordRepositoryProvider);
    final taskRepo = ref.read(taskRepositoryProvider);
    final billRepo = ref.read(billRepositoryProvider);

    var linkedPendingTasks = const <RecordWithTask>[];
    var linkedAutoLogBills = const <RecordWithBill>[];
    try {
      if (record.recordType == 'asset') {
        try {
          linkedPendingTasks = await taskRepo.getTasksByWorkspace(
            record.workspaceId,
            statusFilter: 'pending',
            assetRecordId: record.id,
          );
          final allBills = await billRepo.watchBillsByWorkspace(record.workspaceId).first;
          linkedAutoLogBills = allBills
              .where(
                (b) =>
                    b.bill.linkedAssetRecordId == record.id &&
                    b.bill.autoLogPayment &&
                    (b.bill.paymentStatus == 'unpaid' || b.bill.paymentStatus == 'overdue'),
              )
              .toList();
        } catch (e) {
          debugPrint('Failed to inspect linked records before asset delete: $e');
          messenger?.showSnackBar(
            SnackBar(
              content: Text('Failed to check linked tasks and bills: $e'),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
          return;
        }
      }

      if (!mounted) return;

      var cancelTasks = true;
      var pauseBills = true;
      var isConfirming = false;

      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => SanctuaryConfirmDialog(
            title: 'Move to Trash?',
            cancelLabel: 'Cancel',
            confirmLabel: 'Move to Trash',
            onCancel: isConfirming ? null : () => Navigator.of(ctx).pop(),
            onConfirm: isConfirming
                ? null
                : () async {
                    if (isConfirming) return;
                    setDialogState(() => isConfirming = true);
                    Navigator.of(ctx).pop(); // Close dialog
                    if (mounted && Navigator.of(context).canPop()) {
                      Navigator.of(context).pop(); // Close detail sheet
                    }

                    try {
                      final shouldCancelTasks =
                          cancelTasks && linkedPendingTasks.isNotEmpty;
                      await recordRepo.softDeleteRecord(
                        record.id,
                        cancelLinkedPendingTasks: shouldCancelTasks,
                        pauseLinkedAutoLogBills: pauseBills && linkedAutoLogBills.isNotEmpty,
                      );
                      if (record.recordType == 'task') {
                        await cancelTaskDueReminders(
                          notifications: notifications,
                          taskRecordIds: [record.id],
                        );
                      }
                      if (shouldCancelTasks) {
                        await cancelTaskDueReminders(
                          notifications: notifications,
                          taskRecordIds: linkedPendingTasks.map((t) => t.record.id),
                        );
                      }

                      container.invalidate(activeRecordsStreamProvider);
                      container.invalidate(dashboardRecordsStreamProvider);
                      container.invalidate(activeAssetsStreamProvider);
                      container.invalidate(activeTasksStreamProvider);
                      container.invalidate(dashboardTasksStreamProvider);
                      container.invalidate(activeBillsStreamProvider);
                      container.invalidate(dashboardBillsStreamProvider);
                      container.invalidate(upcomingBillsStreamProvider);
                      container.invalidate(workspaceTotalUnpaidBillsProvider);
                      container.invalidate(workspaceTotalUnpaidBillsByCurrencyProvider);

                      messenger?.showSnackBar(
                        SnackBar(
                          content: Text('Moved "${record.title}" to trash'),
                          backgroundColor: AppColors.brandPrimary,
                        ),
                      );
                    } catch (e) {
                      messenger?.showSnackBar(
                        SnackBar(
                          content: Text('Failed to delete record: $e'),
                          backgroundColor: AppColors.statusDangerStroke,
                        ),
                      );
                    }
                  },
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Are you sure you want to move "${record.title}" to Trash? You can restore or permanently delete it later in Settings → Recently Deleted.',
                  style: AppTypography.bodyPrimary.copyWith(color: ctx.textSecondary),
                ),
                if (linkedPendingTasks.isNotEmpty || linkedAutoLogBills.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  if (linkedPendingTasks.isNotEmpty)
                    CheckboxListTile(
                      key: const Key('asset_delete_cancel_tasks_checkbox'),
                      value: cancelTasks,
                      onChanged: isConfirming
                          ? null
                          : (val) => setDialogState(() => cancelTasks = val ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        'Cancel ${linkedPendingTasks.length} pending linked '
                        '${linkedPendingTasks.length == 1 ? 'task' : 'tasks'}',
                        style: AppTypography.bodySecondary,
                      ),
                    ),
                  if (linkedAutoLogBills.isNotEmpty)
                    CheckboxListTile(
                      key: const Key('asset_delete_pause_bills_checkbox'),
                      value: pauseBills,
                      onChanged: isConfirming
                          ? null
                          : (val) => setDialogState(() => pauseBills = val ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        'Pause ${linkedAutoLogBills.length} auto-logging linked '
                        '${linkedAutoLogBills.length == 1 ? 'bill' : 'bills'}',
                        style: AppTypography.bodySecondary,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isPreparingDelete = false);
      }
    }
  }
}

class _AssetServiceHistorySection extends ConsumerWidget {
  final String assetRecordId;
  final String currency;
  final Map<String, int> maintenanceTotalsByCurrency;

  const _AssetServiceHistorySection({
    required this.assetRecordId,
    required this.currency,
    required this.maintenanceTotalsByCurrency,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expensesAsync = ref.watch(assetExpensesStreamProvider(assetRecordId));
    final hasTotals = maintenanceTotalsByCurrency.values.any((v) => v != 0);
    final formattedTotal = hasTotals
        ? CurrencyFormatter.formatTotalsByCurrency(
            maintenanceTotalsByCurrency,
            fallbackCurrency: currency,
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Service history',
              style: AppTypography.cardTitle.copyWith(
                fontSize: 15,
                color: context.textPrimary,
              ),
            ),
            if (formattedTotal != null) ...[
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  'Total $formattedTotal',
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: context.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        expensesAsync.when(
          loading: () => Center(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: CircularProgressIndicator(strokeWidth: 2, color: context.brandAccent),
            ),
          ),
          error: (err, _) => Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Failed to load service logs: $err', style: AppTypography.caption),
          ),
          data: (expenses) {
            if (expenses.isEmpty) {
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: context.borderSubtle),
                ),
                child: Column(
                  children: [
                    Icon(Icons.car_repair_outlined, size: 28, color: context.textTertiary),
                    const SizedBox(height: 6),
                    Text(
                      'No maintenance logged yet',
                      style: AppTypography.bodySecondary.copyWith(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Service logs and odometer updates will appear here in chronological timeline.',
                      style: AppTypography.caption.copyWith(color: context.textTertiary),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              );
            }

            return Container(
              decoration: BoxDecoration(
                color: context.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: context.borderSubtle),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < expenses.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: context.borderSubtle),
                    InkWell(
                      borderRadius: BorderRadius.vertical(
                        top: i == 0 ? const Radius.circular(14) : Radius.zero,
                        bottom: i == expenses.length - 1 ? const Radius.circular(14) : Radius.zero,
                      ),
                      onTap: () {
                        showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          isDismissible: false,
                          enableDrag: false,
                          builder: (_) => ExpenseDetailSheet(item: expenses[i]),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    expenses[i].record.title,
                                    style: AppTypography.bodyPrimary.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: context.textPrimary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatReadableDate(expenses[i].expense.transactionDate),
                                    style: AppTypography.caption.copyWith(
                                      color: context.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  CurrencyFormatter.formatMinor(
                                    expenses[i].expense.amountMinor,
                                    currencyCode: expenses[i].expense.currencyCode,
                                  ),
                                  style: AppTypography.cardTitle.copyWith(
                                    fontSize: 14,
                                    color: context.brandAccent,
                                  ),
                                ),
                                if (expenses[i].expense.odometerReading != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_formatWholeNumber(expenses[i].expense.odometerReading!)} km',
                                    style: AppTypography.caption.copyWith(
                                      color: context.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _AssetLinkedDocumentsSection extends ConsumerStatefulWidget {
  final RecordWithAsset currentItem;

  const _AssetLinkedDocumentsSection({
    required this.currentItem,
  });

  @override
  ConsumerState<_AssetLinkedDocumentsSection> createState() =>
      _AssetLinkedDocumentsSectionState();
}

class _AssetLinkedDocumentsSectionState extends ConsumerState<_AssetLinkedDocumentsSection> {
  final Set<String> _connectingDocIds = <String>{};

  Future<void> _connectSuggestedDocument(VaultDocumentMatch match) async {
    final docId = match.document.record.id;
    if (_connectingDocIds.contains(docId)) return;

    setState(() => _connectingDocIds.add(docId));
    final colorScheme = Theme.of(context).colorScheme;
    final assetId = widget.currentItem.record.id;

    try {
      await ref.read(documentRepositoryProvider).updateDocumentAssetLink(
            documentRecordId: docId,
            linkedAssetRecordId: assetId,
          );
      ref.invalidate(activeDocumentsStreamProvider);
      ref.invalidate(dashboardDocumentsStreamProvider);
      ref.invalidate(assetDocumentsStreamProvider(assetId));

      if (!mounted) return;
      setState(() => _connectingDocIds.remove(docId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Connected "${match.document.record.title}" to ${widget.currentItem.record.title}.',
            style: TextStyle(color: colorScheme.onPrimary),
          ),
          backgroundColor: colorScheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _connectingDocIds.remove(docId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to connect document: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final assetRecordId = widget.currentItem.record.id;
    final linkedDocsAsync = ref.watch(assetDocumentsStreamProvider(assetRecordId));
    final allDocsAsync = ref.watch(dashboardDocumentsStreamProvider);
    final platesAsync = ref.watch(workspaceLicensePlatesStreamProvider);

    final linkedDocs = linkedDocsAsync.asData?.value ?? const <RecordWithDocument>[];
    final allDocs = allDocsAsync.asData?.value ?? const <RecordWithDocument>[];
    final plates = platesAsync.asData?.value ?? const <String, String>{};

    final suggestedDocs = widget.currentItem.record.recordType == 'asset'
        ? VaultAssetMatcher.findMatchingUnlinkedDocumentsForAsset(
            candidate: VaultAssetCandidate(
              asset: widget.currentItem,
              licensePlate: plates[assetRecordId],
            ),
            documents: allDocs,
          )
        : const <VaultDocumentMatch>[];

    if (linkedDocs.isEmpty && suggestedDocs.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (linkedDocs.isNotEmpty) ...[
          _buildLinkedDocumentsList(context, assetRecordId, linkedDocs),
        ],
        if (suggestedDocs.isNotEmpty) ...[
          if (linkedDocs.isNotEmpty) const SizedBox(height: 12),
          _buildSuggestedDocumentsCard(context, suggestedDocs),
        ],
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildLinkedDocumentsList(
    BuildContext context,
    String assetRecordId,
    List<RecordWithDocument> docs,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Icon(Icons.folder_shared_outlined, size: 18, color: context.brandAccent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Vault Documents & Attachments',
                      style: AppTypography.cardTitle.copyWith(fontSize: 16),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.add_circle_outline, size: 20, color: context.brandAccent),
              tooltip: 'Attach Document',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  isDismissible: false,
                  enableDrag: false,
                  builder: (_) => AddDocumentSheet(initialAssetRecordId: assetRecordId),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: docs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, index) {
            final item = docs[index];
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                leading: Icon(Icons.description_outlined, color: context.brandAccent, size: 20),
                title: Text(item.record.title, style: AppTypography.cardTitle.copyWith(fontSize: 13)),
                subtitle: Text(
                  '${item.document.fileName} • ${item.document.formattedFileSize}',
                  style: AppTypography.caption.copyWith(color: context.textTertiary),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    isDismissible: false,
                    enableDrag: false,
                    builder: (_) => DocumentDetailSheet(item: item),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildSuggestedDocumentsCard(
    BuildContext context,
    List<VaultDocumentMatch> matches,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('asset_suggested_documents_section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: adaptiveSageFill(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.brandAccent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 17, color: context.brandAccent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Suggested Vault Papers',
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 14,
                    color: context.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) Divider(height: 14, color: context.borderSubtle),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        matches[i].document.record.title,
                        style: AppTypography.bodySecondary.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        matches[i].reason,
                        style: AppTypography.caption.copyWith(color: context.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  key: Key('connect_suggested_doc_${matches[i].document.record.id}'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  ),
                  onPressed: _connectingDocIds.contains(matches[i].document.record.id)
                      ? null
                      : () => _connectSuggestedDocument(matches[i]),
                  child: _connectingDocIds.contains(matches[i].document.record.id)
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.onPrimary,
                          ),
                        )
                      : const Text('Connect'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
