import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/services/backup_crypto_service.dart';
import '../../../core/services/recovery_key_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../domain/backup_manifest.dart';

/// Modal bottom sheet for exporting, validating, and restoring Domora offline vaults.
class BackupSheet extends ConsumerStatefulWidget {
  const BackupSheet({super.key});

  @override
  ConsumerState<BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends ConsumerState<BackupSheet> {
  int _selectedTab = 0; // 0: Export Vault, 1: Restore Vault

  // Export State
  bool _isExporting = false;
  bool _encryptWithRecoveryKey = false;
  bool _exportedIsEncrypted = false;
  String? _exportedJson;
  BackupPayload? _exportedPayload;
  bool _showRawJson = false;

  // Restore State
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

  void _onRestorePayloadChanged(String value) {
    final isEncrypted = BackupCryptoService.isEncryptedEnvelope(value.trim());
    setState(() {
      _isEncryptedInput = isEncrypted;
      _validationResult = null;
    });
  }

  Future<void> _handleExport() async {
    setState(() {
      _isExporting = true;
    });

    try {
      final repo = ref.read(backupRepositoryProvider);
      final payload = await repo.createBackup(AppConstants.defaultWorkspaceId);
      var json = await repo.exportBackupToJson(AppConstants.defaultWorkspaceId);

      var encrypted = false;
      if (_encryptWithRecoveryKey) {
        final recoveryKeyService = ref.read(recoveryKeyServiceProvider);
        final words = await recoveryKeyService.getOrCreateRecoveryKey();
        final cryptoService = ref.read(backupCryptoServiceProvider);
        json = await cryptoService.encryptJson(
          plaintextJson: json,
          recoveryPassphrase: words.join(' '),
        );
        encrypted = true;
      }

      if (mounted) {
        setState(() {
          _exportedPayload = payload;
          _exportedJson = json;
          _exportedIsEncrypted = encrypted;
          _isExporting = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isExporting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to generate backup: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  Future<void> _handleValidate() async {
    final text = _restoreController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please paste a backup archive JSON payload first.')),
      );
      return;
    }

    final isEncrypted = BackupCryptoService.isEncryptedEnvelope(text);
    setState(() {
      _isEncryptedInput = isEncrypted;
      _isValidating = true;
      _validationResult = null;
    });

    try {
      var payloadJson = text;
      if (isEncrypted) {
        final recoveryPassphrase = _recoveryKeyController.text.trim();
        if (recoveryPassphrase.isEmpty) {
          if (mounted) {
            setState(() {
              _validationResult = const BackupValidationResult.invalid(
                status: BackupValidationStatus.corrupted,
                errorMessage:
                    'This archive is encrypted. Enter your 12-word recovery key to decrypt and validate it.',
              );
              _isValidating = false;
            });
          }
          return;
        }

        final cryptoService = ref.read(backupCryptoServiceProvider);
        try {
          payloadJson = await cryptoService.decryptJson(
            envelopeJson: text,
            recoveryPassphrase: recoveryPassphrase,
          );
        } on BackupCryptoException catch (e) {
          if (mounted) {
            setState(() {
              _validationResult = BackupValidationResult.invalid(
                status: BackupValidationStatus.corrupted,
                errorMessage: e.message,
              );
              _isValidating = false;
            });
          }
          return;
        }
      }

      final repo = ref.read(backupRepositoryProvider);
      final result = await repo.validateBackup(payloadJson);

      if (mounted) {
        setState(() {
          _validationResult = result;
          _isValidating = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _validationResult = BackupValidationResult.invalid(
            status: BackupValidationStatus.corrupted,
            errorMessage: 'Validation exception: $e',
          );
          _isValidating = false;
        });
      }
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
        content: Text(
          'This will atomically restore ${manifest.counts.totalItems} items into your workspace.\n\n'
          '${_clearExistingOnRestore ? "Existing workspace records will be cleared and replaced with this archive." : "Existing records will be updated with archive data."}\n\n'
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

    setState(() {
      _isRestoring = true;
    });

    try {
      final repo = ref.read(backupRepositoryProvider);
      await repo.restoreBackup(payload, clearExisting: _clearExistingOnRestore);

      // Invalidate all reactive streams across all features to refresh UI immediately
      invalidateWorkspaceProviders(ref);

      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Sanctuary Vault restored successfully (${manifest.counts.totalItems} items imported).',
            ),
            backgroundColor: AppColors.brandPrimary,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRestoring = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to restore archive: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                  onPressed: () => Navigator.of(context).pop(),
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
                    onTap: () => setState(() => _selectedTab = 0),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TabButton(
                    title: 'Restore Vault',
                    icon: Icons.download_outlined,
                    isSelected: _selectedTab == 1,
                    onTap: () => setState(() => _selectedTab = 1),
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
    final successFill = isDark
        ? AppTheme.darkBrandPrimary.withValues(alpha: 0.16)
        : AppColors.statusSuccessFill;
    final successText = isDark ? AppTheme.darkBrandSecondary : AppColors.statusSuccessText;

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

        // Optional Client-Side Encryption Toggle
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: context.surfaceCard,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(
                _encryptWithRecoveryKey ? Icons.lock_outline : Icons.lock_open_outlined,
                color: context.brandAccent,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Encrypt archive with Recovery Key',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Seals the exported JSON with AES-256-GCM using your 12-word key.',
                      style: AppTypography.caption.copyWith(color: context.textSecondary),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const Key('export_encrypt_toggle'),
                value: _encryptWithRecoveryKey,
                activeTrackColor: primaryBtnBg,
                onChanged: _isExporting
                    ? null
                    : (val) {
                        setState(() {
                          _encryptWithRecoveryKey = val;
                          _exportedJson = null;
                          _exportedPayload = null;
                          _exportedIsEncrypted = false;
                        });
                      },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Generate Backup Button
        ElevatedButton.icon(
          onPressed: _isExporting ? null : _handleExport,
          style: ElevatedButton.styleFrom(
            backgroundColor: primaryBtnBg,
            foregroundColor: AppColors.brandOnPrimary,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: _isExporting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(
                  _encryptWithRecoveryKey
                      ? Icons.enhanced_encryption_outlined
                      : Icons.cloud_download_outlined,
                  size: 20,
                ),
          label: Text(
            _isExporting
                ? (_encryptWithRecoveryKey ? 'Encrypting Archive...' : 'Generating Archive...')
                : (_encryptWithRecoveryKey
                    ? 'Create Encrypted Archive'
                    : 'Create Backup Archive'),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
        ),

        // Export Results Card
        if (_exportedPayload != null && _exportedJson != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: successFill,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.statusSuccessStroke.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _exportedIsEncrypted ? Icons.lock : Icons.check_circle_outline,
                      color: AppColors.statusSuccessStroke,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _exportedIsEncrypted
                            ? 'Encrypted Archive Generated'
                            : 'Archive Generated & Verified',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: successText,
                        ),
                      ),
                    ),
                    Text(
                      _exportedIsEncrypted
                          ? 'AES-256-GCM • v${_exportedPayload!.manifest.version}'
                          : 'Format v${_exportedPayload!.manifest.version}',
                      style: AppTypography.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Contains ${_exportedPayload!.manifest.counts.totalItems} total entities from ${_exportedPayload!.manifest.workspaceName}.',
                  style: AppTypography.caption.copyWith(color: context.textSecondary),
                ),
                const SizedBox(height: 8),

                // Checksum Box
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: context.surfaceCard,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: context.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.fingerprint, size: 16, color: context.brandAccent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'SHA-256: ${_exportedPayload!.manifest.payloadChecksum}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: context.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryBtnBg,
                          foregroundColor: Colors.white,
                          minimumSize: Size.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _exportedJson!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                _exportedIsEncrypted
                                    ? 'Encrypted backup archive JSON copied to clipboard.'
                                    : 'Backup archive JSON copied to clipboard.',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: Text(_exportedIsEncrypted ? 'Copy Encrypted JSON' : 'Copy JSON'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.textPrimary,
                        side: BorderSide(color: context.borderSubtle),
                        minimumSize: Size.zero,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                      ),
                      onPressed: () => setState(() => _showRawJson = !_showRawJson),
                      icon: Icon(
                        _showRawJson ? Icons.visibility_off : Icons.visibility,
                        size: 16,
                      ),
                      label: Text(_showRawJson ? 'Hide' : 'Preview'),
                    ),
                  ],
                ),

                if (_showRawJson) ...[
                  const SizedBox(height: 10),
                  Container(
                    height: 120,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: context.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _exportedJson!,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: context.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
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

        // Paste JSON Text Area
        TextField(
          key: const Key('restore_archive_json_field'),
          controller: _restoreController,
          onChanged: _onRestorePayloadChanged,
          maxLines: 5,
          minLines: 3,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            color: context.textPrimary,
          ),
          decoration: InputDecoration(
            labelText: 'Backup Archive JSON *',
            hintText: 'Paste the contents of your Domora backup archive here...',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 8),

        // Helper Buttons
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (!mounted) return;
                if (data != null && data.text != null) {
                  _restoreController.text = data.text!;
                  _onRestorePayloadChanged(data.text!);
                }
              },
              icon: const Icon(Icons.paste, size: 16),
              label: const Text('Paste'),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () {
                _restoreController.clear();
                _recoveryKeyController.clear();
                setState(() {
                  _isEncryptedInput = false;
                  _validationResult = null;
                });
              },
              icon: const Icon(Icons.clear, size: 16),
              label: const Text('Clear'),
            ),
          ],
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
                    Text(
                      'Encrypted archive detected (AES-256-GCM)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.brandAccent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('restore_recovery_key_field'),
                  controller: _recoveryKeyController,
                  onChanged: (_) => setState(() => _validationResult = null),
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
          onPressed: _isValidating ? null : _handleValidate,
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
                      Text(
                        'Archive Integrity Verified',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: successText,
                        ),
                      ),
                      const Spacer(),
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
                        onChanged: (val) {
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
                  ElevatedButton.icon(
                    onPressed: _isRestoring ? null : _confirmAndRestore,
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
                      _isRestoring ? 'Restoring...' : 'Restore Vault Now',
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
            Text(
              title,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                fontSize: 13,
                color: isSelected ? Colors.white : context.textSecondary,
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
