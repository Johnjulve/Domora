import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../bills/domain/bill_item.dart';
import '../../bills/presentation/add_bill_sheet.dart';
import '../../categories/domain/category.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/asset_picker_sheet.dart';
import '../domain/expense_item.dart';
import '../domain/expense_repository.dart';

class _ExpenseCategoryOption {
  final String value;
  final String label;
  final String? subCategoryId;

  const _ExpenseCategoryOption({
    required this.value,
    required this.label,
    this.subCategoryId,
  });
}

class AddExpenseSheet extends ConsumerStatefulWidget {
  final String? initialAssetRecordId;
  final String? initialTaskRecordId;
  final String? initialExpenseCategory;
  final bool prioritizeAssetLink;
  final bool isMaintenanceMode;
  final bool expandNotesByDefault;
  final RecordWithExpense? existingItem;

  const AddExpenseSheet({
    super.key,
    this.initialAssetRecordId,
    this.initialTaskRecordId,
    this.initialExpenseCategory,
    this.prioritizeAssetLink = false,
    this.isMaintenanceMode = false,
    this.expandNotesByDefault = false,
    this.existingItem,
  });

  @override
  ConsumerState<AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<AddExpenseSheet> {
  static const List<({String value, String label})> _standardPaymentMethods = [
    (value: 'card', label: 'Credit/Debit Card'),
    (value: 'cash', label: 'Cash'),
    (value: 'bank_transfer', label: 'Bank Transfer'),
    (value: 'e_wallet', label: 'E-Wallet'),
    (value: 'auto_debit', label: 'Auto-Debit'),
    (value: 'other', label: 'Other'),
  ];

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();
  final _odometerController = TextEditingController();

  late String _expenseCategory;
  late DateTime _transactionDate;
  String? _paymentMethod = 'card';
  String? _selectedAssetRecordId;
  String? _selectedBillRecordId;
  bool _isMoreDetailsExpanded = false;
  bool _isSubmitting = false;

  static const List<String> _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  bool get _isEditMode => widget.existingItem != null;

  bool get _isMaintenanceMode =>
      widget.isMaintenanceMode ||
      widget.prioritizeAssetLink ||
      (widget.existingItem == null &&
          widget.initialExpenseCategory == ExpenseCategory.maintenance.value);

  String _formatDate(DateTime dt) =>
      '${_monthNames[dt.month - 1]} ${dt.day}, ${dt.year}';

  String _formatIntWithCommas(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  String _descriptionForCategory(String value, String label) {
    final lowerVal = value.trim().toLowerCase();
    final lowerLabel = label.trim().toLowerCase();
    if (lowerVal == ExpenseCategory.maintenance.value) {
      return 'Fixing or servicing something you own';
    }
    if (lowerVal == ExpenseCategory.purchase.value) {
      return 'Buying goods, food or a new item';
    }
    if (lowerVal == ExpenseCategory.utility.value) {
      return 'Power, water, gas or internet';
    }
    if (lowerVal == ExpenseCategory.service.value) {
      return 'Paying for expertise, like legal or medical';
    }
    if (lowerVal == ExpenseCategory.subscription.value) {
      return 'Recurring plans and membership fees';
    }
    if (lowerVal == ExpenseCategory.other.value) {
      return 'Anything that fits no other category';
    }
    if (lowerLabel.contains('withdraw') || lowerLabel.contains('deposit')) {
      return 'Moving your money, not spending it';
    }
    return 'Custom expense category';
  }

  Future<void> _showCategoryPickerSheet(
    BuildContext context,
    List<_ExpenseCategoryOption> categoryOptions,
  ) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final maxHeight = MediaQuery.of(sheetCtx).size.height * 0.78;
        return Container(
          constraints: BoxConstraints(maxHeight: maxHeight),
          decoration: BoxDecoration(
            color: Theme.of(sheetCtx).bottomSheetTheme.backgroundColor ??
                sheetCtx.surfaceCard,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTheme.sheetRadius),
            ),
            border: Border(
              top: BorderSide(color: sheetCtx.borderSubtle),
              left: BorderSide(color: sheetCtx.borderSubtle),
              right: BorderSide(color: sheetCtx.borderSubtle),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 12, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Choose category',
                        style: AppTypography.sectionTitle.copyWith(
                          color: sheetCtx.textPrimary,
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, color: sheetCtx.textPrimary),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    itemCount: categoryOptions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final option = categoryOptions[index];
                      final isSelected = option.value == _expenseCategory;
                      final description = _descriptionForCategory(
                        option.value,
                        option.label,
                      );
                      return InkWell(
                        key: Key('expense_category_option_${option.value}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.of(sheetCtx).pop(option.value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? sheetCtx.brandAccent.withValues(alpha: 0.08)
                                : sheetCtx.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? sheetCtx.brandAccent
                                  : sheetCtx.borderSubtle,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      option.label,
                                      style: AppTypography.cardTitle.copyWith(
                                        fontSize: 14,
                                        color: sheetCtx.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      description,
                                      style: AppTypography.caption.copyWith(
                                        color: sheetCtx.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 10),
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                  color: sheetCtx.brandAccent,
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (picked != null && mounted) {
      setState(() {
        _expenseCategory = picked;
        if (picked != ExpenseCategory.utility.value &&
            picked != ExpenseCategory.subscription.value) {
          _selectedBillRecordId = null;
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existingItem;
    if (existing != null) {
      final record = existing.record;
      final expense = existing.expense;
      _titleController.text = record.title;
      _amountController.text = CurrencyFormatter.formatMinorNumber(expense.amountMinor);
      _notesController.text = record.description ?? '';
      if (expense.odometerReading != null) {
        _odometerController.text = expense.odometerReading.toString();
      }
      _expenseCategory = expense.expenseCategory;
      _selectedAssetRecordId = expense.linkedAssetRecordId;
      _selectedBillRecordId = expense.linkedBillRecordId;
      _paymentMethod = expense.paymentMethod;
      final tx = expense.transactionDate;
      if (expense.linkedBillRecordId != null) {
        final utc = tx.toUtc();
        _transactionDate = DateTime(utc.year, utc.month, utc.day);
      } else {
        final local = tx.toLocal();
        _transactionDate = DateTime(local.year, local.month, local.day);
      }
      final hasNonDefaultPayment =
          expense.paymentMethod != null && expense.paymentMethod != 'card';
      final hasNonProminentAsset =
          !_shouldShowAssetProminently && _selectedAssetRecordId != null;
      _isMoreDetailsExpanded = widget.expandNotesByDefault ||
          _notesController.text.trim().isNotEmpty ||
          hasNonDefaultPayment ||
          hasNonProminentAsset ||
          _selectedBillRecordId != null;
    } else {
      _expenseCategory = _isMaintenanceMode
          ? ExpenseCategory.maintenance.value
          : (widget.initialExpenseCategory ?? ExpenseCategory.other.value);
      _transactionDate = DateTime.now();
      _selectedAssetRecordId = widget.initialAssetRecordId;
      _isMoreDetailsExpanded = widget.expandNotesByDefault;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _notesController.dispose();
    _odometerController.dispose();
    super.dispose();
  }

  bool get _shouldShowAssetProminently =>
      widget.prioritizeAssetLink ||
      widget.initialAssetRecordId != null ||
      _expenseCategory == ExpenseCategory.maintenance.value;

  bool get _isBillRelatedCategory =>
      _expenseCategory == ExpenseCategory.utility.value ||
      _expenseCategory == ExpenseCategory.subscription.value;

  String? _matchBuiltInExpenseSubCategoryId(ExpenseCategory cat, List<Category> subCategories) {
    final valueLower = cat.value.toLowerCase();
    final labelLower = cat.label.toLowerCase();
    for (final sub in subCategories) {
      final subLower = sub.name.trim().toLowerCase();
      if (subLower == valueLower || subLower == labelLower) {
        return sub.id;
      }
    }
    switch (cat) {
      case ExpenseCategory.maintenance:
        return subCategories.where((s) => s.id == 'cat-sub-maintenance').firstOrNull?.id;
      case ExpenseCategory.subscription:
        return subCategories.where((s) => s.id == 'cat-sub-subscription').firstOrNull?.id;
      case ExpenseCategory.other:
        return subCategories.where((s) => s.id == 'cat-sub-general-expense').firstOrNull?.id;
      default:
        return null;
    }
  }

  List<_ExpenseCategoryOption> _buildCategoryOptions(List<Category> subCategories) {
    final options = <_ExpenseCategoryOption>[
      for (final cat in ExpenseCategory.values)
        _ExpenseCategoryOption(
          value: cat.value,
          label: cat.label,
          subCategoryId: _matchBuiltInExpenseSubCategoryId(cat, subCategories),
        ),
    ];

    final seenNormalized = <String>{
      for (final opt in options) opt.value.toLowerCase(),
      for (final opt in options) opt.label.toLowerCase(),
    };

    for (final sub in subCategories) {
      final normalized = sub.name.trim().toLowerCase();
      if (normalized.isEmpty || seenNormalized.contains(normalized)) continue;
      if (sub.id == 'cat-sub-general-expense' && normalized == 'general expense') continue;
      if (sub.id == 'cat-sub-bill' && normalized == 'bill') continue;
      seenNormalized.add(normalized);
      options.add(
        _ExpenseCategoryOption(
          value: sub.name.trim(),
          label: sub.name.trim(),
          subCategoryId: sub.id,
        ),
      );
    }

    if (!options.any((opt) => opt.value == _expenseCategory)) {
      options.add(
        _ExpenseCategoryOption(value: _expenseCategory, label: _expenseCategory),
      );
    }
    return options;
  }

  bool _isVehicleAsset(RecordWithAsset? asset) {
    if (asset == null) return false;
    return asset.record.categoryId == 'cat-vehicles' ||
        asset.asset?.odometerReading != null ||
        asset.asset?.pmsDistanceIntervalKm != null;
  }

  Future<void> _pickDate(BuildContext context) async {
    final defaultFirst = DateTime(2000);
    final defaultLast = DateTime.now().add(const Duration(days: 365));
    final firstDate = _transactionDate.isBefore(defaultFirst) ? _transactionDate : defaultFirst;
    final lastDate = _transactionDate.isAfter(defaultLast) ? _transactionDate : defaultLast;
    final picked = await showDatePicker(
      context: context,
      initialDate: _transactionDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null && mounted) {
      setState(() => _transactionDate = picked);
    }
  }

  Future<bool?> _confirmPms(int mileage, PmsSchedule schedule) {
    final nextTargetDate = schedule.dueDate;
    final nextDateStr =
        '${nextTargetDate.year}-${nextTargetDate.month.toString().padLeft(2, '0')}-${nextTargetDate.day.toString().padLeft(2, '0')}';

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: ctx.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        title: Text(
          'Schedule Next PMS?',
          style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
        ),
        content: Text(
          'Maintenance logged at $mileage km.\n\n'
          'Next service based on your vehicle’s maintenance intervals:\n\n'
          '• Target Odometer: ${schedule.targetMileage} km\n'
          '• Target Due Date: $nextDateStr\n\n'
          'Would you like to auto-create the next PMS reminder task?',
          style: AppTypography.bodyPrimary.copyWith(color: ctx.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Not Now', style: TextStyle(color: ctx.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.primary,
              foregroundColor: Theme.of(ctx).colorScheme.onPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Schedule Next PMS'),
          ),
        ],
      ),
    );
  }

  Future<void> _submitEdit({
    required RecordWithExpense existing,
    required ExpenseRepository repo,
    required DateTime now,
    required String title,
    required String notes,
    required int amountMinor,
    required RecordWithBill? selectedBill,
    required bool hasLoadedBills,
    required String? effectiveLinkedAssetId,
    required int? parsedOdometer,
    required _ExpenseCategoryOption? matchedOption,
    required Color primaryColor,
    required Color onPrimaryColor,
  }) async {
    final effectiveLinkedBillId =
        selectedBill?.record.id ?? (hasLoadedBills ? null : _selectedBillRecordId);
    final effectiveCurrency = selectedBill != null
        ? CurrencyFormatter.normalizeCurrencyCode(selectedBill.bill.currencyCode)
        : CurrencyFormatter.normalizeCurrencyCode(existing.expense.currencyCode);
    final resolvedCategoryId = matchedOption?.subCategoryId ??
        (_expenseCategory == existing.expense.expenseCategory
            ? existing.record.categoryId
            : null);
    final effectiveTransactionDate = effectiveLinkedBillId != null
        ? DateTime.utc(
            _transactionDate.year,
            _transactionDate.month,
            _transactionDate.day,
          )
        : DateTime(
            _transactionDate.year,
            _transactionDate.month,
            _transactionDate.day,
          );

    try {
      await repo.updateExpenseRecord(
        record: Record(
          id: existing.record.id,
          workspaceId: existing.record.workspaceId,
          categoryId: resolvedCategoryId,
          recordType: existing.record.recordType,
          title: title,
          description: notes.isNotEmpty ? notes : null,
          status: existing.record.status,
          createdAt: existing.record.createdAt,
          updatedAt: now,
          archivedAt: existing.record.archivedAt,
          deletedAt: existing.record.deletedAt,
        ),
        expense: ExpenseItem(
          recordId: existing.record.id,
          amountMinor: amountMinor,
          currencyCode: effectiveCurrency,
          transactionDate: effectiveTransactionDate,
          paymentMethod: _paymentMethod,
          expenseCategory: _expenseCategory,
          linkedAssetRecordId: effectiveLinkedAssetId,
          linkedTaskRecordId: existing.expense.linkedTaskRecordId,
          linkedBillRecordId: effectiveLinkedBillId,
          odometerReading: parsedOdometer,
        ),
      );

      ref.invalidate(activeRecordsStreamProvider);
      ref.invalidate(dashboardRecordsStreamProvider);
      ref.invalidate(activeExpensesStreamProvider);
      ref.invalidate(dashboardExpensesStreamProvider);
      ref.invalidate(workspaceTotalExpensesProvider);
      ref.invalidate(workspaceTotalExpensesByCurrencyProvider);
      ref.invalidate(activeAssetsStreamProvider);

      final affectedAssetIds = <String>{
        ?existing.expense.linkedAssetRecordId,
        ?effectiveLinkedAssetId,
      };
      for (final assetId in affectedAssetIds) {
        ref.invalidate(assetExpensesStreamProvider(assetId));
        ref.invalidate(assetTotalExpensesProvider(assetId));
        ref.invalidate(assetTotalExpensesByCurrencyProvider(assetId));
      }

      ref.invalidate(activeBillsStreamProvider);
      ref.invalidate(dashboardBillsStreamProvider);
      ref.invalidate(upcomingBillsStreamProvider);
      ref.invalidate(workspaceTotalUnpaidBillsProvider);
      ref.invalidate(workspaceTotalUnpaidBillsByCurrencyProvider);

      final affectedBillIds = <String>{
        ?existing.expense.linkedBillRecordId,
        ?effectiveLinkedBillId,
      };
      for (final billId in affectedBillIds) {
        ref.invalidate(billPaymentHistoryStreamProvider(billId));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to update expense: $e',
              style: const TextStyle(color: Colors.white),
            ),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    final wasNewlyLinkedToBill = selectedBill != null &&
        effectiveLinkedBillId != existing.expense.linkedBillRecordId;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          wasNewlyLinkedToBill
              ? 'Linked "$title" to "${selectedBill.record.title}"'
              : 'Updated expense: $title',
          style: TextStyle(color: onPrimaryColor),
        ),
        backgroundColor: primaryColor,
      ),
    );
  }

  Future<void> _submit(
    List<RecordWithAsset> activeAssets,
    List<_ExpenseCategoryOption> categoryOptions,
    List<RecordWithBill> eligibleBills, {
    required bool hasLoadedAssets,
    required bool hasLoadedBills,
  }) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    final colorScheme = Theme.of(context).colorScheme;
    final primaryColor = colorScheme.primary;
    final onPrimaryColor = colorScheme.onPrimary;
    final repo = ref.read(expenseRepositoryProvider);
    final now = DateTime.now().toUtc();
    final title = _titleController.text.trim();
    final notes = _notesController.text.trim();

    final amountMinor = CurrencyFormatter.parseMajorToMinor(_amountController.text);
    if (amountMinor == null || amountMinor <= 0) {
      if (mounted) setState(() => _isSubmitting = false);
      return;
    }

    final selectedBill = _selectedBillRecordId == null
        ? null
        : eligibleBills.where((b) => b.record.id == _selectedBillRecordId).firstOrNull;
    final selectedAsset = _selectedAssetRecordId == null
        ? null
        : activeAssets.where((a) => a.record.id == _selectedAssetRecordId).firstOrNull;
    final effectiveLinkedAssetId =
        selectedAsset?.record.id ?? (hasLoadedAssets ? null : _selectedAssetRecordId);
    final canKeepOdometer = _expenseCategory == ExpenseCategory.maintenance.value &&
        (_isVehicleAsset(selectedAsset) ||
            (_isEditMode && !hasLoadedAssets && effectiveLinkedAssetId != null));
    final parsedOdometer =
        canKeepOdometer ? int.tryParse(_odometerController.text.trim()) : null;
    final matchedOption = categoryOptions.where((o) => o.value == _expenseCategory).firstOrNull;

    final existing = widget.existingItem;
    if (existing != null) {
      await _submitEdit(
        existing: existing,
        repo: repo,
        now: now,
        title: title,
        notes: notes,
        amountMinor: amountMinor,
        selectedBill: selectedBill,
        hasLoadedBills: hasLoadedBills,
        effectiveLinkedAssetId: effectiveLinkedAssetId,
        parsedOdometer: parsedOdometer,
        matchedOption: matchedOption,
        primaryColor: primaryColor,
        onPrimaryColor: onPrimaryColor,
      );
      return;
    }

    final recordId = const Uuid().v4();
    if (selectedBill != null) {
      try {
        await ref.read(billRepositoryProvider).markBillAsPaid(
              billRecordId: selectedBill.record.id,
              paidAt: DateTime.utc(
                _transactionDate.year,
                _transactionDate.month,
                _transactionDate.day,
              ),
              paymentMethod: _paymentMethod,
              amountMinor: amountMinor,
              expenseTitle: title,
              expenseDescription: notes.isNotEmpty ? notes : null,
              linkedAssetRecordId: effectiveLinkedAssetId,
              allowAdditionalPaymentWhenPaid: true,
            );
        ref.invalidate(activeRecordsStreamProvider);
        ref.invalidate(dashboardRecordsStreamProvider);
        ref.invalidate(activeBillsStreamProvider);
        ref.invalidate(dashboardBillsStreamProvider);
        ref.invalidate(upcomingBillsStreamProvider);
        ref.invalidate(workspaceTotalUnpaidBillsProvider);
        ref.invalidate(workspaceTotalUnpaidBillsByCurrencyProvider);
        ref.invalidate(activeExpensesStreamProvider);
        ref.invalidate(dashboardExpensesStreamProvider);
        ref.invalidate(workspaceTotalExpensesProvider);
        ref.invalidate(workspaceTotalExpensesByCurrencyProvider);
        ref.invalidate(billPaymentHistoryStreamProvider(selectedBill.record.id));
        final effectiveAssetId =
            effectiveLinkedAssetId ?? selectedBill.bill.linkedAssetRecordId;
        if (effectiveAssetId != null) {
          ref.invalidate(assetExpensesStreamProvider(effectiveAssetId));
          ref.invalidate(assetTotalExpensesProvider(effectiveAssetId));
          ref.invalidate(assetTotalExpensesByCurrencyProvider(effectiveAssetId));
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Failed to save expense: $e',
                style: const TextStyle(color: Colors.white),
              ),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
        }
        return;
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Logged payment under "${selectedBill.record.title}" (${CurrencyFormatter.formatMinor(amountMinor, currencyCode: CurrencyFormatter.normalizeCurrencyCode(selectedBill.bill.currencyCode))})',
            style: TextStyle(color: onPrimaryColor),
          ),
          backgroundColor: primaryColor,
        ),
      );
      return;
    }

    // 1. Persist the primary expense record first
    try {
      await repo.createExpenseRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: matchedOption?.subCategoryId,
          recordType: 'expense',
          title: title,
          description: notes.isNotEmpty ? notes : null,
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: recordId,
          amountMinor: amountMinor,
          currencyCode: AppConstants.defaultCurrency,
          transactionDate: _transactionDate,
          paymentMethod: _paymentMethod,
          expenseCategory: _expenseCategory,
          linkedAssetRecordId: effectiveLinkedAssetId,
          linkedTaskRecordId: widget.initialTaskRecordId,
          odometerReading: parsedOdometer,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Failed to save expense: $e',
              style: const TextStyle(color: Colors.white),
            ),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
      return;
    }

    // The expense stays logged even when scheduling is skipped or fails.
    bool scheduledPms = false;
    bool skippedPms = false;
    String? pmsScheduleError;
    final asset = selectedAsset?.asset;
    if (mounted &&
        asset != null &&
        parsedOdometer != null &&
        widget.initialTaskRecordId == null &&
        _expenseCategory == ExpenseCategory.maintenance.value) {
      try {
        final latestLog = await repo.getLatestMaintenanceAnchor(
          selectedAsset!.record.id,
          excludeExpenseRecordId: recordId,
        );
        final schedule = nextPmsForService(
          asset,
          parsedOdometer,
          _transactionDate,
          latestMaintenanceLog: latestLog,
        );
        if (schedule == null) {
          skippedPms = true;
        } else if (mounted && await _confirmPms(parsedOdometer, schedule) == true && mounted) {
          scheduledPms = await repo.scheduleNextPms(
            recordId,
            schedule,
            expectedAssetNextPmsOdometerTarget: asset.nextPmsOdometerTarget,
            expectedAssetNextPmsDueDate: asset.nextPmsDueDate,
            checkConcurrentAssetTargetChange: true,
          );
          skippedPms = !scheduledPms;
        }
      } catch (e) {
        pmsScheduleError = '$e';
      }
    }

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    if (pmsScheduleError != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Logged expense, but failed to schedule next PMS: $pmsScheduleError',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          scheduledPms
              ? 'Logged expense & scheduled next PMS for ${selectedAsset?.record.title}'
              : skippedPms
                  ? 'Maintenance logged. PMS schedule unchanged to keep the current targets.'
                  : 'Logged expense: $title (${CurrencyFormatter.formatMinor(amountMinor, currencyCode: AppConstants.defaultCurrency)})',
          style: TextStyle(color: onPrimaryColor),
        ),
        backgroundColor: primaryColor,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final assetsAsync = ref.watch(activeAssetsStreamProvider);
    final activeAssets = assetsAsync.value ?? <RecordWithAsset>[];
    final subCategoriesAsync = ref.watch(billsExpensesSubCategoriesStreamProvider);
    final subCategories = subCategoriesAsync.asData?.value ?? const <Category>[];
    final categoryOptions = _buildCategoryOptions(subCategories);
    final billsAsync = ref.watch(dashboardBillsStreamProvider);
    final allBills = billsAsync.asData?.value ?? const <RecordWithBill>[];
    final existingLinkedBillId = widget.existingItem?.expense.linkedBillRecordId;
    final eligibleBills = allBills.where((b) {
      if (!b.bill.isPaused && !b.bill.isCancelled) return true;
      return existingLinkedBillId != null && b.record.id == existingLinkedBillId;
    }).toList();
    final selectedBill = _selectedBillRecordId == null
        ? null
        : eligibleBills.where((b) => b.record.id == _selectedBillRecordId).firstOrNull;
    final effectiveCurrency = selectedBill != null
        ? CurrencyFormatter.normalizeCurrencyCode(selectedBill.bill.currencyCode)
        : _isEditMode
            ? CurrencyFormatter.normalizeCurrencyCode(widget.existingItem!.expense.currencyCode)
            : AppConstants.defaultCurrency;

    final selectedAsset = _selectedAssetRecordId == null
        ? null
        : activeAssets.where((a) => a.record.id == _selectedAssetRecordId).firstOrNull;
    final showOdometer =
        _expenseCategory == ExpenseCategory.maintenance.value && _isVehicleAsset(selectedAsset);
    final isMaintenance = _isMaintenanceMode ||
        (_isEditMode &&
            _expenseCategory == ExpenseCategory.maintenance.value &&
            (widget.prioritizeAssetLink || _selectedAssetRecordId != null));
    final headerTitle = _isEditMode
        ? (isMaintenance ? 'Edit maintenance' : 'Edit expense')
        : (isMaintenance ? 'Log maintenance' : 'Log expense');
    final primaryButtonLabel = _isEditMode
        ? 'Save changes'
        : (isMaintenance ? 'Save maintenance' : 'Save expense');
    final selectedCategoryOption = categoryOptions
        .where((o) => o.value == _expenseCategory)
        .firstOrNull;
    final selectedCategoryLabel =
        selectedCategoryOption?.label ?? _expenseCategory;
    final selectedCategoryDescription = _descriptionForCategory(
      _expenseCategory,
      selectedCategoryLabel,
    );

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
                    Expanded(
                      child: Text(
                        headerTitle,
                        style: AppTypography.sectionTitle.copyWith(color: context.textPrimary),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: context.textPrimary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (isMaintenance) ...[
                  DropdownButtonFormField<String?>(
                    key: const Key('maintenance_asset_dropdown'),
                    isExpanded: true,
                    dropdownColor: context.surfaceCard,
                    initialValue: selectedAsset?.record.id,
                    decoration: InputDecoration(
                      labelText: 'Asset (required)',
                      filled: true,
                      fillColor: context.surfaceContainerLow,
                    ),
                    items: activeAssets.map((a) {
                      return DropdownMenuItem<String?>(
                        value: a.record.id,
                        child: Text(
                          a.record.title,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.textPrimary),
                        ),
                      );
                    }).toList(),
                    onChanged: (val) => setState(() => _selectedAssetRecordId = val),
                    validator: (val) {
                      if (activeAssets.isNotEmpty && val == null) {
                        return 'Asset is required';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: _titleController,
                  style: TextStyle(color: context.textPrimary),
                  decoration: InputDecoration(
                    labelText: isMaintenance
                        ? 'What was done (required)'
                        : 'Title (required)',
                    hintText: isMaintenance
                        ? 'e.g. Engine oil'
                        : 'e.g. Beefsilog',
                    filled: true,
                    fillColor: context.surfaceContainerLow,
                  ),
                  autofocus: !_isEditMode,
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Title is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _amountController,
                        style: TextStyle(color: context.textPrimary),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: const [ThousandsSeparatorInputFormatter()],
                        decoration: InputDecoration(
                          labelText: isMaintenance
                              ? 'Cost in $effectiveCurrency (required)'
                              : 'Amount in $effectiveCurrency (required)',
                          hintText: '0.00',
                          filled: true,
                          fillColor: context.surfaceContainerLow,
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Amount is required';
                          }
                          final parsedMinor = CurrencyFormatter.parseMajorToMinor(val);
                          if (parsedMinor == null || parsedMinor <= 0) {
                            return 'Enter a positive amount';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: InkWell(
                        onTap: () => _pickDate(context),
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Date',
                            filled: true,
                            fillColor: context.surfaceContainerLow,
                          ),
                          child: Text(
                            _formatDate(_transactionDate),
                            style: AppTypography.bodyPrimary.copyWith(color: context.textPrimary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (!isMaintenance) ...[
                  const SizedBox(height: 12),
                  InkWell(
                    key: const Key('expense_category_dropdown'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _showCategoryPickerSheet(context, categoryOptions),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Category',
                        filled: true,
                        fillColor: context.surfaceContainerLow,
                        suffixIcon: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: context.textSecondary,
                        ),
                      ),
                      child: Text(
                        selectedCategoryLabel,
                        style: AppTypography.bodyPrimary.copyWith(color: context.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      selectedCategoryDescription,
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (subCategoriesAsync.hasError) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Custom categories unavailable: ${subCategoriesAsync.error}',
                      style: AppTypography.caption.copyWith(color: AppColors.statusDangerStroke),
                    ),
                  ],
                ],
                if (showOdometer) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _odometerController,
                    style: TextStyle(color: context.textPrimary),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: 'Odometer in km',
                      hintText: selectedAsset?.asset?.odometerReading != null
                          ? 'Last reading: ${_formatIntWithCommas(selectedAsset!.asset!.odometerReading!)}'
                          : 'e.g. 15200',
                      helperText: 'Used to schedule the next PMS',
                      filled: true,
                      fillColor: context.surfaceContainerLow,
                    ),
                    validator: (val) {
                      final trimmed = val?.trim() ?? '';
                      if (trimmed.isEmpty) return null;
                      final parsed = int.tryParse(trimmed);
                      if (parsed == null || parsed < 0) {
                        return 'Enter a valid whole number';
                      }
                      return null;
                    },
                  ),
                ],
                const SizedBox(height: 12),
                _buildMoreDetailsDrawer(
                  context,
                  isMaintenance: isMaintenance,
                  eligibleBills: eligibleBills,
                  selectedBill: selectedBill,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  height: 50,
                  child: FilledButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => _submit(
                              activeAssets,
                              categoryOptions,
                              eligibleBills,
                              hasLoadedAssets: assetsAsync.hasValue,
                              hasLoadedBills: billsAsync.hasValue,
                            ),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Text(primaryButtonLabel),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMoreDetailsDrawer(
    BuildContext context, {
    required bool isMaintenance,
    required List<RecordWithBill> eligibleBills,
    required RecordWithBill? selectedBill,
  }) {
    final hasExtraData = _notesController.text.trim().isNotEmpty ||
        (_paymentMethod != null && _paymentMethod != 'card') ||
        (!isMaintenance && _selectedAssetRecordId != null) ||
        _selectedBillRecordId != null;
    final paymentMethodItems = <DropdownMenuItem<String>>[
      for (final method in _standardPaymentMethods)
        DropdownMenuItem(
          value: method.value,
          child: Text(method.label, style: TextStyle(color: context.textPrimary)),
        ),
      if (_paymentMethod != null &&
          !_standardPaymentMethods.any((m) => m.value == _paymentMethod))
        DropdownMenuItem(
          value: _paymentMethod,
          child: Text(_paymentMethod!, style: TextStyle(color: context.textPrimary)),
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('expense_more_details_toggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _isMoreDetailsExpanded = !_isMoreDetailsExpanded),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 17, color: context.brandAccent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Payment method and notes',
                        style: AppTypography.cardTitle.copyWith(
                          fontSize: 13,
                          color: context.textPrimary,
                        ),
                      ),
                    ),
                    if (hasExtraData) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: context.brandAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Icon(
                      _isMoreDetailsExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: context.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_isMoreDetailsExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 4),
                  DropdownButtonFormField<String>(
                    key: const Key('expense_payment_method_dropdown'),
                    isExpanded: true,
                    dropdownColor: context.surfaceCard,
                    initialValue: _paymentMethod,
                    decoration: InputDecoration(
                      labelText: 'Payment Method',
                      filled: true,
                      fillColor: context.surfaceCard,
                    ),
                    items: paymentMethodItems,
                    onChanged: (val) => setState(() => _paymentMethod = val),
                  ),
                  if (!isMaintenance) ...[
                    const SizedBox(height: 10),
                    AssetPickerTile(
                      selectedAssetRecordId: _selectedAssetRecordId,
                      noneLabel: 'None (General Expense)',
                      onAssetChanged: (id) => setState(() => _selectedAssetRecordId = id),
                    ),
                  ],
                  if (!isMaintenance &&
                      (_isBillRelatedCategory || _selectedBillRecordId != null)) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      key: const Key('expense_link_bill_dropdown'),
                      isExpanded: true,
                      dropdownColor: context.surfaceCard,
                      initialValue: selectedBill?.record.id,
                      decoration: InputDecoration(
                        labelText: 'Link to Bill / Subscription (Optional)',
                        filled: true,
                        fillColor: context.surfaceCard,
                      ),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            'None (Standalone Expense)',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.textPrimary),
                          ),
                        ),
                        for (final b in eligibleBills)
                          DropdownMenuItem<String?>(
                            value: b.record.id,
                            child: Text(
                              '${b.record.title} (${(b.bill.isPastDue && b.bill.paymentStatus != BillPaymentStatus.paid.value && !b.bill.isPaused && !b.bill.isCancelled) ? 'OVERDUE' : b.bill.paymentStatus.toUpperCase()})',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: context.textPrimary),
                            ),
                          ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _selectedBillRecordId = val;
                          if (val != null) {
                            final picked =
                                eligibleBills.where((b) => b.record.id == val).firstOrNull;
                            if (picked != null) {
                              if (_titleController.text.trim().isEmpty) {
                                _titleController.text = 'Paid: ${picked.record.title}';
                              }
                              if (_amountController.text.trim().isEmpty &&
                                  picked.bill.amountDueMinor > 0) {
                                _amountController.text = CurrencyFormatter.formatMinorNumber(
                                  picked.bill.amountDueMinor,
                                );
                              }
                            }
                          }
                        });
                      },
                    ),
                    if (!_isEditMode && selectedBill == null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: context.surfaceCard,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: context.borderSubtle),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Need a due date or recurring tracking?',
                                style: AppTypography.caption.copyWith(color: context.textSecondary),
                              ),
                            ),
                            TextButton(
                              key: const Key('expense_switch_to_bill_button'),
                              style: TextButton.styleFrom(
                                foregroundColor: context.brandAccent,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () {
                                final navigator = Navigator.of(context);
                                final parentContext = navigator.context;
                                final initialUtilityType =
                                    _expenseCategory == ExpenseCategory.subscription.value
                                        ? UtilityType.subscription.value
                                        : UtilityType.electricity.value;
                                final trimmedTitle = _titleController.text.trim();
                                final trimmedAmount = _amountController.text.trim();
                                final assetId = _selectedAssetRecordId;
                                navigator.pop();
                                showModalBottomSheet<bool>(
                                  context: parentContext,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (_) => AddBillSheet(
                                    initialUtilityType: initialUtilityType,
                                    initialTitle: trimmedTitle.isEmpty ? null : trimmedTitle,
                                    initialAmountText:
                                        trimmedAmount.isEmpty ? null : trimmedAmount,
                                    initialAssetRecordId: assetId,
                                  ),
                                );
                              },
                              child: const Text('Add as Bill'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _notesController,
                    style: TextStyle(color: context.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Notes / Description (Optional)',
                      hintText: 'Warranty status, technician details, invoice notes...',
                      filled: true,
                      fillColor: context.surfaceCard,
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
