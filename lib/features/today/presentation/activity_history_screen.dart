import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../bills/domain/bill_item.dart';
import '../../bills/presentation/bill_detail_sheet.dart';
import '../../expenses/domain/date_range_filter.dart';
import '../../expenses/domain/expense_item.dart';
import '../../expenses/presentation/expense_detail_sheet.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/records_screen.dart';
import '../../tasks/domain/task_item.dart';
import '../../tasks/presentation/tasks_screen.dart';
import '../../vault/domain/document_item.dart';
import '../../vault/presentation/vault_screen.dart';

const List<String> _monthsFull = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _monthsShort = [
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

/// Category filters available on [ActivityHistoryScreen].
enum ActivityHistoryFilter {
  all('All'),
  transactions('Transactions'),
  bills('Bills'),
  tasks('Tasks'),
  assets('Assets'),
  documents('Documents');

  final String label;

  const ActivityHistoryFilter(this.label);
}

/// Complete chronological history of all workspace records and financial transactions.
class ActivityHistoryScreen extends ConsumerStatefulWidget {
  final ActivityHistoryFilter initialFilter;
  final DateRangeFilter? initialDateRange;
  final DateTime? referenceDate;

  const ActivityHistoryScreen({
    super.key,
    this.initialFilter = ActivityHistoryFilter.all,
    this.initialDateRange,
    this.referenceDate,
  });

  @override
  ConsumerState<ActivityHistoryScreen> createState() => _ActivityHistoryScreenState();
}

class _ActivityHistoryScreenState extends ConsumerState<ActivityHistoryScreen> {
  late ActivityHistoryFilter _selectedFilter;
  late DateRangeFilter _selectedDateRange;
  bool _hasSwitchedFromInitial = false;
  late final TextEditingController _searchController;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _selectedFilter = widget.initialFilter;
    _selectedDateRange = widget.initialDateRange ?? const DateRangeFilter.allTime();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _appBarTitle {
    if (widget.initialFilter == ActivityHistoryFilter.transactions && !_hasSwitchedFromInitial) {
      return 'Transaction History';
    }
    return 'Activity & Transactions';
  }

  void _selectFilter(ActivityHistoryFilter filter) {
    setState(() {
      if (filter != widget.initialFilter) {
        _hasSwitchedFromInitial = true;
      }
      _selectedFilter = filter;
    });
  }

  void _selectDateRange(DateRangeFilter filter) {
    setState(() {
      _selectedDateRange = filter;
    });
  }

  Future<void> _pickCustomDateRange(DateTime effectiveNow) async {
    final bounds = _selectedDateRange.resolveBounds(effectiveNow);
    final initialRange = (bounds.start != null && bounds.end != null)
        ? DateTimeRange(start: bounds.start!, end: bounds.end!)
        : DateTimeRange(
            start: effectiveNow.subtract(const Duration(days: 29)),
            end: effectiveNow,
          );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(effectiveNow.year + 1, 12, 31),
      initialDateRange: initialRange,
    );
    if (picked != null && mounted) {
      _selectDateRange(
        DateRangeFilter.custom(start: picked.start, end: picked.end),
      );
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
    });
  }

  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedFilter = ActivityHistoryFilter.all;
      _selectedDateRange = const DateRangeFilter.allTime();
      if (widget.initialFilter != ActivityHistoryFilter.all) {
        _hasSwitchedFromInitial = true;
      }
    });
  }

  void _invalidateStreams() {
    ref.invalidate(dashboardExpensesStreamProvider);
    ref.invalidate(dashboardBillsStreamProvider);
    ref.invalidate(dashboardTasksStreamProvider);
    ref.invalidate(dashboardRecordsStreamProvider);
    ref.invalidate(dashboardDocumentsStreamProvider);
  }

  Future<void> _onRefresh() async {
    _invalidateStreams();
  }

  @override
  Widget build(BuildContext context) {
    final expensesAsync = ref.watch(dashboardExpensesStreamProvider);
    final billsAsync = ref.watch(dashboardBillsStreamProvider);
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);
    final recordsAsync = ref.watch(dashboardRecordsStreamProvider);
    final documentsAsync = ref.watch(dashboardDocumentsStreamProvider);

    final firstError = expensesAsync.error ??
        billsAsync.error ??
        tasksAsync.error ??
        recordsAsync.error ??
        documentsAsync.error;

    final hasInitialLoading = [
      expensesAsync,
      billsAsync,
      tasksAsync,
      recordsAsync,
      documentsAsync,
    ].any((async) => async.isLoading && !async.hasValue && !async.hasError);

    return Scaffold(
      backgroundColor: context.surfaceCanvas,
      appBar: AppBar(
        title: Text(_appBarTitle),
      ),
      body: SafeArea(
        child: _buildBody(
          context: context,
          hasInitialLoading: hasInitialLoading,
          firstError: firstError,
          expenses: expensesAsync.asData?.value ?? const [],
          bills: billsAsync.asData?.value ?? const [],
          tasks: tasksAsync.asData?.value ?? const [],
          records: recordsAsync.asData?.value ?? const [],
          documents: documentsAsync.asData?.value ?? const [],
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required bool hasInitialLoading,
    required Object? firstError,
    required List<RecordWithExpense> expenses,
    required List<RecordWithBill> bills,
    required List<RecordWithTask> tasks,
    required List<RecordWithAsset> records,
    required List<RecordWithDocument> documents,
  }) {
    if (firstError != null) {
      return _ActivityErrorState(
        errorMessage: firstError.toString(),
        onRetry: _invalidateStreams,
      );
    }

    if (hasInitialLoading) {
      return Center(
        child: CircularProgressIndicator(color: context.brandAccent),
      );
    }

    final effectiveNow = widget.referenceDate ?? DateTime.now();
    final allEntries = _buildEntries(
      context: context,
      effectiveNow: effectiveNow,
      expenses: expenses,
      bills: bills,
      tasks: tasks,
      records: records,
      documents: documents,
    );

    final dateMatched = _selectedDateRange.preset == DateRangePreset.allTime
        ? allEntries
        : allEntries
            .where((e) => _selectedDateRange.matches(e.eventDate, now: effectiveNow))
            .toList();

    final normalizedQuery = _searchQuery.trim().toLowerCase();
    final searchMatched = normalizedQuery.isEmpty
        ? dateMatched
        : dateMatched.where((e) => e.searchableText.contains(normalizedQuery)).toList();

    final counts = _computeCategoryCounts(searchMatched);
    final visibleEntries = _selectedFilter == ActivityHistoryFilter.all
        ? searchMatched
        : searchMatched.where((e) => e.category == _selectedFilter).toList();

    final sections = _groupByDateSection(visibleEntries, effectiveNow);
    final showTransactionSummary =
        _selectedFilter == ActivityHistoryFilter.transactions && visibleEntries.isNotEmpty;
    final activeRangeLabel = _selectedDateRange.preset == DateRangePreset.allTime
        ? null
        : _selectedDateRange.formatLabel(effectiveNow);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
          child: _ActivitySearchField(
            controller: _searchController,
            hasQuery: _searchQuery.isNotEmpty,
            onChanged: (value) => setState(() => _searchQuery = value),
            onClear: _clearSearch,
          ),
        ),
        _ActivityFilterChipBar(
          selectedFilter: _selectedFilter,
          counts: counts,
          onSelected: _selectFilter,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _ActivityDateRangeDropdown(
            selectedDateRange: _selectedDateRange,
            referenceDate: effectiveNow,
            onSelectPreset: (preset) {
              if (preset == DateRangePreset.custom) {
                _pickCustomDateRange(effectiveNow);
              } else {
                _selectDateRange(DateRangeFilter.preset(preset));
              }
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: RefreshIndicator(
            color: context.brandAccent,
            onRefresh: _onRefresh,
            child: _buildListContent(
              context: context,
              allEntriesCount: allEntries.length,
              visibleEntries: visibleEntries,
              sections: sections,
              showTransactionSummary: showTransactionSummary,
              activeRangeLabel: activeRangeLabel,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListContent({
    required BuildContext context,
    required int allEntriesCount,
    required List<_ActivityHistoryEntry> visibleEntries,
    required List<_DateSection> sections,
    required bool showTransactionSummary,
    required String? activeRangeLabel,
  }) {
    if (visibleEntries.isEmpty) {
      final hasActiveFilter = _searchQuery.trim().isNotEmpty ||
          _selectedFilter != ActivityHistoryFilter.all ||
          _selectedDateRange.preset != DateRangePreset.allTime;
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        children: [
          _ActivityEmptyState(
            isWorkspaceEmpty: allEntriesCount == 0,
            showClearFilters: allEntriesCount > 0 && hasActiveFilter,
            onClearFilters: _clearAllFilters,
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        if (showTransactionSummary) ...[
          _TransactionsSummaryCard(
            transactions: visibleEntries,
            rangeLabel: activeRangeLabel,
          ),
          const SizedBox(height: 16),
        ],
        for (var i = 0; i < sections.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _DateSectionCard(section: sections[i]),
        ],
      ],
    );
  }

  List<_ActivityHistoryEntry> _buildEntries({
    required BuildContext context,
    required DateTime effectiveNow,
    required List<RecordWithExpense> expenses,
    required List<RecordWithBill> bills,
    required List<RecordWithTask> tasks,
    required List<RecordWithAsset> records,
    required List<RecordWithDocument> documents,
  }) {
    final entries = <_ActivityHistoryEntry>[];

    for (final e in expenses) {
      entries.add(_mapExpenseEntry(context, e));
    }
    for (final b in bills) {
      entries.add(_mapBillEntry(context, b, effectiveNow));
    }
    for (final t in tasks) {
      entries.add(_mapTaskEntry(context, t));
    }
    for (final r in records) {
      if (r.record.recordType == 'asset') {
        entries.add(_mapAssetEntry(context, r));
      }
    }
    for (final d in documents) {
      entries.add(_mapDocumentEntry(context, d));
    }

    entries.sort((a, b) {
      final dateCompare = b.eventDate.compareTo(a.eventDate);
      if (dateCompare != 0) return dateCompare;
      return a.id.compareTo(b.id);
    });
    return entries;
  }

  _ActivityHistoryEntry _mapExpenseEntry(BuildContext context, RecordWithExpense item) {
    final expense = item.expense;
    final String categoryLabel;

    if (expense.linkedBillRecordId != null) {
      categoryLabel = 'Bill Payment';
    } else if (expense.expenseCategory == ExpenseCategory.maintenance.value ||
        expense.linkedAssetRecordId != null) {
      categoryLabel = 'Maintenance';
    } else {
      categoryLabel = ExpenseCategory.fromString(expense.expenseCategory).label;
    }

    final formattedAmount = expense.formattedAmount;
    final paymentLabel = _formatPaymentMethod(expense.paymentMethod);

    return _ActivityHistoryEntry(
      id: 'expense_${item.record.id}',
      category: ActivityHistoryFilter.transactions,
      title: item.record.title,
      categoryLabel: categoryLabel,
      trailingMeta: paymentLabel,
      amountText: formattedAmount,
      amountMinor: expense.amountMinor,
      currencyCode: expense.currencyCode,
      eventDate: expense.transactionDate,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        categoryLabel,
        ExpenseCategory.fromString(expense.expenseCategory).label,
        expense.expenseCategory,
        item.linkedBillTitle,
        item.linkedAssetTitle,
        expense.paymentMethod,
        paymentLabel,
        formattedAmount,
      ]),
      onTap: () => _openDetailSheet(context, ExpenseDetailSheet(item: item)),
    );
  }

  _ActivityHistoryEntry _mapBillEntry(
    BuildContext context,
    RecordWithBill item,
    DateTime effectiveNow,
  ) {
    final bill = item.bill;
    final isPastDue = bill.isPastDueAt(effectiveNow);
    final statusLabel = isPastDue ? 'Overdue' : bill.paymentStatusEnum.label;
    final categoryLabel = bill.dueDate != null
        ? 'Bill · Due ${_formatMonthDay(bill.dueDate!)}'
        : bill.utilityTypeEnum.label;
    final formattedAmount = bill.formattedAmountDue;

    return _ActivityHistoryEntry(
      id: 'bill_${item.record.id}',
      category: ActivityHistoryFilter.bills,
      title: item.record.title,
      categoryLabel: categoryLabel,
      trailingMeta: statusLabel,
      amountText: formattedAmount,
      eventDate: bill.paidAt ?? item.record.updatedAt,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        'Bill',
        statusLabel,
        bill.utilityTypeEnum.label,
        bill.providerName,
        formattedAmount,
      ]),
      onTap: () => _openDetailSheet(context, BillDetailSheet(item: item)),
    );
  }

  _ActivityHistoryEntry _mapTaskEntry(BuildContext context, RecordWithTask item) {
    final task = item.task;
    final statusLabel = _taskStatusLabel(TaskStatus.fromString(task.status));
    final priorityLabel = TaskPriority.fromString(task.priority).label;
    final categoryLabel =
        (item.linkedAssetTitle != null && item.linkedAssetTitle!.trim().isNotEmpty)
            ? item.linkedAssetTitle!.trim()
            : '$priorityLabel priority';

    return _ActivityHistoryEntry(
      id: 'task_${item.record.id}',
      category: ActivityHistoryFilter.tasks,
      title: item.record.title,
      categoryLabel: categoryLabel,
      trailingMeta: statusLabel,
      eventDate: task.completedAt ?? item.record.updatedAt,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        'Task',
        statusLabel,
        priorityLabel,
        item.linkedAssetTitle,
      ]),
      onTap: () => _openDetailSheet(context, TaskDetailSheet(item: item)),
    );
  }

  _ActivityHistoryEntry _mapAssetEntry(BuildContext context, RecordWithAsset item) {
    final asset = item.asset;
    final identityParts = <String>[
      if (asset?.brand != null && asset!.brand!.trim().isNotEmpty) asset.brand!.trim(),
      if (asset?.model != null && asset!.model!.trim().isNotEmpty) asset.model!.trim(),
    ];
    final categoryLabel = identityParts.isNotEmpty
        ? identityParts.join(' ')
        : (asset?.locationDescription?.trim().isNotEmpty == true
            ? asset!.locationDescription!.trim()
            : 'Asset Record');

    return _ActivityHistoryEntry(
      id: 'asset_${item.record.id}',
      category: ActivityHistoryFilter.assets,
      title: item.record.title,
      categoryLabel: categoryLabel,
      trailingMeta: 'Asset',
      eventDate: item.record.updatedAt,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        'Asset',
        asset?.brand,
        asset?.model,
        asset?.serialNumber,
        asset?.locationDescription,
      ]),
      onTap: () => _openDetailSheet(context, AssetDetailSheet(item: item)),
    );
  }

  _ActivityHistoryEntry _mapDocumentEntry(BuildContext context, RecordWithDocument item) {
    final doc = item.document;
    final typeLabel = DocumentType.fromString(doc.documentType).label;

    return _ActivityHistoryEntry(
      id: 'document_${item.record.id}',
      category: ActivityHistoryFilter.documents,
      title: item.record.title,
      categoryLabel: typeLabel,
      trailingMeta: 'Document',
      eventDate: item.record.updatedAt,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        'Document',
        typeLabel,
        doc.documentType,
        doc.fileName,
        item.linkedAssetTitle,
      ]),
      onTap: () => _openDetailSheet(context, DocumentDetailSheet(item: item)),
    );
  }

  void _openDetailSheet(BuildContext context, Widget sheet) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet,
    );
  }

  Map<ActivityHistoryFilter, int> _computeCategoryCounts(List<_ActivityHistoryEntry> entries) {
    final counts = <ActivityHistoryFilter, int>{
      for (final filter in ActivityHistoryFilter.values) filter: 0,
    };
    counts[ActivityHistoryFilter.all] = entries.length;
    for (final entry in entries) {
      counts[entry.category] = (counts[entry.category] ?? 0) + 1;
    }
    return counts;
  }

  List<_DateSection> _groupByDateSection(
    List<_ActivityHistoryEntry> sortedEntries,
    DateTime referenceDate,
  ) {
    final sections = <_DateSection>[];
    for (final entry in sortedEntries) {
      final resolved = _resolveDateSection(entry.eventDate, referenceDate);
      if (sections.isNotEmpty && sections.last.label == resolved.label) {
        sections.last.entries.add(entry);
      } else {
        sections.add(
          _DateSection(
            label: resolved.label,
            kind: resolved.kind,
            keySlug: resolved.keySlug,
            entries: [entry],
          ),
        );
      }
    }
    return sections;
  }
}

