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
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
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
        const SizedBox(height: 8),
        _ActivityDateRangeChipBar(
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
          if (i > 0) const SizedBox(height: 18),
          _DateSectionHeader(
            label: sections[i].label,
            itemCount: sections[i].entries.length,
            totalsByCurrency: sections[i].totalsByCurrency,
          ),
          const SizedBox(height: 8),
          for (var j = 0; j < sections[i].entries.length; j++) ...[
            if (j > 0) const SizedBox(height: 8),
            _ActivityEntryCard(entry: sections[i].entries[j]),
          ],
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
    final String sourceBadge;
    final IconData icon;

    if (expense.linkedBillRecordId != null) {
      sourceBadge = 'Bill Payment';
      icon = Icons.receipt_long;
    } else if (expense.expenseCategory == ExpenseCategory.maintenance.value ||
        expense.linkedAssetRecordId != null) {
      sourceBadge = 'Maintenance';
      icon = Icons.build_outlined;
    } else {
      sourceBadge = ExpenseCategory.fromString(expense.expenseCategory).label;
      icon = Icons.payments_outlined;
    }

    final subtitleParts = <String>[
      if (item.linkedBillTitle != null && item.linkedBillTitle!.trim().isNotEmpty)
        item.linkedBillTitle!.trim(),
      if (item.linkedAssetTitle != null && item.linkedAssetTitle!.trim().isNotEmpty)
        item.linkedAssetTitle!.trim(),
      if (expense.paymentMethod != null && expense.paymentMethod!.trim().isNotEmpty)
        expense.paymentMethod!.trim(),
      _formatShortDate(expense.transactionDate),
    ];

    final formattedAmount = expense.formattedAmount;

    return _ActivityHistoryEntry(
      id: 'expense_${item.record.id}',
      category: ActivityHistoryFilter.transactions,
      title: item.record.title,
      subtitle: subtitleParts.join(' • '),
      sourceBadge: sourceBadge,
      amountText: formattedAmount,
      amountMinor: expense.amountMinor,
      currencyCode: expense.currencyCode,
      eventDate: expense.transactionDate,
      icon: icon,
      searchableText: _buildSearchableText([
        item.record.title,
        item.record.description,
        sourceBadge,
        ExpenseCategory.fromString(expense.expenseCategory).label,
        expense.expenseCategory,
        item.linkedBillTitle,
        item.linkedAssetTitle,
        expense.paymentMethod,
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
    final subtitleParts = <String>[
      statusLabel,
      if (bill.dueDate != null) 'Due ${_formatShortDate(bill.dueDate!)}',
    ];
    final formattedAmount = bill.formattedAmountDue;

    return _ActivityHistoryEntry(
      id: 'bill_${item.record.id}',
      category: ActivityHistoryFilter.bills,
      title: item.record.title,
      subtitle: subtitleParts.join(' • '),
      sourceBadge: 'Bill',
      amountText: formattedAmount,
      eventDate: bill.paidAt ?? item.record.updatedAt,
      icon: bill.utilityTypeEnum.icon,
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
    final subtitleParts = <String>[
      statusLabel,
      '$priorityLabel priority',
      if (item.linkedAssetTitle != null && item.linkedAssetTitle!.trim().isNotEmpty)
        item.linkedAssetTitle!.trim(),
    ];

    return _ActivityHistoryEntry(
      id: 'task_${item.record.id}',
      category: ActivityHistoryFilter.tasks,
      title: item.record.title,
      subtitle: subtitleParts.join(' • '),
      sourceBadge: 'Task',
      eventDate: task.completedAt ?? item.record.updatedAt,
      icon: task.isCompleted ? Icons.check_circle_outline : Icons.checklist_outlined,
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
    final subtitle = identityParts.isNotEmpty
        ? identityParts.join(' ')
        : (asset?.locationDescription?.trim().isNotEmpty == true
            ? asset!.locationDescription!.trim()
            : 'Asset Record');

    return _ActivityHistoryEntry(
      id: 'asset_${item.record.id}',
      category: ActivityHistoryFilter.assets,
      title: item.record.title,
      subtitle: subtitle,
      sourceBadge: 'Asset',
      eventDate: item.record.updatedAt,
      icon: Icons.inventory_2_outlined,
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
    final subtitleParts = <String>[
      typeLabel,
      if (doc.fileName.trim().isNotEmpty) doc.fileName.trim(),
    ];

    return _ActivityHistoryEntry(
      id: 'document_${item.record.id}',
      category: ActivityHistoryFilter.documents,
      title: item.record.title,
      subtitle: subtitleParts.join(' • '),
      sourceBadge: 'Document',
      eventDate: item.record.updatedAt,
      icon: Icons.description_outlined,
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
      final label = _dateSectionLabel(entry.eventDate, referenceDate);
      if (sections.isNotEmpty && sections.last.label == label) {
        sections.last.entries.add(entry);
      } else {
        sections.add(_DateSection(label: label, entries: [entry]));
      }
    }
    return sections;
  }
}

String _dateSectionLabel(DateTime eventDate, DateTime referenceDate) {
  final refLocal = referenceDate.toLocal();
  final itemLocal = eventDate.toLocal();
  final refDay = DateTime.utc(refLocal.year, refLocal.month, refLocal.day);
  final itemDay = DateTime.utc(itemLocal.year, itemLocal.month, itemLocal.day);
  final daysAgo = refDay.difference(itemDay).inDays;

  if (daysAgo == 0) return 'Today';
  if (daysAgo == 1) return 'Yesterday';
  if (daysAgo > 1 && daysAgo <= 7) return 'This Week';
  return '${_monthsFull[itemLocal.month - 1]} ${itemLocal.year}';
}

String _formatShortDate(DateTime date) {
  final local = date.toLocal();
  return '${_monthsShort[local.month - 1]} ${local.day}, ${local.year}';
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
  final String subtitle;
  final String sourceBadge;
  final String? amountText;
  final int? amountMinor;
  final String? currencyCode;
  final DateTime eventDate;
  final IconData icon;
  final String searchableText;
  final VoidCallback onTap;

  const _ActivityHistoryEntry({
    required this.id,
    required this.category,
    required this.title,
    required this.subtitle,
    required this.sourceBadge,
    this.amountText,
    this.amountMinor,
    this.currencyCode,
    required this.eventDate,
    required this.icon,
    required this.searchableText,
    required this.onTap,
  });
}

class _DateSection {
  final String label;
  final List<_ActivityHistoryEntry> entries;

  _DateSection({
    required this.label,
    required this.entries,
  });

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
        hintText: 'Search activity, amounts, categories...',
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
      label: Text('${filter.label} ($count)'),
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

class _ActivityDateRangeChipBar extends StatelessWidget {
  final DateRangeFilter selectedDateRange;
  final DateTime referenceDate;
  final ValueChanged<DateRangePreset> onSelectPreset;

  const _ActivityDateRangeChipBar({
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

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            for (var index = 0; index < _orderedPresets.length; index++) ...[
              if (index > 0) const SizedBox(width: 6),
              _buildChip(context, _orderedPresets[index]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChip(BuildContext context, DateRangePreset preset) {
    final isSelected = selectedDateRange.preset == preset;
    final label = (preset == DateRangePreset.custom && isSelected)
        ? selectedDateRange.formatLabel(referenceDate)
        : preset.label;

    return ChoiceChip(
      key: Key('activity_date_range_${preset.name}'),
      label: Text(label),
      selected: isSelected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onSelectPreset(preset),
      backgroundColor: context.surfaceContainerLow,
      selectedColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
      side: BorderSide(
        color: isSelected
            ? (context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary)
            : context.borderSubtle,
      ),
      shape: const StadiumBorder(),
      labelStyle: AppTypography.caption.copyWith(
        fontWeight: FontWeight.w600,
        color: isSelected ? Colors.white : context.textSecondary,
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

    return Container(
      key: const Key('transactions_summary_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: context.isDarkMode
                      ? context.surfaceContainerLow
                      : AppColors.brandAccentSage,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.account_balance_wallet_outlined,
                  color: context.brandAccent,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Transaction Summary',
                      style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
              Text(
                countLabel,
                style: AppTypography.caption.copyWith(color: context.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final code in sortedCodes)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: context.borderSubtle),
                  ),
                  child: Text(
                    CurrencyFormatter.formatMinor(
                      totalsByCurrency[code]!,
                      currencyCode: code,
                    ),
                    style: AppTypography.cardTitle.copyWith(
                      color: context.brandAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DateSectionHeader extends StatelessWidget {
  final String label;
  final int itemCount;
  final Map<String, int> totalsByCurrency;

  const _DateSectionHeader({
    required this.label,
    required this.itemCount,
    this.totalsByCurrency = const {},
  });

  @override
  Widget build(BuildContext context) {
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

    return Row(
      key: Key('date_section_header_${label.toLowerCase().replaceAll(' ', '_')}'),
      children: [
        Flexible(
          fit: FlexFit.tight,
          child: Text(
            label,
            style: AppTypography.caption.copyWith(
              color: context.textSecondary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        if (formattedTotals != null)
          Flexible(
            flex: 2,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: Text(
                    formattedTotals,
                    style: AppTypography.caption.copyWith(
                      color: context.brandAccent,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                  ),
                ),
                Text(
                  ' · $itemCount',
                  style: AppTypography.caption.copyWith(
                    color: context.textSecondary,
                  ),
                ),
              ],
            ),
          )
        else
          Text(
            '$itemCount',
            style: AppTypography.caption.copyWith(color: context.textTertiary),
          ),
      ],
    );
  }
}

class _ActivityEntryCard extends StatelessWidget {
  final _ActivityHistoryEntry entry;

  const _ActivityEntryCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final colors = _resolveCategoryColors(context, entry.category);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: entry.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: colors.badgeBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(entry.icon, color: colors.iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 15,
                        color: context.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: context.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: context.borderSubtle),
                          ),
                          child: Text(
                            entry.sourceBadge,
                            style: AppTypography.badge.copyWith(
                              fontSize: 10,
                              color: context.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (entry.subtitle.isNotEmpty)
                          Text(
                            entry.subtitle,
                            style: AppTypography.caption.copyWith(
                              color: context.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (entry.amountText != null) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(
                    entry.amountText!,
                    textAlign: TextAlign.end,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: entry.category == ActivityHistoryFilter.transactions
                          ? context.brandAccent
                          : context.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  ({Color badgeBg, Color iconColor}) _resolveCategoryColors(
    BuildContext context,
    ActivityHistoryFilter category,
  ) {
    switch (category) {
      case ActivityHistoryFilter.transactions:
        return (
          badgeBg: context.isDarkMode
              ? context.surfaceContainerLow
              : AppColors.statusWarningFill,
          iconColor: context.isDarkMode
              ? AppColors.statusWarningStroke
              : AppColors.statusWarningText,
        );
      case ActivityHistoryFilter.bills:
      case ActivityHistoryFilter.assets:
        return (
          badgeBg: context.isDarkMode
              ? context.surfaceContainerLow
              : AppColors.brandAccentSage,
          iconColor: context.brandAccent,
        );
      case ActivityHistoryFilter.tasks:
      case ActivityHistoryFilter.documents:
      case ActivityHistoryFilter.all:
        return (
          badgeBg: context.surfaceContainerLow,
          iconColor: context.textSecondary,
        );
    }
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
