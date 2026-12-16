import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_providers.dart';
import '../../../core/services/backup_crypto_service.dart';
import '../../../core/services/recovery_key_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../data/google_drive_backup_service.dart';

/// Returns [CloudBackupRestoreResult] once the snapshot and key are restored.
class CloudRestoreDialog extends ConsumerStatefulWidget {
  const CloudRestoreDialog({super.key});

  @override
  ConsumerState<CloudRestoreDialog> createState() => _CloudRestoreDialogState();
}

class _CloudRestoreDialogState extends ConsumerState<CloudRestoreDialog> {
  final TextEditingController _recoveryKeyController = TextEditingController();
  bool _isRestoring = false;
  bool _isLoadingDeviceKey = false;
  CloudBackupRestoreResult? _imported;
  String? _errorMessage;

  @override
  void dispose() {
    _recoveryKeyController.dispose();
    super.dispose();
  }

  Future<void> _handleUseDeviceKey() async {
    if (_isRestoring || _isLoadingDeviceKey) return;

    setState(() {
      _isLoadingDeviceKey = true;
      _errorMessage = null;
    });

    try {
      final words = await ref.read(recoveryKeyServiceProvider).getRecoveryKey();
      if (!mounted) return;
      if (words == null || words.isEmpty) {
        setState(() {
          _errorMessage =
              'No recovery key is stored on this device. Enter your 12-word key manually.';
        });
      } else {
        _recoveryKeyController.text = words.join(' ');
        setState(() {
          _errorMessage = null;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to load the device key. Enter your 12 words manually.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingDeviceKey = false;
        });
      }
    }
  }

  Future<void> _handleRestore() async {
    if (_isRestoring || _isLoadingDeviceKey) return;

    final rawPhrase = _recoveryKeyController.text.trim();
    final recoveryKeyService = ref.read(recoveryKeyServiceProvider);

    if (rawPhrase.isEmpty || !recoveryKeyService.isValidMnemonic(rawPhrase)) {
      setState(() {
        _errorMessage = 'Please enter a valid 12-word recovery key.';
      });
      return;
    }

    final words = recoveryKeyService.normalizeWords(rawPhrase);

    setState(() {
      _isRestoring = true;
      _errorMessage = null;
    });

    try {
      // A secure-storage retry must not replace the database a second time.
      if (_imported == null) {
        _imported = await ref.read(googleDriveBackupServiceProvider).restoreFromCloud(
              recoveryPassphrase: words.join(' '),
              clearExisting: true,
            );
        if (mounted) invalidateWorkspaceProviders(ref);
      }
      await recoveryKeyService.saveRecoveryKey(words);
      if (mounted) Navigator.of(context).pop(_imported);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        _errorMessage = switch (error) {
          BackupCryptoException() => error.message,
          GoogleDriveBackupException() => error.message,
          _ when _imported != null =>
            'Records restored, but the recovery key could not be saved. Keep your 12 words and retry.',
          _ => 'Could not restore the snapshot. Please try again.',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final primaryBtnBg = isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;

    return PopScope(
      canPop: !_isRestoring,
      child: Dialog(
        key: const Key('cloud_restore_dialog'),
        backgroundColor: context.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          side: BorderSide(color: context.borderSubtle, width: 1),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: context.brandAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.cloud_download_outlined,
                        color: context.brandAccent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Restore from Google Drive',
                        style: AppTypography.sectionTitle.copyWith(
                          color: context.textPrimary,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'This replaces local records with your latest encrypted Drive backup and saves the verified 12-word recovery key on this device. Vault files stay on-device.',
                  style: AppTypography.bodySecondary.copyWith(
                    color: context.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      '12-Word Recovery Key',
                      style: AppTypography.caption.copyWith(
                        color: context.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('use_device_recovery_key_button'),
                      style: TextButton.styleFrom(
                        foregroundColor: context.brandAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: (_isRestoring || _isLoadingDeviceKey || _imported != null)
                          ? null
                          : _handleUseDeviceKey,
                      icon: const Icon(Icons.key_rounded, size: 15),
                      label: const Text(
                        "Use this device's key",
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('cloud_restore_recovery_key_field'),
                  controller: _recoveryKeyController,
                  enabled: !_isRestoring && !_isLoadingDeviceKey && _imported == null,
                  minLines: 2,
                  maxLines: 4,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.none,
                  onChanged: (_) {
                    if (_errorMessage != null) {
                      setState(() {
                        _errorMessage = null;
                      });
                    }
                  },
                  style: AppTypography.bodyPrimary.copyWith(
                    color: context.textPrimary,
                    fontSize: 14,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Enter your 12 words separated by spaces...',
                    hintStyle: AppTypography.bodySecondary.copyWith(
                      color: context.textTertiary,
                    ),
                    filled: true,
                    fillColor: context.surfaceContainerLow,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.inputRadius),
                      borderSide: BorderSide(color: context.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.inputRadius),
                      borderSide: BorderSide(color: context.borderSubtle),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.inputRadius),
                      borderSide: BorderSide(color: context.brandAccent, width: 1.5),
                    ),
                  ),
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('cloud_restore_error'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.statusDangerFill.withValues(
                        alpha: isDark ? 0.15 : 1.0,
                      ),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.statusDangerStroke.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: AppTypography.caption.copyWith(
                        color: isDark
                            ? AppColors.statusDangerStroke
                            : AppColors.statusDangerText,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            _isRestoring ? null : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          foregroundColor: context.textPrimary,
                          side: BorderSide(color: context.borderSubtle, width: 1.2),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('confirm_cloud_restore_button'),
                        onPressed: _isRestoring || _isLoadingDeviceKey ? null : _handleRestore,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryBtnBg,
                          foregroundColor: AppColors.brandOnPrimary,
                          minimumSize: const Size(0, 48),
                        ),
                        child: _isRestoring
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.brandOnPrimary,
                                ),
                              )
                            : Text(_imported == null ? 'Restore Snapshot' : 'Retry saving key'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