enum _DateSectionKind {
  futureDated,
  today,
  yesterday,
  thisWeek,
  monthYear,
}

({String label, _DateSectionKind kind, String keySlug}) _resolveDateSection(
  DateTime eventDate,
  DateTime referenceDate,
) {
  final refLocal = referenceDate.toLocal();
  final itemLocal = eventDate.toLocal();
  final refDay = DateTime.utc(refLocal.year, refLocal.month, refLocal.day);
  final itemDay = DateTime.utc(itemLocal.year, itemLocal.month, itemLocal.day);
  final daysAgo = refDay.difference(itemDay).inDays;

  if (daysAgo < 0) {
    return (
      label: 'Future dated',
      kind: _DateSectionKind.futureDated,
      keySlug: 'future_dated',
    );
  }
  if (daysAgo == 0) {
    return (
      label: 'Today, ${_formatMonthDay(refLocal)}',
      kind: _DateSectionKind.today,
      keySlug: 'today',
    );
  }
  if (daysAgo == 1) {
    return (
      label: 'Yesterday, ${_formatMonthDay(itemLocal)}',
      kind: _DateSectionKind.yesterday,
      keySlug: 'yesterday',
    );
  }
  if (daysAgo > 1 && daysAgo <= 7) {
    return (
      label: 'This Week',
      kind: _DateSectionKind.thisWeek,
      keySlug: 'this_week',
    );
  }
  final monthName = _monthsFull[itemLocal.month - 1];
  return (
    label: '$monthName ${itemLocal.year}',
    kind: _DateSectionKind.monthYear,
    keySlug: '${monthName.toLowerCase()}_${itemLocal.year}',
  );
}

