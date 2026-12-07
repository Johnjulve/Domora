import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/providers/database_providers.dart';
import '../../../core/services/app_preferences.dart';
import '../../../core/services/app_update_service.dart';
import '../../../core/services/backup_crypto_service.dart';
import '../../../core/services/external_url_launcher.dart';
import '../../../core/services/google_auth_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/pin_lock_service.dart';
import '../../../core/services/recovery_key_service.dart';
import '../../../core/services/secure_key_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/under_construction_dialog.dart';
import '../../backup/data/google_drive_backup_service.dart';
import '../../backup/presentation/backup_sheet.dart';
import '../../onboarding/presentation/onboarding_screen.dart';
import '../../onboarding/presentation/widgets/terms_and_privacy_sheet.dart';
import '../../security/presentation/widgets/pin_setup_dialog.dart';
import 'widgets/connect_google_drive_sheet.dart';
import 'widgets/emergency_info_sheet.dart';

/// Full Settings & Profile Screen matching Sanctuary Archival specification.
class SettingsProfileScreen extends ConsumerStatefulWidget {
  const SettingsProfileScreen({super.key});

  /// Extracts the browser download URL for the first `.apk` asset in GitHub release payload.
  static String? extractApkDownloadUrl(Map<String, dynamic> releaseData) {
    return AppUpdateService.extractApkAsset(releaseData)?.downloadUrl;
  }

  @override
  ConsumerState<SettingsProfileScreen> createState() => _SettingsProfileScreenState();
}

class _SettingsProfileScreenState extends ConsumerState<SettingsProfileScreen> {
  int _storageBytes = 0;
  bool _isLoadingStorage = true;
  bool _hasFallbackPin = false;
  bool _isBackingUpCloud = false;

  // GitHub Update Checker state
  bool _isCheckingUpdate = false;
  bool _isDownloadingApk = false;
  bool _isLaunchingRelease = false;
  bool _checkFailed = false;
  String? _updateStatusMessage;
  String? _launchErrorMessage;
  ReleaseUpdateInfo? _availableRelease;
  ApkDownloadProgress? _downloadProgress;

  @override
  void initState() {
    super.initState();
    _loadStorageSize();
    _loadFallbackPinStatus();
  }

  Future<void> _loadFallbackPinStatus() async {
    try {
      final hasPin = await ref.read(pinLockServiceProvider).hasPin();
      if (mounted) {
        setState(() {
          _hasFallbackPin = hasPin;
        });
      }
    } catch (_) {}
  }

