import 'dart:convert';

import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PinLockService', () {
    late InMemorySecureKeyStore keyStore;
    late DateTime currentTime;
    late PinLockService service;

    setUp(() {
      keyStore = InMemorySecureKeyStore();
      currentTime = DateTime.utc(2026, 11, 26, 12, 0, 0);
      service = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => currentTime,
      );
    });

    test('constructor rejects out-of-range PBKDF2 iteration counts', () {
      expect(
        () => PinLockService(keyStore, pbkdf2Iterations: 999),
        throwsArgumentError,
      );
      expect(
        () => PinLockService(keyStore, pbkdf2Iterations: 0),
        throwsArgumentError,
      );
      expect(
        () => PinLockService(keyStore, pbkdf2Iterations: 2000001),
        throwsArgumentError,
      );
    });

    test('isValidPinFormat accepts 6 digits and rejects shorter, longer, or non-numeric inputs', () {
      expect(PinLockService.isValidPinFormat('000000'), isTrue);
      expect(PinLockService.isValidPinFormat('123456'), isTrue);
      expect(PinLockService.isValidPinFormat('987654'), isTrue);

      expect(PinLockService.isValidPinFormat(''), isFalse);
      expect(PinLockService.isValidPinFormat('12345'), isFalse);
      expect(PinLockService.isValidPinFormat('1234567'), isFalse);
      expect(PinLockService.isValidPinFormat('12345a'), isFalse);
      expect(PinLockService.isValidPinFormat('12 456'), isFalse);
      expect(PinLockService.isValidPinFormat('abcdef'), isFalse);
    });

    test('setPin stores atomic salted PBKDF2 JSON credential, never plaintext PIN, and hasPin returns true', () async {
      expect(await service.hasPin(), isFalse);

      await service.setPin('482913');
      expect(await service.hasPin(), isTrue);

      final rawCredential =
          await keyStore.read(PinLockService.pinCredentialStorageKey);
      expect(rawCredential, isNotNull);
      expect(rawCredential, isNot(contains('482913')));

      // Legacy split keys must not be written by setPin
      expect(await keyStore.read(PinLockService.pinHashStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinSaltStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinIterationsStorageKey), isNull);

      final decoded = jsonDecode(rawCredential!) as Map<String, dynamic>;
      final storedHash = decoded['hash'] as String;
      final storedSalt = decoded['salt'] as String;
      final storedIterations = decoded['iterations'] as int;

      expect(storedIterations, 1000);
      expect(base64Decode(storedHash).length, 32);
      expect(base64Decode(storedSalt).length, 16);

      // Re-setting the same PIN must generate a fresh random salt & distinct hash
      await service.setPin('482913');
      final secondRaw =
          await keyStore.read(PinLockService.pinCredentialStorageKey);
      final secondDecoded = jsonDecode(secondRaw!) as Map<String, dynamic>;
      final secondHash = secondDecoded['hash'] as String;
      final secondSalt = secondDecoded['salt'] as String;

      expect(secondSalt, isNot(equals(storedSalt)));
      expect(secondHash, isNot(equals(storedHash)));
    });

    test('setPin throws ArgumentError for invalid PIN formats', () async {
      await expectLater(() => service.setPin('12345'), throwsArgumentError);
      await expectLater(() => service.setPin('1234567'), throwsArgumentError);
      await expectLater(() => service.setPin('12ab56'), throwsArgumentError);
      expect(await service.hasPin(), isFalse);
    });

    test('verifyPin succeeds on exact PIN, decrements remainingAttempts on wrong PIN, and resets on success', () async {
      await service.setPin('654321');

      final firstFail = await service.verifyPin('111111');
      expect(firstFail.status, PinVerificationStatus.invalidPin);
      expect(firstFail.isSuccess, isFalse);
      expect(firstFail.remainingAttempts, 4);
      expect(firstFail.lockoutRemaining, isNull);

      final secondFail = await service.verifyPin('222222');
      expect(secondFail.status, PinVerificationStatus.invalidPin);
      expect(secondFail.remainingAttempts, 3);

      // Correct PIN succeeds and resets failed attempt counter
      final success = await service.verifyPin('654321');
      expect(success.status, PinVerificationStatus.success);
      expect(success.isSuccess, isTrue);
      expect(success.remainingAttempts, PinLockService.maxFailedAttempts);
      expect(service.lockoutRemaining, isNull);

      // Next failure starts back from maxFailedAttempts - 1
      final failAfterReset = await service.verifyPin('000000');
      expect(failAfterReset.status, PinVerificationStatus.invalidPin);
      expect(failAfterReset.remainingAttempts, 4);
    });

    test('5 consecutive failed attempts triggers 30s lockout, rejects even correct PIN until clock advances > 30s', () async {
      await service.setPin('135790');

      for (var i = 1; i <= 4; i++) {
        final result = await service.verifyPin('000000');
        expect(result.status, PinVerificationStatus.invalidPin);
        expect(result.remainingAttempts, PinLockService.maxFailedAttempts - i);
        expect(service.lockoutRemaining, isNull);
      }

      // 5th consecutive failure activates 30s lockout
      final fifthFail = await service.verifyPin('000000');
      expect(fifthFail.status, PinVerificationStatus.lockedOut);
      expect(fifthFail.remainingAttempts, 0);
      expect(fifthFail.lockoutRemaining, PinLockService.lockoutDuration);
      expect(service.lockoutRemaining, const Duration(seconds: 30));

      // Advance 10s: still locked out, even correct PIN must be rejected
      currentTime = currentTime.add(const Duration(seconds: 10));
      expect(service.lockoutRemaining, const Duration(seconds: 20));

      final duringLockout = await service.verifyPin('135790');
      expect(duringLockout.status, PinVerificationStatus.lockedOut);
      expect(duringLockout.remainingAttempts, 0);
      expect(duringLockout.lockoutRemaining, const Duration(seconds: 20));

      // Advance past 30s total (31s elapsed): lockout cleared, correct PIN succeeds
      currentTime = currentTime.add(const Duration(seconds: 21));
      expect(service.lockoutRemaining, isNull);

      final afterLockout = await service.verifyPin('135790');
      expect(afterLockout.status, PinVerificationStatus.success);
      expect(afterLockout.isSuccess, isTrue);
      expect(afterLockout.remainingAttempts, PinLockService.maxFailedAttempts);
    });

    test('clearPin deletes stored keys, resets lockout, and verifyPin returns notConfigured', () async {
      await service.setPin('246810');
      expect(await service.hasPin(), isTrue);

      // Trigger lockout first
      for (var i = 0; i < PinLockService.maxFailedAttempts; i++) {
        await service.verifyPin('999999');
      }
      expect(service.lockoutRemaining, isNotNull);

      await service.clearPin();

      expect(await service.hasPin(), isFalse);
      expect(await keyStore.read(PinLockService.pinCredentialStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinLockoutStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinHashStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinSaltStorageKey), isNull);
      expect(await keyStore.read(PinLockService.pinIterationsStorageKey), isNull);
      expect(service.lockoutRemaining, isNull);
      expect(await service.getLockoutRemaining(), isNull);

      final result = await service.verifyPin('246810');
      expect(result.status, PinVerificationStatus.notConfigured);
      expect(result.isSuccess, isFalse);
    });

    test('lockout and failed-attempt count persist across fresh PinLockService instances (process restart)', () async {
      await service.setPin('135790');

      // 3 failed attempts on first service instance
      for (var i = 1; i <= 3; i++) {
        final result = await service.verifyPin('000000');
        expect(result.status, PinVerificationStatus.invalidPin);
        expect(result.remainingAttempts, PinLockService.maxFailedAttempts - i);
      }

      // Simulate process restart with a brand-new PinLockService over the same SecureKeyStore
      final restartedAfter3Fails = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => currentTime,
      );

      final fourthFail = await restartedAfter3Fails.verifyPin('000000');
      expect(fourthFail.status, PinVerificationStatus.invalidPin);
      expect(fourthFail.remainingAttempts, 1);

      // 5th failure triggers persisted 30s lockout
      final fifthFail = await restartedAfter3Fails.verifyPin('000000');
      expect(fifthFail.status, PinVerificationStatus.lockedOut);
      expect(fifthFail.remainingAttempts, 0);
      expect(fifthFail.lockoutRemaining, PinLockService.lockoutDuration);

      // Simulate another restart 10s later: lockout must still be enforced even for the correct PIN
      currentTime = currentTime.add(const Duration(seconds: 10));
      final restartedDuringLockout = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => currentTime,
      );

      expect(
        await restartedDuringLockout.getLockoutRemaining(),
        const Duration(seconds: 20),
      );
      expect(restartedDuringLockout.lockoutRemaining, const Duration(seconds: 20));

      final blockedCorrect = await restartedDuringLockout.verifyPin('135790');
      expect(blockedCorrect.status, PinVerificationStatus.lockedOut);
      expect(blockedCorrect.remainingAttempts, 0);
      expect(blockedCorrect.lockoutRemaining, const Duration(seconds: 20));

      // Advance past 30s total: fresh instance clears expired lockout and unlocks
      currentTime = currentTime.add(const Duration(seconds: 21));
      final restartedAfterExpiry = PinLockService(
        keyStore,
        pbkdf2Iterations: 1000,
        clock: () => currentTime,
      );

      expect(await restartedAfterExpiry.getLockoutRemaining(), isNull);
      final unlocked = await restartedAfterExpiry.verifyPin('135790');
      expect(unlocked.status, PinVerificationStatus.success);
      expect(await keyStore.read(PinLockService.pinLockoutStorageKey), isNull);
    });

    test('hasPin returns false and verifyPin returns notConfigured if stored credential metadata is corrupted', () async {
      // Case 1: Malformed atomic JSON credential
      await keyStore.write(PinLockService.pinCredentialStorageKey, '{not-valid-json');
      expect(await service.hasPin(), isFalse);
      expect((await service.verifyPin('123456')).status, PinVerificationStatus.notConfigured);

      // Case 2: Valid JSON but invalid base64 / wrong byte lengths / out-of-range iterations
      await keyStore.write(
        PinLockService.pinCredentialStorageKey,
        jsonEncode({
          'hash': '%%%invalid-base64%%%',
          'salt': base64Encode(List.filled(16, 1)),
          'iterations': 1000,
        }),
      );
      expect(await service.hasPin(), isFalse);
      expect((await service.verifyPin('123456')).status, PinVerificationStatus.notConfigured);

      await keyStore.write(
        PinLockService.pinCredentialStorageKey,
        jsonEncode({
          'hash': base64Encode(List.filled(32, 2)),
          'salt': base64Encode(List.filled(16, 1)),
          'iterations': 10, // below minimum
        }),
      );
      expect(await service.hasPin(), isFalse);
      expect((await service.verifyPin('123456')).status, PinVerificationStatus.notConfigured);

      // Case 3: Corrupted legacy split keys when atomic key is absent
      await keyStore.delete(PinLockService.pinCredentialStorageKey);
      await keyStore.write(PinLockService.pinHashStorageKey, '%%%invalid-base64%%%');
      await keyStore.write(PinLockService.pinSaltStorageKey, base64Encode(List.filled(16, 1)));
      await keyStore.write(PinLockService.pinIterationsStorageKey, '1000');

      expect(await service.hasPin(), isFalse);
      final result = await service.verifyPin('123456');
      expect(result.status, PinVerificationStatus.notConfigured);
    });

    test('round-trips successfully with default 100,000 PBKDF2 iterations', () async {
      final defaultService = PinLockService(keyStore);

      await defaultService.setPin('908172');
      final raw = await keyStore.read(PinLockService.pinCredentialStorageKey);
      expect(raw, isNotNull);
      final decoded = jsonDecode(raw!) as Map<String, dynamic>;
      expect(decoded['iterations'], PinLockService.defaultPbkdf2Iterations);

      final wrong = await defaultService.verifyPin('111111');
      expect(wrong.status, PinVerificationStatus.invalidPin);
      expect(wrong.remainingAttempts, 4);

      final ok = await defaultService.verifyPin('908172');
      expect(ok.status, PinVerificationStatus.success);
      expect(ok.isSuccess, isTrue);
    });
  });
}
