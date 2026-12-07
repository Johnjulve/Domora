import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/biometric_service.dart';
import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/onboarding/presentation/widgets/security_step.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/security/presentation/app_lock_screen.dart';
import 'package:domora/features/security/presentation/widgets/pin_setup_dialog.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:domora/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';

class FakeLocalAuth extends LocalAuthentication {
  final bool supported;
  final bool canCheck;
  final bool authResult;
  final bool throwError;

  FakeLocalAuth({
    this.supported = true,
    this.canCheck = true,
    this.authResult = true,
    this.throwError = false,
  });

  @override
  Future<bool> isDeviceSupported() async {
    if (throwError) {
      throw PlatformException(code: 'UNAVAILABLE', message: 'No hardware enclave');
    }
    return supported;
  }

  @override
  Future<bool> get canCheckBiometrics async {
    if (throwError) {
      throw PlatformException(code: 'NOT_ENROLLED', message: 'No biometrics enrolled');
    }
    return canCheck;
  }

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<dynamic> authMessages = const [],
    bool biometricOnly = false,
    bool sensitiveTransaction = true,
    bool persistAcrossBackgrounding = false,
  }) async {
    if (throwError) {
      throw PlatformException(code: 'AUTH_FAILED', message: 'Hardware failure');
    }
    return authResult;
  }
}

class FakeBiometricService extends BiometricService {
  bool authSuccess;
  int authCallCount = 0;
  bool? lastBiometricOnly;

  FakeBiometricService({this.authSuccess = true});

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> canCheckBiometrics() async => true;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    bool biometricOnly = false,
    bool persistAcrossBackgrounding = true,
  }) async {
    authCallCount++;
    lastBiometricOnly = biometricOnly;
    return authSuccess;
  }
}

class _FlakySecureKeyStore extends InMemorySecureKeyStore {
  bool throwOnRead = false;

  @override
  Future<String?> read(String key) async {
    if (throwOnRead) {
      throw PlatformException(
        code: 'KEYSTORE_UNAVAILABLE',
        message: 'Simulated secure storage error',
      );
    }
    return super.read(key);
  }
}

const _sampleRecoveryWords = [
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'abandon',
  'about',
];

Future<void> _unlockViaPin(WidgetTester tester, String pin) async {
  final pinToggle = find.byKey(const Key('unlock_with_pin_button'));
  if (pinToggle.evaluate().isNotEmpty &&
      find.byKey(const Key('lock_pin_input')).evaluate().isEmpty) {
    await tester.ensureVisible(pinToggle);
    await tester.tap(pinToggle);
    await tester.pumpAndSettle();
  }

  final pinField = find.byKey(const Key('lock_pin_input'));
  await tester.ensureVisible(pinField);
  await tester.enterText(pinField, pin);
  await tester.pump();

  final submitButton = find.byKey(const Key('submit_pin_button'));
  await tester.ensureVisible(submitButton);
  await tester.tap(submitButton);
  await tester.pumpAndSettle();
}

