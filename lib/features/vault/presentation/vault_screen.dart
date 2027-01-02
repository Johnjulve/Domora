import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/sanctuary_confirm_dialog.dart';
import '../../records/domain/record.dart';
import '../../records/presentation/widgets/asset_picker_sheet.dart';
import '../../records/presentation/widgets/record_section_card.dart';
import '../domain/document_item.dart';
import '../domain/vault_asset_matcher.dart';

const _allowedDocumentExtensions = [
  'pdf',
  'png',
  'jpg',
  'jpeg',
  'txt',
  'doc',
  'docx',
  'csv',
];

const _monthNames = [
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

/// Checks asynchronously whether a local Vault attachment path still exists on disk.
final localFileExistsProvider = FutureProvider.autoDispose.family<bool, String>((ref, path) async {
  if (path.trim().isEmpty) return false;
  return await File(path).exists();
});

bool _hasLocalFilePath(String? filePath) => filePath != null && filePath.trim().isNotEmpty;

bool _isImageDocument(DocumentItem doc) {
  final mime = doc.mimeType?.toLowerCase() ?? '';
  if (mime.startsWith('image/')) return true;
  final lower = doc.fileName.toLowerCase();
  return lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp');
}

String _detectDocumentMimeType(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.pdf')) return 'application/pdf';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.txt')) return 'text/plain';
  if (lower.endsWith('.doc') || lower.endsWith('.docx')) return 'application/msword';
  if (lower.endsWith('.csv')) return 'text/csv';
  return 'application/octet-stream';
}

String _formatMonthYear(DateTime dateTime) {
  final local = dateTime.toLocal();
  return '${_monthNames[local.month - 1]} ${local.year}';
}

String _formatCardSubtitle(DocumentItem doc, DocumentType docType) {
  final lower = doc.fileName.toLowerCase();
  final mime = doc.mimeType?.toLowerCase() ?? '';
  final String kind;
  if (_isImageDocument(doc)) {
    kind = '${docType.label} photo';
  } else if (mime == 'application/pdf' || lower.endsWith('.pdf')) {
    kind = 'PDF document';
  } else {
    kind = '${docType.label} document';
  }
  if (doc.fileSizeBytes != null && doc.fileSizeBytes! > 0) {
    return '$kind, ${doc.formattedFileSize}';
  }
  return kind;
}

String _formatFileSummary(DocumentItem doc) {
  final mime = doc.mimeType?.toLowerCase() ?? '';
  final lower = doc.fileName.toLowerCase();
  final String typeLabel;
  if (mime == 'image/jpeg' || lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    typeLabel = 'JPEG image';
  } else if (mime == 'image/png' || lower.endsWith('.png')) {
    typeLabel = 'PNG image';
  } else if (mime.startsWith('image/')) {
    typeLabel = 'Image file';
  } else if (mime == 'application/pdf' || lower.endsWith('.pdf')) {
    typeLabel = 'PDF document';
  } else if (mime == 'text/plain' || lower.endsWith('.txt')) {
    typeLabel = 'Text file';
  } else if (mime == 'text/csv' || lower.endsWith('.csv')) {
    typeLabel = 'CSV file';
  } else if (mime == 'application/msword' || lower.endsWith('.doc') || lower.endsWith('.docx')) {
    typeLabel = 'Word document';
  } else {
    typeLabel = 'Document';
  }
  if (doc.fileSizeBytes != null && doc.fileSizeBytes! > 0) {
    return '$typeLabel, ${doc.formattedFileSize}';
  }
  return typeLabel;
}

Future<String> _copyFileToVault(String sourcePath, String fileName) async {
  final appDocDir = await getApplicationDocumentsDirectory();
  final vaultDir = Directory(p.join(appDocDir.path, 'vault'));
  if (!await vaultDir.exists()) {
    await vaultDir.create(recursive: true);
  }
  final timestamp = DateTime.now().millisecondsSinceEpoch;
  final safeFileName = '${timestamp}_${p.basename(fileName)}';
  final targetPath = p.join(vaultDir.path, safeFileName);
  await File(sourcePath).copy(targetPath);
  return targetPath;
}

