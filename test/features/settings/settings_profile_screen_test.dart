import 'dart:async';
import 'dart:io';

import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/app_lock_provider.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/app_update_service.dart';
import 'package:domora/core/services/external_url_launcher.dart';
import 'package:domora/core/services/google_auth_service.dart';
import 'package:domora/core/services/notification_service.dart';
import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/onboarding/presentation/onboarding_screen.dart';
import 'package:domora/features/settings/presentation/settings_profile_screen.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class FakePathProviderPlatform extends PathProviderPlatform {
  final String testPath;
  FakePathProviderPlatform(this.testPath);

  @override
  Future<String?> getTemporaryPath() async => testPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => testPath;

  @override
  Future<String?> getApplicationSupportPath() async => testPath;

  @override
  Future<String?> getApplicationCachePath() async => testPath;
}

class _ThrowingDeleteKeyStore extends InMemorySecureKeyStore {
  bool throwOnDelete = false;
  int deleteCalls = 0;
  int deleteAllCalls = 0;

  @override
  Future<void> delete(String key) async {
    if (throwOnDelete) {
      deleteCalls++;
      throw PlatformException(code: 'KEYSTORE_DELETE_ERR', message: 'delete failed');
    }
    await super.delete(key);
  }

  @override
  Future<void> deleteAll() async {
    if (throwOnDelete) {
      deleteAllCalls++;
      throw PlatformException(code: 'KEYSTORE_DELETE_ALL_ERR', message: 'deleteAll failed');
    }
    await super.deleteAll();
  }
}

class _FakeGoogleAuthService extends GoogleAuthService {
  bool signOutCalled = false;

  @override
  Future<void> signOut() async {
    signOutCalled = true;
  }
}

class _FakeNotificationService extends LocalNotificationService {
  int cancelAllCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }
}

class _FakeAppUpdateService extends AppUpdateService {
  _FakeAppUpdateService({
    required this.onCheckForUpdates,
    this.onDownloadAndInstall,
  });

  final Future<UpdateCheckResult> Function() onCheckForUpdates;
  final Future<ApkInstallOutcome> Function(
    String apkUrl, {
    String? fileName,
    void Function(ApkDownloadProgress progress)? onProgress,
  })? onDownloadAndInstall;

  int checkCallCount = 0;
  final List<({String apkUrl, String? fileName})> downloadCalls = [];

  @override
  Future<UpdateCheckResult> checkForUpdates() {
    checkCallCount++;
    return onCheckForUpdates();
  }

  @override
  Future<ApkInstallOutcome> downloadAndInstallApk(
    String apkUrl, {
    String? fileName,
    void Function(ApkDownloadProgress progress)? onProgress,
  }) async {
    downloadCalls.add((apkUrl: apkUrl, fileName: fileName));
    final handler = onDownloadAndInstall;
    if (handler != null) {
      return handler(apkUrl, fileName: fileName, onProgress: onProgress);
    }
    return const ApkInstallOutcome(succeeded: true, filePath: '/tmp/update.apk');
  }
}

class _FakeExternalUrlLauncher extends ExternalUrlLauncher {
  _FakeExternalUrlLauncher({this.onOpenHttpUrl});

  final Future<String?> Function(String rawUrl)? onOpenHttpUrl;
  final List<String> openedUrls = [];

