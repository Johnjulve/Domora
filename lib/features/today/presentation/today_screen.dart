import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../backup/presentation/backup_sheet.dart';
import '../../bills/domain/bill_item.dart';
import '../../bills/presentation/add_bill_sheet.dart';
import '../../bills/presentation/bill_detail_sheet.dart';
import '../../expenses/presentation/add_expense_sheet.dart';
import '../../expenses/presentation/expense_detail_sheet.dart';
import '../../expenses/presentation/financial_analytics_screen.dart';
import '../../navigation/app_shell.dart';
import '../../records/presentation/records_screen.dart';
import '../../settings/presentation/settings_profile_screen.dart';
import '../../tasks/domain/task_item.dart';
import '../../tasks/presentation/pms_task_completion_helper.dart';
import '../../tasks/presentation/tasks_screen.dart';
import '../../vault/presentation/vault_screen.dart';
import 'activity_history_screen.dart';

const List<String> _daysOfWeek = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];

const List<String> _monthsFull = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

const List<String> _monthsShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _formatShortMonthDay(DateTime date) {
  return '${_monthsShort[date.month - 1]} ${date.day}';
}

String _formatTodayHeader(DateTime now) {
  final dayName = _daysOfWeek[now.weekday - 1];
  final monthName = _monthsFull[now.month - 1];
  return '$dayName, $monthName ${now.day}';
}

String _getGreeting(int hour) {
  if (hour < 12) return 'Good morning';
  if (hour < 17) return 'Good afternoon';
  return 'Good evening';
}