class VaultScreen extends ConsumerStatefulWidget {
  const VaultScreen({super.key});

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<RecordWithDocument> _applySearch(List<RecordWithDocument> docs) {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return docs;
    return docs.where((item) {
      final docType = DocumentType.fromString(item.document.documentType);
      return item.record.title.toLowerCase().contains(query) ||
          item.document.fileName.toLowerCase().contains(query) ||
          docType.label.toLowerCase().contains(query) ||
          (item.linkedAssetTitle?.toLowerCase().contains(query) ?? false) ||
          (item.record.description?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  List<({String monthYear, List<RecordWithDocument> items})> _groupByMonthYear(
    List<RecordWithDocument> docs,
  ) {
    final groups = <String, List<RecordWithDocument>>{};
    for (final item in docs) {
      final key = _formatMonthYear(item.record.createdAt);
      groups.putIfAbsent(key, () => []).add(item);
    }
    return [
      for (final entry in groups.entries) (monthYear: entry.key, items: entry.value),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final docsAsync = ref.watch(activeDocumentsStreamProvider);
    final selectedFilter = ref.watch(selectedVaultFilterProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Text(
                'Document Vault',
                style: AppTypography.pageHeader.copyWith(
                  color: context.textPrimary,
                ),
              ),
            ),

            // Search Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _searchQuery = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search documents',
                  prefixIcon: Icon(Icons.search, color: context.textTertiary, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.close, color: context.textTertiary, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: context.surfaceCard,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: context.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: context.borderSubtle),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
                  ),
                ),
              ),
            ),

            // Filter Pills
            _VaultFilterChips(
              selectedFilter: selectedFilter,
              onFilterSelected: (filter) =>
                  ref.read(selectedVaultFilterProvider.notifier).setFilter(filter),
            ),

            // Documents List
            Expanded(
              child: docsAsync.when(
                loading: () => Center(
                  child: CircularProgressIndicator(color: context.brandAccent),
                ),
                error: (err, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: AppColors.statusDangerStroke,
                          size: 48,
                        ),
                        const SizedBox(height: 12),
                        const Text('Failed to load documents', style: AppTypography.cardTitle),
                        const SizedBox(height: 8),
                        Text(
                          err.toString(),
                          style: AppTypography.bodySecondary,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
                data: (docs) {
                  final filteredDocs = _applySearch(docs);
                  if (filteredDocs.isEmpty) {
                    return _VaultEmptyState(
                      selectedFilter: selectedFilter,
                      hasSearchQuery: _searchQuery.trim().isNotEmpty,
                      onAddDocumentPressed: () => _openAddDocumentModal(context),
                      onResetFilterPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                        ref.read(selectedVaultFilterProvider.notifier).setFilter('all');
                      },
                    );
                  }

                  final grouped = _groupByMonthYear(filteredDocs);

                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
                    itemCount: grouped.length,
                    itemBuilder: (context, groupIndex) {
                      final group = grouped[groupIndex];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(
                              top: groupIndex == 0 ? 4 : 18,
                              bottom: 10,
                            ),
                            child: Text(
                              group.monthYear,
                              style: AppTypography.caption.copyWith(
                                color: context.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          for (int i = 0; i < group.items.length; i++) ...[
                            _DocumentCard(
                              item: group.items[i],
                              onTap: () => _openDocumentDetailModal(context, group.items[i]),
                            ),
                            if (i < group.items.length - 1) const SizedBox(height: 10),
                          ],
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openAddDocumentModal(context),
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add document'),
      ),
    );
  }

  void _openAddDocumentModal(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const AddDocumentSheet(),
    );
  }

  void _openDocumentDetailModal(BuildContext context, RecordWithDocument item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DocumentDetailSheet(item: item),
    );
  }
}

class _VaultFilterChips extends StatelessWidget {
  final String selectedFilter;
  final ValueChanged<String> onFilterSelected;

  const _VaultFilterChips({
    required this.selectedFilter,
    required this.onFilterSelected,
  });

  @override
  Widget build(BuildContext context) {
    final filterOptions = [
      (label: 'All', value: 'all'),
      (label: DocumentType.warranty.label, value: DocumentType.warranty.value),
      (label: DocumentType.receipt.label, value: DocumentType.receipt.value),
      (label: DocumentType.manual.label, value: DocumentType.manual.value),
      (label: DocumentType.deed.label, value: DocumentType.deed.value),
      (label: DocumentType.idCard.label, value: DocumentType.idCard.value),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: filterOptions.map((opt) {
          final isSelected = selectedFilter == opt.value;
          return Padding(
            padding: const EdgeInsets.only(right: 8.0),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => onFilterSelected(opt.value),
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.brandPrimary : context.surfaceCard,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isSelected ? AppColors.brandPrimary : context.borderSubtle,
                  ),
                ),
                child: Text(
                  opt.label,
                  style: isSelected
                      ? AppTypography.bodyPrimary.copyWith(
                          color: AppColors.brandOnPrimary,
                          fontWeight: FontWeight.w600,
                        )
                      : AppTypography.bodySecondary.copyWith(
                          color: context.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _VaultEmptyState extends StatelessWidget {
  final String selectedFilter;
  final bool hasSearchQuery;
  final VoidCallback onAddDocumentPressed;
  final VoidCallback onResetFilterPressed;

  const _VaultEmptyState({
    required this.selectedFilter,
    required this.hasSearchQuery,
    required this.onAddDocumentPressed,
    required this.onResetFilterPressed,
  });

  @override
  Widget build(BuildContext context) {
    final isFiltered = selectedFilter != 'all' || hasSearchQuery;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: context.isDarkMode
                        ? context.surfaceContainerLow
                        : AppColors.brandAccentSage,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.lock_outline, color: context.brandAccent, size: 36),
                ),
                const SizedBox(height: 20),
                Text(
                  isFiltered ? 'No Matching Documents' : 'Encrypted Vault Empty',
                  style: AppTypography.cardTitle,
                ),
                const SizedBox(height: 8),
                Text(
                  isFiltered
                      ? 'Try selecting a different filter chip or clearing your search.'
                      : 'Store appliance warranties, purchase receipts, vehicle titles, and user manuals offline.',
                  style: AppTypography.bodySecondary,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                if (!isFiltered)
                  ElevatedButton.icon(
                    onPressed: onAddDocumentPressed,
                    icon: const Icon(Icons.add),
                    label: const Text('Add First Document'),
                  )
                else
                  OutlinedButton(
                    onPressed: onResetFilterPressed,
                    child: const Text('View All Documents'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DocumentCard extends ConsumerWidget {
  final RecordWithDocument item;
  final VoidCallback onTap;

  const _DocumentCard({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final record = item.record;
    final doc = item.document;
    final docType = DocumentType.fromString(doc.documentType);
    final hasFilePath = _hasLocalFilePath(doc.filePath);
    final fileExistsAsync = hasFilePath ? ref.watch(localFileExistsProvider(doc.filePath!)) : null;
    final fileExists = hasFilePath && fileExistsAsync?.asData?.value == true;
    final isFileMissing = hasFilePath && fileExistsAsync?.asData?.value == false;
    final warningFill = context.isDarkMode
        ? AppColors.statusWarningStroke.withValues(alpha: 0.22)
        : AppColors.statusWarningFill;
    final warningText =
        context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Thumbnail Preview Box (52x58)
                _DocumentThumbnail(
                  doc: doc,
                  docType: docType,
                  fileExists: fileExists,
                ),
                const SizedBox(width: 14),

                // Title & Metadata
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        record.title,
                        style: AppTypography.cardTitle.copyWith(
                          color: context.textPrimary,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _formatCardSubtitle(doc, docType),
                        style: AppTypography.bodySecondary.copyWith(
                          color: context.textSecondary,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (isFileMissing || item.linkedAssetTitle != null) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (isFileMissing)
                              Container(
                                key: Key('vault_missing_file_badge_${record.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: warningFill,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: AppColors.statusWarningStroke),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.warning_amber_rounded,
                                      size: 12,
                                      color: warningText,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'FILE MISSING',
                                      style: AppTypography.badge.copyWith(color: warningText),
                                    ),
                                  ],
                                ),
                              ),
                            if (item.linkedAssetTitle != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: context.isDarkMode
                                      ? context.surfaceContainerLow
                                      : AppColors.brandAccentSage,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.link, size: 12, color: context.brandAccent),
                                    const SizedBox(width: 4),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 150),
                                      child: Text(
                                        item.linkedAssetTitle!,
                                        style: AppTypography.badge.copyWith(
                                          color: context.brandAccent,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, color: context.textTertiary, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DocumentThumbnail extends StatelessWidget {
  final DocumentItem doc;
  final DocumentType docType;
  final bool fileExists;

  const _DocumentThumbnail({
    required this.doc,
    required this.docType,
    required this.fileExists,
  });

  @override
  Widget build(BuildContext context) {
    final canRenderImage = fileExists && _isImageDocument(doc) && _hasLocalFilePath(doc.filePath);

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 52,
        height: 58,
        decoration: BoxDecoration(
          color: context.isDarkMode ? context.surfaceContainerLow : AppColors.brandAccentSage,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.borderSubtle),
        ),
        child: canRenderImage
            ? Image.file(
                File(doc.filePath!),
                width: 52,
                height: 58,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _buildIconFallback(context),
              )
            : _buildIconFallback(context),
      ),
    );
  }

  Widget _buildIconFallback(BuildContext context) {
    return Center(
      child: Icon(
        _getDocumentIcon(docType),
        color: context.brandAccent,
        size: 24,
      ),
    );
  }

  IconData _getDocumentIcon(DocumentType type) {
    switch (type) {
      case DocumentType.warranty:
        return Icons.verified_outlined;
      case DocumentType.receipt:
        return Icons.receipt_long_outlined;
      case DocumentType.manual:
        return Icons.menu_book_outlined;
      case DocumentType.deed:
        return Icons.home_work_outlined;
      case DocumentType.idCard:
        return Icons.badge_outlined;
      case DocumentType.general:
        return Icons.description_outlined;
    }
  }
}

class AddDocumentSheet extends ConsumerStatefulWidget {
  final String? initialAssetRecordId;

  const AddDocumentSheet({super.key, this.initialAssetRecordId});

  @override
  ConsumerState<AddDocumentSheet> createState() => _AddDocumentSheetState();
}

class _AddDocumentSheetState extends ConsumerState<AddDocumentSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _fileNameController = TextEditingController();
  final _fileSizeController = TextEditingController();
  final _notesController = TextEditingController();
  String _documentType = DocumentType.warranty.value;
  String? _selectedAssetRecordId;
  String? _pickedFilePath;
  String? _pickedMimeType;
  bool _isSubmitting = false;
  bool _userDismissedAutoMatch = false;
  bool _wasAutoMatched = false;
  String? _autoMatchedReason;
  VaultAssetMatch? _topMatch;

  @override
  void initState() {
    super.initState();
    _selectedAssetRecordId = widget.initialAssetRecordId;
    _titleController.addListener(_onMetadataChanged);
    _fileNameController.addListener(_onMetadataChanged);
    _notesController.addListener(_onMetadataChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _evaluateAutoMatch());
  }

  @override
  void dispose() {
    _titleController.removeListener(_onMetadataChanged);
    _fileNameController.removeListener(_onMetadataChanged);
    _notesController.removeListener(_onMetadataChanged);
    _titleController.dispose();
    _fileNameController.dispose();
    _fileSizeController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  List<VaultAssetCandidate> _buildCandidates(
    List<RecordWithAsset> activeAssets,
    Map<String, String> plates,
  ) {
    return [
      for (final asset in activeAssets)
        VaultAssetCandidate(
          asset: asset,
          licensePlate: plates[asset.record.id],
        ),
    ];
  }

  void _onMetadataChanged() {
    _evaluateAutoMatch(rebuildAlways: true);
  }

  void _evaluateAutoMatch({bool rebuildAlways = false}) {
    if (!mounted) return;
    if (widget.initialAssetRecordId != null) {
      if (rebuildAlways) setState(() {});
      return;
    }

    final activeAssets = ref.read(activeAssetsStreamProvider).asData?.value ?? const [];
    final plates = ref.read(workspaceLicensePlatesStreamProvider).asData?.value ?? const {};
    final topMatch = VaultAssetMatcher.findMatchingAssetsForDocument(
      title: _titleController.text,
      fileName: _fileNameController.text,
      description: _notesController.text,
      candidates: _buildCandidates(activeAssets, plates),
    ).firstOrNull;

    var nextSelectedId = _selectedAssetRecordId;
    var nextWasAutoMatched = _wasAutoMatched;
    var nextReason = _autoMatchedReason;

    if (_wasAutoMatched) {
      if (topMatch != null && topMatch.shouldAutoPreselect && !_userDismissedAutoMatch) {
        nextSelectedId = topMatch.asset.record.id;
        nextReason = topMatch.reason;
      } else {
        nextSelectedId = null;
        nextWasAutoMatched = false;
        nextReason = null;
      }
    } else if (_selectedAssetRecordId == null &&
        topMatch != null &&
        topMatch.shouldAutoPreselect &&
        !_userDismissedAutoMatch) {
      nextSelectedId = topMatch.asset.record.id;
      nextWasAutoMatched = true;
      nextReason = topMatch.reason;
    }

    final changed = nextSelectedId != _selectedAssetRecordId ||
        nextWasAutoMatched != _wasAutoMatched ||
        nextReason != _autoMatchedReason ||
        topMatch?.asset.record.id != _topMatch?.asset.record.id ||
        topMatch?.reason != _topMatch?.reason;

    if (changed || rebuildAlways) {
      setState(() {
        _topMatch = topMatch;
        _selectedAssetRecordId = nextSelectedId;
        _wasAutoMatched = nextWasAutoMatched;
        _autoMatchedReason = nextReason;
      });
    }
  }

  Future<void> _pickFile({bool imageOnly = false}) async {
    try {
      final file = await FilePicker.pickFile(
        type: imageOnly ? FileType.image : FileType.custom,
        allowedExtensions: imageOnly ? null : _allowedDocumentExtensions,
      );

      if (file != null) {
        final fileSize = file.lengthSync() ?? await file.length();
        if (!mounted) return;
        setState(() {
          _pickedFilePath = file.path;
          _fileNameController.text = file.name;
          if (fileSize != null && fileSize > 0) {
            _fileSizeController.text = (fileSize / 1024).round().toString();
          }
          _pickedMimeType = _detectDocumentMimeType(file.name);
          if (_titleController.text.trim().isEmpty) {
            _titleController.text = file.name.replaceAll(RegExp(r'\.[^.]+$'), '');
          }
          final nameLower = file.name.toLowerCase();
          if (nameLower.contains('warranty')) {
            _documentType = DocumentType.warranty.value;
          } else if (nameLower.contains('receipt') || nameLower.contains('invoice')) {
            _documentType = DocumentType.receipt.value;
          } else if (nameLower.contains('manual') || nameLower.contains('guide')) {
            _documentType = DocumentType.manual.value;
          } else if (nameLower.contains('deed') ||
              nameLower.contains('title') ||
              nameLower.contains('or_cr')) {
            _documentType = DocumentType.deed.value;
          } else if (nameLower.contains('id') ||
              nameLower.contains('license') ||
              nameLower.contains('passport')) {
            _documentType = DocumentType.idCard.value;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('File picker error: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    try {
      final repo = ref.read(documentRepositoryProvider);
      final recordId = const Uuid().v4();
      final now = DateTime.now().toUtc();
      final notes = _notesController.text.trim();
      final title = _titleController.text.trim();
      final fileName = _fileNameController.text.trim();

      String? savedFilePath;
      if (_pickedFilePath != null) {
        savedFilePath = await _copyFileToVault(_pickedFilePath!, fileName);
      }

      final parsedSizeKb = int.tryParse(_fileSizeController.text.trim());
      final int? fileSizeBytes =
          parsedSizeKb != null && parsedSizeKb > 0 ? parsedSizeKb * 1024 : null;

      final mimeType = _pickedMimeType ?? _detectDocumentMimeType(fileName);

      await repo.createDocumentRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'document',
          title: title,
          description: notes.isNotEmpty ? notes : null,
          createdAt: now,
          updatedAt: now,
        ),
        document: DocumentItem(
          recordId: recordId,
          fileName: fileName,
          filePath: savedFilePath,
          documentType: _documentType,
          fileSizeBytes: fileSizeBytes,
          mimeType: mimeType,
          linkedAssetRecordId: _selectedAssetRecordId,
        ),
      );

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save document: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeAssetsStreamProvider, (_, _) => _evaluateAutoMatch());
    ref.listen(workspaceLicensePlatesStreamProvider, (_, _) => _evaluateAutoMatch());

    final colorScheme = Theme.of(context).colorScheme;
    final sheetBg = Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard;
    final activeAssets = ref.watch(activeAssetsStreamProvider).asData?.value ?? const [];
    ref.watch(workspaceLicensePlatesStreamProvider);
    final topMatch = _topMatch;
    final linkedAssetTitle = _selectedAssetRecordId == null
        ? null
        : activeAssets
            .where((a) => a.record.id == _selectedAssetRecordId)
            .firstOrNull
            ?.record
            .title;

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
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'New document',
                      style: AppTypography.sectionTitle.copyWith(
                        color: context.textPrimary,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: context.textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Top 2-column Picker Cards
                Row(
                  children: [
                    Expanded(
                      child: _PickerOptionCard(
                        icon: Icons.photo_camera_outlined,
                        title: 'Take photo',
                        subtitle: 'Use the camera',
                        isSelected: false,
                        onTap: () => _pickFile(imageOnly: true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _PickerOptionCard(
                        icon: Icons.upload_file_outlined,
                        title: 'Choose file',
                        subtitle: 'From this device',
                        isSelected: _pickedFilePath != null,
                        onTap: () => _pickFile(),
                      ),
                    ),
                  ],
                ),

                if (_pickedFilePath != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: context.isDarkMode
                          ? context.surfaceContainerLow
                          : AppColors.brandAccentSage,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: context.isDarkMode
                            ? context.brandAccent
                            : AppColors.brandAccentBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_outline, color: context.brandAccent, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _fileNameController.text,
                            style: AppTypography.bodyPrimary.copyWith(
                              fontWeight: FontWeight.w600,
                              color: context.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _pickFile(),
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // Title
                TextFormField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. Fridge warranty',
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Document title is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // File Name & Size
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _fileNameController,
                        decoration: const InputDecoration(
                          labelText: 'File name',
                          hintText: 'e.g. warranty_card.pdf',
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'File name is required';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _fileSizeController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Size (KB)',
                          hintText: 'Optional',
                        ),
                        validator: (val) {
                          if (val != null && val.trim().isNotEmpty) {
                            final parsed = int.tryParse(val.trim());
                            if (parsed == null || parsed <= 0) {
                              return 'Positive #';
                            }
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Type Dropdown
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _documentType,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: DocumentType.values.map((t) {
                    return DropdownMenuItem(
                      value: t.value,
                      child: Text(t.label, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _documentType = val);
                  },
                ),
                const SizedBox(height: 12),

                // Auto-match / Suggested match banners
                if (_wasAutoMatched && _selectedAssetRecordId != null && _autoMatchedReason != null) ...[
                  _buildAutoMatchBanner(
                    context,
                    assetTitle: linkedAssetTitle ?? 'Asset',
                    reason: _autoMatchedReason!,
                  ),
                  const SizedBox(height: 10),
                ] else if (widget.initialAssetRecordId == null &&
                    _selectedAssetRecordId == null &&
                    topMatch != null &&
                    !topMatch.shouldAutoPreselect) ...[
                  _buildSuggestedMatchBanner(context, topMatch),
                  const SizedBox(height: 10),
                ],

                // Property or asset picker
                AssetPickerTile(
                  selectedAssetRecordId: _selectedAssetRecordId,
                  onAssetChanged: (assetId) {
                    setState(() {
                      _selectedAssetRecordId = assetId;
                      _wasAutoMatched = false;
                      _autoMatchedReason = null;
                      if (assetId == null) {
                        _userDismissedAutoMatch = true;
                      }
                    });
                  },
                ),
                const SizedBox(height: 12),

                // Notes
                TextFormField(
                  controller: _notesController,
                  decoration: const InputDecoration(
                    labelText: 'Notes (optional)',
                    hintText: 'Coverage duration, claim procedures, policy numbers...',
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 16),

                if (_pickedFilePath == null && _fileNameController.text.trim().isEmpty) ...[
                  Text(
                    'Add a photo or file to save',
                    textAlign: TextAlign.center,
                    style: AppTypography.caption.copyWith(color: context.textSecondary),
                  ),
                  const SizedBox(height: 8),
                ],

                SizedBox(
                  height: 50,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _isSubmitting ? null : _submit,
                    child: _isSubmitting
                        ? SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.onPrimary,
                            ),
                          )
                        : const Text('Save document'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAutoMatchBanner(
    BuildContext context, {
    required String assetTitle,
    required String reason,
  }) {
    return Container(
      key: const Key('vault_auto_match_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: adaptiveSageFill(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: context.brandAccent.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_outlined, size: 18, color: context.brandAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Auto-linked to $assetTitle ($reason)',
              style: AppTypography.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: context.textPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            key: const Key('vault_auto_match_unlink_button'),
            onPressed: () {
              setState(() {
                _userDismissedAutoMatch = true;
                _wasAutoMatched = false;
                _autoMatchedReason = null;
                _selectedAssetRecordId = null;
              });
            },
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestedMatchBanner(BuildContext context, VaultAssetMatch match) {
    return Container(
      key: const Key('vault_suggested_match_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Row(
        children: [
          Icon(Icons.link_outlined, size: 18, color: context.brandAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Suggested match: ${match.asset.record.title} (${match.reason})',
              style: AppTypography.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: context.textPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            key: const Key('vault_suggested_match_link_button'),
            onPressed: () {
              setState(() {
                _selectedAssetRecordId = match.asset.record.id;
                _wasAutoMatched = false;
                _autoMatchedReason = null;
              });
            },
            child: const Text('Link'),
          ),
        ],
      ),
    );
  }
}

class _PickerOptionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _PickerOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? (context.isDarkMode ? context.surfaceContainerLow : AppColors.brandAccentSage)
              : context.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? (context.isDarkMode ? context.brandAccent : AppColors.brandAccentBorder)
                : context.borderSubtle,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: context.brandAccent, size: 24),
            const SizedBox(height: 8),
            Text(
              title,
              style: AppTypography.cardTitle.copyWith(
                fontSize: 14,
                color: context.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: AppTypography.caption.copyWith(
                color: context.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class DocumentDetailSheet extends ConsumerStatefulWidget {
  final RecordWithDocument item;

  const DocumentDetailSheet({super.key, required this.item});

  @override
  ConsumerState<DocumentDetailSheet> createState() => _DocumentDetailSheetState();
}

class _DocumentDetailSheetState extends ConsumerState<DocumentDetailSheet> {
  bool _isUpdatingLink = false;
  bool _isReattaching = false;

  bool get _isBusy => _isUpdatingLink || _isReattaching;

  Future<void> _updateLink({
    required RecordWithDocument currentItem,
    required String? targetAssetId,
    required String successMessage,
  }) async {
    if (_isBusy) return;
    setState(() => _isUpdatingLink = true);

    final previousAssetId = currentItem.document.linkedAssetRecordId;
    final colorScheme = Theme.of(context).colorScheme;

    try {
      await ref.read(documentRepositoryProvider).updateDocumentAssetLink(
            documentRecordId: currentItem.record.id,
            linkedAssetRecordId: targetAssetId,
          );
      ref.invalidate(activeDocumentsStreamProvider);
      ref.invalidate(dashboardDocumentsStreamProvider);
      if (previousAssetId != null) {
        ref.invalidate(assetDocumentsStreamProvider(previousAssetId));
      }
      if (targetAssetId != null) {
        ref.invalidate(assetDocumentsStreamProvider(targetAssetId));
      }

      if (!mounted) return;
      setState(() => _isUpdatingLink = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(successMessage, style: TextStyle(color: colorScheme.onPrimary)),
          backgroundColor: colorScheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isUpdatingLink = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to update document link: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
    }
  }

  Future<void> _reattachFile(RecordWithDocument currentItem) async {
    if (_isBusy) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final colorScheme = Theme.of(context).colorScheme;
    final doc = currentItem.document;
    final oldPath = doc.filePath;
    String? savedFilePath;

    setState(() => _isReattaching = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: _allowedDocumentExtensions,
      );
      if (file == null) {
        if (mounted) setState(() => _isReattaching = false);
        return;
      }

      final sourcePath = file.path;
      if (!_hasLocalFilePath(sourcePath)) {
        throw StateError('Selected file has no accessible path.');
      }

      savedFilePath = await _copyFileToVault(sourcePath!, file.name);
      final fileSize = file.lengthSync() ?? await file.length();
      final mimeType = _detectDocumentMimeType(file.name);

      await container.read(documentRepositoryProvider).updateDocumentFileAttachment(
            documentRecordId: currentItem.record.id,
            fileName: file.name,
            filePath: savedFilePath,
            fileSizeBytes: (fileSize != null && fileSize > 0) ? fileSize : null,
            mimeType: mimeType,
          );

      container.invalidate(activeDocumentsStreamProvider);
      container.invalidate(dashboardDocumentsStreamProvider);
      if (_hasLocalFilePath(oldPath)) {
        container.invalidate(localFileExistsProvider(oldPath!));
      }
      container.invalidate(localFileExistsProvider(savedFilePath));
      if (doc.linkedAssetRecordId != null) {
        container.invalidate(assetDocumentsStreamProvider(doc.linkedAssetRecordId!));
      }

      if (!mounted) return;
      setState(() => _isReattaching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Re-attached "${file.name}".',
            style: TextStyle(color: colorScheme.onPrimary),
          ),
          backgroundColor: colorScheme.primary,
        ),
      );
    } catch (e) {
      if (savedFilePath != null) {
        try {
          await File(savedFilePath).delete();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _isReattaching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to re-attach file: $e',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveDocs = ref.watch(dashboardDocumentsStreamProvider).asData?.value;
    final currentItem =
        liveDocs?.where((d) => d.record.id == widget.item.record.id).firstOrNull ?? widget.item;
    final record = currentItem.record;
    final doc = currentItem.document;
    final docType = DocumentType.fromString(doc.documentType);
    final hasFilePath = _hasLocalFilePath(doc.filePath);
    final fileExistsAsync = hasFilePath ? ref.watch(localFileExistsProvider(doc.filePath!)) : null;
    final fileExists = hasFilePath && fileExistsAsync?.asData?.value == true;
    final isFileMissing = hasFilePath && fileExistsAsync?.asData?.value == false;
    final colorScheme = Theme.of(context).colorScheme;
    final sheetBg = Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard;
    final dangerForeground =
        context.isDarkMode ? AppColors.statusDangerStroke : AppColors.statusDangerText;

    final activeAssets = ref.watch(activeAssetsStreamProvider).asData?.value ?? const [];
    final plates = ref.watch(workspaceLicensePlatesStreamProvider).asData?.value ?? const {};
    final suggestedMatch = doc.linkedAssetRecordId != null
        ? null
        : VaultAssetMatcher.findMatchingAssetsForDocument(
            title: record.title,
            fileName: doc.fileName,
            description: record.description,
            candidates: [
              for (final a in activeAssets)
                VaultAssetCandidate(asset: a, licensePlate: plates[a.record.id]),
            ],
          ).firstOrNull;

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
          bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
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
                            fontSize: 21,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Added to ${docType.label}',
                          style: AppTypography.bodySecondary.copyWith(
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: context.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Preview Container or Missing-File Banner
              if (isFileMissing)
                _buildMissingFileBanner(context)
              else
                _buildPreviewContainer(context, doc, docType, fileExists),

              const SizedBox(height: 16),

              // Clean Divider-Separated Metadata Rows
              Column(
                children: [
                  _buildDetailRow(context, 'File name', doc.fileName),
                  Divider(color: context.borderSubtle, height: 1),
                  _buildDetailRow(context, 'File', _formatFileSummary(doc)),
                  if (doc.linkedAssetRecordId != null) ...[
                    Divider(color: context.borderSubtle, height: 1),
                    _buildLinkedAssetRow(context, currentItem),
                  ],
                  if (record.description != null && record.description!.isNotEmpty) ...[
                    Divider(color: context.borderSubtle, height: 1),
                    _buildDetailRow(context, 'Notes', record.description!),
                  ],
                ],
              ),

              if (suggestedMatch != null) ...[
                const SizedBox(height: 16),
                _buildSuggestedMatchCard(context, currentItem, suggestedMatch),
              ],
              const SizedBox(height: 20),

              // Primary Action
              if (isFileMissing) ...[
                SizedBox(
                  height: 50,
                  child: FilledButton.icon(
                    key: const Key('vault_reattach_file_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _isBusy ? null : () => _reattachFile(currentItem),
                    icon: _isReattaching
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.onPrimary,
                            ),
                          )
                        : const Icon(Icons.attach_file_outlined),
                    label: const Text('Re-attach file'),
                  ),
                ),
                const SizedBox(height: 10),
              ] else if (hasFilePath) ...[
                SizedBox(
                  height: 50,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _isBusy
                        ? null
                        : () async {
                            final filePath = doc.filePath!;
                            final result = await OpenFilex.open(filePath);
                            if (result.type == ResultType.fileNotFound && mounted) {
                              ref.invalidate(localFileExistsProvider(filePath));
                            }
                            if (result.type != ResultType.done && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not open file: ${result.message}',
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  backgroundColor: AppColors.statusDangerStroke,
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('Open document'),
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // Centered Danger Text Button
              Center(
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: dangerForeground,
                  ),
                  onPressed: _isBusy
                      ? null
                      : () => _confirmDeleteDocument(context, ref, record.id, record.title),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Move to Trash'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewContainer(
    BuildContext context,
    DocumentItem doc,
    DocumentType docType,
    bool fileExists,
  ) {
    final canRenderImage = fileExists && _isImageDocument(doc) && _hasLocalFilePath(doc.filePath);

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 180,
        width: double.infinity,
        decoration: BoxDecoration(
          color: context.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.borderSubtle),
        ),
        child: canRenderImage
            ? Image.file(
                File(doc.filePath!),
                height: 180,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _buildPreviewFallback(context, doc, docType),
              )
            : _buildPreviewFallback(context, doc, docType),
      ),
    );
  }

  Widget _buildPreviewFallback(
    BuildContext context,
    DocumentItem doc,
    DocumentType docType,
  ) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.isDarkMode ? context.surfaceCard : AppColors.brandAccentSage,
            shape: BoxShape.circle,
          ),
          child: Icon(
            _isImageDocument(doc) ? Icons.image_outlined : Icons.description_outlined,
            color: context.brandAccent,
            size: 32,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            doc.fileName,
            style: AppTypography.bodyPrimary.copyWith(
              fontWeight: FontWeight.w600,
              color: context.textPrimary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          _formatFileSummary(doc),
          style: AppTypography.caption.copyWith(color: context.textSecondary),
        ),
      ],
    );
  }

  Widget _buildLinkedAssetRow(BuildContext context, RecordWithDocument currentItem) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Text(
            'Linked asset',
            style: AppTypography.bodySecondary.copyWith(color: context.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              currentItem.linkedAssetTitle ?? 'Archived / Deleted Asset',
              textAlign: TextAlign.end,
              style: AppTypography.bodyPrimary.copyWith(
                fontWeight: FontWeight.w600,
                color: context.textPrimary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            key: const Key('vault_unlink_asset_button'),
            onPressed: _isBusy
                ? null
                : () => _updateLink(
                      currentItem: currentItem,
                      targetAssetId: null,
                      successMessage: 'Unlinked "${currentItem.record.title}" from asset.',
                    ),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
  }

  Widget _buildMissingFileBanner(BuildContext context) {
    final warningFill = context.isDarkMode
        ? AppColors.statusWarningStroke.withValues(alpha: 0.22)
        : AppColors.statusWarningFill;
    final warningText =
        context.isDarkMode ? AppColors.statusWarningStroke : AppColors.statusWarningText;
    return Container(
      key: const Key('vault_missing_file_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: warningFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.statusWarningStroke),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 20, color: warningText),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'File missing on this device',
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 14,
                    color: warningText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Vault attachments stay on-device and are not included in backups. Re-attach the file to open it here.',
                  style: AppTypography.caption.copyWith(color: context.textPrimary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestedMatchCard(
    BuildContext context,
    RecordWithDocument currentItem,
    VaultAssetMatch match,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('vault_detail_suggested_match_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: adaptiveSageFill(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.brandAccent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_outlined, size: 20, color: context.brandAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suggested Asset Match',
                  style: AppTypography.caption.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.brandAccent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  match.asset.record.title,
                  style: AppTypography.cardTitle.copyWith(
                    fontSize: 14,
                    color: context.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  match.reason,
                  style: AppTypography.caption.copyWith(color: context.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton(
            key: const Key('vault_detail_connect_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            onPressed: _isBusy
                ? null
                : () => _updateLink(
                      currentItem: currentItem,
                      targetAssetId: match.asset.record.id,
                      successMessage: 'Connected to ${match.asset.record.title}.',
                    ),
            child: _isUpdatingLink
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
    );
  }

  Widget _buildDetailRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12.0),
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

  void _confirmDeleteDocument(BuildContext context, WidgetRef ref, String recordId, String title) {
    final colorScheme = Theme.of(context).colorScheme;
    showDialog<void>(
      context: context,
      builder: (ctx) => SanctuaryConfirmDialog(
        title: 'Move to Trash?',
        highlightedSubject: title,
        message: ' will be moved to Trash.',
        cancelLabel: 'Cancel',
        confirmLabel: 'Move to Trash',
        onCancel: () => Navigator.of(ctx).pop(),
        onConfirm: () async {
          final messenger = ScaffoldMessenger.of(context);
          Navigator.of(ctx).pop();
          Navigator.of(context).pop();

          try {
            final repo = ref.read(documentRepositoryProvider);
            await repo.softDeleteDocument(recordId);

            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  'Moved "$title" to trash',
                  style: TextStyle(color: colorScheme.onPrimary),
                ),
                backgroundColor: colorScheme.primary,
              ),
            );
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  'Failed to delete document: $e',
                  style: const TextStyle(color: Colors.white),
                ),
                backgroundColor: AppColors.statusDangerStroke,
              ),
            );
          }
        },
      ),
    );
  }
}