  @override
  Future<String?> openHttpUrl(String rawUrl) async {
    openedUrls.add(rawUrl);
    final handler = onOpenHttpUrl;
    if (handler != null) {
      return handler(rawUrl);
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late AppPreferences prefs;
  late Directory tempTestDir;

  setUp(() async {
    tempTestDir = Directory.systemTemp.createTempSync('domora_settings_test_');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempTestDir.path);

    db = AppDatabase.forTesting(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    prefs = AppPreferences.forTesting();
  });

  tearDown(() async {
    await db.close();
    try {
      if (tempTestDir.existsSync()) {
        tempTestDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  Widget buildTestableScreen({
    AppPreferences? testPrefs,
    ThemeData? theme,
    SecureKeyStore? keyStore,
    PinLockService? pinLockService,
    RecoveryKeyService? recoveryKeyService,
    GoogleAuthService? googleAuthService,
    NotificationService? notificationService,
    AppUpdateService? appUpdateService,
    ExternalUrlLauncher? externalUrlLauncher,
  }) {
    final effectiveKeyStore = keyStore ?? InMemorySecureKeyStore();
    final effectivePinLockService =
        pinLockService ?? PinLockService(effectiveKeyStore, pbkdf2Iterations: 1000);
    final effectiveRecoveryKeyService =
        recoveryKeyService ?? RecoveryKeyService(effectiveKeyStore);
    final effectiveGoogleAuthService = googleAuthService ?? _FakeGoogleAuthService();
    final effectiveNotificationService = notificationService ?? _FakeNotificationService();

    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appPreferencesProvider.overrideWithValue(testPrefs ?? prefs),
        secureKeyStoreProvider.overrideWithValue(effectiveKeyStore),
        pinLockServiceProvider.overrideWithValue(effectivePinLockService),
        recoveryKeyServiceProvider.overrideWithValue(effectiveRecoveryKeyService),
        googleAuthServiceProvider.overrideWithValue(effectiveGoogleAuthService),
        notificationServiceProvider.overrideWithValue(effectiveNotificationService),
        workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(db)),
        categoryRepositoryProvider.overrideWithValue(CategoryRepositoryImpl(db)),
        backupRepositoryProvider.overrideWithValue(BackupRepositoryImpl(db)),
        if (appUpdateService != null)
          appUpdateServiceProvider.overrideWithValue(appUpdateService),
        if (externalUrlLauncher != null)
          externalUrlLauncherProvider.overrideWithValue(externalUrlLauncher),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: const SettingsProfileScreen(),
      ),
    );
  }

  Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('SettingsProfileScreen Widget Tests', () {
    testWidgets('Renders all primary sections and headers', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      // Header
      expect(find.text('Settings & Profile'), findsOneWidget);

      // Section 1: Profile Card
      expect(prefs.householdAddress, isEmpty);
      expect(find.text('My Household'), findsOneWidget);
      expect(find.text('MH'), findsOneWidget);
      expect(find.text('Add household address'), findsOneWidget);
      expect(find.byKey(const Key('edit_profile_button')), findsOneWidget);
      expect(find.byKey(const Key('manage_household_members_button')), findsOneWidget);

      // Section 2: Privacy & Security
      expect(find.text('PRIVACY & SECURITY'), findsOneWidget);
      expect(find.text('App Lock'), findsOneWidget);
      expect(find.byKey(const Key('app_lock_switch')), findsOneWidget);
      expect(find.text('Auto-lock'), findsOneWidget);
      expect(find.byKey(const Key('fallback_pin_row')), findsOneWidget);
      expect(find.text('Fallback PIN'), findsOneWidget);
      expect(find.text('Not set'), findsOneWidget);
      expect(find.byKey(const Key('how_data_protected_link')), findsOneWidget);

      // Section 3: Backup
      expect(find.text('BACKUP'), findsOneWidget);
      expect(find.text('Export My Data'), findsOneWidget);
      expect(find.byKey(const Key('export_data_button')), findsOneWidget);
      expect(find.byKey(const Key('print_emergency_sheet_row')), findsOneWidget);
      expect(find.byKey(const Key('cloud_backup_restore_row')), findsOneWidget);

      // Section 4: Preferences
      expect(find.text('PREFERENCES'), findsOneWidget);
      expect(find.text('Daily Reminder'), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);

      // Scroll down to expose bottom sections
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();

      // Section 5: Storage
      expect(find.text('STORAGE'), findsOneWidget);
      expect(find.byKey(const Key('clear_cache_button')), findsOneWidget);

      // Section 6: Updates
      expect(find.text('UPDATES'), findsOneWidget);
      expect(find.byKey(const Key('check_updates_button')), findsOneWidget);

      // Section 7: Danger Zone
      expect(find.text('DANGER ZONE'), findsOneWidget);
      expect(find.byKey(const Key('open_erase_dialog_button')), findsOneWidget);
    });

    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      testWidgets('Clearing the address at 360x800 in ${theme.brightness}', (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await prefs.setHouseholdName('  ');
        await prefs.setHouseholdAddress('123 Oak Street');
        await tester.pumpWidget(buildTestableScreen(theme: theme));
        await tester.pumpAndSettle();
        expect(find.text('MH'), findsOneWidget);
        await scrollAndTap(tester, find.byKey(const Key('edit_profile_button')));
        await tester.enterText(find.byKey(const Key('edit_household_address_field')), ' ');
        await scrollAndTap(tester, find.text('Save'));
        expect(prefs.householdAddress, isEmpty);
        expect(find.text('Add household address'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Edit household name and address in dialog updates state and preferences',
        (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      // Tap Edit Profile
      await tester.tap(find.byKey(const Key('edit_profile_button')));
      await tester.pumpAndSettle();

      expect(find.text('Edit Profile'), findsOneWidget);

      // Enter new name and address
      await tester.enterText(find.byKey(const Key('edit_household_name_field')), 'Sophia Miller');
      await tester.enterText(find.byKey(const Key('edit_household_address_field')), '742 Evergreen Terrace');
      await tester.pumpAndSettle();

      // Tap Save
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // Verify UI updated
      expect(find.text('Sophia Miller'), findsOneWidget);
      expect(find.text('742 Evergreen Terrace'), findsOneWidget);
      expect(prefs.householdName, 'Sophia Miller');
      expect(prefs.householdAddress, '742 Evergreen Terrace');
    });

    testWidgets('Toggling app lock switch updates preference', (WidgetTester tester) async {
      final keyStore = InMemorySecureKeyStore();
      await tester.pumpWidget(buildTestableScreen(keyStore: keyStore));
      await tester.pumpAndSettle();

      final switchFinder = find.byKey(const Key('app_lock_switch'));
      expect(switchFinder, findsOneWidget);
      expect(prefs.isBiometricsEnabled, false);

      // Toggle switch on
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(prefs.isBiometricsEnabled, true);
      expect(await keyStore.read(appLockEnabledStorageKey), 'true');

      // Toggle switch off
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(prefs.isBiometricsEnabled, false);
      expect(await keyStore.read(appLockEnabledStorageKey), 'false');
    });

    testWidgets('Picking auto-lock duration updates preference', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      final autoLockRow = find.byKey(const Key('auto_lock_row'));
      await tester.tap(autoLockRow);
      await tester.pumpAndSettle();

      expect(find.text('Select Auto-Lock Duration'), findsOneWidget);
      expect(find.text('After 5 minutes'), findsOneWidget);

      await tester.tap(find.text('After 5 minutes'));
      await tester.pumpAndSettle();

      expect(prefs.autoLockDuration, 'After 5 minutes');
      expect(find.text('After 5 minutes'), findsOneWidget);
    });

    testWidgets(
        'Fallback PIN row opens PinSetupDialog, saves 6-digit PIN, and updates status to Configured',
        (WidgetTester tester) async {
      final keyStore = InMemorySecureKeyStore();
      final pinLockService = PinLockService(keyStore, pbkdf2Iterations: 1000);

      await tester.pumpWidget(
        buildTestableScreen(
          keyStore: keyStore,
          pinLockService: pinLockService,
        ),
      );
      await tester.pumpAndSettle();

      final fallbackPinRow = find.byKey(const Key('fallback_pin_row'));
      expect(fallbackPinRow, findsOneWidget);
      expect(
        find.descendant(of: fallbackPinRow, matching: find.text('Not set')),
        findsOneWidget,
      );
      expect(await pinLockService.hasPin(), isFalse);

      // Open PIN setup dialog
      await scrollAndTap(tester, fallbackPinRow);
      expect(find.byKey(const Key('pin_setup_dialog')), findsOneWidget);
      expect(find.text('Set Fallback PIN'), findsOneWidget);

      // Enter and confirm valid 6-digit PIN
      await tester.enterText(find.byKey(const Key('new_pin_field')), '246810');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '246810');
      await tester.pump();

      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();

      // Dialog dismissed, confirmation SnackBar shown, row status updated
      expect(find.byKey(const Key('pin_setup_dialog')), findsNothing);
      expect(find.text('Fallback PIN saved'), findsOneWidget);
      expect(
        find.descendant(of: fallbackPinRow, matching: find.text('Configured')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: fallbackPinRow, matching: find.text('Not set')),
        findsNothing,
      );
      expect(await pinLockService.hasPin(), isTrue);
      expect((await pinLockService.verifyPin('246810')).isSuccess, isTrue);
    });

    testWidgets('Manage household members triggers Under Construction notice',
        (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('manage_household_members_button')));
      await tester.pumpAndSettle();

      expect(find.text('Feature Under Construction'), findsOneWidget);
      expect(find.textContaining('Household Members'), findsOneWidget);

      // Dismiss dialog
      await tester.tap(find.text('Understood'));
      await tester.pumpAndSettle();

      expect(find.text('Feature Under Construction'), findsNothing);
    });

    testWidgets('Print Emergency Info Sheet opens EmergencyInfoSheet',
        (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.byKey(const Key('print_emergency_sheet_row')));

      expect(find.text('Emergency Household Dossier'), findsOneWidget);
      expect(find.byKey(const Key('emergency_info_sheet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('close_dossier_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('emergency_info_sheet')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('Data protection reassurance link opens explainer modal', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.byKey(const Key('how_data_protected_link')));

      expect(find.text('How Your Data Is Protected'), findsOneWidget);
      expect(find.text('Zero Remote Dependencies'), findsOneWidget);
      expect(find.text('Local Database Integrity'), findsOneWidget);
      expect(find.text('On-Device Biometric Lock'), findsOneWidget);

      await tester.tap(find.text('Understood'));
      await tester.pumpAndSettle();

      expect(find.text('How Your Data Is Protected'), findsNothing);
    });

    testWidgets('Appearance segmented buttons switch theme mode', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.text('Dark'));
      expect(prefs.themeMode, 'dark');

      await scrollAndTap(tester, find.text('Light'));
      expect(prefs.themeMode, 'light');

      await scrollAndTap(tester, find.text('System'));
      expect(prefs.themeMode, 'system');
    });

    testWidgets('Export button opens BackupSheet and closes cleanly', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await scrollAndTap(tester, find.byKey(const Key('export_data_button')));

      expect(find.text('Sanctuary Archival'), findsOneWidget);
      expect(find.text('Export Vault'), findsOneWidget);

      // Close bottom sheet
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('Clear cache button triggers cache cleanup with SnackBar feedback',
        (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableScreen());
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('clear_cache_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('clear_cache_button')));
      await tester.pump();
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('Cache cleared successfully'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Recovery Key row is visible in offline (Google Drive Inactive) mode and opens 12-word dialog',
        (WidgetTester tester) async {
      final keyStore = InMemorySecureKeyStore();
      final recoveryKeyService = RecoveryKeyService(keyStore);
      final expectedWords = await recoveryKeyService.getOrCreateRecoveryKey();

      await tester.pumpWidget(
        buildTestableScreen(
          keyStore: keyStore,
          recoveryKeyService: recoveryKeyService,
        ),
      );
      await tester.pumpAndSettle();

      // Confirm Google Drive is Inactive (offline-only mode)
      expect(find.text('Inactive'), findsOneWidget);

      final recoveryKeyRow = find.byKey(const Key('recovery_key_row'));
      expect(recoveryKeyRow, findsOneWidget);

      await scrollAndTap(tester, recoveryKeyRow);

      expect(find.text('Sanctuary Recovery Key'), findsOneWidget);
      for (int i = 0; i < expectedWords.length; i++) {
        expect(find.byKey(Key('settings_recovery_word_${i + 1}')), findsOneWidget);
        expect(find.text('${i + 1}. ${expectedWords[i]}'), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('close_recovery_key_dialog_button')));
      await tester.pumpAndSettle();
      expect(find.text('Sanctuary Recovery Key'), findsNothing);
    });

    testWidgets(
        'Erase All Data dialog requires exact "ERASE" text and resets database, custom fields, keys, PIN lockout, and Google session',
        (WidgetTester tester) async {
      // Seed workspace, categories, record, fieldDefinitions, fieldValues,
      // recovery key, locked-out PIN, and fake GoogleAuthService
      final now = DateTime.utc(2026, 11, 26, 12, 0, 0);
      final wsRepo = WorkspaceRepositoryImpl(db);
      final ws = await wsRepo.getOrCreateDefaultWorkspace();
      final catRepo = CategoryRepositoryImpl(db);
      await catRepo.seedDefaultCategories(ws.id);

      await db.into(db.records).insert(
            RecordsCompanion.insert(
              id: 'rec-erase-test',
              workspaceId: ws.id,
              recordType: 'asset',
              title: 'Family Sedan',
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db.into(db.fieldDefinitions).insert(
            FieldDefinitionsCompanion.insert(
              id: 'fdef-plate',
              workspaceId: ws.id,
              fieldKey: 'license_plate',
              label: 'License Plate',
              createdAt: now,
            ),
          );
      await db.into(db.fieldValues).insert(
            FieldValuesCompanion.insert(
              id: 'fval-plate-1',
              recordId: 'rec-erase-test',
              fieldDefinitionId: 'fdef-plate',
              valueText: 'ABC-1234',
              createdAt: now,
              updatedAt: now,
            ),
          );

      final keyStore = InMemorySecureKeyStore();
      final recoveryKeyService = RecoveryKeyService(keyStore);
      await recoveryKeyService.getOrCreateRecoveryKey();

      final pinLockService = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => now,
      );
      await pinLockService.setPin('123456');
      for (int i = 0; i < PinLockService.maxFailedAttempts; i++) {
        await pinLockService.verifyPin('000000');
      }
      expect(await pinLockService.hasPin(), isTrue);
      expect(await pinLockService.getLockoutRemaining(), isNotNull);

      final fakeGoogleAuthService = _FakeGoogleAuthService();
      final fakeNotificationService = _FakeNotificationService();
      await prefs.setBiometricsEnabled(true);

      expect((await db.select(db.categories).get()).isNotEmpty, true);
      expect((await db.select(db.fieldDefinitions).get()).isNotEmpty, true);
      expect((await db.select(db.fieldValues).get()).isNotEmpty, true);

      await tester.pumpWidget(
        buildTestableScreen(
          keyStore: keyStore,
          pinLockService: pinLockService,
          recoveryKeyService: recoveryKeyService,
          googleAuthService: fakeGoogleAuthService,
          notificationService: fakeNotificationService,
        ),
      );
      await tester.pumpAndSettle();

      // Open erase dialog
      await scrollAndTap(tester, find.byKey(const Key('open_erase_dialog_button')));

      expect(find.text('Erase All Data?'), findsOneWidget);
      expect(find.text('Type ERASE to confirm:'), findsOneWidget);

      final confirmBtn = find.byKey(const Key('confirm_erase_all_button'));
      expect(confirmBtn, findsOneWidget);

      // Verify button is disabled initially
      final initialButton = tester.widget<ElevatedButton>(confirmBtn);
      expect(initialButton.onPressed, isNull);

      // Type wrong input
      final inputFinder = find.byKey(const Key('erase_confirmation_textfield'));
      await tester.enterText(inputFinder, 'delete');
      await tester.pumpAndSettle();

      final stillDisabledButton = tester.widget<ElevatedButton>(confirmBtn);
      expect(stillDisabledButton.onPressed, isNull);

      // Type ERASE
      await tester.enterText(inputFinder, 'ERASE');
      await tester.pumpAndSettle();

      final enabledButton = tester.widget<ElevatedButton>(confirmBtn);
      expect(enabledButton.onPressed, isNotNull);

      // Tap Erase All and let async dart:io cleanup complete before assertions
      await tester.tap(confirmBtn);
      for (int i = 0;
          i < 40 && find.byType(OnboardingScreen).evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      // Verify DB tables erased
      expect(await db.select(db.categories).get(), isEmpty);
      expect(await db.select(db.fieldDefinitions).get(), isEmpty);
      expect(await db.select(db.fieldValues).get(), isEmpty);

      // Verify secure storage keys, PIN & lockout, notifications, and Google session cleared
      expect(await recoveryKeyService.getRecoveryKey(), isNull);
      expect(await pinLockService.hasPin(), isFalse);
      expect(await pinLockService.getLockoutRemaining(), isNull);
      expect(fakeGoogleAuthService.signOutCalled, isTrue);
      expect(fakeNotificationService.cancelAllCalls, 1);

      // Verify OnboardingScreen is now displayed and app lock state is unlocked
      expect(find.byType(OnboardingScreen), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(OnboardingScreen)),
      );
      expect(container.read(appLockedProvider), isFalse);
    });

    testWidgets(
      'Erase All Data still resets prefs, unlocks appLockedProvider, and navigates to OnboardingScreen when keystore delete/deleteAll throw PlatformException',
      (WidgetTester tester) async {
        final keyStore = _ThrowingDeleteKeyStore();
        final pinLockService = PinLockService(keyStore, pbkdf2Iterations: 1000);
        await pinLockService.setPin('123456');
        keyStore.throwOnDelete = true;
        await prefs.setOnboardingCompleted(true);
        await prefs.setBiometricsEnabled(true);

        await tester.pumpWidget(
          buildTestableScreen(
            keyStore: keyStore,
            pinLockService: pinLockService,
          ),
        );
        await tester.pumpAndSettle();

        await scrollAndTap(tester, find.byKey(const Key('open_erase_dialog_button')));
        await tester.enterText(
          find.byKey(const Key('erase_confirmation_textfield')),
          'ERASE',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('confirm_erase_all_button')));
        for (int i = 0;
            i < 40 && find.byType(OnboardingScreen).evaluate().isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(keyStore.deleteCalls, greaterThan(0));
        expect(keyStore.deleteAllCalls, 1);
        expect(prefs.isBiometricsEnabled, isFalse);
        expect(prefs.isOnboardingCompleted, isFalse);
        expect(find.byType(OnboardingScreen), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(OnboardingScreen)),
        );
        expect(container.read(appLockedProvider), isFalse);
      },
    );

    test('clearDomoraStorageArtifacts deletes vault and domora_updates while preserving siblings', () async {
      final docsDir = await Directory(p.join(tempTestDir.path, 'docs')).create();
      final tmpDir = await Directory(p.join(tempTestDir.path, 'tmp')).create();

      final vaultFile = File(p.join(docsDir.path, 'vault', 'nested', 'receipt.pdf'));
      await vaultFile.create(recursive: true);
      await vaultFile.writeAsString('vault-bytes');
      final siblingDoc = File(p.join(docsDir.path, 'domora.sqlite'));
      await siblingDoc.writeAsString('db-bytes');

      final apkFile = File(
        p.join(tmpDir.path, AppUpdateService.updatesDirName, 'domora-v0.2.0.apk'),
      );
      await apkFile.create(recursive: true);
      await apkFile.writeAsString('apk-bytes');
      final siblingTmp = File(p.join(tmpDir.path, 'other_cache.txt'));
      await siblingTmp.writeAsString('keep-me');

      await clearDomoraStorageArtifacts(appDocsDir: docsDir, tempDir: tmpDir);

      expect(Directory(p.join(docsDir.path, 'vault')).existsSync(), isFalse);
      expect(
        Directory(p.join(tmpDir.path, AppUpdateService.updatesDirName)).existsSync(),
        isFalse,
      );
      expect(siblingDoc.existsSync(), isTrue);
      expect(siblingTmp.existsSync(), isTrue);

      // Re-running when directories are absent completes cleanly without throwing.
      await clearDomoraStorageArtifacts(appDocsDir: docsDir, tempDir: tmpDir);
    });
  });

  group('SettingsProfileScreen Software Update Tests', () {
    const apkUrl =
        'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora-v0.2.0.apk';
    const releaseHtmlUrl = 'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0';

    const releaseWithApk = ReleaseUpdateInfo(
      tagName: 'v0.2.0',
      htmlUrl: releaseHtmlUrl,
      apkAsset: ApkAssetInfo(
        downloadUrl: apkUrl,
        fileName: 'domora-v0.2.0.apk',
        sizeBytes: 2726298,
      ),
    );

    const releaseWithoutApk = ReleaseUpdateInfo(
      tagName: 'v0.2.0',
      htmlUrl: releaseHtmlUrl,
    );

    testWidgets(
      'Android update with APK shows download progress bar in-flight and opens installer on success',
      (WidgetTester tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final downloadCompleter = Completer<ApkInstallOutcome>();
          void Function(ApkDownloadProgress progress)? capturedProgress;

          final fakeUpdateService = _FakeAppUpdateService(
            onCheckForUpdates: () async => const UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              message: 'New release available: v0.2.0',
              release: releaseWithApk,
            ),
            onDownloadAndInstall: (url, {fileName, onProgress}) {
              capturedProgress = onProgress;
              return downloadCompleter.future;
            },
          );
          final fakeLauncher = _FakeExternalUrlLauncher();

          await tester.pumpWidget(
            buildTestableScreen(
              appUpdateService: fakeUpdateService,
              externalUrlLauncher: fakeLauncher,
            ),
          );
          await tester.pumpAndSettle();

          await scrollAndTap(tester, find.byKey(const Key('check_updates_button')));

          expect(find.text('New release available: v0.2.0'), findsOneWidget);
          expect(find.byKey(const Key('release_action_button')), findsOneWidget);
          expect(find.text('Download APK'), findsOneWidget);
          expect(find.byKey(const Key('view_release_button')), findsOneWidget);
          expect(find.text('View Release'), findsOneWidget);
          expect(find.byKey(const Key('copy_release_link_button')), findsOneWidget);
          expect(find.text('Copy Link'), findsOneWidget);

          // Tap Download APK and verify in-flight progress bar & disabled check button
          await tester.ensureVisible(find.byKey(const Key('release_action_button')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('release_action_button')));
          await tester.pump();

          expect(find.byKey(const Key('apk_download_progress_bar')), findsOneWidget);
          final checkBtnDuringDownload =
              tester.widget<OutlinedButton>(find.byKey(const Key('check_updates_button')));
          expect(checkBtnDuringDownload.onPressed, isNull);

          // Emit streaming progress update
          capturedProgress?.call(
            const ApkDownloadProgress(receivedBytes: 1258291, totalBytes: 2726298),
          );
          await tester.pump();

          final progressBar = tester.widget<LinearProgressIndicator>(
            find.byKey(const Key('apk_download_progress_bar')),
          );
          expect(progressBar.value, closeTo(1258291 / 2726298, 0.001));
          expect(find.text('Downloading APK... 46% (1.2 / 2.6 MB)'), findsOneWidget);

          // Complete download & installer launch
          downloadCompleter.complete(
            const ApkInstallOutcome(succeeded: true, filePath: '/tmp/domora-v0.2.0.apk'),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('apk_download_progress_bar')), findsNothing);
          expect(
            find.text('Installer opened. Follow the prompt to finish updating Domora.'),
            findsOneWidget,
          );
          expect(fakeUpdateService.downloadCalls, hasLength(1));
          expect(fakeUpdateService.downloadCalls.single.apkUrl, apkUrl);
          expect(fakeUpdateService.downloadCalls.single.fileName, 'domora-v0.2.0.apk');
          expect(fakeLauncher.openedUrls, isEmpty);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Android APK install failure surfaces error, View Release opens htmlUrl, and Copy Link copies APK link',
      (WidgetTester tester) async {
        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedClipboardText = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          const permissionError =
              'Install permission required: enable "Install unknown apps" for Domora in Android Settings and try again, or use View Release.';

          final fakeUpdateService = _FakeAppUpdateService(
            onCheckForUpdates: () async => const UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              message: 'New release available: v0.2.0',
              release: releaseWithApk,
            ),
            onDownloadAndInstall: (url, {fileName, onProgress}) async => const ApkInstallOutcome(
              succeeded: false,
              isPermissionDenied: true,
              errorMessage: permissionError,
            ),
          );
          final fakeLauncher = _FakeExternalUrlLauncher();

          await tester.pumpWidget(
            buildTestableScreen(
              appUpdateService: fakeUpdateService,
              externalUrlLauncher: fakeLauncher,
            ),
          );
          await tester.pumpAndSettle();

          await scrollAndTap(tester, find.byKey(const Key('check_updates_button')));
          await scrollAndTap(tester, find.byKey(const Key('release_action_button')));

          // Error message is surfaced while fallback actions stay available
          expect(find.text(permissionError), findsOneWidget);
          expect(find.byKey(const Key('view_release_button')), findsOneWidget);
          expect(find.byKey(const Key('copy_release_link_button')), findsOneWidget);

          // Tapping View Release opens htmlUrl (NOT apkUrl)
          await scrollAndTap(tester, find.byKey(const Key('view_release_button')));
          expect(fakeLauncher.openedUrls, [releaseHtmlUrl]);

          // Tapping Copy Link copies APK URL and shows SnackBar feedback
          await scrollAndTap(tester, find.byKey(const Key('copy_release_link_button')));
          expect(copiedClipboardText, apkUrl);
          expect(find.text('Download link copied to clipboard'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Non-Android update with APK opens apkUrl externally and falls back to htmlUrl on launch failure',
      (WidgetTester tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          final fakeUpdateService = _FakeAppUpdateService(
            onCheckForUpdates: () async => const UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              message: 'New release available: v0.2.0',
              release: releaseWithApk,
            ),
          );
          final fakeLauncher = _FakeExternalUrlLauncher(
            onOpenHttpUrl: (url) async {
              if (url == apkUrl) {
                return 'Unable to open download link.';
              }
              return null;
            },
          );

          await tester.pumpWidget(
            buildTestableScreen(
              appUpdateService: fakeUpdateService,
              externalUrlLauncher: fakeLauncher,
            ),
          );
          await tester.pumpAndSettle();

          await scrollAndTap(tester, find.byKey(const Key('check_updates_button')));
          await scrollAndTap(tester, find.byKey(const Key('release_action_button')));

          expect(fakeUpdateService.downloadCalls, isEmpty);
          expect(fakeLauncher.openedUrls, [apkUrl, releaseHtmlUrl]);
          expect(find.text('Unable to open download link.'), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Update without APK shows View Release and Copy Link without Download APK',
      (WidgetTester tester) async {
        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedClipboardText = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
          }
          return null;
        });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final fakeUpdateService = _FakeAppUpdateService(
            onCheckForUpdates: () async => const UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              message: 'New release available: v0.2.0',
              release: releaseWithoutApk,
            ),
          );
          final fakeLauncher = _FakeExternalUrlLauncher();

          await tester.pumpWidget(
            buildTestableScreen(
              appUpdateService: fakeUpdateService,
              externalUrlLauncher: fakeLauncher,
            ),
          );
          await tester.pumpAndSettle();

          await scrollAndTap(tester, find.byKey(const Key('check_updates_button')));

          expect(find.text('Download APK'), findsNothing);
          expect(find.byKey(const Key('view_release_button')), findsNothing);
          expect(find.byKey(const Key('release_action_button')), findsOneWidget);
          expect(find.text('View Release'), findsOneWidget);
          expect(find.byKey(const Key('copy_release_link_button')), findsOneWidget);
          expect(find.text('Copy Link'), findsOneWidget);

          await scrollAndTap(tester, find.byKey(const Key('release_action_button')));
          expect(fakeLauncher.openedUrls, [releaseHtmlUrl]);

          await scrollAndTap(tester, find.byKey(const Key('copy_release_link_button')));
          expect(copiedClipboardText, releaseHtmlUrl);
          expect(find.text('Release link copied to clipboard'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'Clipboard PlatformException and unexpected URL launcher exception surface user-facing errors cleanly',
      (WidgetTester tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'clipboard_error', message: 'Clipboard unavailable');
          }
          return null;
        });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final fakeUpdateService = _FakeAppUpdateService(
            onCheckForUpdates: () async => const UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              message: 'New release available: v0.2.0',
              release: releaseWithApk,
            ),
          );
          final fakeLauncher = _FakeExternalUrlLauncher(
            onOpenHttpUrl: (_) async => throw StateError('Platform channel failure'),
          );

          await tester.pumpWidget(
            buildTestableScreen(
              appUpdateService: fakeUpdateService,
              externalUrlLauncher: fakeLauncher,
            ),
          );
          await tester.pumpAndSettle();

          await scrollAndTap(tester, find.byKey(const Key('check_updates_button')));

          // External URL launcher throwing unexpectedly surfaces error cleanly
          await scrollAndTap(tester, find.byKey(const Key('view_release_button')));
          expect(
            find.text('Unable to open release link. Try Copy Link instead.'),
            findsOneWidget,
          );

          // Clipboard throwing PlatformException surfaces error cleanly
          await scrollAndTap(tester, find.byKey(const Key('copy_release_link_button')));
          expect(find.text('Unable to copy link to clipboard.'), findsOneWidget);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}
