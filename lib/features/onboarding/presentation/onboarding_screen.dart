import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_lock_provider.dart';
import '../../../core/services/app_preferences.dart';
import '../../../core/services/google_auth_service.dart';
import '../../../core/services/secure_key_store.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_typography.dart';
import '../../backup/data/google_drive_backup_service.dart';
import '../../backup/presentation/backup_sheet.dart';
import '../../backup/presentation/cloud_restore_dialog.dart';
import '../../settings/presentation/widgets/connect_google_drive_sheet.dart';
import 'widgets/how_it_works_step.dart';
import 'widgets/recovery_key_step.dart';
import 'widgets/restore_source_sheet.dart';
import 'widgets/security_step.dart';
import 'widgets/storage_choice_step.dart';
import 'widgets/welcome_step.dart';

export 'widgets/security_step.dart' show onboardingBiometricsEnabledProvider;
export 'widgets/storage_choice_step.dart' show onboardingStorageChoiceProvider;

/// Persistent NotifierProvider tracking whether first-run sanctuary onboarding has been completed.
final onboardingCompletedProvider = NotifierProvider<OnboardingCompletedNotifier, bool>(
  OnboardingCompletedNotifier.new,
);

class OnboardingCompletedNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      final prefs = ref.watch(appPreferencesProvider);
      return prefs.isOnboardingCompleted;
    } catch (_) {
      return false;
    }
  }

  Future<void> complete() async {
    try {
      final prefs = ref.read(appPreferencesProvider);
      final keyStore = ref.read(secureKeyStoreProvider);
      await prefs.setStorageMode(ref.read(onboardingStorageChoiceProvider));
      final biometricsEnabled = ref.read(onboardingBiometricsEnabledProvider);
      await prefs.setBiometricsEnabled(biometricsEnabled);
      await syncAppLockFlag(keyStore, biometricsEnabled);
      await prefs.setOnboardingCompleted(true);
    } catch (_) {}
    state = true;
  }

  Future<void> reset() async {
    state = false;
    try {
      final prefs = ref.read(appPreferencesProvider);
      await prefs.setOnboardingCompleted(false);
    } catch (_) {}
  }
}

/// 5-Step First-Run Onboarding Sanctuary Flow orchestrator.
class OnboardingScreen extends ConsumerStatefulWidget {
  final VoidCallback? onCompleted;

  const OnboardingScreen({super.key, this.onCompleted});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late final PageController _pageController;
  int _currentStep = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _nextPage() {
    if (_currentStep < 4) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      _finishOnboarding();
    }
  }

  void _prevPage() {
    if (_currentStep > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  Future<void> _finishOnboarding() async {
    await ref.read(onboardingCompletedProvider.notifier).complete();
    if (mounted) widget.onCompleted?.call();
  }

  Future<void> _openBackupSheet() async {
    final source = await showModalBottomSheet<RestoreSource>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.surfaceCard,
      builder: (_) => const RestoreSourceSheet(),
    );
    if (!mounted || source == null) return;

    if (source == RestoreSource.local) {
      final restored = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        isDismissible: false,
        builder: (_) => const BackupSheet(forOnboarding: true),
      );
      if (!mounted || restored != true) return;
      ref.read(onboardingStorageChoiceProvider.notifier).setChoice('offline');
    } else {
      if (!await _restoreFromDrive() || !mounted) return;
      ref.read(onboardingStorageChoiceProvider.notifier).setChoice('google');
    }
    await _finishOnboarding();
  }

  Future<bool> _restoreFromDrive() async {
    final auth = ref.read(googleAuthServiceProvider);
    final alreadySignedIn = auth.currentUser != null;
    if (!alreadySignedIn) {
      final connected = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (_) => const ConnectGoogleDriveConfirmationSheet(forRestore: true),
      );
      if (!mounted || connected != true) return false;
    }

    final result = await showDialog<CloudBackupRestoreResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const CloudRestoreDialog(),
    );
    if (result == null) {
      // A cancelled restore shouldn't leave a new account connected or prevent a retry with another one.
      if (!alreadySignedIn) await auth.signOut();
      return false;
    }
    if (!mounted) return false;
    await ref.read(appPreferencesProvider).setGoogleAccountEmail(auth.currentUser?.email);
    return true;
  }

  String _stepTitle(int step) {
    switch (step) {
      case 1:
        return 'How Domora Works';
      case 2:
        return 'Sign In or Skip';
      case 3:
        return 'Protect Your App';
      case 4:
        return 'Save Recovery Key';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _currentStep == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _currentStep > 0) {
          _prevPage();
        }
      },
      child: Scaffold(
        appBar: _currentStep == 0
            ? null
            : AppBar(
                elevation: 0,
                leading: IconButton(
                  icon: Icon(Icons.arrow_back, color: context.brandAccent),
                  onPressed: _prevPage,
                  tooltip: 'Back',
                ),
                title: Text(
                  _stepTitle(_currentStep),
                  style: AppTypography.cardTitle.copyWith(fontSize: 15),
                ),
                centerTitle: true,
              ),
        body: SafeArea(
          child: PageView(
            controller: _pageController,
            physics: const NeverScrollableScrollPhysics(),
            onPageChanged: (page) => setState(() => _currentStep = page),
            children: [
              WelcomeStep(
                onGetStarted: _nextPage,
                onOpenBackupSheet: _openBackupSheet,
              ),
              HowItWorksStep(onContinue: _nextPage),
              StorageChoiceStep(onContinue: _nextPage),
              SecurityStep(onContinue: _nextPage),
              RecoveryKeyStep(onFinish: _finishOnboarding),
            ],
          ),
        ),
      ),
    );
  }
}
