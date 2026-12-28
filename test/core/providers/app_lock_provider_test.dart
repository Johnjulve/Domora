import 'dart:io';

import 'package:domora/core/providers/app_lock_provider.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/biometric_service.dart';
import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/features/onboarding/presentation/onboarding_screen.dart';
import 'package:domora/features/security/presentation/app_lock_screen.dart';
import 'package:domora/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _ThrowingSecureKeyStore implements SecureKeyStore {
  _ThrowingSecureKeyStore({
    this.throwOnRead = false,
    this.throwOnWrite = false,
  });

  final bool throwOnRead;
  final bool throwOnWrite;

  @override
  Future<String?> read(String key) async {
    if (throwOnRead) {
      throw PlatformException(code: 'KEYSTORE_READ_ERR', message: 'boom');
    }
    return null;
  }

  @override
  Future<void> write(String key, String value) async {
    if (throwOnWrite) {
      throw PlatformException(code: 'KEYSTORE_WRITE_ERR', message: 'boom');
    }
  }

  @override
  Future<void> delete(String key) async {}

  @override
  Future<void> deleteAll() async {}
}

class _FakeBiometricService extends BiometricService {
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
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('syncAppLockFlag', () {
    test('writes true and false to appLockEnabledStorageKey', () async {
      final keyStore = InMemorySecureKeyStore();

      await syncAppLockFlag(keyStore, true);
      expect(await keyStore.read(appLockEnabledStorageKey), 'true');

      await syncAppLockFlag(keyStore, false);
      expect(await keyStore.read(appLockEnabledStorageKey), 'false');
    });

    test('swallows keystore write errors safely', () async {
      final throwingStore = _ThrowingSecureKeyStore(throwOnWrite: true);

      await expectLater(syncAppLockFlag(throwingStore, true), completes);
    });
  });

  group('shouldFailClosedOnCorruptPrefs', () {
    test('returns true when Fallback PIN is set', () async {
      final keyStore = InMemorySecureKeyStore();
      await PinLockService(keyStore, pbkdf2Iterations: 1000).setPin('123456');

      expect(await shouldFailClosedOnCorruptPrefs(keyStore), isTrue);
    });

    test('returns true when biometrics-only flag is true without a PIN', () async {
      final keyStore = InMemorySecureKeyStore({
        appLockEnabledStorageKey: 'true',
      });

      expect(await shouldFailClosedOnCorruptPrefs(keyStore), isTrue);
    });

    test('returns false when flag is false and no PIN is configured', () async {
      final keyStore = InMemorySecureKeyStore({
        appLockEnabledStorageKey: 'false',
      });

      expect(await shouldFailClosedOnCorruptPrefs(keyStore), isFalse);
    });

    test('returns false when keystore is empty', () async {
      final keyStore = InMemorySecureKeyStore();

      expect(await shouldFailClosedOnCorruptPrefs(keyStore), isFalse);
    });

    test('returns true when keystore read throws', () async {
      final throwingStore = _ThrowingSecureKeyStore(throwOnRead: true);

      expect(await shouldFailClosedOnCorruptPrefs(throwingStore), isTrue);
    });
  });

  group('DomoraApp corrupt prefs fail-closed widget test', () {
    testWidgets(
      'renders AppLockScreen on corrupt prefs with enforceLockForSession even when onboarding is incomplete',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('domora_lock_test_');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });

        final corruptFile = File(p.join(tempDir.path, 'app_preferences.json'));
        corruptFile.writeAsStringSync('{not valid json');

        final prefs = await tester.runAsync(
          () => AppPreferences.loadFromFile(corruptFile),
        );
        expect(prefs, isNotNull);
        expect(prefs!.isCorrupted, isTrue);
        expect(prefs.isOnboardingCompleted, isFalse);

        final keyStore = InMemorySecureKeyStore({
          appLockEnabledStorageKey: 'true',
        });
        expect(await shouldFailClosedOnCorruptPrefs(keyStore), isTrue);
        prefs.enforceLockForSession();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appPreferencesProvider.overrideWithValue(prefs),
              secureKeyStoreProvider.overrideWithValue(keyStore),
              pinLockServiceProvider.overrideWithValue(
                PinLockService(keyStore, pbkdf2Iterations: 1000),
              ),
              biometricServiceProvider.overrideWithValue(_FakeBiometricService()),
            ],
            child: const DomoraApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppLockScreen), findsOneWidget);
        expect(find.text('Domora is Locked'), findsOneWidget);
        expect(find.byType(OnboardingScreen), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
