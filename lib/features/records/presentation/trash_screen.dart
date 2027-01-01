import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/services/app_preferences.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../tasks/domain/task_reminder_helper.dart';
import '../domain/record.dart';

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

const List<({String id, String label})> _trashTypeFilters = [
  (id: 'all', label: 'All'),
  (id: 'asset', label: 'Assets'),
  (id: 'task', label: 'Tasks'),
  (id: 'bill', label: 'Bills'),
  (id: 'expense', label: 'Expenses'),
  (id: 'document', label: 'Documents'),
];

/// Best-effort cleanup of Domora-owned Vault files whose resolved path resides
/// strictly inside `${appDocsDir}/vault`.
///
/// Paths outside Domora's `vault/` folder (including relative paths, traversal
/// segments such as `../outside.pdf`, directories, and escaping symlinks) are
/// skipped and never deleted.
@visibleForTesting
Future<void> deleteOwnedVaultFiles(
  Iterable<String> filePaths, {
  Directory? appDocsDir,
}) async {
  final candidates = filePaths
      .map((path) => path.trim())
      .where((path) => path.isNotEmpty)
      .toSet();
  if (candidates.isEmpty) return;

  final Directory resolvedAppDocsDir;
  try {
    resolvedAppDocsDir = appDocsDir ?? await getApplicationDocumentsDirectory();
  } catch (e) {
    debugPrint('Failed to resolve app documents directory for vault cleanup: $e');
    return;
  }

  final vaultRootDir = Directory(p.join(resolvedAppDocsDir.path, 'vault'));
  if (!await vaultRootDir.exists()) return;

  final canonicalVaultRoot = p.canonicalize(vaultRootDir.path);
  final String realVaultRoot;
  try {
    realVaultRoot = p.canonicalize(await vaultRootDir.resolveSymbolicLinks());
  } catch (e) {
    debugPrint('Failed to resolve vault directory symbolic links: $e');
    return;
  }

  for (final rawPath in candidates) {
    try {
      if (!p.isAbsolute(rawPath)) {
        debugPrint('Skipping non-absolute path during vault cleanup: $rawPath');
        continue;
      }

      final canonicalTarget = p.canonicalize(rawPath);
      if (!p.isWithin(canonicalVaultRoot, canonicalTarget)) {
        debugPrint('Skipping non-vault file path during trash cleanup: $rawPath');
        continue;
      }

      final entityType = await FileSystemEntity.type(
        canonicalTarget,
        followLinks: false,
      );
      if (entityType != FileSystemEntityType.file) {
        continue;
      }

      final file = File(canonicalTarget);
      final realTarget = p.canonicalize(await file.resolveSymbolicLinks());
      if (!p.isWithin(realVaultRoot, realTarget)) {
        debugPrint('Skipping symlink escaping vault directory: $rawPath');
        continue;
      }

      await file.delete();
    } catch (e) {
      debugPrint('Failed to delete vault attachment "$rawPath": $e');
    }
  }
}