String _formatMonthDay(DateTime date) {
  final local = date.toLocal();
  return '${_monthsShort[local.month - 1]} ${local.day}';
}

String? _formatPaymentMethod(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final normalized = trimmed.replaceAll('_', ' ');
  return normalized[0].toUpperCase() + normalized.substring(1);
}

String _dateRangePresetLabel(DateRangePreset preset) {
  switch (preset) {
    case DateRangePreset.allTime:
      return 'All time';
    case DateRangePreset.thisMonth:
      return 'This month';
    case DateRangePreset.lastMonth:
      return 'Last month';
    case DateRangePreset.last30Days:
      return '30 days';
    case DateRangePreset.last3Months:
      return '3 months';
    case DateRangePreset.thisYear:
      return 'This year';
    case DateRangePreset.custom:
      return 'Custom range...';
  }
}

String _taskStatusLabel(TaskStatus status) {
  switch (status) {
    case TaskStatus.pending:
      return 'Pending';
    case TaskStatus.inProgress:
      return 'In Progress';
    case TaskStatus.completed:
      return 'Completed';
    case TaskStatus.cancelled:
      return 'Cancelled';
  }
}

String _buildSearchableText(List<String?> parts) {
  return parts
      .where((p) => p != null && p.trim().isNotEmpty)
      .map((p) => p!.trim().toLowerCase())
      .join(' ');
}