class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          color: context.brandAccent,
          onRefresh: () async {
            ref.invalidate(dashboardRecordsStreamProvider);
            ref.invalidate(dashboardTasksStreamProvider);
            ref.invalidate(dashboardExpensesStreamProvider);
            ref.invalidate(workspaceTotalExpensesProvider);
            ref.invalidate(workspaceTotalExpensesByCurrencyProvider);
            ref.invalidate(activeBillsStreamProvider);
            ref.invalidate(dashboardBillsStreamProvider);
            ref.invalidate(upcomingBillsStreamProvider);
            ref.invalidate(workspaceTotalUnpaidBillsProvider);
            ref.invalidate(workspaceTotalUnpaidBillsByCurrencyProvider);
            ref.invalidate(dashboardDocumentsStreamProvider);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TodayTopHeader(now: now),
                const SizedBox(height: 20),
                _HeroStatusAndMetricsCard(now: now),
                const SizedBox(height: 12),
                const _SummaryCardsSection(),
                const SizedBox(height: 28),
                const _QuickAddSection(),
                const SizedBox(height: 28),
                const _SanctuarySetupCard(),
                const SizedBox(height: 28),
                _Next30DaysSection(now: now),
                const SizedBox(height: 28),
                const _RecentActivitySection(),
                const SizedBox(height: 36),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${AppConstants.appName} v${AppConstants.appVersion}',
                        style: AppTypography.caption.copyWith(
                          color: context.textTertiary,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Offline-First Household Sanctuary',
                        style: AppTypography.caption.copyWith(
                          color: context.textTertiary.withValues(alpha: 0.7),
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TodayTopHeader extends StatelessWidget {
  final DateTime now;

  const _TodayTopHeader({required this.now});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _formatTodayHeader(now),
                style: TextStyle(
                  fontSize: 13,
                  height: 18 / 13,
                  fontWeight: FontWeight.w500,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _getGreeting(now.hour),
                style: TextStyle(
                  fontSize: 28,
                  height: 34 / 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        const _SanctuaryBadge(),
        const SizedBox(width: 8),
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsProfileScreen()),
                );
              },
              child: Tooltip(
                message: 'Settings & Updates',
                child: Icon(
                  Icons.settings_outlined,
                  size: 20,
                  color: context.brandAccent,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SanctuaryBadge extends StatelessWidget {
  const _SanctuaryBadge();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Sanctuary Archival & Backup',
      child: Container(
        height: 32,
        decoration: BoxDecoration(
          color: context.surfaceCard,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.borderSubtle),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => const BackupSheet(),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shield_outlined, size: 14, color: context.brandAccent),
                  const SizedBox(width: 6),
                  Text(
                    'On-device',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.brandAccent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroStatusAndMetricsCard extends ConsumerWidget {
  final DateTime now;

  const _HeroStatusAndMetricsCard({required this.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);
    final billsAsync = ref.watch(upcomingBillsStreamProvider);

    final tasks = tasksAsync.value ?? const [];
    final bills = billsAsync.value ?? const [];

    final focusTasks = tasks.where((t) {
      final task = t.task;
      return task.isPending && (task.isOverdue(now) || task.isDueToday(now));
    }).toList();

    final pendingTasks = tasks.where((t) => t.task.isPending).length;
    final overdueTasks = tasks.where((t) => t.task.isOverdue(now)).length;
    final unpaidBillsCount = bills.length;

    final bool allCaughtUp = focusTasks.isEmpty && unpaidBillsCount == 0;
    final String heroTitle;
    final String heroSubtitle;
    final IconData heroIcon;
    final Color heroIconColor;

    if (allCaughtUp) {
      heroTitle = "You're all caught up";
      heroSubtitle = 'Nothing needs your attention today.';
      heroIcon = Icons.check_circle_outline;
      heroIconColor = context.brandAccent;
    } else if (overdueTasks > 0) {
      heroTitle = '$overdueTasks overdue item${overdueTasks == 1 ? '' : 's'}';
      heroSubtitle = 'Items require your immediate attention.';
      heroIcon = Icons.alarm_outlined;
      heroIconColor = AppColors.statusDangerText;
    } else if (focusTasks.isNotEmpty) {
      heroTitle = '${focusTasks.length} need your attention';
      heroSubtitle = 'Focus on maintenance deadlines scheduled for today.';
      heroIcon = Icons.check_circle_outline;
      heroIconColor = context.brandAccent;
    } else {
      heroTitle = '$unpaidBillsCount bill${unpaidBillsCount == 1 ? '' : 's'} due';
      heroSubtitle = 'Review upcoming utility bills due soon.';
      heroIcon = Icons.check_circle_outline;
      heroIconColor = context.brandAccent;
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(heroIcon, size: 24, color: heroIconColor),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heroTitle,
                      style: TextStyle(
                        fontSize: 18,
                        height: 24 / 18,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      heroSubtitle,
                      style: TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.only(top: 16),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.borderSubtle),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pendingTasks.toString(),
                        style: TextStyle(
                          fontSize: 26,
                          height: 32 / 26,
                          fontWeight: FontWeight.w700,
                          color: context.textPrimary,
                        ),
                      ),
                      Text(
                        'Tasks today',
                        style: TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          fontWeight: FontWeight.w500,
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.only(left: 16),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: context.borderSubtle),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          overdueTasks.toString(),
                          style: TextStyle(
                            fontSize: 26,
                            height: 32 / 26,
                            fontWeight: FontWeight.w700,
                            color: overdueTasks > 0
                                ? AppColors.statusDangerText
                                : context.textPrimary,
                          ),
                        ),
                        Text(
                          'Overdue',
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            fontWeight: FontWeight.w500,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.only(left: 16),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: context.borderSubtle),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          unpaidBillsCount.toString(),
                          style: TextStyle(
                            fontSize: 26,
                            height: 32 / 26,
                            fontWeight: FontWeight.w700,
                            color: context.textPrimary,
                          ),
                        ),
                        Text(
                          'Bills due',
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            fontWeight: FontWeight.w500,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCardsSection extends ConsumerWidget {
  const _SummaryCardsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordsAsync = ref.watch(dashboardRecordsStreamProvider);
    final expensesTotalAsync = ref.watch(workspaceTotalExpensesByCurrencyProvider);

    final records = recordsAsync.value ?? const [];
    final activeAssets = records.where((r) => r.record.recordType == 'asset').length;

    final String formattedExpenses;
    final Color? expenseColor;
    if (expensesTotalAsync.hasError) {
      formattedExpenses = 'ERR';
      expenseColor = AppColors.statusDangerText;
    } else if (expensesTotalAsync.isLoading) {
      formattedExpenses = '...';
      expenseColor = null;
    } else {
      final totalsByCurrency = expensesTotalAsync.value ?? const <String, int>{};
      formattedExpenses = CurrencyFormatter.formatTotalsByCurrency(totalsByCurrency);
      expenseColor = null;
    }

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.surfaceCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.borderSubtle),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  ref.read(selectedTabIndexProvider.notifier).setIndex(1);
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: context.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.inventory_2_outlined,
                            size: 18,
                            color: context.brandAccent,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: context.textSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      activeAssets.toString(),
                      style: TextStyle(
                        fontSize: 26,
                        height: 32 / 26,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    Text(
                      'Assets tracked',
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.surfaceCard,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: context.borderSubtle),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('today_spent_summary_card'),
                borderRadius: BorderRadius.circular(18),
                onTap: () => _openSpendingBreakdown(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: context.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.receipt_long_outlined,
                            size: 18,
                            color: context.brandAccent,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: context.textSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formattedExpenses,
                        style: TextStyle(
                          fontSize: 22,
                          height: 32 / 22,
                          fontWeight: FontWeight.w700,
                          color: expenseColor ?? context.textPrimary,
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            'Total spent',
                            style: TextStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              color: context.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.bar_chart_rounded,
                          size: 15,
                          color: context.textSecondary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _openSpendingBreakdown(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const FinancialAnalyticsScreen(),
      ),
    );
  }
}

class _QuickAddSection extends StatelessWidget {
  const _QuickAddSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick add',
          style: TextStyle(
            fontSize: 16,
            height: 22 / 16,
            fontWeight: FontWeight.w700,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _QuickAddTile(
                icon: Icons.checklist_outlined,
                label: 'Task',
                onTap: () => _openAddTask(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _QuickAddTile(
                icon: Icons.inventory_2_outlined,
                label: 'Asset',
                onTap: () => _openAddAsset(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _QuickAddTile(
                icon: Icons.receipt_long_outlined,
                label: 'Expense',
                onTap: () => _openAddExpense(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _QuickAddTile(
                icon: Icons.bolt_outlined,
                label: 'Bill',
                onTap: () => _openAddBill(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _openAddTask(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddTaskSheet(),
    );
  }

  void _openAddAsset(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddAssetSheet(),
    );
  }

  void _openAddExpense(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddExpenseSheet(),
    );
  }

  void _openAddBill(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddBillSheet(),
    );
  }
}

class _QuickAddTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAddTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 80,
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: context.brandAccent),
              const SizedBox(height: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SanctuarySetupCard extends ConsumerWidget {
  const _SanctuarySetupCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordsAsync = ref.watch(dashboardRecordsStreamProvider);
    final documentsAsync = ref.watch(dashboardDocumentsStreamProvider);
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);

    final records = recordsAsync.value ?? const [];
    final documents = documentsAsync.value ?? const [];
    final tasks = tasksAsync.value ?? const [];

    final bool hasAssets = records.any((r) => r.record.recordType == 'asset');
    final bool hasDocuments = documents.isNotEmpty;
    final bool hasTasks = tasks.isNotEmpty;

    final int completedCount = (hasAssets ? 1 : 0) + (hasDocuments ? 1 : 0) + (hasTasks ? 1 : 0);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: context.isDarkMode ? const Color(0xFF35634D) : AppColors.brandAccentBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Set up your sanctuary',
                  style: TextStyle(
                    fontSize: 17,
                    height: 24 / 17,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$completedCount of 3',
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w600,
                  color: context.brandAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: completedCount > 0 ? context.brandAccent : context.borderSubtle,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: completedCount > 1 ? context.brandAccent : context.borderSubtle,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: completedCount > 2 ? context.brandAccent : context.borderSubtle,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: context.brandAccent,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: hasAssets
                      ? const Icon(Icons.check, size: 16, color: Color(0xFF0F1A14))
                      : const Text(
                          '1',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F1A14),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add your first asset',
                      style: TextStyle(
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'A vehicle, appliance or home. It takes under a minute.',
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        color: context.textSecondary,
                      ),
                    ),
                    if (!hasAssets) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: context.brandAccent,
                            foregroundColor: const Color(0xFF0F1A14),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => _openAddAsset(context),
                          child: const Text(
                            'Add asset',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _openAddDocument(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: hasDocuments
                          ? BoxDecoration(
                              color: context.brandAccent,
                              shape: BoxShape.circle,
                            )
                          : BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.isDarkMode
                                    ? const Color(0xFF3A453F)
                                    : context.borderSubtle,
                                width: 1.5,
                              ),
                            ),
                      child: Center(
                        child: hasDocuments
                            ? const Icon(Icons.check, size: 16, color: Color(0xFF0F1A14))
                            : Text(
                                '2',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.textSecondary,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Attach a receipt or warranty',
                        style: TextStyle(
                          fontSize: 15,
                          height: 20 / 15,
                          fontWeight: FontWeight.w600,
                          color: hasDocuments ? context.textPrimary : context.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _openAddTask(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: hasTasks
                          ? BoxDecoration(
                              color: context.brandAccent,
                              shape: BoxShape.circle,
                            )
                          : BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.isDarkMode
                                    ? const Color(0xFF3A453F)
                                    : context.borderSubtle,
                                width: 1.5,
                              ),
                            ),
                      child: Center(
                        child: hasTasks
                            ? const Icon(Icons.check, size: 16, color: Color(0xFF0F1A14))
                            : Text(
                                '3',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.textSecondary,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Set a maintenance reminder',
                        style: TextStyle(
                          fontSize: 15,
                          height: 20 / 15,
                          fontWeight: FontWeight.w600,
                          color: hasTasks ? context.textPrimary : context.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openAddAsset(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddAssetSheet(),
    );
  }

  void _openAddDocument(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddDocumentSheet(),
    );
  }

  void _openAddTask(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddTaskSheet(),
    );
  }
}

class _Next30DaysSection extends ConsumerWidget {
  final DateTime now;

  const _Next30DaysSection({required this.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);
    final billsAsync = ref.watch(upcomingBillsStreamProvider);

    final tasks = tasksAsync.value ?? const [];
    final bills = billsAsync.value ?? const [];

    final focusTasks = tasks.where((t) {
      final task = t.task;
      return task.isPending && (task.isOverdue(now) || task.isDueToday(now));
    }).toList();

    focusTasks.sort((a, b) {
      final aOverdue = a.task.isOverdue(now);
      final bOverdue = b.task.isOverdue(now);
      if (aOverdue && !bOverdue) return -1;
      if (!aOverdue && bOverdue) return 1;
      return 0;
    });

    final pmsTasks = tasks
        .where((t) => t.task.isPmsTask && t.task.isPending)
        .toList();

    final String maintenanceCaption;
    if (pmsTasks.isEmpty) {
      maintenanceCaption = 'Maintenance: nothing scheduled';
    } else if (pmsTasks.length == 1) {
      maintenanceCaption = 'Maintenance: ${pmsTasks.first.record.title}';
    } else {
      maintenanceCaption = 'Maintenance: ${pmsTasks.length} scheduled';
    }

    final billTotalsByCurrency = CurrencyFormatter.sumByCurrency(
      bills.map(
        (b) => (
          currencyCode: b.bill.currencyCode,
          amountMinor: b.bill.amountDueMinor,
        ),
      ),
    );
    final formattedBillsTotal =
        CurrencyFormatter.formatTotalsByCurrency(billTotalsByCurrency);
    final billsCountLabel =
        '${bills.length} ${bills.length == 1 ? 'bill and renewal' : 'bills and renewals'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Next 30 days',
                style: AppTypography.sectionTitle.copyWith(
                  color: context.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              key: const Key('next_30_days_see_all_button'),
              style: TextButton.styleFrom(
                foregroundColor: context.brandAccent,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ActivityHistoryScreen(
                      initialFilter: ActivityHistoryFilter.bills,
                    ),
                  ),
                );
              },
              child: const Text(
                'See all',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        billsCountLabel,
                        style: AppTypography.bodySecondary.copyWith(
                          color: context.textSecondary,
                          fontWeight: FontWeight.w500,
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
                          bills.isEmpty ? 'All up to date' : formattedBillsTotal,
                          style: bills.isEmpty
                              ? AppTypography.caption.copyWith(
                                  color: context.brandAccent,
                                  fontWeight: FontWeight.w600,
                                )
                              : AppTypography.bodySecondary.copyWith(
                                  color: context.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (bills.isNotEmpty) ...[
                Divider(height: 1, color: context.borderSubtle),
                for (int i = 0; i < bills.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: context.borderSubtle),
                  _Next30DaysBillRow(item: bills[i], now: now),
                ],
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10, left: 2),
          child: Text(
            maintenanceCaption,
            style: AppTypography.caption.copyWith(
              color: context.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (focusTasks.isNotEmpty) ...[
          const SizedBox(height: 14),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: focusTasks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, index) {
              return _FocusTaskTile(item: focusTasks[index], now: now);
            },
          ),
        ],
      ],
    );
  }
}

class _FocusTaskTile extends ConsumerWidget {
  final RecordWithTask item;
  final DateTime now;

  const _FocusTaskTile({
    required this.item,
    required this.now,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOverdue = item.task.isOverdue(now);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => TaskDetailSheet(item: item),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14.0),
          child: Row(
            children: [
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                tooltip: 'Mark as completed',
                icon: const Icon(
                  Icons.radio_button_unchecked,
                  color: AppColors.textSecondary,
                  size: 26,
                ),
                onPressed: () => _toggleTask(context, ref, item),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.record.title,
                      style: AppTypography.cardTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isOverdue
                                ? AppColors.statusDangerFill
                                : AppColors.statusWarningFill,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isOverdue ? 'OVERDUE' : 'DUE TODAY',
                            style: AppTypography.badge.copyWith(
                              color: isOverdue
                                  ? AppColors.statusDangerText
                                  : AppColors.statusWarningText,
                            ),
                          ),
                        ),
                        if (item.linkedAssetTitle != null)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 140),
                            child: Text(
                              '• ${item.linkedAssetTitle!}',
                              style: AppTypography.caption,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleTask(BuildContext context, WidgetRef ref, RecordWithTask item) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final completed = await completeTaskWithPmsGuard(
        context: context,
        ref: ref,
        item: item,
      );
      if (!completed || !context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Completed "${item.record.title}"'),
          backgroundColor: AppColors.brandPrimary,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Failed to complete task: $e'),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
    }
  }
}

class _Next30DaysBillRow extends StatelessWidget {
  final RecordWithBill item;
  final DateTime now;

  const _Next30DaysBillRow({
    required this.item,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final bill = item.bill;
    final daysUntilDue = bill.daysUntilDue(now);
    final isOverdue =
        bill.isPastDueAt(now) || (daysUntilDue != null && daysUntilDue < 0);
    final isNearTerm = !isOverdue && daysUntilDue != null && daysUntilDue <= 14;
    final isUrgentOrNearTerm = isOverdue || isNearTerm;

    final String dueLineText;
    if (bill.dueDate != null) {
      final dateStr = _formatShortMonthDay(bill.dueDate!);
      final String relativeLabel;
      if (isOverdue && daysUntilDue != null) {
        final overdueDays = daysUntilDue.abs();
        relativeLabel = overdueDays == 1
            ? '1 day overdue'
            : '$overdueDays days overdue';
      } else if (daysUntilDue == 0) {
        relativeLabel = 'today';
      } else if (daysUntilDue == 1) {
        relativeLabel = 'in 1 day';
      } else if (daysUntilDue != null) {
        relativeLabel = 'in $daysUntilDue days';
      } else {
        relativeLabel = 'upcoming';
      }
      dueLineText = 'Due $dateStr · $relativeLabel';
    } else {
      dueLineText = 'Upcoming';
    }

    final Color dueColor;
    if (isOverdue) {
      dueColor = context.isDarkMode
          ? AppColors.statusDangerStroke
          : AppColors.statusDangerText;
    } else if (isNearTerm) {
      dueColor = context.isDarkMode
          ? AppColors.statusWarningStroke
          : AppColors.statusWarningText;
    } else {
      dueColor = context.textSecondary;
    }

    final Color payBg = isUrgentOrNearTerm
        ? context.brandAccent
        : context.surfaceContainerLow;
    final Color payFg = isUrgentOrNearTerm
        ? (context.isDarkMode
            ? const Color(0xFF0F1A14)
            : AppColors.brandOnPrimary)
        : context.textSecondary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openBillDetail(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      item.record.title,
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    bill.formattedAmountDue,
                    style: AppTypography.bodyPrimary.copyWith(
                      fontWeight: FontWeight.w700,
                      color: context.brandAccent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      dueLineText,
                      style: AppTypography.bodySecondary.copyWith(
                        color: dueColor,
                        fontWeight: isUrgentOrNearTerm
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: payBg,
                      foregroundColor: payFg,
                      elevation: 0,
                      minimumSize: const Size(68, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _openBillDetail(context),
                    child: const Text(
                      'Pay',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openBillDetail(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BillDetailSheet(item: item),
    );
  }
}

class _RecentActivitySection extends ConsumerWidget {
  const _RecentActivitySection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recordsAsync = ref.watch(dashboardRecordsStreamProvider);
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);
    final expensesAsync = ref.watch(dashboardExpensesStreamProvider);
    final billsAsync = ref.watch(dashboardBillsStreamProvider);

    if (recordsAsync.isLoading && tasksAsync.isLoading && expensesAsync.isLoading && billsAsync.isLoading) {
      return const SizedBox.shrink();
    }

    if (recordsAsync.hasError) {
      return Padding(
        padding: const EdgeInsets.all(8.0),
        child: Text(
          'Error loading activity records: ${recordsAsync.error}',
          style: AppTypography.caption.copyWith(color: AppColors.statusDangerStroke),
        ),
      );
    }
    if (tasksAsync.hasError) {
      return Padding(
        padding: const EdgeInsets.all(8.0),
        child: Text(
          'Error loading activity tasks: ${tasksAsync.error}',
          style: AppTypography.caption.copyWith(color: AppColors.statusDangerStroke),
        ),
      );
    }
    if (expensesAsync.hasError) {
      return Padding(
        padding: const EdgeInsets.all(8.0),
        child: Text(
          'Error loading activity expenses: ${expensesAsync.error}',
          style: AppTypography.caption.copyWith(color: AppColors.statusDangerStroke),
        ),
      );
    }

    final records = recordsAsync.value ?? const [];
    final tasks = tasksAsync.value ?? const [];
    final expenses = expensesAsync.value ?? const [];
    final bills = billsAsync.value ?? const [];

    final allItems = <_RecentActivityItem>[];

    for (final r in records) {
      if (r.record.recordType == 'asset') {
        allItems.add(
          _RecentActivityItem(
            title: r.record.title,
            typeLabel: 'Asset',
            updatedAt: r.record.updatedAt,
            onTap: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => AssetDetailSheet(item: r),
              );
            },
          ),
        );
      }
    }

    for (final t in tasks) {
      allItems.add(
        _RecentActivityItem(
          title: t.record.title,
          typeLabel: 'Task',
          updatedAt: t.record.updatedAt,
          onTap: () {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => TaskDetailSheet(item: t),
            );
          },
        ),
      );
    }

    for (final e in expenses) {
      allItems.add(
        _RecentActivityItem(
          title: e.record.title,
          typeLabel: 'Expense',
          updatedAt: e.record.updatedAt,
          onTap: () {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => ExpenseDetailSheet(item: e),
            );
          },
        ),
      );
    }

    for (final b in bills) {
      allItems.add(
        _RecentActivityItem(
          title: b.record.title,
          typeLabel: 'Bill',
          updatedAt: b.record.updatedAt,
          onTap: () {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => BillDetailSheet(item: b),
            );
          },
        ),
      );
    }

    allItems.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final recentDisplay = allItems.take(4).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent records',
                style: AppTypography.sectionTitle.copyWith(
                  color: context.textPrimary,
                ),
              ),
            ),
            TextButton(
              key: const Key('recent_activity_see_all_button'),
              style: TextButton.styleFrom(
                foregroundColor: context.brandAccent,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ActivityHistoryScreen(
                      initialFilter: ActivityHistoryFilter.all,
                    ),
                  ),
                );
              },
              child: const Text(
                'See all',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (recentDisplay.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: Text(
              'No recent activity recorded yet.',
              style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
            ),
          )
        else
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: context.surfaceCard,
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              border: Border.all(color: context.borderSubtle),
            ),
            child: Column(
              children: [
                for (int i = 0; i < recentDisplay.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: context.borderSubtle),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: recentDisplay[i].onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                recentDisplay[i].title,
                                style: AppTypography.bodyPrimary.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: context.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              recentDisplay[i].typeLabel,
                              style: AppTypography.caption.copyWith(
                                color: context.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _RecentActivityItem {
  final String title;
  final String typeLabel;
  final DateTime updatedAt;
  final VoidCallback onTap;

  const _RecentActivityItem({
    required this.title,
    required this.typeLabel,
    required this.updatedAt,
    required this.onTap,
  });
}
