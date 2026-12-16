import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/services/backup_crypto_service.dart';
import '../../../core/services/recovery_key_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../data/local_archive_files.dart';
import '../domain/backup_manifest.dart';

/// Modal bottom sheet for exporting, validating, and restoring Domora offline vaults.
class BackupSheet extends ConsumerStatefulWidget {
  const BackupSheet({super.key, this.forOnboarding = false});

  /// Start on Restore Vault, retain the verified key and return true on success.
  final bool forOnboarding;

  @override
  ConsumerState<BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends ConsumerState<BackupSheet> {
  late int _selectedTab = widget.forOnboarding ? 1 : 0;

  // Export State
  bool _isExporting = false;
  String? _exportStatus;

  // Restore State
  bool _legacy = false;
  bool _isPicking = false;
  String? _archive;
  String? _fileError;
  bool get _busy => _isPicking || _isValidating || _isRestoring || _isExporting || _retryKeySave;
  bool _retryKeySave = false;
  String? _restoreError;
  List<String>? _verifiedWords;
  final _restoreController = TextEditingController();
  final _recoveryKeyController = TextEditingController();
  bool _isEncryptedInput = false;
  bool _isValidating = false;
  bool _isRestoring = false;
  BackupValidationResult? _validationResult;
  bool _clearExistingOnRestore = true;

  @override
  void dispose() {
    _restoreController.dispose();
    _recoveryKeyController.dispose();
    super.dispose();
  }

  void _resetInput() {
    _recoveryKeyController.clear();
    _restoreController.clear();
    _archive = null;
    _fileError = null;
    _isEncryptedInput = false;
    _resetValidation();
  }

  void _resetValidation() {
    _validationResult = null;
    _restoreError = null;
    _verifiedWords = null;
  }

  Future<void> _handleExport() async {
    setState(() {
      _isExporting = true;
      _exportStatus = null;
    });
    try {
      final repo = ref.read(backupRepositoryProvider);
      final keyService = ref.read(recoveryKeyServiceProvider);
      final crypto = ref.read(backupCryptoServiceProvider);
      final files = ref.read(localArchiveFilesProvider);
      final words = await keyService.getOrCreateRecoveryKey();
      final encrypted = await crypto.encryptJson(
        plaintextJson: await repo.exportBackupToJson(AppConstants.defaultWorkspaceId),
        recoveryPassphrase: words.join(' '),
      );
      if (!mounted) return;
      final saved = await files.save(
        'Domora-${DateTime.now().millisecondsSinceEpoch}.domora',
        utf8.encode(encrypted),
      );
      if (mounted) {
        _exportStatus = saved ? 'Encrypted backup saved.' : 'Save canceled.';
      }
    } catch (_) {
      _exportStatus = 'Could not encrypt or save the backup. Please try again.';
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _pickArchive() async {
    setState(() {
      _resetInput();
      _isPicking = true;
    });
    try {
      final bytes = await ref.read(localArchiveFilesProvider).open();
      if (!mounted || bytes == null) return;
      final text = utf8.decode(bytes);
      if (!BackupCryptoService.isEncryptedEnvelope(text)) {
        throw const FormatException();
      }
      _archive = text;
      _isEncryptedInput = true;
    } on FormatException {
      _fileError = 'Choose an encrypted .domora backup. For older JSON, use legacy import.';
    } catch (_) {
      _fileError = 'Could not read the backup file. Please try again.';
    } finally {
      if (mounted) setState(() => _isPicking = false);
    }
  }

  Future<void> _handleValidate() async {
    final text = _legacy ? _restoreController.text.trim() : _archive;
    if (text == null || text.isEmpty) return;
    setState(() {
      _isValidating = true;
      _resetValidation();
    });

    try {
      final repo = ref.read(backupRepositoryProvider);
      var payloadJson = text;
      // File imports always pass through authenticated decryption.
      if (!_legacy || BackupCryptoService.isEncryptedEnvelope(text)) {
        final passphrase = _recoveryKeyController.text.trim();
        if (passphrase.isEmpty) {
          _validationResult = const BackupValidationResult.invalid(
            status: BackupValidationStatus.corrupted,
            errorMessage: 'Enter your 12-word recovery key to decrypt this backup.',
          );
          return;
        }
        payloadJson = await ref.read(backupCryptoServiceProvider).decryptJson(
          envelopeJson: text,
          recoveryPassphrase: passphrase,
        );
        if (!mounted) return;
        // Older encrypted JSON may use a passphrase other than a BIP-39 key.
        if (widget.forOnboarding) {
          final keys = ref.read(recoveryKeyServiceProvider);
          if (keys.isValidMnemonic(passphrase)) {
            _verifiedWords = keys.normalizeWords(passphrase);
          }
        }
      }
      if (mounted) _validationResult = await repo.validateBackup(payloadJson);
    } catch (error) {
      _validationResult = BackupValidationResult.invalid(
        status: BackupValidationStatus.corrupted,
        errorMessage: error is BackupCryptoException
            ? error.message
            : 'Could not validate the backup.',
      );
    } finally {
      if (mounted) setState(() => _isValidating = false);
    }
  }

  Future<void> _confirmAndRestore() async {
    final payload = _validationResult?.payload;
    final manifest = _validationResult?.manifest;
    if (payload == null || manifest == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Confirm Vault Restore'),
        scrollable: true,
        content: Text(
          'This will atomically restore ${manifest.counts.totalItems} items into your workspace.\n\n'
          '${_clearExistingOnRestore ? "Existing workspace records will be cleared and replaced with this archive." : "Existing records will be updated with archive data."}\n\n'
          '${_verifiedWords != null ? "Your verified recovery key will be saved on this device.\n\n" : ""}'
          'Are you sure you want to proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.statusDangerStroke,
              foregroundColor: Colors.white,
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Restore Vault'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _restoreVault();
  }

  Future<void> _restoreVault() async {
    final payload = _validationResult!.payload!;
    final manifest = _validationResult!.manifest!;

    setState(() {
      _isRestoring = true;
      _restoreError = null;
    });

    try {
      if (!_retryKeySave) {
        final repo = ref.read(backupRepositoryProvider);
        await repo.restoreBackup(payload, clearExisting: _clearExistingOnRestore);
        if (!mounted) return;
        invalidateWorkspaceProviders(ref);
      }
      if (_verifiedWords != null) {
        _retryKeySave = true;
        await ref.read(recoveryKeyServiceProvider).saveRecoveryKey(_verifiedWords!);
      }

      if (mounted) {
        Navigator.of(context).pop(widget.forOnboarding ? true : null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Sanctuary Vault restored successfully (${manifest.counts.totalItems} items imported).',
            ),
            backgroundColor: AppColors.brandPrimary,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isRestoring = false;
          _restoreError = _retryKeySave
              ? 'Records restored, but the recovery key could not be saved. Keep your 12 words and retry.'
              : 'Could not restore the backup. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isRestoring,
      child: _buildSheet(context),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final isDark = context.isDarkMode;
    final accentFill = isDark ? AppTheme.darkSurfaceContainerLow : AppColors.brandAccentSage;
    final accentBorder = isDark ? AppTheme.darkBorderSubtle : AppColors.brandAccentBorder;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCanvas,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Center drag handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: context.borderSubtle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: accentFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accentBorder),
                  ),
                  child: Icon(
                    Icons.shield_outlined,
                    color: context.brandAccent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sanctuary Archival',
                        style: AppTypography.cardTitle.copyWith(color: context.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Portable offline vault & cryptographic backup engine',
                        style: AppTypography.caption.copyWith(color: context.textSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: context.textSecondary),
                  onPressed: _isRestoring ? null : () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Segmented Tab Selector
            Row(
              children: [
                Expanded(
                  child: _TabButton(
                    title: 'Export Vault',
                    icon: Icons.upload_file_outlined,
                    isSelected: _selectedTab == 0,
                    onTap: () => _busy ? null : setState(() => _selectedTab = 0),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TabButton(
                    title: 'Restore Vault',
                    icon: Icons.download_outlined,
                    isSelected: _selectedTab == 1,
                    onTap: () => _busy ? null : setState(() => _selectedTab = 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Tab Content
            if (_selectedTab == 0) _buildExportSection() else _buildRestoreSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildExportSection() {
    final isDark = context.isDarkMode;
    final primaryBtnBg = isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;
    final recordsAsync = ref.watch(dashboardRecordsStreamProvider);
    final tasksAsync = ref.watch(dashboardTasksStreamProvider);
    final docsAsync = ref.watch(dashboardDocumentsStreamProvider);
    final expensesAsync = ref.watch(dashboardExpensesStreamProvider);
    final billsAsync = ref.watch(dashboardBillsStreamProvider);

    final String recordsDisplay = recordsAsync.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
    final String tasksDisplay = tasksAsync.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
    final String docsDisplay = docsAsync.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
    final String expensesDisplay = expensesAsync.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );
    final String billsDisplay = billsAsync.when(
      data: (items) => '${items.length}',
      loading: () => '...',
      error: (_, _) => '!',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live Vault Stats Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Current Vault State',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.textPrimary,
                    ),
                  ),
                  const _SanctuaryStatusTag(label: 'Verified SQLite'),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _MetricPill(label: 'Records', value: recordsDisplay),
                  _MetricPill(label: 'Tasks', value: tasksDisplay),
                  _MetricPill(label: 'Docs', value: docsDisplay),
                  _MetricPill(label: 'Bills', value: billsDisplay),
                  _MetricPill(label: 'Expenses', value: expensesDisplay),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        Text(
          'Each .domora backup is encrypted with your 12-word recovery key. '
          'Keep a separate copy of the key from Settings. Without it, you cannot restore the file. '
          'Vault attachments stay on this device.',
          style: AppTypography.caption.copyWith(color: context.textSecondary),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: _busy ? null : _handleExport,
          icon: const Icon(Icons.lock_outline),
          style: ElevatedButton.styleFrom(
            backgroundColor: primaryBtnBg,
            foregroundColor: isDark ? Colors.black : Colors.white,
          ),
          label: Text(_isExporting ? 'Exporting...' : 'Save encrypted backup'),
        ),
        if (_exportStatus != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_exportStatus!, style: TextStyle(color: context.textPrimary)),
          ),
      ],
    );
  }

  Widget _buildRestoreSection() {
    final isDark = context.isDarkMode;
    final advisoryFill = isDark ? AppTheme.darkSurfaceContainerLow : AppColors.brandAccentSage;
    final advisoryBorder = isDark ? AppTheme.darkBorderSubtle : AppColors.brandAccentBorder;
    final successFill = isDark
        ? AppTheme.darkBrandPrimary.withValues(alpha: 0.16)
        : AppColors.statusSuccessFill;
    final successText = isDark ? AppTheme.darkBrandSecondary : AppColors.statusSuccessText;
    final dangerFill = isDark
        ? AppColors.statusDangerStroke.withValues(alpha: 0.14)
        : AppColors.statusDangerFill;
    final dangerText = isDark ? AppColors.statusDangerStroke : AppColors.statusDangerText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Integrity Advisory Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: advisoryFill,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: advisoryBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_user_outlined, color: context.brandAccent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Restore operations verify format versions, JSON schema, and SHA-256 cryptographic checksums before touching the database. Unverified or altered archives are rolled back cleanly.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: context.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (!_legacy) ...[
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickArchive,
            icon: const Icon(Icons.folder_open),
            label: Text(_isPicking ? 'Opening...' : 'Open .domora backup'),
          ),
          if (_fileError != null)
            Text(_fileError!, style: TextStyle(color: context.textPrimary)),
        ] else ...[
          Text(
            'Only paste older JSON from a trusted source. An unencrypted backup can be modified by anyone.',
            style: AppTypography.caption.copyWith(color: context.textSecondary),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('restore_archive_json_field'),
            controller: _restoreController,
            enabled: !_busy,
            onChanged: (value) => setState(() {
              _resetValidation();
              _recoveryKeyController.clear();
              _isEncryptedInput = BackupCryptoService.isEncryptedEnvelope(value.trim());
            }),
            maxLines: 5,
            minLines: 3,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Backup Archive JSON *',
              border: OutlineInputBorder(),
            ),
          ),
        ],
        TextButton(
          onPressed: _busy ? null : () => setState(() {
            _resetInput();
            _legacy = !_legacy;
          }),
          child: Text(_legacy ? 'Use .domora file' : 'Import legacy JSON'),
        ),

        // Encrypted Envelope Recovery Key Input
        if (_isEncryptedInput) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.surfaceCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.lock_outline, size: 16, color: context.brandAccent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Encrypted archive detected (AES-256-GCM)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: context.brandAccent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('restore_recovery_key_field'),
                  controller: _recoveryKeyController,
                  enabled: !_busy,
                  onChanged: (_) => setState(_resetValidation),
                  maxLines: 3,
                  minLines: 2,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: context.textPrimary,
                  ),
                  decoration: InputDecoration(
                    labelText: '12-Word Recovery Key *',
                    hintText: 'Enter your 12 recovery words separated by spaces...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),

        // Validate Button
        OutlinedButton.icon(
          key: const Key('validate_archive_button'),
          onPressed: _busy || (_legacy ? _restoreController.text.trim().isEmpty : _archive == null)
              ? null
              : _handleValidate,
          style: OutlinedButton.styleFrom(
            foregroundColor: context.textPrimary,
            side: BorderSide(color: context.borderSubtle, width: 1.5),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: _isValidating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.rule_outlined, size: 18),
          label: Text(
            _isValidating
                ? (_isEncryptedInput ? 'Decrypting & Validating...' : 'Validating Payload...')
                : (_isEncryptedInput
                    ? 'Decrypt & Validate Archive'
                    : 'Validate Archive Integrity'),
          ),
        ),

        // Validation Results Card
        if (_validationResult != null) ...[
          const SizedBox(height: 16),
          if (_validationResult!.isValid) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: successFill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.statusSuccessStroke.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.verified,
                        color: AppColors.statusSuccessStroke,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Archive Integrity Verified',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: successText,
                          ),
                        ),
                      ),
                      Text(
                        'Format v${_validationResult!.manifest!.version}',
                        style: AppTypography.caption.copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Workspace: ${_validationResult!.manifest!.workspaceName}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Total items: ${_validationResult!.manifest!.counts.totalItems} '
                    '(${_validationResult!.manifest!.counts.records} records, '
                    '${_validationResult!.manifest!.counts.tasks} tasks, '
                    '${_validationResult!.manifest!.counts.bills} bills, '
                    '${_validationResult!.manifest!.counts.expenses} expenses)',
                    style: AppTypography.caption.copyWith(color: context.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  // Clear existing checkbox
                  Row(
                    children: [
                      Checkbox(
                        value: _clearExistingOnRestore,
                        activeColor: AppColors.brandPrimary,
                        onChanged: _busy ? null : (val) {
                          setState(() {
                            _clearExistingOnRestore = val ?? true;
                          });
                        },
                      ),
                      Expanded(
                        child: Text(
                          'Replace existing workspace data completely',
                          style: TextStyle(fontSize: 13, color: context.textPrimary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_restoreError != null)
                    Text(_restoreError!, style: TextStyle(color: dangerText)),
                  ElevatedButton.icon(
                    onPressed: _retryKeySave && !_isRestoring
                        ? _restoreVault
                        : _busy ? null : _confirmAndRestore,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.statusDangerStroke,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: _isRestoring
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.restore, size: 20),
                    label: Text(
                      _isRestoring ? 'Restoring...' : _retryKeySave ? 'Retry saving key' : 'Restore Vault Now',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: dangerFill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.statusDangerStroke.withValues(alpha: 0.4)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline,
                    color: AppColors.statusDangerStroke,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Archive Rejected: ${_validationResult!.status.name.toUpperCase()}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            color: dangerText,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _validationResult!.errorMessage ?? 'Unknown validation failure.',
                          style: TextStyle(
                            fontSize: 12,
                            color: dangerText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _TabButton({
    required this.title,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final selectedBg = context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? selectedBg : context.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? selectedBg : context.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? Colors.white : context.textSecondary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  fontSize: 13,
                  color: isSelected ? Colors.white : context.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricPill extends StatelessWidget {
  final String label;
  final String value;

  const _MetricPill({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: context.brandAccent,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: AppTypography.caption.copyWith(color: context.textTertiary),
        ),
      ],
    );
  }
}

class _SanctuaryStatusTag extends StatelessWidget {
  final String label;

  const _SanctuaryStatusTag({required this.label});

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurfaceContainerLow : AppColors.brandAccentSage,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isDark ? AppTheme.darkBorderSubtle : AppColors.brandAccentBorder,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: context.brandAccent,
        ),
      ),
    );
  }
}