class _ActivityHistoryEntry {
  final String id;
  final ActivityHistoryFilter category;
  final String title;
  final String categoryLabel;
  final String? trailingMeta;
  final String? amountText;
  final int? amountMinor;
  final String? currencyCode;
  final DateTime eventDate;
  final String searchableText;
  final VoidCallback onTap;

  const _ActivityHistoryEntry({
    required this.id,
    required this.category,
    required this.title,
    required this.categoryLabel,
    this.trailingMeta,
    this.amountText,
    this.amountMinor,
    this.currencyCode,
    required this.eventDate,
    required this.searchableText,
    required this.onTap,
  });
}

class _DateSection {
  final String label;
  final _DateSectionKind kind;
  final String keySlug;
  final List<_ActivityHistoryEntry> entries;

  _DateSection({
    required this.label,
    required this.kind,
    required this.keySlug,
    required this.entries,
  });

  bool get showDateInRowSubtitle =>
      kind == _DateSectionKind.futureDated ||
      kind == _DateSectionKind.thisWeek ||
      kind == _DateSectionKind.monthYear;

  Map<String, int> get totalsByCurrency => _computeCurrencyTotals(entries);
}

Map<String, int> _computeCurrencyTotals(Iterable<_ActivityHistoryEntry> entries) {
  final totalsByCurrency = <String, int>{};
  for (final entry in entries) {
    final amountMinor = entry.amountMinor;
    if (amountMinor == null) continue;
    final rawCode = entry.currencyCode?.trim();
    final code = (rawCode == null || rawCode.isEmpty)
        ? AppConstants.defaultCurrency
        : rawCode.toUpperCase();
    totalsByCurrency[code] = (totalsByCurrency[code] ?? 0) + amountMinor;
  }
  return totalsByCurrency;
}

