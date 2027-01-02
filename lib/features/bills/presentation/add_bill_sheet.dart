import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../categories/domain/category.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/asset_picker_sheet.dart';
import '../../records/presentation/widgets/record_section_card.dart';
import '../domain/bill_item.dart';

const List<String> _availableCurrencies = [
  'PHP', 'USD', 'EUR', 'JPY', 'GBP', 'SGD', 'AUD', 'CAD',
];

class _BillTypeOption {
  final String value;
  final String label;
  final IconData icon;
  final String? subCategoryId;

  const _BillTypeOption({
    required this.value,
    required this.label,
    required this.icon,
    this.subCategoryId,
  });
}

class AddBillSheet extends ConsumerStatefulWidget {
  final RecordWithBill? existingItem;
  final String? initialAssetRecordId;
  final String? initialUtilityType;
  final String? initialTitle;
  final String? initialAmountText;

  const AddBillSheet({
    super.key,
    this.existingItem,
    this.initialAssetRecordId,
    this.initialUtilityType,
    this.initialTitle,
    this.initialAmountText,
  });

  @override
  ConsumerState<AddBillSheet> createState() => _AddBillSheetState();
}

class _AddBillSheetState extends ConsumerState<AddBillSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _providerController = TextEditingController();
  final _accountController = TextEditingController();
  final _amountDueController = TextEditingController();
  final _notesController = TextEditingController();

  late String _utilityType;
  late BillRecurrenceCycle _recurrenceCycle;
  late bool _autoLogPayment;
  late bool _taskReminderEnabled;
  late int _taskReminderDaysBefore;
  String _selectedCurrency = AppConstants.defaultCurrency;
  DateTime? _dueDate;
  DateTime? _billingPeriodStart;
  DateTime? _billingPeriodEnd;
  String? _selectedAssetRecordId;
  bool _isMoreDetailsExpanded = false;
  bool _isSubmitting = false;

  static const List<String> _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  bool get _isEditMode => widget.existingItem != null;

  String _formatDate(DateTime dt) =>
      '${_monthNames[dt.month - 1]} ${dt.day}, ${dt.year}';

  @override
  void initState() {
    super.initState();
    final existing = widget.existingItem;
    if (existing != null) {
      final rec = existing.record;
      final bill = existing.bill;
      _titleController.text = rec.title;
      _providerController.text = bill.providerName ?? '';
      _accountController.text = bill.accountNumber ?? '';
      _amountDueController.text = CurrencyFormatter.formatMinorNumber(bill.amountDueMinor);
      _notesController.text = rec.description ?? '';
      _selectedCurrency = CurrencyFormatter.normalizeCurrencyCode(bill.currencyCode);
      _utilityType = bill.utilityType;
      _recurrenceCycle = bill.recurrenceCycleEnum;
      _autoLogPayment = bill.isCancelled ? false : bill.autoLogPayment;
      _taskReminderEnabled = bill.taskReminderEnabled;
      _taskReminderDaysBefore = bill.taskReminderDaysBefore;
      _dueDate = bill.dueDate != null
          ? DateTime(bill.dueDate!.year, bill.dueDate!.month, bill.dueDate!.day)
          : null;
      _billingPeriodStart = bill.billingPeriodStart != null
          ? DateTime(
              bill.billingPeriodStart!.year,
              bill.billingPeriodStart!.month,
              bill.billingPeriodStart!.day,
            )
          : null;
      _billingPeriodEnd = bill.billingPeriodEnd != null
          ? DateTime(
              bill.billingPeriodEnd!.year,
              bill.billingPeriodEnd!.month,
              bill.billingPeriodEnd!.day,
            )
          : null;
      _selectedAssetRecordId = bill.linkedAssetRecordId;
      _isMoreDetailsExpanded =
          (bill.providerName?.trim().isNotEmpty ?? false) ||
          (bill.accountNumber?.trim().isNotEmpty ?? false) ||
          bill.billingPeriodStart != null ||
          bill.billingPeriodEnd != null ||
          bill.linkedAssetRecordId != null ||
          (rec.description?.trim().isNotEmpty ?? false);
    } else {
      _utilityType = widget.initialUtilityType ?? UtilityType.electricity.value;
      final isInitialSubscription =
          _utilityType.trim().toLowerCase() == UtilityType.subscription.value;
      _recurrenceCycle =
          isInitialSubscription ? BillRecurrenceCycle.monthly : BillRecurrenceCycle.none;
      _autoLogPayment = isInitialSubscription;
      _taskReminderEnabled = true;
      _taskReminderDaysBefore = 5;
      _dueDate = DateTime.now().add(const Duration(days: 7));
      _selectedAssetRecordId = widget.initialAssetRecordId;
      _isMoreDetailsExpanded = widget.initialAssetRecordId != null;
      if (widget.initialTitle != null && widget.initialTitle!.trim().isNotEmpty) {
        _titleController.text = widget.initialTitle!.trim();
      }
      if (widget.initialAmountText != null && widget.initialAmountText!.trim().isNotEmpty) {
        _amountDueController.text = widget.initialAmountText!.trim();
      }
    }
  }

  bool get _isDueDateOverdue {
    final due = _dueDate;
    if (due == null) return false;
    final now = DateTime.now();
    return DateTime.utc(due.year, due.month, due.day)
        .isBefore(DateTime.utc(now.year, now.month, now.day));
  }

  DateTime _calendarDate(DateTime dt) => DateTime.utc(dt.year, dt.month, dt.day);

  bool get _hasInvalidBillingPeriod =>
      _billingPeriodStart != null &&
      _billingPeriodEnd != null &&
      _calendarDate(_billingPeriodStart!).isAfter(_calendarDate(_billingPeriodEnd!));

  bool get _isEditingCancelledRecurring {
    final existing = widget.existingItem;
    return existing != null &&
        existing.bill.isCancelled &&
        _recurrenceCycle != BillRecurrenceCycle.none;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _providerController.dispose();
    _accountController.dispose();
    _amountDueController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  String? _matchBuiltInBillSubCategoryId(UtilityType type, List<Category> subCategories) {
    final valueLower = type.value.toLowerCase();
    final labelLower = type.label.toLowerCase();
    for (final sub in subCategories) {
      final subLower = sub.name.trim().toLowerCase();
      if (subLower == valueLower || subLower == labelLower) {
        return sub.id;
      }
    }
    if (type == UtilityType.subscription) {
      return subCategories.where((s) => s.id == 'cat-sub-subscription').firstOrNull?.id;
    }
    return null;
  }

  List<_BillTypeOption> _buildTypeOptions(List<Category> subCategories) {
    final options = <_BillTypeOption>[
      for (final type in UtilityType.values)
        _BillTypeOption(
          value: type.value,
          label: type.label,
          icon: type.icon,
          subCategoryId: _matchBuiltInBillSubCategoryId(type, subCategories),
        ),
    ];

    final seenNormalized = <String>{
      for (final opt in options) opt.value.toLowerCase(),
      for (final opt in options) opt.label.toLowerCase(),
    };

    for (final sub in subCategories) {
      final normalizedName = sub.name.trim().toLowerCase();
      if (normalizedName.isEmpty || seenNormalized.contains(normalizedName)) {
        continue;
      }
      // Skip default unrenamed "Bill" since specific utility types cover bills
      if (sub.id == 'cat-sub-bill' && normalizedName == 'bill') continue;
      seenNormalized.add(normalizedName);
      options.add(
        _BillTypeOption(
          value: sub.name.trim(),
          label: sub.name.trim(),
          icon: categoryIconFromKey(sub.iconKey),
          subCategoryId: sub.id,
        ),
      );
    }

    if (!options.any((opt) => opt.value == _utilityType)) {
      options.add(
        _BillTypeOption(
          value: _utilityType,
          label: _utilityType,
          icon: Icons.receipt_long_outlined,
        ),
      );
    }

    return options;
  }

  Future<void> _pickDueDate(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = _dueDate != null
        ? DateTime(_dueDate!.year, _dueDate!.month, _dueDate!.day)
        : today;
    final defaultFirst = DateTime(2000);
    final defaultLast = today.add(const Duration(days: 730));
    final firstDate = initial.isBefore(defaultFirst) ? initial : defaultFirst;
    final lastDate = initial.isAfter(defaultLast) ? initial : defaultLast;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null && mounted) {
      setState(() => _dueDate = picked);
    }
  }

  Future<void> _pickBillingPeriod(BuildContext context, {required bool isStart}) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rawInitial = isStart
        ? (_billingPeriodStart ?? today.subtract(const Duration(days: 30)))
        : (_billingPeriodEnd ?? today);
    final initialDate = DateTime(rawInitial.year, rawInitial.month, rawInitial.day);
    final defaultFirst = DateTime(2000);
    final defaultLast = today.add(const Duration(days: 365));
    final firstDate = initialDate.isBefore(defaultFirst) ? initialDate : defaultFirst;
    final lastDate = initialDate.isAfter(defaultLast) ? initialDate : defaultLast;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (picked != null && mounted) {
      setState(() {
        if (isStart) {
          _billingPeriodStart = picked;
        } else {
          _billingPeriodEnd = picked;
        }
      });
    }
  }

  void _invalidateBillAndExpenseProviders({String? billRecordId}) {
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
    if (billRecordId != null) {
      ref.invalidate(billPaymentHistoryStreamProvider(billRecordId));
    }
  }

  Future<void> _submit(List<_BillTypeOption> options) async {
    if (!_formKey.currentState!.validate()) return;
    if (_hasInvalidBillingPeriod) {
      setState(() => _isMoreDetailsExpanded = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Billing period start cannot be after period end.'),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final repo = ref.read(billRepositoryProvider);
      final now = DateTime.now().toUtc();
      final title = _titleController.text.trim();
      final provider = _providerController.text.trim();
      final account = _accountController.text.trim();
      final notes = _notesController.text.trim();

      final amountMinor = CurrencyFormatter.parseMajorToMinor(_amountDueController.text);
      if (amountMinor == null || amountMinor <= 0) {
        if (mounted) setState(() => _isSubmitting = false);
        return;
      }
      final matchedOption = options.where((o) => o.value == _utilityType).firstOrNull;

      final isRecurring = _recurrenceCycle != BillRecurrenceCycle.none;
      final shouldAutoLog = isRecurring && _dueDate != null && _autoLogPayment;

      final existing = widget.existingItem;
      if (existing != null) {
        var effectivePaymentStatus = existing.bill.paymentStatus;
        if (isRecurring &&
            effectivePaymentStatus == BillPaymentStatus.paid.value) {
          effectivePaymentStatus = BillPaymentStatus.unpaid.value;
        } else if (!isRecurring &&
            (effectivePaymentStatus == BillPaymentStatus.paused.value ||
                effectivePaymentStatus == BillPaymentStatus.cancelled.value)) {
          effectivePaymentStatus = BillPaymentStatus.unpaid.value;
        }
        final effectiveAutoLog = isRecurring &&
            _dueDate != null &&
            effectivePaymentStatus != BillPaymentStatus.cancelled.value &&
            _autoLogPayment;
        final isActiveBill =
            effectivePaymentStatus != BillPaymentStatus.paused.value &&
            effectivePaymentStatus != BillPaymentStatus.cancelled.value;
        final resolvedCategoryId = matchedOption?.subCategoryId ??
            (_utilityType == existing.bill.utilityType
                ? existing.record.categoryId
                : null);

        await repo.updateBillRecord(
          record: Record(
            id: existing.record.id,
            workspaceId: existing.record.workspaceId,
            categoryId: resolvedCategoryId,
            recordType: 'bill',
            title: title,
            description: notes.isNotEmpty ? notes : null,
            status: existing.record.status,
            createdAt: existing.record.createdAt,
            updatedAt: now,
            archivedAt: existing.record.archivedAt,
            deletedAt: existing.record.deletedAt,
          ),
          bill: BillItem(
            recordId: existing.record.id,
            utilityType: _utilityType,
            providerName: provider.isNotEmpty ? provider : null,
            accountNumber: account.isNotEmpty ? account : null,
            billingPeriodStart: _billingPeriodStart,
            billingPeriodEnd: _billingPeriodEnd,
            dueDate: _dueDate,
            amountDueMinor: amountMinor,
            currencyCode: _selectedCurrency,
            paymentStatus: effectivePaymentStatus,
            paidAt: existing.bill.paidAt,
            recurrenceCycle:
                isRecurring ? _recurrenceCycle.value : null,
            autoLogPayment: effectiveAutoLog,
            taskReminderEnabled: _taskReminderEnabled,
            taskReminderDaysBefore: _taskReminderDaysBefore,
            linkedAssetRecordId: _selectedAssetRecordId,
            linkedExpenseRecordId: existing.bill.linkedExpenseRecordId,
          ),
        );

        if (isRecurring &&
            isActiveBill &&
            !existing.bill.isCancelled &&
            (effectiveAutoLog || _taskReminderEnabled)) {
          await repo.processDueSubscriptions(existing.record.workspaceId);
        }
        _invalidateBillAndExpenseProviders(billRecordId: existing.record.id);

        if (mounted) {
          final messenger = ScaffoldMessenger.of(context);
          Navigator.of(context).pop(true);
          messenger.showSnackBar(
            SnackBar(content: Text('Updated bill: $title')),
          );
        }
        return;
      }

      final recordId = const Uuid().v4();
      await repo.createBillRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: matchedOption?.subCategoryId,
          recordType: 'bill',
          title: title,
          description: notes.isNotEmpty ? notes : null,
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: recordId,
          utilityType: _utilityType,
          providerName: provider.isNotEmpty ? provider : null,
          accountNumber: account.isNotEmpty ? account : null,
          billingPeriodStart: _billingPeriodStart,
          billingPeriodEnd: _billingPeriodEnd,
          dueDate: _dueDate,
          amountDueMinor: amountMinor,
          currencyCode: _selectedCurrency,
          paymentStatus: BillPaymentStatus.unpaid.value,
          recurrenceCycle:
              _recurrenceCycle == BillRecurrenceCycle.none ? null : _recurrenceCycle.value,
          autoLogPayment: shouldAutoLog,
          taskReminderEnabled: _taskReminderEnabled,
          taskReminderDaysBefore: _taskReminderDaysBefore,
          linkedAssetRecordId: _selectedAssetRecordId,
        ),
      );

      if (isRecurring && (shouldAutoLog || _taskReminderEnabled)) {
        final loggedCount =
            await repo.processDueSubscriptions(AppConstants.defaultWorkspaceId);
        if (loggedCount > 0) {
          _invalidateBillAndExpenseProviders();
        }
      }

      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop(true);
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Added bill: $title (${CurrencyFormatter.formatMinor(amountMinor, currencyCode: _selectedCurrency)})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save bill: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sheetBg = Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard;
    final subCategoriesAsync = ref.watch(billsExpensesSubCategoriesStreamProvider);
    final subCategories = subCategoriesAsync.asData?.value ?? const <Category>[];
    final typeOptions = _buildTypeOptions(subCategories);
    final currencyOptions = _availableCurrencies.contains(_selectedCurrency)
        ? _availableCurrencies
        : [..._availableCurrencies, _selectedCurrency];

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
                        _isEditMode ? 'Edit bill' : 'Add bill or subscription',
                        style: AppTypography.sectionTitle.copyWith(color: context.textPrimary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Field 1: Title
                TextFormField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Title (required)',
                    hintText: 'e.g. Meralco bill, January',
                  ),
                  autofocus: !_isEditMode,
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Bill title is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // Field 2: Amount due + Due date (2-column Row)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        key: const Key('bill_amount_due_field'),
                        controller: _amountDueController,
                        inputFormatters: const [ThousandsSeparatorInputFormatter()],
                        decoration: InputDecoration(
                          labelText: 'Amount due in $_selectedCurrency (required)',
                          hintText: '0.00',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Amount is required';
                          }
                          final parsedMinor = CurrencyFormatter.parseMajorToMinor(val);
                          if (parsedMinor == null || parsedMinor <= 0) {
                            return 'Enter valid amount';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: InkWell(
                        onTap: () => _pickDueDate(context),
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Due date',
                            filled: true,
                            fillColor: context.surfaceContainerLow,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _dueDate == null ? 'Select date' : _formatDate(_dueDate!),
                                  style: AppTypography.bodyPrimary.copyWith(
                                    color: _dueDate == null
                                        ? context.textSecondary
                                        : context.textPrimary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (_isDueDateOverdue) ...[
                                const SizedBox(width: 4),
                                Container(
                                  key: const Key('bill_due_date_overdue_badge'),
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: context.isDarkMode
                                        ? AppColors.statusDangerStroke.withValues(alpha: 0.22)
                                        : AppColors.statusDangerFill,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Overdue',
                                    style: AppTypography.badge.copyWith(
                                      fontSize: 10,
                                      color: context.isDarkMode
                                          ? AppColors.statusDangerStroke
                                          : AppColors.statusDangerText,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Field 3: Type + Repeats (2-column Row)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const Key('bill_type_dropdown'),
                        isExpanded: true,
                        initialValue: _utilityType,
                        decoration: const InputDecoration(labelText: 'Type'),
                        items: typeOptions.map((option) {
                          return DropdownMenuItem<String>(
                            value: option.value,
                            child: Row(
                              children: [
                                Icon(option.icon, size: 16, color: context.brandAccent),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    option.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _utilityType = val;
                            if (val.trim().toLowerCase() == UtilityType.subscription.value &&
                                _recurrenceCycle == BillRecurrenceCycle.none) {
                              _recurrenceCycle = BillRecurrenceCycle.monthly;
                              _autoLogPayment = !(widget.existingItem?.bill.isCancelled ?? false);
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<BillRecurrenceCycle>(
                        key: const Key('bill_recurrence_dropdown'),
                        isExpanded: true,
                        initialValue: _recurrenceCycle,
                        decoration: const InputDecoration(labelText: 'Repeats'),
                        items: BillRecurrenceCycle.values.map((cycle) {
                          return DropdownMenuItem<BillRecurrenceCycle>(
                            value: cycle,
                            child: Text(cycle.label, overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _recurrenceCycle = val;
                            if (val == BillRecurrenceCycle.none) {
                              _autoLogPayment = false;
                            }
                          });
                        },
                      ),
                    ),
                  ],
                ),
                if (subCategoriesAsync.hasError) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Custom categories unavailable: ${subCategoriesAsync.error}',
                    style: AppTypography.caption.copyWith(color: AppColors.statusDangerStroke),
                  ),
                ],
                if (_recurrenceCycle.isRecurring) ...[
                  const SizedBox(height: 10),
                  _buildAutoLogToggleCard(context),
                  const SizedBox(height: 10),
                  _buildTaskReminderCard(context),
                ],
                const SizedBox(height: 12),

                // Collapsible Billing details and notes
                _buildBillingDetailsDrawer(context, currencyOptions),
                const SizedBox(height: 20),

                // Save Button
                SizedBox(
                  height: 50,
                  child: FilledButton(
                    onPressed: _isSubmitting ? null : () => _submit(typeOptions),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(_isEditMode ? 'Save changes' : 'Save bill'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAutoLogToggleCard(BuildContext context) {
    final isCancelled = _isEditingCancelledRecurring;
    final canAutoLog = _dueDate != null && !isCancelled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Auto-log payments',
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 13,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isCancelled
                      ? 'Cancelled subscriptions cannot auto-log. Resume it first to re-enable auto-log.'
                      : canAutoLog
                          ? 'Automatically logs each cycle on its renewal date and advances to the next cycle.'
                          : 'Select a due date to enable automatic logging.',
                  style: AppTypography.caption.copyWith(color: context.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            key: const Key('bill_auto_log_switch'),
            value: canAutoLog && _autoLogPayment,
            onChanged: canAutoLog ? (val) => setState(() => _autoLogPayment = val) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildTaskReminderCard(BuildContext context) {
    const leadDayOptions = [1, 3, 5, 7];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Remind in Tasks before due date',
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 13,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Creates a linked task in Tasks & Cadence ahead of each renewal.',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                key: const Key('bill_task_reminder_switch'),
                value: _taskReminderEnabled,
                onChanged: (val) => setState(() => _taskReminderEnabled = val),
              ),
            ],
          ),
          if (_taskReminderEnabled) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: leadDayOptions.map((days) {
                final selected = _taskReminderDaysBefore == days;
                return ChoiceChip(
                  key: Key('bill_task_reminder_days_$days'),
                  label: Text('$days ${days == 1 ? 'day' : 'days'} before'),
                  selected: selected,
                  onSelected: (_) => setState(() => _taskReminderDaysBefore = days),
                  labelStyle: AppTypography.caption.copyWith(
                    color: selected ? AppColors.brandOnPrimary : context.textPrimary,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  selectedColor:
                      context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  backgroundColor: context.surfaceCard,
                  side: BorderSide(
                    color: selected
                        ? (context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary)
                        : context.borderSubtle,
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBillingDetailsDrawer(
    BuildContext context,
    List<String> currencyOptions,
  ) {
    final hasExtraData = _providerController.text.trim().isNotEmpty ||
        _accountController.text.trim().isNotEmpty ||
        _billingPeriodStart != null ||
        _billingPeriodEnd != null ||
        _selectedAssetRecordId != null ||
        _notesController.text.trim().isNotEmpty ||
        _selectedCurrency != AppConstants.defaultCurrency;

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
            key: const Key('bill_more_details_toggle'),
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
                        'Billing details and notes',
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
                    key: const Key('bill_currency_dropdown'),
                    initialValue: _selectedCurrency,
                    decoration: InputDecoration(
                      labelText: 'Currency',
                      filled: true,
                      fillColor: context.surfaceCard,
                    ),
                    isExpanded: true,
                    items: currencyOptions.map((c) {
                      return DropdownMenuItem(value: c, child: Text(c));
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _selectedCurrency = val);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _providerController,
                          decoration: InputDecoration(
                            labelText: 'Provider / Issuer',
                            hintText: 'e.g. Meralco, PLDT',
                            filled: true,
                            fillColor: context.surfaceCard,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _accountController,
                          decoration: InputDecoration(
                            labelText: 'Account / Ref No.',
                            hintText: 'e.g. 1029384756',
                            filled: true,
                            fillColor: context.surfaceCard,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildBillingPeriodRow(context),
                  const SizedBox(height: 10),
                  AssetPickerTile(
                    selectedAssetRecordId: _selectedAssetRecordId,
                    noneLabel: 'None (General Household Bill)',
                    onAssetChanged: (id) => setState(() => _selectedAssetRecordId = id),
                  ),
                  TextFormField(
                    controller: _notesController,
                    decoration: InputDecoration(
                      labelText: 'Notes / Payment Instructions',
                      hintText: 'e.g. Disconnection warning if unpaid by due date',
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

  Widget _buildBillingPeriodRow(BuildContext context) {
    final isInvalid = _hasInvalidBillingPeriod;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildPeriodCard(
                context: context,
                cardKey: const Key('billing_period_start_card'),
                date: _billingPeriodStart,
                placeholder: 'Period Start',
                hasError: isInvalid,
                onTap: () => _pickBillingPeriod(context, isStart: true),
                onClear: () => setState(() => _billingPeriodStart = null),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildPeriodCard(
                context: context,
                cardKey: const Key('billing_period_end_card'),
                date: _billingPeriodEnd,
                placeholder: 'Period End',
                hasError: isInvalid,
                onTap: () => _pickBillingPeriod(context, isStart: false),
                onClear: () => setState(() => _billingPeriodEnd = null),
              ),
            ),
          ],
        ),
        if (isInvalid) ...[
          const SizedBox(height: 6),
          Text(
            'Period start date cannot be after period end date.',
            key: const Key('bill_period_error'),
            style: AppTypography.caption.copyWith(
              color: context.isDarkMode
                  ? AppColors.statusDangerStroke
                  : AppColors.statusDangerText,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPeriodCard({
    required BuildContext context,
    required Key cardKey,
    required DateTime? date,
    required String placeholder,
    required VoidCallback onTap,
    required VoidCallback onClear,
    bool hasError = false,
  }) {
    return InkWell(
      key: cardKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: context.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hasError ? AppColors.statusDangerStroke : context.borderSubtle,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.date_range_outlined, size: 16, color: context.brandAccent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                date == null ? placeholder : '${date.month}/${date.day}/${date.year}',
                style: AppTypography.caption.copyWith(
                  color: date == null ? context.textSecondary : context.textPrimary,
                  fontWeight: date == null ? FontWeight.normal : FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (date != null)
              GestureDetector(
                onTap: onClear,
                child: Icon(Icons.close, size: 14, color: context.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}
