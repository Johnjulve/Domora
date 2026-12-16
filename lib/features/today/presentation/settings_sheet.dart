import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/app_update_service.dart';
import '../../../core/services/external_url_launcher.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../backup/presentation/backup_sheet.dart';
import '../../settings/presentation/settings_profile_screen.dart';

/// Modal bottom sheet presenting App Info, Preferences, and Network Update Checking.
class SettingsSheet extends ConsumerStatefulWidget {
  const SettingsSheet({super.key});

  @override
  ConsumerState<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<SettingsSheet> {
  bool _isCheckingUpdate = false;
  bool _isDownloadingApk = false;
  bool _isLaunchingRelease = false;
  bool _checkFailed = false;
  String? _updateStatusMessage;
  String? _launchErrorMessage;
  String? _copyFeedbackMessage;
  ReleaseUpdateInfo? _availableRelease;
  ApkDownloadProgress? _downloadProgress;

  bool get _isAndroidPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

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
      return 'Downloading APK... $percent% (${_formatBytes(progress.receivedBytes)} / ${_formatBytes(totalBytes)})';
    }
    return 'Downloading APK... ${_formatBytes(progress.receivedBytes)}';
  }

  Future<void> _checkForUpdates() async {
    if (_isCheckingUpdate || _isDownloadingApk || _isLaunchingRelease) return;

    setState(() {
      _isCheckingUpdate = true;
      _updateStatusMessage = 'Connecting to GitHub Releases...';
      _launchErrorMessage = null;
      _copyFeedbackMessage = null;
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
      _copyFeedbackMessage = null;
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
      _copyFeedbackMessage = null;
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
        _copyFeedbackMessage = null;
        _launchErrorMessage = 'Unable to copy link to clipboard.';
      });
      return;
    }
    if (!mounted) return;
    final feedback = release.hasApkAsset
        ? 'Download link copied to clipboard'
        : 'Release link copied to clipboard';
    setState(() {
      _copyFeedbackMessage = feedback;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDarkMode;
    final release = _availableRelease;
    final hasNewUpdate = release != null;
    final hasUpdateError = _checkFailed || _launchErrorMessage != null;
    final updateStatusMessage = _launchErrorMessage ?? _updateStatusMessage;
    final isActionBusy = _isDownloadingApk || _isLaunchingRelease;
    final primaryBtnBg = isDark ? AppTheme.darkBrandPrimary : AppColors.brandPrimary;
    final dangerBg = AppColors.statusDangerFill.withValues(alpha: isDark ? 0.15 : 1.0);
    final dangerBorder = AppColors.statusDangerStroke.withValues(alpha: isDark ? 0.6 : 1.0);
    final dangerText = isDark ? AppColors.statusDangerStroke : AppColors.statusDangerText;
    final successBg = isDark
        ? AppTheme.darkBrandSecondary.withValues(alpha: 0.15)
        : AppColors.statusSuccessFill;
    final successBorder = isDark
        ? AppTheme.darkBrandSecondary.withValues(alpha: 0.4)
        : AppColors.statusSuccessStroke;
    final successText = isDark ? AppTheme.darkBrandSecondary : AppColors.statusSuccessText;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.tune_outlined, color: AppColors.brandPrimary),
                    SizedBox(width: 8),
                    Text('Settings & Preferences', style: AppTypography.sectionTitle),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // App Identity & Info Card
            Card(
              margin: EdgeInsets.zero,
              color: AppColors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.brandAccentSage,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.brandAccentBorder),
                          ),
                          child: const Icon(Icons.shield_outlined, color: AppColors.brandPrimary, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${AppConstants.appName} ${AppConstants.fullVersionTag}',
                                style: AppTypography.cardTitle.copyWith(fontSize: 16),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Personal & Household Sanctuary OS',
                                style: AppTypography.caption.copyWith(color: AppColors.textTertiary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    _buildInfoRow('Architecture', 'Offline-First • Local SQLite (Drift v7)'),
                    _buildInfoRow('Data Ownership', '100% On-Device • Zero Mandatory Cloud'),
                    _buildInfoRow('Default Currency', 'PHP (Philippine Peso)'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Network Software Update Card
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.system_update_outlined, size: 18, color: AppColors.brandPrimary),
                            SizedBox(width: 8),
                            Text('Software Updates', style: AppTypography.cardTitle),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.brandAccentSage,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.brandAccentBorder),
                          ),
                          child: Text(
                            AppConstants.appReleaseChannel,
                            style: AppTypography.caption.copyWith(
                              fontWeight: FontWeight.w600,
                              color: AppColors.brandPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Checks GitHub releases repository for new builds, security updates, and offline engine patches.',
                      style: AppTypography.caption.copyWith(color: AppColors.textTertiary),
                    ),
                    if (updateStatusMessage != null || _isDownloadingApk) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: hasUpdateError
                              ? dangerBg
                              : hasNewUpdate
                                  ? successBg
                                  : context.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: hasUpdateError
                                ? dangerBorder
                                : hasNewUpdate
                                    ? successBorder
                                    : context.borderSubtle,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (updateStatusMessage != null)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 1),
                                    child: Icon(
                                      hasUpdateError
                                          ? Icons.error_outline
                                          : hasNewUpdate
                                              ? Icons.download_for_offline_outlined
                                              : Icons.check_circle_outline,
                                      size: 16,
                                      color: hasUpdateError
                                          ? dangerText
                                          : hasNewUpdate
                                              ? successText
                                              : context.brandAccent,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      updateStatusMessage,
                                      style: AppTypography.caption.copyWith(
                                        color: hasUpdateError
                                            ? dangerText
                                            : hasNewUpdate
                                                ? successText
                                                : context.textPrimary,
                                        fontWeight: FontWeight.w500,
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
                                  backgroundColor:
                                      context.borderSubtle.withValues(alpha: 0.5),
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    context.brandAccent,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _formatDownloadProgress(_downloadProgress),
                                style: AppTypography.caption.copyWith(
                                  color: context.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        key: const Key('check_updates_button'),
                        onPressed:
                            (_isCheckingUpdate || _isDownloadingApk || _isLaunchingRelease)
                                ? null
                                : _checkForUpdates,
                        icon: _isCheckingUpdate
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: context.brandAccent,
                                ),
                              )
                            : const Icon(Icons.sync, size: 18),
                        label: Text(_isCheckingUpdate ? 'Checking...' : 'Check for Updates'),
                      ),
                    ),
                    if (hasNewUpdate) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const Key('release_action_button'),
                            style: FilledButton.styleFrom(
                              backgroundColor: primaryBtnBg,
                              foregroundColor: AppColors.brandOnPrimary,
                              disabledBackgroundColor:
                                  primaryBtnBg.withValues(alpha: 0.72),
                              disabledForegroundColor: AppColors.brandOnPrimary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 36),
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
                                    size: 16,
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
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: isActionBusy
                                  ? null
                                  : () => _launchReleasePage(release),
                              icon: const Icon(Icons.open_in_new_rounded, size: 16),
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: isActionBusy
                                ? null
                                : () => _copyReleaseLink(release),
                            icon: const Icon(Icons.copy_rounded, size: 16),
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
                    if (_copyFeedbackMessage != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        key: const Key('copy_link_feedback'),
                        children: [
                          Icon(
                            Icons.check_circle_outline_rounded,
                            size: 15,
                            color: successText,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _copyFeedbackMessage!,
                              style: AppTypography.caption.copyWith(
                                color: successText,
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
            ),
            const SizedBox(height: 16),

            // Full Settings & Profile Screen Shortcut
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.manage_accounts_outlined, color: AppColors.brandPrimary),
                title: const Text('Settings & Profile', style: AppTypography.cardTitle),
                subtitle: Text(
                  'Manage household profile, biometrics, preferences, storage, and danger zone.',
                  style: AppTypography.caption.copyWith(color: AppColors.textTertiary),
                ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SettingsProfileScreen()),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),

            // Sanctuary Archival & Recovery Shortcut
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.archive_outlined, color: AppColors.brandPrimary),
                title: const Text('Sanctuary Archival & Backup', style: AppTypography.cardTitle),
                subtitle: Text(
                  'Export or restore encrypted JSON snapshot and verify cryptographic SHA-256 fingerprint.',
                  style: AppTypography.caption.copyWith(color: AppColors.textTertiary),
                ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () {
                  Navigator.of(context).pop();
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    isDismissible: false,
                    enableDrag: false,
                    builder: (_) => const BackupSheet(),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppTypography.caption.copyWith(color: AppColors.textTertiary)),
          Text(value, style: AppTypography.caption.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