class _ActivitySearchField extends StatelessWidget {
  final TextEditingController controller;
  final bool hasQuery;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const _ActivitySearchField({
    required this.controller,
    required this.hasQuery,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: const Key('activity_history_search_field'),
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: AppTypography.bodyPrimary.copyWith(color: context.textPrimary),
      decoration: InputDecoration(
        hintText: 'Search activity, amounts, categories',
        prefixIcon: Icon(Icons.search, color: context.textSecondary, size: 20),
        suffixIcon: hasQuery
            ? IconButton(
                icon: Icon(Icons.close, color: context.textSecondary, size: 18),
                tooltip: 'Clear search',
                onPressed: onClear,
              )
            : null,
        isDense: true,
      ),
    );
  }
}

class _ActivityFilterChipBar extends StatelessWidget {
  final ActivityHistoryFilter selectedFilter;
  final Map<ActivityHistoryFilter, int> counts;
  final ValueChanged<ActivityHistoryFilter> onSelected;

  const _ActivityFilterChipBar({
    required this.selectedFilter,
    required this.counts,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            for (var index = 0; index < ActivityHistoryFilter.values.length; index++) ...[
              if (index > 0) const SizedBox(width: 8),
              _buildChip(context, ActivityHistoryFilter.values[index]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChip(BuildContext context, ActivityHistoryFilter filter) {
    final isSelected = filter == selectedFilter;
    final count = counts[filter] ?? 0;

    return ChoiceChip(
      key: Key('activity_filter_${filter.name}'),
      label: Text('${filter.label} $count'),
      selected: isSelected,
      showCheckmark: false,
      onSelected: (_) => onSelected(filter),
      backgroundColor: context.surfaceCard,
      selectedColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
      side: BorderSide(
        color: isSelected
            ? (context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary)
            : context.borderSubtle,
      ),
      shape: const StadiumBorder(),
      labelStyle: AppTypography.caption.copyWith(
        fontWeight: FontWeight.w600,
        color: isSelected ? Colors.white : context.textPrimary,
      ),
    );
  }
}

class _ActivityDateRangeDropdown extends StatelessWidget {
  final DateRangeFilter selectedDateRange;
  final DateTime referenceDate;
  final ValueChanged<DateRangePreset> onSelectPreset;

  const _ActivityDateRangeDropdown({
    required this.selectedDateRange,
    required this.referenceDate,
    required this.onSelectPreset,
  });

  static const List<DateRangePreset> _orderedPresets = [
    DateRangePreset.allTime,
    DateRangePreset.thisMonth,
    DateRangePreset.lastMonth,
    DateRangePreset.last30Days,
    DateRangePreset.last3Months,
    DateRangePreset.thisYear,
    DateRangePreset.custom,
  ];

  String get _activeLabel {
    if (selectedDateRange.preset == DateRangePreset.custom) {
      return selectedDateRange.formatLabel(referenceDate);
    }
    return _dateRangePresetLabel(selectedDateRange.preset);
  }

  Future<void> _openDateRangeSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 0, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sheetContext.borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Text(
                    'Date range',
                    style: AppTypography.cardTitle.copyWith(
                      color: sheetContext.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final preset in _orderedPresets)
                  ListTile(
                    key: Key('activity_date_range_${preset.name}'),
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(
                      _dateRangePresetLabel(preset),
                      style: AppTypography.bodyPrimary.copyWith(
                        color: selectedDateRange.preset == preset
                            ? sheetContext.brandAccent
                            : sheetContext.textPrimary,
                        fontWeight: selectedDateRange.preset == preset
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    trailing: selectedDateRange.preset == preset
                        ? Icon(Icons.check, color: sheetContext.brandAccent, size: 20)
                        : null,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onSelectPreset(preset);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.surfaceCard,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const Key('activity_date_range_dropdown'),
        onTap: () => _openDateRangeSheet(context),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _activeLabel,
                  style: AppTypography.bodyPrimary.copyWith(
                    color: context.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.arrow_drop_down,
                color: context.textSecondary,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransactionsSummaryCard extends StatelessWidget {
  final List<_ActivityHistoryEntry> transactions;
  final String? rangeLabel;

  const _TransactionsSummaryCard({
    required this.transactions,
    this.rangeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final totalsByCurrency = _computeCurrencyTotals(transactions);
    final sortedCodes = totalsByCurrency.keys.toList()..sort();
    final countLabel =
        transactions.length == 1 ? '1 transaction' : '${transactions.length} transactions';

    return Padding(
      key: const Key('transactions_summary_card'),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sortedCodes.length <= 1)
                  Text(
                    sortedCodes.isEmpty
                        ? CurrencyFormatter.formatMinor(0)
                        : CurrencyFormatter.formatMinor(
                            totalsByCurrency[sortedCodes.first]!,
                            currencyCode: sortedCodes.first,
                          ),
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: context.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                else
                  Wrap(
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      for (final code in sortedCodes)
                        Text(
                          CurrencyFormatter.formatMinor(
                            totalsByCurrency[code]!,
                            currencyCode: code,
                          ),
                          style: AppTypography.cardTitle.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                        ),
                    ],
                  ),
                if (rangeLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    rangeLabel!,
                    key: const Key('transactions_summary_range_label'),
                    style: AppTypography.caption.copyWith(color: context.textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            countLabel,
            style: AppTypography.caption.copyWith(color: context.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _DateSectionCard extends StatelessWidget {
  final _DateSection section;

  const _DateSectionCard({required this.section});

  @override
  Widget build(BuildContext context) {
    final totalsByCurrency = section.totalsByCurrency;
    String? formattedTotals;
    if (totalsByCurrency.isNotEmpty) {
      final sortedCodes = totalsByCurrency.keys.toList()..sort();
      formattedTotals = sortedCodes
          .map(
            (code) => CurrencyFormatter.formatMinor(
              totalsByCurrency[code]!,
              currencyCode: code,
            ),
          )
          .join(' · ');
    }

    final isFuture = section.kind == _DateSectionKind.futureDated;
    final headerColor = isFuture
        ? (context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText)
        : context.textPrimary;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Row(
              key: Key('date_section_header_${section.keySlug}'),
              children: [
                Expanded(
                  child: Text(
                    section.label,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: headerColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      formattedTotals ?? '${section.entries.length}',
                      style: AppTypography.caption.copyWith(
                        color: formattedTotals != null
                            ? context.textSecondary
                            : context.textTertiary,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: context.borderSubtle),
          for (var i = 0; i < section.entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: context.borderSubtle,
              ),
            _ActivityEntryRow(
              entry: section.entries[i],
              showDateInSubtitle: section.showDateInRowSubtitle,
            ),
          ],
        ],
      ),
    );
  }
}

class _ActivityEntryRow extends StatelessWidget {
  final _ActivityHistoryEntry entry;
  final bool showDateInSubtitle;

  const _ActivityEntryRow({
    required this.entry,
    required this.showDateInSubtitle,
  });

  @override
  Widget build(BuildContext context) {
    final subtitleText = showDateInSubtitle
        ? '${entry.categoryLabel} · ${_formatMonthDay(entry.eventDate)}'
        : entry.categoryLabel;

    return InkWell(
      onTap: entry.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.title,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: context.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (entry.amountText != null) ...[
                  const SizedBox(width: 12),
                  Text(
                    entry.amountText!,
                    textAlign: TextAlign.end,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: entry.category == ActivityHistoryFilter.transactions
                          ? context.brandAccent
                          : context.textPrimary,
                    ),
                    maxLines: 1,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    subtitleText,
                    style: AppTypography.caption.copyWith(
                      color: context.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (entry.trailingMeta != null) ...[
                  const SizedBox(width: 12),
                  Text(
                    entry.trailingMeta!,
                    style: AppTypography.caption.copyWith(
                      color: context.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityErrorState extends StatelessWidget {
  final String errorMessage;
  final VoidCallback onRetry;

  const _ActivityErrorState({
    required this.errorMessage,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: AppColors.statusDangerStroke,
                size: 44,
              ),
              const SizedBox(height: 12),
              Text(
                'Unable to load activity history',
                style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                errorMessage,
                style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const Key('activity_history_retry_button'),
                  onPressed: onRetry,
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActivityEmptyState extends StatelessWidget {
  final bool isWorkspaceEmpty;
  final bool showClearFilters;
  final VoidCallback onClearFilters;

  const _ActivityEmptyState({
    required this.isWorkspaceEmpty,
    required this.showClearFilters,
    required this.onClearFilters,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceContainerLow,
            shape: BoxShape.circle,
          ),
          child: Icon(
            isWorkspaceEmpty ? Icons.history : Icons.search_off_outlined,
            color: context.textSecondary,
            size: 32,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          isWorkspaceEmpty ? 'No activity recorded yet.' : 'No matching records found.',
          style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
          textAlign: TextAlign.center,
        ),
        if (showClearFilters) ...[
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: onClearFilters,
            child: const Text('Clear filters'),
          ),
        ],
      ],
    );
  }
}