  Future<void> _openFallbackPinSetup() async {
    final saved = await showPinSetupDialog(
      context,
      ref,
      isChangingExisting: _hasFallbackPin,
    );
    if (saved == true && mounted) {
      await _loadFallbackPinStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Fallback PIN saved'),
            backgroundColor:
                context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  String _formatBackupTimestamp(DateTime dateTime) {
    final local = dateTime.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$year-$month-$day $hour:$minute';
  }

  Future<void> _handleCloudBackupNow(AppPreferences prefs) async {
    if (_isBackingUpCloud) return;

    setState(() {
      _isBackingUpCloud = true;
    });

    try {
      final words = await ref.read(recoveryKeyServiceProvider).getOrCreateRecoveryKey();
      final metadata = await ref.read(googleDriveBackupServiceProvider).uploadEncryptedBackup(
            workspaceId: AppConstants.defaultWorkspaceId,
            recoveryPassphrase: words.join(' '),
          );

      final formattedTimestamp = _formatBackupTimestamp(
        metadata.modifiedTime ?? DateTime.now(),
      );
      await prefs.setLastBackupTimestamp(formattedTimestamp);

      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text(
                'Encrypted workspace backup uploaded to Google Drive (Vault attachments remain on-device).',
              ),
              backgroundColor:
                  context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
              duration: const Duration(seconds: 3),
            ),
          );
      }
    } on GoogleDriveBackupException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(e.message),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
      }
    } on BackupCryptoException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(e.message),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Cloud backup failed: $e'),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBackingUpCloud = false;
        });
      }
    }
  }

  Future<void> _openCloudRestoreDialog() async {
    final result = await showDialog<CloudBackupRestoreResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CloudRestoreDialog(),
    );

    if (result != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${result.manifest.counts.totalItems} items from Google Drive.',
            ),
            backgroundColor:
                context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _loadStorageSize() async {
    try {
      int totalBytes = 0;
      try {
        final docDir = await getApplicationDocumentsDirectory();
        if (docDir.existsSync()) {
          final entities = docDir.listSync(recursive: true, followLinks: false);
          for (final entity in entities) {
            if (entity is File) {
              totalBytes += entity.lengthSync();
            }
          }
        }
      } catch (_) {}

      try {
        final tempDir = await getTemporaryDirectory();
        if (tempDir.existsSync()) {
          final entities = tempDir.listSync(recursive: true, followLinks: false);
          for (final entity in entities) {
            if (entity is File) {
              totalBytes += entity.lengthSync();
            }
          }
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _storageBytes = totalBytes;
          _isLoadingStorage = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingStorage = false);
      }
    }
  }

  String _formatStorage(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _clearCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        final entities = tempDir.listSync(recursive: false);
        for (final entity in entities) {
          try {
            if (entity is File) {
              entity.deleteSync();
            } else if (entity is Directory) {
              entity.deleteSync(recursive: true);
            }
          } catch (_) {}
        }
      }
    } catch (_) {}

    await _loadStorageSize();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Cache cleared successfully'),
          backgroundColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  bool get _isAndroidPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String _formatDownloadProgress(ApkDownloadProgress? progress) {
    if (progress == null) return 'Starting APK download...';
    final fraction = progress.fraction;
    final totalBytes = progress.totalBytes;
    if (fraction != null && totalBytes != null) {
      final percent = (fraction * 100).round();
      if (totalBytes >= 1024 * 1024) {
        final receivedMb = (progress.receivedBytes / (1024 * 1024)).toStringAsFixed(1);
        final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
        return 'Downloading APK... $percent% ($receivedMb / $totalMb MB)';
      }
      return 'Downloading APK... $percent% (${_formatStorage(progress.receivedBytes)} / ${_formatStorage(totalBytes)})';
    }
    return 'Downloading APK... ${_formatStorage(progress.receivedBytes)}';
  }

  Future<void> _checkForUpdates() async {
    if (_isCheckingUpdate || _isDownloadingApk || _isLaunchingRelease) return;

    setState(() {
      _isCheckingUpdate = true;
      _updateStatusMessage = 'Connecting to GitHub Releases...';
      _launchErrorMessage = null;
      _downloadProgress = null;
      _availableRelease = null;
      _checkFailed = false;
    });

    try {
      final result = await ref.read(appUpdateServiceProvider).checkForUpdates();
      if (!mounted) return;

      setState(() {
        _checkFailed = result.status == UpdateCheckStatus.error;
        _availableRelease = result.hasUpdate ? result.release : null;
        _updateStatusMessage = result.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkFailed = true;
        _availableRelease = null;
        _updateStatusMessage = 'Offline Sanctuary: Unable to connect ($e)';
      });
    } finally {
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
      }
    }
  }

  Future<void> _handlePrimaryReleaseAction(ReleaseUpdateInfo release) async {
    final apkAsset = release.apkAsset;
    if (apkAsset != null) {
      if (_isAndroidPlatform) {
        await _downloadAndInstallApk(release, apkAsset);
      } else {
        await _openExternalUrlWithFallback(
          release: release,
          primaryUrl: apkAsset.downloadUrl,
          fallbackUrl: release.htmlUrl,
        );
      }
      return;
    }

    await _openExternalUrlWithFallback(
      release: release,
      primaryUrl: release.htmlUrl,
    );
  }

  Future<void> _downloadAndInstallApk(
    ReleaseUpdateInfo release,
    ApkAssetInfo apkAsset,
  ) async {
    if (_isDownloadingApk || _isLaunchingRelease || _isCheckingUpdate) return;

    setState(() {
      _isDownloadingApk = true;
      _launchErrorMessage = null;
      _downloadProgress = null;
    });

    try {
      final outcome = await ref.read(appUpdateServiceProvider).downloadAndInstallApk(
            apkAsset.downloadUrl,
            fileName: apkAsset.fileName,
            onProgress: (progress) {
              if (!mounted ||
                  !_isDownloadingApk ||
                  _availableRelease != release ||
                  _isCheckingUpdate) {
                return;
              }
              setState(() => _downloadProgress = progress);
            },
          );
      if (!mounted || _availableRelease != release || _isCheckingUpdate) return;

      setState(() {
        if (outcome.succeeded) {
          _updateStatusMessage =
              'Installer opened. Follow the prompt to finish updating Domora.';
          _launchErrorMessage = null;
        } else {
          _launchErrorMessage = outcome.errorMessage ??
              'Unable to install APK. Try View Release or Copy Link.';
        }
      });
    } catch (_) {
      if (!mounted || _availableRelease != release || _isCheckingUpdate) return;
      setState(() {
        _launchErrorMessage =
            'Unable to install APK. Try View Release or Copy Link.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isDownloadingApk = false;
          _downloadProgress = null;
        });
      }
    }
  }

  Future<void> _launchReleasePage(ReleaseUpdateInfo release) {
    return _openExternalUrlWithFallback(
      release: release,
      primaryUrl: release.htmlUrl,
    );
  }

  Future<void> _openExternalUrlWithFallback({
    required ReleaseUpdateInfo release,
    required String primaryUrl,
    String? fallbackUrl,
  }) async {
    if (_isLaunchingRelease || _isDownloadingApk || _isCheckingUpdate) return;

    setState(() {
      _isLaunchingRelease = true;
      _launchErrorMessage = null;
    });

    try {
      final launcher = ref.read(externalUrlLauncherProvider);
      var error = await launcher.openHttpUrl(primaryUrl);
      if (error != null &&
          fallbackUrl != null &&
          fallbackUrl.trim().isNotEmpty &&
          fallbackUrl.trim() != primaryUrl.trim()) {
        if (!mounted || _availableRelease != release || _isCheckingUpdate) {
          return;
        }
        error = await launcher.openHttpUrl(fallbackUrl);
      }

      if (!mounted || _availableRelease != release || _isCheckingUpdate) {
        return;
      }
      if (error != null) {
        setState(() => _launchErrorMessage = error);
      }
    } catch (_) {
      if (!mounted || _availableRelease != release || _isCheckingUpdate) {
        return;
      }
      setState(() {
        _launchErrorMessage =
            'Unable to open release link. Try Copy Link instead.';
      });
    } finally {
      if (mounted) {
        setState(() => _isLaunchingRelease = false);
      }
    }
  }

  Future<void> _copyReleaseLink(ReleaseUpdateInfo release) async {
    final urlToCopy = release.apkDownloadUrl ?? release.htmlUrl;
    try {
      await Clipboard.setData(ClipboardData(text: urlToCopy));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _launchErrorMessage = 'Unable to copy link to clipboard.';
      });
      return;
    }
    if (!mounted) return;
    final feedback = release.hasApkAsset
        ? 'Download link copied to clipboard'
        : 'Release link copied to clipboard';
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(feedback),
          backgroundColor:
              context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'EM';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  void _openEditProfileModal(AppPreferences prefs) {
    final nameController = TextEditingController(text: prefs.householdName);
    final addressController = TextEditingController(text: prefs.householdAddress);

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        title: Text(
          'Edit Profile',
          style: AppTypography.cardTitle.copyWith(fontSize: 18, color: ctx.textPrimary),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('edit_household_name_field'),
                controller: nameController,
                style: TextStyle(color: ctx.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Household Name',
                  labelStyle: TextStyle(color: ctx.textSecondary),
                  hintText: 'e.g. Elena Miller',
                  hintStyle: TextStyle(color: ctx.textTertiary),
                  filled: true,
                  fillColor: ctx.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.borderSubtle),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.brandAccent, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('edit_household_address_field'),
                controller: addressController,
                style: TextStyle(color: ctx.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Address',
                  labelStyle: TextStyle(color: ctx.textSecondary),
                  hintText: 'e.g. 428 Elmwood',
                  hintStyle: TextStyle(color: ctx.textTertiary),
                  filled: true,
                  fillColor: ctx.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.borderSubtle),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: ctx.brandAccent, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: ctx.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ctx.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
              foregroundColor: AppColors.brandOnPrimary,
            ),
            onPressed: () async {
              final newName = nameController.text.trim();
              final newAddress = addressController.text.trim();
              if (newName.isNotEmpty) {
                await prefs.setHouseholdName(newName);
              }
              if (newAddress.isNotEmpty) {
                await prefs.setHouseholdAddress(newAddress);
              }
              if (ctx.mounted) {
                Navigator.of(ctx).pop();
              }
              if (mounted) {
                setState(() {});
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _openAutoLockDurationPicker(AppPreferences prefs) {
    const options = [
      'Immediately',
      'After 1 minute',
      'After 5 minutes',
      'After 15 minutes',
    ];

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).bottomSheetTheme.backgroundColor ?? context.surfaceCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  'Select Auto-Lock Duration',
                  style: AppTypography.cardTitle.copyWith(fontSize: 17, color: ctx.textPrimary),
                ),
              ),
              Divider(color: ctx.borderSubtle),
              ...options.map((opt) {
                final isSelected = prefs.autoLockDuration == opt;
                return ListTile(
                  title: Text(
                    opt,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                      color: isSelected ? ctx.brandAccent : ctx.textPrimary,
                    ),
                  ),
                  trailing: isSelected
                      ? Icon(Icons.check_rounded, color: ctx.brandAccent)
                      : null,
                  onTap: () async {
                    await prefs.setAutoLockDuration(opt);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                    if (mounted) setState(() {});
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRecoveryKeyDialog() async {
    final List<String> recoveryWords;
    try {
      recoveryWords = await ref.read(recoveryKeyServiceProvider).getOrCreateRecoveryKey();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to load recovery key: $e'),
          backgroundColor: AppColors.statusDangerStroke,
        ),
      );
      return;
    }

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        icon: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ctx.isDarkMode
                ? AppTheme.darkBrandSecondary.withValues(alpha: 0.2)
                : AppColors.brandAccentSage,
            borderRadius: BorderRadius.circular(50),
          ),
          child: Icon(
            Icons.key_rounded,
            color: ctx.brandAccent,
            size: 28,
          ),
        ),
        title: Text(
          'Sanctuary Recovery Key',
          style: AppTypography.cardTitle.copyWith(fontSize: 18, color: ctx.textPrimary),
          textAlign: TextAlign.center,
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'These 12 sanctuary words are your sole master key. Keep them private and secure to restore your records on another device.',
                style: TextStyle(
                  fontSize: 13,
                  color: ctx.textSecondary,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ctx.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ctx.borderSubtle),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < recoveryWords.length; i++)
                      Container(
                        key: Key('settings_recovery_word_${i + 1}'),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: ctx.surfaceCard,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ctx.borderSubtle),
                        ),
                        child: Text(
                          '${i + 1}. ${recoveryWords[i]}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ctx.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('copy_recovery_key_dialog_button'),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    side: BorderSide(color: ctx.borderSubtle),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: Icon(Icons.copy_rounded, size: 16, color: ctx.brandAccent),
                  label: Text(
                    'Copy Key',
                    style: TextStyle(color: ctx.brandAccent, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: recoveryWords.join(' ')));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: const Text('Recovery key copied to clipboard!'),
                        backgroundColor:
                            ctx.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    Navigator.of(ctx).pop();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  key: const Key('close_recovery_key_dialog_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        ctx.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                    foregroundColor: AppColors.brandOnPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openDataProtectionModal() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: ctx.borderSubtle),
        ),
        icon: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: ctx.isDarkMode
                ? AppTheme.darkBrandSecondary.withValues(alpha: 0.2)
                : AppColors.brandAccentSage,
            borderRadius: BorderRadius.circular(50),
          ),
          child: Icon(
            Icons.lock_rounded,
            color: ctx.brandAccent,
            size: 28,
          ),
        ),
        title: Text(
          'How Your Data Is Protected',
          style: AppTypography.cardTitle.copyWith(fontSize: 18, color: ctx.textPrimary),
          textAlign: TextAlign.center,
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildProtectionPoint(
                ctx,
                icon: Icons.offline_pin_outlined,
                title: 'Zero Remote Dependencies',
                description:
                    'Domora runs entirely offline on this device. There are no remote servers, tracking cookies, or cloud databases holding your records.',
              ),
              const SizedBox(height: 12),
              _buildProtectionPoint(
                ctx,
                icon: Icons.shield_outlined,
                title: 'Local Database Integrity',
                description:
                    'All tables use SQLite WAL (Write-Ahead Logging) transactions and foreign-key safeguards to guarantee crash resilience and consistency.',
              ),
              const SizedBox(height: 12),
              _buildProtectionPoint(
                ctx,
                icon: Icons.fingerprint_rounded,
                title: 'On-Device Biometric Lock',
                description:
                    'App unlock is handled through your hardware-backed biometric keystore, keeping your records protected from unauthorized physical access.',
              ),
              const SizedBox(height: 12),
              _buildProtectionPoint(
                ctx,
                icon: Icons.file_download_outlined,
                title: 'Self-Sovereign Backups',
                description:
                    'You maintain 100% data ownership. Export complete JSON snapshots anytime to keep your private offline backup.',
              ),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: ctx.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
              foregroundColor: AppColors.brandOnPrimary,
              minimumSize: const Size(double.infinity, 44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Understood'),
          ),
        ],
      ),
    );
  }

  Widget _buildProtectionPoint(
    BuildContext ctx, {
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: ctx.brandAccent),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ctx.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: ctx.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickReminderTime(AppPreferences prefs) async {
    final now = TimeOfDay.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: now,
    );

    if (picked != null) {
      if (!mounted) return;
      final formatted = picked.format(context);
      await prefs.setReminderTime(formatted);
      if (mounted) {
        setState(() {});
        try {
          await ref.read(notificationServiceProvider).scheduleDailyHouseholdDigest(
                hour: picked.hour,
                minute: picked.minute,
                title: 'Good morning from Domora',
                body: 'Your household digest and daily sanctuary focus are ready.',
              );
        } catch (_) {}
      }
    }
  }

  void _openEraseDataConfirmationModal(AppPreferences prefs) {
    final inputController = TextEditingController();

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isEraseConfirmed = inputController.text.trim().toUpperCase() == 'ERASE';

          return AlertDialog(
            backgroundColor: dialogCtx.surfaceCard,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: dialogCtx.borderSubtle),
            ),
            icon: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.statusDangerFill,
                borderRadius: BorderRadius.circular(50),
              ),
              child: const Icon(
                Icons.warning_amber_rounded,
                color: AppColors.statusDangerText,
                size: 26,
              ),
            ),
            title: Text(
              'Erase All Data?',
              style: AppTypography.cardTitle.copyWith(
                fontSize: 18,
                color: dialogCtx.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This will permanently delete all records, documents, and encryption keys from this device.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: dialogCtx.textSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Type ERASE to confirm:',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: dialogCtx.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('erase_confirmation_textfield'),
                    controller: inputController,
                    autofocus: true,
                    textCapitalization: TextCapitalization.characters,
                    style: TextStyle(color: dialogCtx.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'ERASE',
                      hintStyle: TextStyle(color: dialogCtx.textTertiary.withValues(alpha: 0.6)),
                      filled: true,
                      fillColor: dialogCtx.surfaceContainerLow,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: dialogCtx.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: dialogCtx.borderSubtle),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppColors.statusDangerStroke, width: 1.5),
                      ),
                    ),
                    onChanged: (_) {
                      setModalState(() {});
                    },
                  ),
                ],
              ),
            ),
            actions: [
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        side: BorderSide(color: dialogCtx.borderSubtle),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      child: Text(
                        'Cancel',
                        style: TextStyle(color: dialogCtx.textSecondary, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('confirm_erase_all_button'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isEraseConfirmed
                            ? AppColors.statusDangerText
                            : AppColors.statusDangerText.withValues(alpha: 0.35),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: isEraseConfirmed
                          ? () async {
                              Navigator.of(dialogCtx).pop();
                              await _performEraseAllData();
                            }
                          : null,
                      child: const Text(
                        'Erase All',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _performEraseAllData() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final prefs = ref.read(appPreferencesProvider);

      await db.transaction(() async {
        await db.delete(db.fieldValues).go();
        await db.delete(db.fieldDefinitions).go();
        await db.delete(db.bills).go();
        await db.delete(db.expenses).go();
        await db.delete(db.documents).go();
        await db.delete(db.tasks).go();
        await db.delete(db.assets).go();
        await db.delete(db.records).go();
        await db.delete(db.categories).go();
        await db.delete(db.workspaces).go();
      });

      await ref.read(googleAuthServiceProvider).signOut();
      await ref.read(pinLockServiceProvider).clearPin();
      await ref.read(secureKeyStoreProvider).deleteAll();
      await prefs.resetAll();
      await ref.read(onboardingCompletedProvider.notifier).reset();

      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const OnboardingScreen()),
          (route) => false,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to erase all data: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(appPreferencesProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: theme.colorScheme.onSurface),
          tooltip: 'Go Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Settings & Profile',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Tooltip(
              message: 'Encrypted on device',
              child: Icon(
                Icons.lock_outline_rounded,
                size: 16,
                color: context.textSecondary.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        centerTitle: false,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(
            color: context.borderSubtle.withValues(alpha: 0.6),
            height: 1,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Section 1: Profile Card
                _buildProfileCard(prefs),
                const SizedBox(height: 20),

                // Section 2: Privacy & Security
                _buildSectionHeader('PRIVACY & SECURITY'),
                const SizedBox(height: 6),
                _buildPrivacyCard(prefs),
                const SizedBox(height: 8),
                _buildReassuranceNote(),
                const SizedBox(height: 20),

                // Section 3: Backup
                _buildSectionHeader('BACKUP'),
                const SizedBox(height: 6),
                _buildBackupCard(prefs),
                const SizedBox(height: 20),

                // Section 4: Preferences
                _buildSectionHeader('PREFERENCES'),
                const SizedBox(height: 6),
                _buildPreferencesCard(prefs),
                const SizedBox(height: 20),

                // Section 5: Storage
                _buildSectionHeader('STORAGE'),
                const SizedBox(height: 6),
                _buildStorageCard(),
                const SizedBox(height: 20),

                // Section 6: GitHub Releases Update Checker
                _buildSectionHeader('UPDATES'),
                const SizedBox(height: 6),
                _buildUpdateCard(),
                const SizedBox(height: 24),

                // Section 7: Danger Zone
                _buildSectionHeader('DANGER ZONE', isDanger: true),
                const SizedBox(height: 6),
                _buildDangerZoneCard(prefs),
                const SizedBox(height: 28),

                // Minimal Clean Footer
                Center(
                  child: Text(
                    'Domora ${AppConstants.displayVersion}',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textTertiary.withValues(alpha: 0.8),
                    ),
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

  Widget _buildSectionHeader(String title, {bool isDanger = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: isDanger ? AppColors.statusDangerText : context.textSecondary,
        ),
      ),
    );
  }

  Widget _buildProfileCard(AppPreferences prefs) {
    final householdName = prefs.householdName;
    final householdAddress = prefs.householdAddress;
    final initials = _getInitials(householdName);

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  shape: BoxShape.circle,
                  border: Border.all(color: context.borderSubtle.withValues(alpha: 0.6)),
                ),
                alignment: Alignment.center,
                child: Text(
                  initials,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 18,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      householdName,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: context.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      householdAddress,
                      style: TextStyle(
                        fontSize: 13,
                        color: context.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              TextButton(
                key: const Key('edit_profile_button'),
                style: TextButton.styleFrom(
                  foregroundColor: context.brandAccent,
                  backgroundColor: context.isDarkMode
                      ? AppTheme.darkBrandSecondary.withValues(alpha: 0.15)
                      : AppColors.brandAccentSage.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: const Size(48, 32),
                ),
                onPressed: () => _openEditProfileModal(prefs),
                child: const Text(
                  'Edit',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: context.borderSubtle),
          const SizedBox(height: 4),
          InkWell(
            key: const Key('manage_household_members_button'),
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              showUnderConstructionNotice(
                context,
                featureName: 'Household Members',
                scheduledPhase: 'Phase 2 (Sync & Multi-User)',
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                children: [
                  Icon(Icons.group_outlined, size: 20, color: context.textSecondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Manage household members',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: context.textPrimary,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: context.textSecondary.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivacyCard(AppPreferences prefs) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        children: [
          // Row 1: App Lock
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.face_rounded, size: 22, color: context.brandAccent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'App Lock',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                ),
                Switch(
                  key: const Key('app_lock_switch'),
                  value: prefs.isBiometricsEnabled,
                  activeTrackColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  onChanged: (val) async {
                    await prefs.setBiometricsEnabled(val);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),
          // Row 2: Auto-lock
          InkWell(
            key: const Key('auto_lock_row'),
            onTap: () => _openAutoLockDurationPicker(prefs),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.timer_outlined, size: 22, color: context.textSecondary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Auto-lock',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: context.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    prefs.autoLockDuration,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),
          // Row 3: Fallback PIN
          InkWell(
            key: const Key('fallback_pin_row'),
            onTap: _openFallbackPinSetup,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.pin_outlined, size: 22, color: context.brandAccent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Fallback PIN',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '6-digit passcode if biometrics fail',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: _hasFallbackPin
                          ? (context.isDarkMode
                              ? AppTheme.darkBrandSecondary.withValues(alpha: 0.15)
                              : AppColors.brandAccentSage)
                          : context.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _hasFallbackPin
                            ? (context.isDarkMode
                                ? AppTheme.darkBrandSecondary.withValues(alpha: 0.3)
                                : AppColors.brandAccentBorder)
                            : context.borderSubtle,
                      ),
                    ),
                    child: Text(
                      _hasFallbackPin ? 'Configured' : 'Not set',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _hasFallbackPin ? context.brandAccent : context.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),
          // Row 4: Terms & Privacy Policy
          InkWell(
            key: const Key('terms_and_privacy_tile'),
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
            onTap: () => TermsAndPrivacySheet.show(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.policy_outlined, size: 22, color: context.brandAccent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Terms & Privacy Policy',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Offline-first commitments & sanctuary terms',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReassuranceNote() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_rounded, size: 16, color: context.brandAccent),
          const SizedBox(width: 6),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Your data is encrypted and stays on this device. ',
                  style: TextStyle(fontSize: 12.5, color: context.textSecondary),
                ),
                InkWell(
                  key: const Key('how_data_protected_link'),
                  onTap: _openDataProtectionModal,
                  child: Text(
                    'How your data is protected →',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: context.brandAccent,
                      decoration: TextDecoration.underline,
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

  Widget _buildBackupCard(AppPreferences prefs) {
    if (prefs.googleAccountEmail != null) {
      return _buildGoogleDriveConnectedCard(prefs);
    }
    return _buildGoogleDriveInactiveBackupCard(prefs);
  }

  Widget _buildRecoveryKeyRow() {
    return InkWell(
      key: const Key('recovery_key_row'),
      onTap: _openRecoveryKeyDialog,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.key_rounded, size: 22, color: context.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Recovery Key',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'View 12-word master passphrase',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: context.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExportDataRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.download_rounded, size: 22, color: context.brandAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Export My Data',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Save a private offline copy',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: context.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            key: const Key('export_data_button'),
            style: ElevatedButton.styleFrom(
              backgroundColor: context.surfaceContainerLow,
              foregroundColor: context.textPrimary,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(80, 34),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            icon: Icon(Icons.file_download_outlined, size: 16, color: context.textSecondary),
            label: const Text('Export', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => const BackupSheet(),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPrintEmergencySheetRow() {
    return InkWell(
      key: const Key('print_emergency_sheet_row'),
      onTap: () {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => const EmergencyInfoSheet(),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.print_outlined, size: 22, color: context.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Print Emergency Info Sheet',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Physical summary for family or executors',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: context.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSanctuaryRestoreRow() {
    return InkWell(
      key: const Key('cloud_backup_restore_row'),
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
      onTap: () {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => const BackupSheet(),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.cloud_sync_outlined, size: 22, color: context.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Sanctuary Backup & Restore',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Verify payloads or import snapshot',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: context.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGoogleDriveConnectedCard(AppPreferences prefs) {
    final email = prefs.googleAccountEmail ?? 'elena.miller@gmail.com';
    final lastBackup = prefs.lastBackupTimestamp ?? 'Never';
    final isEnabled = prefs.isGoogleDriveBackupEnabled;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        children: [
          // Row 1: Google Drive branding with status badge, connected email & Master toggle switch
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: context.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: context.borderSubtle),
                  ),
                  child: Icon(Icons.add_to_drive_rounded, color: context.brandAccent, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Google Drive',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimary,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: isEnabled
                                  ? (context.isDarkMode
                                      ? AppTheme.darkBrandSecondary.withValues(alpha: 0.15)
                                      : AppColors.brandAccentSage)
                                  : context.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isEnabled
                                    ? (context.isDarkMode
                                        ? AppTheme.darkBrandSecondary.withValues(alpha: 0.3)
                                        : AppColors.brandAccentBorder)
                                    : context.borderSubtle,
                              ),
                            ),
                            child: Text(
                              isEnabled ? 'Active' : 'Paused',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isEnabled ? context.brandAccent : context.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        email,
                        style: TextStyle(
                          fontSize: 13,
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: const Key('google_drive_master_switch'),
                  value: isEnabled,
                  activeTrackColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  onChanged: (val) async {
                    await prefs.setGoogleDriveBackupEnabled(val);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, indent: 16, endIndent: 16, color: context.borderSubtle),

          // Row 2: "Back up on Wi-Fi only" toggle switch
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.wifi_rounded, size: 22, color: context.brandAccent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Back up on Wi-Fi only',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                ),
                Switch(
                  key: const Key('wifi_only_backup_switch'),
                  value: prefs.isBackupWifiOnly,
                  activeTrackColor: context.isDarkMode ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                  onChanged: (val) async {
                    await prefs.setBackupWifiOnly(val);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 3: "Back up now" trigger row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.cloud_upload_outlined, size: 22, color: context.textSecondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Back up now',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Last backup: $lastBackup',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: context.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Encrypted workspace records only • Vault attachments stay on-device',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  key: const Key('back_up_now_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: context.surfaceContainerLow,
                    foregroundColor: context.brandAccent,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    minimumSize: const Size(80, 34),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: context.borderSubtle),
                    ),
                  ),
                  onPressed: _isBackingUpCloud ? null : () => _handleCloudBackupNow(prefs),
                  child: _isBackingUpCloud
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: context.brandAccent,
                          ),
                        )
                      : const Text(
                          'Back up',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                ),
              ],
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 4: "Restore from Google Drive" row
          InkWell(
            key: const Key('restore_from_google_drive_row'),
            onTap: _isBackingUpCloud ? null : _openCloudRestoreDialog,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.cloud_download_outlined, size: 22, color: context.brandAccent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Restore from Google Drive',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Decrypt & restore latest cloud snapshot',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 5: Recovery Key row
          _buildRecoveryKeyRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 5: Export My Data
          _buildExportDataRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 6: Print Emergency Info Sheet
          _buildPrintEmergencySheetRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 7: Sanctuary Backup & Restore
          _buildSanctuaryRestoreRow(),
          Divider(height: 1, indent: 16, endIndent: 16, color: context.borderSubtle),

          // Row 8: Sign out of Google container
          Container(
            decoration: BoxDecoration(
              color: context.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
            ),
            child: InkWell(
              key: const Key('sign_out_google_button'),
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
              onTap: () async {
                await ref.read(googleAuthServiceProvider).signOut();
                await prefs.setGoogleDriveBackupEnabled(false);
                await prefs.setGoogleAccountEmail(null);
                if (mounted) {
                  setState(() {});
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: const Text('Disconnected from Google Drive'),
                        backgroundColor: context.isDarkMode
                            ? AppTheme.darkBrandPrimary
                            : AppColors.brandPrimary,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                }
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.logout_rounded, size: 18, color: AppColors.statusDangerText),
                    SizedBox(width: 8),
                    Text(
                      'Sign out of Google',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.statusDangerText,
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

  Widget _buildGoogleDriveInactiveBackupCard(AppPreferences prefs) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        children: [
          // Row 1: Google Drive Cloud Backup (Inactive row)
          InkWell(
            key: const Key('connect_google_drive_row'),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            onTap: () async {
              final result = await showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => const ConnectGoogleDriveConfirmationSheet(),
              );
              if (result == true && mounted) {
                setState(() {});
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.cloud_sync_outlined, size: 22, color: context.brandAccent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Google Drive Cloud Backup',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: context.textPrimary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: context.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: context.borderSubtle),
                              ),
                              child: Text(
                                'Inactive',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: context.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Encrypted offsite redundancy',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 2: Recovery Key
          _buildRecoveryKeyRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 3: Export My Data
          _buildExportDataRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 4: Print Emergency Info Sheet
          _buildPrintEmergencySheetRow(),
          Divider(height: 1, indent: 48, color: context.borderSubtle),

          // Row 5: Sanctuary Backup & Restore
          _buildSanctuaryRestoreRow(),
        ],
      ),
    );
  }

  Widget _buildPreferencesCard(AppPreferences prefs) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Column(
        children: [
          // Row 1: Daily Reminder
          InkWell(
            key: const Key('daily_reminder_row'),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            onTap: () => _pickReminderTime(prefs),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.wb_sunny_outlined, size: 22, color: context.textSecondary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Daily Reminder',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: context.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Household morning digest',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    prefs.reminderTime,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.textSecondary.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, indent: 48, color: context.borderSubtle),
          // Row 2: Appearance
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.palette_outlined, size: 22, color: context.textSecondary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Appearance',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimary,
                    ),
                  ),
                ),
                _buildAppearanceSegment(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppearanceSegment() {
    final themeMode = ref.watch(themeModeProvider);
    final String activeMode = switch (themeMode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildAppearanceOption(
            key: const Key('theme_option_light'),
            label: 'Light',
            value: 'light',
            isSelected: activeMode == 'light',
            onTap: () async {
              await ref.read(themeModeProvider.notifier).setThemeMode('light');
            },
          ),
          _buildAppearanceOption(
            key: const Key('theme_option_dark'),
            label: 'Dark',
            value: 'dark',
            isSelected: activeMode == 'dark',
            onTap: () async {
              await ref.read(themeModeProvider.notifier).setThemeMode('dark');
            },
          ),
          _buildAppearanceOption(
            key: const Key('theme_option_system'),
            label: 'System',
            value: 'system',
            isSelected: activeMode == 'system',
            onTap: () async {
              await ref.read(themeModeProvider.notifier).setThemeMode('system');
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAppearanceOption({
    Key? key,
    required String label,
    required String value,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: isSelected ? context.surfaceCard : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 2,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            color: isSelected
                ? context.textPrimary
                : context.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildStorageCard() {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.storage_outlined, size: 22, color: context.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(
                text: _isLoadingStorage ? 'Calculating...' : _formatStorage(_storageBytes),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
                children: [
                  TextSpan(
                    text: ' used',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          OutlinedButton(
            key: const Key('clear_cache_button'),
            style: OutlinedButton.styleFrom(
              foregroundColor: context.textSecondary,
              side: BorderSide(color: context.borderSubtle),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(80, 32),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: _clearCache,
            child: const Text(
              'Clear Cache',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateCard() {
    final isDark = context.isDarkMode;
    final release = _availableRelease;
    final hasNewUpdate = release != null;
    final hasUpdateError = _checkFailed || _launchErrorMessage != null;
    final statusMessage = _launchErrorMessage ?? _updateStatusMessage;
    final dangerBg = AppColors.statusDangerFill.withValues(alpha: isDark ? 0.15 : 1.0);
    final dangerBorder = AppColors.statusDangerStroke.withValues(alpha: isDark ? 0.6 : 1.0);
    final dangerText = isDark ? AppColors.statusDangerStroke : AppColors.statusDangerText;
    final isActionBusy = _isDownloadingApk || _isLaunchingRelease;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.system_update_alt_rounded, size: 22, color: context.brandAccent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Domora ${AppConstants.displayVersion}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Build ${AppConstants.appBuildNumber} • Offline Sanctuary (${AppConstants.appReleaseChannel})',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                key: const Key('check_updates_button'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: context.brandAccent,
                  side: BorderSide(color: context.brandAccent.withValues(alpha: 0.4)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: const Size(80, 32),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: (_isCheckingUpdate || _isDownloadingApk || _isLaunchingRelease)
                    ? null
                    : _checkForUpdates,
                child: _isCheckingUpdate
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: context.brandAccent),
                      )
                    : const Text(
                        'Check',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                      ),
              ),
            ],
          ),
          if (statusMessage != null || _isDownloadingApk) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: hasUpdateError
                    ? dangerBg
                    : hasNewUpdate
                        ? context.brandAccent.withValues(alpha: 0.12)
                        : context.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: hasUpdateError
                      ? dangerBorder
                      : hasNewUpdate
                          ? context.brandAccent.withValues(alpha: 0.3)
                          : context.borderSubtle,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (statusMessage != null)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            hasUpdateError
                                ? Icons.error_outline_rounded
                                : hasNewUpdate
                                    ? Icons.new_releases_outlined
                                    : Icons.info_outline_rounded,
                            size: 16,
                            color: hasUpdateError
                                ? dangerText
                                : hasNewUpdate
                                    ? context.brandAccent
                                    : context.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            statusMessage,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: hasUpdateError
                                  ? dangerText
                                  : hasNewUpdate
                                      ? context.textPrimary
                                      : context.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (_isDownloadingApk) ...[
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        key: const Key('apk_download_progress_bar'),
                        value: _downloadProgress?.fraction,
                        minHeight: 6,
                        backgroundColor: context.borderSubtle.withValues(alpha: 0.5),
                        valueColor: AlwaysStoppedAnimation<Color>(context.brandAccent),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _formatDownloadProgress(_downloadProgress),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                  if (hasNewUpdate) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const Key('release_action_button'),
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary,
                            foregroundColor: AppColors.brandOnPrimary,
                            disabledBackgroundColor:
                                (isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary)
                                    .withValues(alpha: 0.72),
                            disabledForegroundColor: AppColors.brandOnPrimary,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: isActionBusy
                              ? null
                              : () => _handlePrimaryReleaseAction(release),
                          icon: _isDownloadingApk
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.brandOnPrimary,
                                  ),
                                )
                              : Icon(
                                  release.hasApkAsset
                                      ? Icons.download_rounded
                                      : Icons.open_in_new_rounded,
                                  size: 15,
                                ),
                          label: Text(
                            release.hasApkAsset
                                ? (_isDownloadingApk ? 'Downloading...' : 'Download APK')
                                : 'View Release',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (release.hasApkAsset)
                          OutlinedButton.icon(
                            key: const Key('view_release_button'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: context.brandAccent,
                              side: BorderSide(
                                color: context.brandAccent.withValues(alpha: 0.4),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: isActionBusy
                                ? null
                                : () => _launchReleasePage(release),
                            icon: const Icon(Icons.open_in_new_rounded, size: 15),
                            label: const Text(
                              'View Release',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        OutlinedButton.icon(
                          key: const Key('copy_release_link_button'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: context.textSecondary,
                            side: BorderSide(color: context.borderSubtle),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: isActionBusy
                              ? null
                              : () => _copyReleaseLink(release),
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: const Text(
                            'Copy Link',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDangerZoneCard(AppPreferences prefs) {
    return Container(
      decoration: BoxDecoration(
        color: context.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.statusDangerStroke.withValues(alpha: 0.3)),
        boxShadow: [
          BoxShadow(
            color: AppColors.statusDangerFill.withValues(alpha: 0.2),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: InkWell(
        key: const Key('open_erase_dialog_button'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openEraseDataConfirmationModal(prefs),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              const Icon(
                Icons.delete_forever_rounded,
                size: 22,
                color: AppColors.statusDangerText,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Erase All Data',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.statusDangerText,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: AppColors.statusDangerText.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CloudRestoreDialog extends ConsumerStatefulWidget {
  const _CloudRestoreDialog();

  @override
  ConsumerState<_CloudRestoreDialog> createState() => _CloudRestoreDialogState();
}

class _CloudRestoreDialogState extends ConsumerState<_CloudRestoreDialog> {
  final TextEditingController _recoveryKeyController = TextEditingController();
  bool _isRestoring = false;
  bool _isLoadingDeviceKey = false;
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Unable to load device recovery key: $e';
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
    if (_isRestoring) return;

    final rawPhrase = _recoveryKeyController.text.trim();
    final recoveryKeyService = ref.read(recoveryKeyServiceProvider);

    if (rawPhrase.isEmpty || !recoveryKeyService.isValidMnemonic(rawPhrase)) {
      setState(() {
        _errorMessage = 'Please enter a valid 12-word recovery key.';
      });
      return;
    }

    final normalizedPhrase = recoveryKeyService.normalizeWords(rawPhrase).join(' ');

    setState(() {
      _isRestoring = true;
      _errorMessage = null;
    });

    try {
      final result = await ref.read(googleDriveBackupServiceProvider).restoreFromCloud(
            recoveryPassphrase: normalizedPhrase,
            clearExisting: true,
          );

      invalidateWorkspaceProviders(ref);

      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on BackupCryptoException catch (e) {
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        _errorMessage = e.message;
      });
    } on GoogleDriveBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        _errorMessage = 'Failed to restore snapshot: $e';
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
                  'Downloads your latest encrypted snapshot from drive.appdata, decrypts it with your 12-word recovery key, verifies SHA-256 integrity, and replaces local workspace records. Vault binary files remain on-device.',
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
                      onPressed: (_isRestoring || _isLoadingDeviceKey)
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
                  enabled: !_isRestoring,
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
                        onPressed: _isRestoring ? null : _handleRestore,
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
                            : const Text('Restore Snapshot'),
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