/// Recently Deleted (Trash) screen allowing users to inspect, restore,
/// permanently delete, or empty soft-deleted records across all record types.
class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  String _selectedTypeFilter = 'all';
  final Set<String> _busyIds = <String>{};
  bool _isEmptying = false;

  String _formatDeletedDate(DateTime? deletedAt) {
    if (deletedAt == null) return 'Deleted recently';
    final local = deletedAt.toLocal();
    return 'Deleted ${_monthsShort[local.month - 1]} ${local.day}, ${local.year}';
  }

  ({IconData icon, String label}) _metaForRecordType(String recordType) {
    switch (recordType) {
      case 'asset':
        return (icon: Icons.inventory_2_outlined, label: 'Asset');
      case 'task':
        return (icon: Icons.check_circle_outline_rounded, label: 'Task');
      case 'bill':
        return (icon: Icons.receipt_long_outlined, label: 'Bill');
      case 'expense':
        return (icon: Icons.payments_outlined, label: 'Expense');
      case 'document':
        return (icon: Icons.description_outlined, label: 'Document');
      default:
        return (icon: Icons.folder_outlined, label: 'Record');
    }
  }

  Future<void> _handleRestore(Record record) async {
    if (_isEmptying || _busyIds.contains(record.id)) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final recordRepo = container.read(recordRepositoryProvider);
    final taskRepo = container.read(taskRepositoryProvider);
    final notifications = container.read(notificationServiceProvider);
    final reminderTime = container.read(appPreferencesProvider).reminderTime;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final snackBg =
        context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;

    setState(() => _busyIds.add(record.id));
    try {
      final restored = await recordRepo.restoreRecord(record.id);
      if (!restored) {
        invalidateWorkspaceProvidersContainer(container);
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('"${record.title}" is no longer in Trash'),
              backgroundColor: snackBg,
            ),
          );
        return;
      }

      if (record.recordType == 'task') {
        try {
          final activeTasks = await taskRepo.getTasksByWorkspace(record.workspaceId);
          for (final item in activeTasks) {
            if (item.record.id == record.id &&
                (item.task.status == 'pending' || item.task.status == 'in_progress')) {
              await syncTaskDueReminder(
                notifications: notifications,
                taskRecordId: item.record.id,
                title: item.record.title,
                dueDate: item.task.dueDate,
                reminderTime: reminderTime,
                isActivePending: true,
              );
              break;
            }
          }
        } catch (e) {
          debugPrint('Failed to sync restored task reminder for ${record.id}: $e');
        }
      }

      invalidateWorkspaceProvidersContainer(container);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Restored "${record.title}"'),
            backgroundColor: snackBg,
          ),
        );
    } catch (e) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Failed to restore "${record.title}": $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(record.id));
      }
    }
  }

  Future<void> _handleDeleteForever(Record record) async {
    if (_isEmptying || _busyIds.contains(record.id)) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final recordRepo = container.read(recordRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final snackBg =
        context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor:
            Theme.of(ctx).dialogTheme.backgroundColor ?? ctx.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        title: Text(
          'Delete Forever?',
          style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
        ),
        content: Text(
          'Permanently delete "${record.title}"? This action cannot be undone.',
          style: AppTypography.bodyPrimary.copyWith(color: ctx.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: ctx.textSecondary)),
          ),
          ElevatedButton(
            key: const Key('confirm_delete_forever_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.statusDangerStroke,
              foregroundColor: Colors.white,
              minimumSize: const Size(120, 42),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete Forever'),
          ),
        ],
      ),
    );

    if (confirmed != true || _isEmptying || _busyIds.contains(record.id)) {
      return;
    }

    if (mounted) {
      setState(() => _busyIds.add(record.id));
    }

    try {
      final filePath = await recordRepo.permanentlyDeleteRecord(record.id);
      if (filePath != null && filePath.trim().isNotEmpty) {
        await deleteOwnedVaultFiles([filePath]);
      }

      container.invalidate(deletedRecordsStreamProvider);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Permanently deleted "${record.title}"'),
            backgroundColor: snackBg,
          ),
        );
    } catch (e) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Failed to permanently delete "${record.title}": $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(record.id));
      }
    }
  }

  Future<void> _handleEmptyTrash(int totalCount) async {
    if (_isEmptying || _busyIds.isNotEmpty || totalCount == 0) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final recordRepo = container.read(recordRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final snackBg =
        context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor:
            Theme.of(ctx).dialogTheme.backgroundColor ?? ctx.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        title: Text(
          'Empty Trash?',
          style: AppTypography.cardTitle.copyWith(color: ctx.textPrimary),
        ),
        content: Text(
          'Permanently delete all $totalCount ${totalCount == 1 ? 'item' : 'items'} in Trash? This action cannot be undone.',
          style: AppTypography.bodyPrimary.copyWith(color: ctx.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: ctx.textSecondary)),
          ),
          ElevatedButton(
            key: const Key('confirm_empty_trash_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.statusDangerStroke,
              foregroundColor: Colors.white,
              minimumSize: const Size(120, 42),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Empty Trash'),
          ),
        ],
      ),
    );

    if (confirmed != true || _isEmptying || _busyIds.isNotEmpty) return;

    if (mounted) {
      setState(() => _isEmptying = true);
    }

    try {
      final filePaths = await recordRepo.emptyTrash(AppConstants.defaultWorkspaceId);
      if (filePaths.isNotEmpty) {
        await deleteOwnedVaultFiles(filePaths);
      }

      container.invalidate(deletedRecordsStreamProvider);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Trash emptied'),
            backgroundColor: snackBg,
          ),
        );
    } catch (e) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Failed to empty trash: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isEmptying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final deletedAsync = ref.watch(deletedRecordsStreamProvider);
    final allDeleted = deletedAsync.asData?.value ?? const <Record>[];
    final dangerText = context.isDarkMode
        ? AppColors.statusDangerStroke
        : AppColors.statusDangerText;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recently Deleted'),
        actions: [
          if (allDeleted.isNotEmpty)
            TextButton(
              key: const Key('empty_trash_button'),
              onPressed: (_isEmptying || _busyIds.isNotEmpty)
                  ? null
                  : () => _handleEmptyTrash(allDeleted.length),
              style: TextButton.styleFrom(
                foregroundColor: dangerText,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text(
                'Empty Trash',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildFilterBar(allDeleted),
          Expanded(
            child: deletedAsync.when(
              loading: () => Center(
                child: CircularProgressIndicator(color: context.brandAccent),
              ),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Unable to load Recently Deleted items: $error',
                    style: AppTypography.bodySecondary.copyWith(color: dangerText),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              data: (records) {
                if (records.isEmpty) {
                  return _buildEmptyState();
                }

                final filtered = _selectedTypeFilter == 'all'
                    ? records
                    : records
                        .where((r) => r.recordType == _selectedTypeFilter)
                        .toList();

                if (filtered.isEmpty) {
                  return _buildFilteredEmptyState();
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) => _buildTrashCard(filtered[index]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(List<Record> allDeleted) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          for (var i = 0; i < _trashTypeFilters.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _buildFilterChip(
              id: _trashTypeFilters[i].id,
              label: _trashTypeFilters[i].label,
              count: _trashTypeFilters[i].id == 'all'
                  ? allDeleted.length
                  : allDeleted
                      .where((r) => r.recordType == _trashTypeFilters[i].id)
                      .length,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required String id,
    required String label,
    required int count,
  }) {
    final isSelected = _selectedTypeFilter == id;
    final activeBg = context.isDarkMode
        ? AppTheme.darkBrandPrimary
        : AppColors.brandPrimary;

    return GestureDetector(
      key: Key('trash_filter_$id'),
      onTap: () => setState(() => _selectedTypeFilter = id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? activeBg : context.surfaceCard,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isSelected ? activeBg : context.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                color: isSelected ? Colors.white : context.textPrimary,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: isSelected
                      ? Colors.white.withValues(alpha: 0.2)
                      : context.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? Colors.white : context.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: context.isDarkMode
                      ? AppTheme.darkBrandSecondary.withValues(alpha: 0.14)
                      : AppColors.brandAccentSage,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.delete_outline_rounded,
                  size: 28,
                  color: context.brandAccent,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Trash is Empty',
                style: AppTypography.cardTitle.copyWith(
                  fontSize: 18,
                  color: context.textPrimary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Records you move to Trash appear here so you can restore or permanently remove them.',
                style: AppTypography.bodySecondary.copyWith(
                  color: context.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilteredEmptyState() {
    final activeFilter = _trashTypeFilters.firstWhere(
      (f) => f.id == _selectedTypeFilter,
      orElse: () => (id: 'all', label: 'Items'),
    );

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.filter_list_off_rounded,
                size: 32,
                color: context.textTertiary,
              ),
              const SizedBox(height: 12),
              Text(
                'No deleted ${activeFilter.label.toLowerCase()}',
                style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => setState(() => _selectedTypeFilter = 'all'),
                child: Text(
                  'Show all items',
                  style: TextStyle(
                    color: context.brandAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrashCard(Record record) {
    final meta = _metaForRecordType(record.recordType);
    final isBusy = _isEmptying || _busyIds.contains(record.id);
    final dangerColor = context.isDarkMode
        ? AppColors.statusDangerStroke
        : AppColors.statusDangerText;

    return Container(
      key: Key('trash_item_${record.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.isDarkMode
                      ? AppTheme.darkBrandSecondary.withValues(alpha: 0.14)
                      : AppColors.brandAccentSage,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(meta.icon, size: 20, color: context.brandAccent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.cardTitle.copyWith(
                        fontSize: 15,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: context.borderSubtle),
                          ),
                          child: Text(
                            meta.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: context.textSecondary,
                            ),
                          ),
                        ),
                        Text(
                          _formatDeletedDate(record.deletedAt),
                          style: AppTypography.caption.copyWith(
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('trash_restore_${record.id}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: context.brandAccent,
                    side: BorderSide(
                      color: context.brandAccent.withValues(alpha: 0.45),
                    ),
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isBusy ? null : () => _handleRestore(record),
                  icon: const Icon(Icons.restore_rounded, size: 16),
                  label: const Text(
                    'Restore',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('trash_delete_forever_${record.id}'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: dangerColor,
                    side: BorderSide(
                      color: AppColors.statusDangerStroke.withValues(alpha: 0.55),
                    ),
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isBusy ? null : () => _handleDeleteForever(record),
                  icon: const Icon(Icons.delete_forever_rounded, size: 16),
                  label: const Text(
                    'Delete Forever',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