void main() {
  group('BiometricService Unit & Platform Defensive Tests', () {
    test('Returns false defensively when platform channel throws', () async {
      final throwingAuth = FakeLocalAuth(throwError: true);
      final service = BiometricService(throwingAuth);

      expect(await service.isDeviceSupported(), isFalse);
      expect(await service.canCheckBiometrics(), isFalse);
      expect(
        await service.authenticate(localizedReason: 'Test platform crash resilience'),
        isFalse,
      );
    });

    test('Delegates successfully to native hardware platform when available', () async {
      final successfulAuth = FakeLocalAuth(supported: true, canCheck: true, authResult: true);
      final service = BiometricService(successfulAuth);

      expect(await service.isDeviceSupported(), isTrue);
      expect(await service.canCheckBiometrics(), isTrue);
      expect(
        await service.authenticate(localizedReason: 'Test successful biometric auth'),
        isTrue,
      );
    });

    test('Default constructor operates safely without crashes', () async {
      final defaultService = BiometricService();
      final supported = await defaultService.isDeviceSupported();
      expect(supported, isA<bool>());
    });
  });

  group('AppLockScreen Component & Interaction Tests', () {
    testWidgets('Renders Sanctuary Archival tokens and omits insecure Quick Unlock bypass', (tester) async {
      var unlocked = false;
      final keyStore = InMemorySecureKeyStore();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify Sanctuary headlines and description
      expect(find.text('Domora is Locked'), findsOneWidget);
      expect(
        find.text('Scan your fingerprint or face to access your private sanctuary vault'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.fingerprint), findsAtLeastNWidgets(1));

      // Primary biometric CTA and emergency recovery key CTA present
      expect(find.byKey(const Key('unlock_biometrics_button')), findsOneWidget);
      expect(find.byKey(const Key('unlock_with_recovery_key_button')), findsOneWidget);

      // Insecure 1-tap Alpha fallback must be completely removed
      expect(find.byKey(const Key('quick_unlock_button')), findsNothing);
      expect(find.text('Quick Unlock (Alpha Fallback)'), findsNothing);
      expect(find.byKey(const Key('unlock_with_pin_button')), findsNothing);
      expect(unlocked, isFalse);
    });

    testWidgets('Tapping Unlock with Biometrics triggers authentication with biometricOnly false and unlocks on success', (tester) async {
      var unlocked = false;
      final fakeBiometrics = FakeBiometricService(authSuccess: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(InMemorySecureKeyStore()),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('unlock_biometrics_button')));
      await tester.pumpAndSettle();

      expect(fakeBiometrics.authCallCount, 1);
      expect(fakeBiometrics.lastBiometricOnly, isFalse);
      expect(unlocked, isTrue);
    });

    testWidgets('Failed biometric authentication shows error message without unlocking', (tester) async {
      var unlocked = false;
      final fakeBiometrics = FakeBiometricService(authSuccess: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(InMemorySecureKeyStore()),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('unlock_biometrics_button')));
      await tester.pumpAndSettle();

      expect(fakeBiometrics.authCallCount, 1);
      expect(unlocked, isFalse);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);
      expect(find.textContaining('Quick Unlock'), findsNothing);
    });

    testWidgets('Auto-prompt on launch triggers authentication automatically', (tester) async {
      var unlocked = false;
      final fakeBiometrics = FakeBiometricService(authSuccess: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(InMemorySecureKeyStore()),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: true,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(fakeBiometrics.authCallCount, 1);
      expect(unlocked, isTrue);
    });

    testWidgets('Configured 6-digit PIN rejects wrong PIN with remaining attempts and unlocks on exact PIN', (tester) async {
      var unlocked = false;
      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('482913');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('unlock_with_pin_button')), findsOneWidget);

      // Wrong PIN stays locked and shows remaining attempts
      await _unlockViaPin(tester, '111111');
      expect(unlocked, isFalse);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);
      expect(find.textContaining('4 attempts remaining'), findsOneWidget);

      // Subtle recovery key link remains available under PIN input
      expect(find.byKey(const Key('unlock_with_recovery_key_button')), findsOneWidget);

      // Exact PIN unlocks
      await _unlockViaPin(tester, '482913');
      expect(unlocked, isTrue);
    });

    testWidgets('5 wrong PIN attempts triggers lockout error message and blocks even the correct PIN', (tester) async {
      var unlocked = false;
      final keyStore = InMemorySecureKeyStore();
      final now = DateTime.utc(2026, 11, 26, 12, 0, 0);
      final pinService = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => now,
      );
      await pinService.setPin('246810');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      for (var i = 0; i < PinLockService.maxFailedAttempts; i++) {
        await _unlockViaPin(tester, '000000');
      }

      expect(unlocked, isFalse);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);
      expect(find.textContaining('Too many failed attempts'), findsOneWidget);
      expect(find.textContaining('30s'), findsOneWidget);

      // Even submitting the correct PIN during lockout must stay locked
      await _unlockViaPin(tester, '246810');
      expect(unlocked, isFalse);
      expect(find.textContaining('Too many failed attempts'), findsOneWidget);
    });

    testWidgets('Recovery Key unlock rejects wrong phrase and unlocks on exact stored 12-word phrase when PIN is not configured', (tester) async {
      var unlocked = false;
      final keyStore = InMemorySecureKeyStore();
      final recoveryService = RecoveryKeyService(keyStore);
      await recoveryService.saveRecoveryKey(_sampleRecoveryWords);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('unlock_with_pin_button')), findsNothing);

      await tester.tap(find.byKey(const Key('unlock_with_recovery_key_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('recovery_unlock_input')), findsOneWidget);
      expect(find.byKey(const Key('submit_recovery_unlock_button')), findsOneWidget);

      // Wrong 12-word phrase must stay locked
      await tester.enterText(
        find.byKey(const Key('recovery_unlock_input')),
        'legal winner thank year wave sausage worth useful legal winner thank yellow',
      );
      await tester.tap(find.byKey(const Key('submit_recovery_unlock_button')));
      await tester.pumpAndSettle();

      expect(unlocked, isFalse);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);

      // Exact stored 12-word phrase (with uppercase & irregular whitespace) unlocks
      await tester.enterText(
        find.byKey(const Key('recovery_unlock_input')),
        '  ${_sampleRecoveryWords.join('   ').toUpperCase()}  ',
      );
      await tester.tap(find.byKey(const Key('submit_recovery_unlock_button')));
      await tester.pumpAndSettle();

      expect(unlocked, isTrue);
    });

    testWidgets('Recovery Key panel shows explicit notice and never blindly unlocks on legacy install without stored recovery key', (tester) async {
      var unlocked = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(InMemorySecureKeyStore()),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('unlock_with_recovery_key_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('recovery_key_missing_notice')), findsOneWidget);
      expect(find.textContaining('No Recovery Key is stored'), findsOneWidget);
      expect(find.byKey(const Key('submit_recovery_unlock_button')), findsNothing);
      expect(unlocked, isFalse);
    });

    testWidgets('Renders cleanly in Dark Mode with Sanctuary Archival dark tokens', (tester) async {
      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('123456');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, AppTheme.darkSurfaceCanvas);
      expect(find.text('Domora is Locked'), findsOneWidget);
      expect(find.byKey(const Key('unlock_biometrics_button')), findsOneWidget);
      expect(find.byKey(const Key('unlock_with_pin_button')), findsOneWidget);
      expect(find.byKey(const Key('quick_unlock_button')), findsNothing);

      // Expand PIN entry in dark mode and ensure zero layout issues
      await tester.tap(find.byKey(const Key('unlock_with_pin_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lock_pin_input')), findsOneWidget);
    });

    testWidgets('PlatformException during PIN or Recovery Key verification stops spinner, shows error, and keeps UI interactive', (tester) async {
      var unlocked = false;
      final flakyStore = _FlakySecureKeyStore();
      final pinService = PinLockService(flakyStore, pbkdf2Iterations: 1000);
      final recoveryService = RecoveryKeyService(flakyStore);
      await pinService.setPin('123456');
      await recoveryService.saveRecoveryKey(_sampleRecoveryWords);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(flakyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
            recoveryKeyServiceProvider.overrideWithValue(recoveryService),
            biometricServiceProvider.overrideWithValue(FakeBiometricService(authSuccess: false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: AppLockScreen(
              autoPrompt: false,
              onUnlocked: () => unlocked = true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Switch to PIN mode while store is healthy, then trigger PlatformException on verifyPin
      await tester.tap(find.byKey(const Key('unlock_with_pin_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lock_pin_input')), findsOneWidget);

      flakyStore.throwOnRead = true;
      await tester.enterText(find.byKey(const Key('lock_pin_input')), '123456');
      await tester.pump();
      await tester.tap(find.byKey(const Key('submit_pin_button')));
      await tester.pumpAndSettle();

      expect(unlocked, isFalse);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);
      expect(find.textContaining('Unable to verify PIN'), findsOneWidget);

      // Close button must remain enabled (not permanently frozen)
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lock_pin_input')), findsNothing);

      // Now verify Recovery Key path also recovers cleanly from PlatformException
      await tester.tap(find.byKey(const Key('unlock_with_recovery_key_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('recovery_unlock_input')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('recovery_unlock_input')),
        _sampleRecoveryWords.join(' '),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('submit_recovery_unlock_button')));
      await tester.pumpAndSettle();

      expect(unlocked, isFalse);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('lock_error_message')), findsOneWidget);
      expect(find.textContaining('Unable to verify Recovery Key'), findsOneWidget);

      // Close button on recovery card must also remain interactive
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('recovery_unlock_input')), findsNothing);
    });
  });

  group('PinSetupDialog Widget Tests', () {
    testWidgets('Validates 6-digit format, confirmation match, and saves new PIN', (tester) async {
      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      bool? dialogResult;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showPinSetupDialog(context, ref);
                  },
                  child: const Text('Open PIN Setup'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open PIN Setup'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pin_setup_dialog')), findsOneWidget);
      expect(find.byKey(const Key('current_pin_field')), findsNothing);

      // Too short PIN shows validation error
      await tester.enterText(find.byKey(const Key('new_pin_field')), '123');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '123');
      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pin_setup_error')), findsOneWidget);

      // Mismatched confirmation shows validation error
      await tester.enterText(find.byKey(const Key('new_pin_field')), '123456');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '654321');
      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pin_setup_error')), findsOneWidget);

      // Valid matching 6-digit PIN saves and pops true
      await tester.enterText(find.byKey(const Key('new_pin_field')), '739182');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '739182');
      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();

      expect(dialogResult, isTrue);
      expect(await pinService.hasPin(), isTrue);
      expect((await pinService.verifyPin('739182')).isSuccess, isTrue);
    });

    testWidgets('Changing existing PIN requires verifying current PIN first', (tester) async {
      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('112233');
      bool? dialogResult;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showPinSetupDialog(
                      context,
                      ref,
                      isChangingExisting: true,
                    );
                  },
                  child: const Text('Change PIN'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Change PIN'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('current_pin_field')), findsOneWidget);

      // Wrong current PIN must fail and preserve old PIN
      await tester.enterText(find.byKey(const Key('current_pin_field')), '999999');
      await tester.enterText(find.byKey(const Key('new_pin_field')), '445566');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '445566');
      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pin_setup_error')), findsOneWidget);
      expect(find.textContaining('Current PIN is incorrect'), findsOneWidget);

      // Correct current PIN updates to new PIN
      await tester.enterText(find.byKey(const Key('current_pin_field')), '112233');
      await tester.tap(find.byKey(const Key('save_pin_button')));
      await tester.pumpAndSettle();

      expect(dialogResult, isTrue);
      expect((await pinService.verifyPin('445566')).isSuccess, isTrue);
      expect((await pinService.verifyPin('112233')).isSuccess, isFalse);
    });
  });

  group('SecurityStep Onboarding Integration Tests', () {
    testWidgets('Tapping biometric shield toggles enrollment state and displays SnackBar feedback', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SecurityStep(onContinue: () {}),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap fingerprint shield to enable
      await tester.tap(find.byIcon(Icons.fingerprint).first);
      await tester.pumpAndSettle();

      expect(find.text('Biometric vault protection enabled'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      // Tap again to toggle off
      await tester.tap(find.byIcon(Icons.check_circle).first);
      await tester.pumpAndSettle();

      expect(find.text('Biometric vault protection disabled'), findsOneWidget);
    });

    testWidgets('Tapping "Skip for now" resets previously toggled biometrics to false', (tester) async {
      var continued = false;
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SecurityStep(onContinue: () => continued = true),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap shield to toggle on
      await tester.tap(find.byIcon(Icons.fingerprint).first);
      await tester.pumpAndSettle();
      expect(container.read(onboardingBiometricsEnabledProvider), isTrue);

      // Dismiss SnackBar and tap "Skip for now"
      ScaffoldMessenger.of(tester.element(find.byType(SecurityStep))).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Skip for now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip for now'));
      await tester.pumpAndSettle();

      expect(container.read(onboardingBiometricsEnabledProvider), isFalse);
      expect(continued, isTrue);
    });
  });

  group('DomoraApp Lock State & Lifecycle Integration Tests', () {
    testWidgets('Boots into AppLockScreen when biometrics enabled, unlocks via real PIN to AppShell', (tester) async {
      final inMemoryDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => inMemoryDb.close());

      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('519283');

      final testPrefs = AppPreferences.forTesting({
        'onboarding_completed': true,
        'biometrics_enabled': true,
        'auto_lock_duration': 'Immediately',
      });

      final fakeBiometrics = FakeBiometricService(authSuccess: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(inMemoryDb),
            workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(inMemoryDb)),
            recordRepositoryProvider.overrideWithValue(RecordRepositoryImpl(inMemoryDb)),
            appPreferencesProvider.overrideWithValue(testPrefs),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
          ],
          child: const DomoraApp(showOnboarding: false),
        ),
      );

      await tester.pumpAndSettle();

      // Locked screen is displayed without any quick unlock bypass
      expect(find.text('Domora is Locked'), findsOneWidget);
      expect(find.byKey(const Key('quick_unlock_button')), findsNothing);
      expect(find.text('Today'), findsNothing);

      // Unlock using real 6-digit PIN
      await _unlockViaPin(tester, '519283');

      // AppShell with navigation tabs now visible
      expect(find.text('Domora is Locked'), findsNothing);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Records'), findsOneWidget);
      expect(find.text('Tasks'), findsOneWidget);
      expect(find.text('Vault'), findsOneWidget);

      // Unmount and flush Drift stream cancellation timer
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Lifecycle auto-lock re-locks app after threshold duration expires', (tester) async {
      final inMemoryDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => inMemoryDb.close());

      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('519283');

      final testPrefs = AppPreferences.forTesting({
        'onboarding_completed': true,
        'biometrics_enabled': true,
        'auto_lock_duration': 'After 1 minute',
      });

      final fakeBiometrics = FakeBiometricService(authSuccess: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(inMemoryDb),
            workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(inMemoryDb)),
            recordRepositoryProvider.overrideWithValue(RecordRepositoryImpl(inMemoryDb)),
            appPreferencesProvider.overrideWithValue(testPrefs),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
          ],
          child: const DomoraApp(showOnboarding: false),
        ),
      );

      await tester.pumpAndSettle();

      // Unlock first via real PIN
      await _unlockViaPin(tester, '519283');
      expect(find.text('Today'), findsOneWidget);

      final appState = tester.state<DomoraAppState>(find.byType(DomoraApp));

      // Test short duration under 60 seconds (no lock)
      appState.pausedAt = DateTime.now().subtract(const Duration(seconds: 10));
      appState.checkAutoLock();
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Domora is Locked'), findsNothing);

      // Test elapsed duration exceeding 60 seconds (locks!)
      appState.pausedAt = DateTime.now().subtract(const Duration(seconds: 70));
      appState.checkAutoLock();
      await tester.pumpAndSettle();
      expect(find.text('Domora is Locked'), findsOneWidget);

      // Unmount and flush Drift stream cancellation timer
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Lock overlay obscures pushed Navigator sub-routes when app locks', (tester) async {
      final inMemoryDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => inMemoryDb.close());

      final keyStore = InMemorySecureKeyStore();
      final pinService = PinLockService(keyStore, pbkdf2Iterations: 1000);
      await pinService.setPin('519283');

      final testPrefs = AppPreferences.forTesting({
        'onboarding_completed': true,
        'biometrics_enabled': true,
        'auto_lock_duration': 'Immediately',
      });

      final fakeBiometrics = FakeBiometricService(authSuccess: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(inMemoryDb),
            workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(inMemoryDb)),
            recordRepositoryProvider.overrideWithValue(RecordRepositoryImpl(inMemoryDb)),
            appPreferencesProvider.overrideWithValue(testPrefs),
            biometricServiceProvider.overrideWithValue(fakeBiometrics),
            secureKeyStoreProvider.overrideWithValue(keyStore),
            pinLockServiceProvider.overrideWithValue(pinService),
          ],
          child: const DomoraApp(showOnboarding: false),
        ),
      );

      await tester.pumpAndSettle();

      // Unlock initial lock screen via real PIN
      await _unlockViaPin(tester, '519283');
      expect(find.text('Today'), findsOneWidget);

      // Push a simulated sub-route onto the navigator
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.push(
        MaterialPageRoute<void>(
          builder: (context) => const Scaffold(
            body: Center(child: Text('Secret Sub-Route Screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Secret Sub-Route Screen'), findsOneWidget);

      // Trigger app lock via lifecycle
      final appState = tester.state<DomoraAppState>(find.byType(DomoraApp));
      appState.pausedAt = DateTime.now().subtract(const Duration(seconds: 1));
      appState.checkAutoLock();
      await tester.pumpAndSettle();

      // Verify AppLockScreen is displayed globally and sub-route is obscured offstage
      expect(find.text('Domora is Locked'), findsOneWidget);
      expect(find.text('Secret Sub-Route Screen'), findsNothing);

      // Unlock again via real PIN
      await _unlockViaPin(tester, '519283');

      // Sub-route is visible again intact
      expect(find.text('Secret Sub-Route Screen'), findsOneWidget);
      expect(find.text('Domora is Locked'), findsNothing);

      // Flush drift stream timers
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
