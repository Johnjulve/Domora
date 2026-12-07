import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'secure_key_store.dart';

/// Outcome of attempting to verify a 6-digit Fallback PIN.
enum PinVerificationStatus {
  success,
  invalidPin,
  lockedOut,
  notConfigured,
}

/// Structured result returned by [PinLockService.verifyPin].
class PinVerificationResult {
  final PinVerificationStatus status;
  final int remainingAttempts;
  final Duration? lockoutRemaining;

  const PinVerificationResult({
    required this.status,
    this.remainingAttempts = 0,
    this.lockoutRemaining,
  });

  bool get isSuccess => status == PinVerificationStatus.success;
}

class _PinCredential {
  final List<int> hashBytes;
  final List<int> saltBytes;
  final int iterations;

  const _PinCredential({
    required this.hashBytes,
    required this.saltBytes,
    required this.iterations,
  });
}

/// Cryptographic 6-digit Fallback PIN service using PBKDF2-HMAC-SHA256 with a
/// per-PIN random 128-bit salt, constant-time comparison, and persistent
/// brute-force lockout protection.
class PinLockService {
  static const String pinCredentialStorageKey = 'domora_pin_credential_v1';
  static const String pinLockoutStorageKey = 'domora_pin_lockout_v1';

  // Legacy split-key storage keys retained for backward-compatible reads and cleanup.
  static const String pinHashStorageKey = 'domora_pin_hash_v1';
  static const String pinSaltStorageKey = 'domora_pin_salt_v1';
  static const String pinIterationsStorageKey = 'domora_pin_iterations_v1';

  static const int pinLength = 6;
  static const int defaultPbkdf2Iterations = 100000;
  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  static const int _saltLengthBytes = 16;
  static const int _hashBits = 256;
  static const int _hashLengthBytes = _hashBits ~/ 8;
  static const int _minPbkdf2Iterations = 1000;
  static const int _maxPbkdf2Iterations = 2000000;

  static final RegExp _pinFormatRegex = RegExp(r'^\d{6}$');

  final SecureKeyStore _keyStore;
  final int _pbkdf2Iterations;
  final DateTime Function() _clock;
  final Random _secureRandom = Random.secure();

  int _failedAttempts = 0;
  DateTime? _lockedUntil;

  PinLockService(
    this._keyStore, {
    int pbkdf2Iterations = defaultPbkdf2Iterations,
    DateTime Function()? clock,
  })  : _pbkdf2Iterations = pbkdf2Iterations,
        _clock = clock ?? DateTime.now {
    if (_pbkdf2Iterations < _minPbkdf2Iterations ||
        _pbkdf2Iterations > _maxPbkdf2Iterations) {
      throw ArgumentError.value(
        pbkdf2Iterations,
        'pbkdf2Iterations',
        'Iterations must be between $_minPbkdf2Iterations and $_maxPbkdf2Iterations.',
      );
    }
  }

  /// Returns `true` if [pin] consists of exactly 6 ASCII digits.
  static bool isValidPinFormat(String pin) => _pinFormatRegex.hasMatch(pin);

  /// Remaining lockout cooldown duration from in-memory state, or `null` if
  /// not currently locked out. Call [getLockoutRemaining] to hydrate from
  /// persistent secure storage after process restarts.
  Duration? get lockoutRemaining {
    final lockedUntil = _lockedUntil;
    if (lockedUntil == null) return null;
    final now = _clock().toUtc();
    final lockedUntilUtc = lockedUntil.toUtc();
    if (!now.isBefore(lockedUntilUtc)) return null;
    return lockedUntilUtc.difference(now);
  }

  /// Hydrates persisted lockout metadata from secure storage and returns the
  /// remaining lockout cooldown duration, or `null` if not locked out.
  Future<Duration?> getLockoutRemaining() async {
    await _hydrateLockoutState();
    return lockoutRemaining;
  }

  /// Returns `true` when valid, usable PIN credential metadata is present in
  /// secure storage.
  Future<bool> hasPin() async {
    return (await _readValidCredential()) != null;
  }

  /// Hashes and atomically persists a new 6-digit [pin] using PBKDF2-HMAC-SHA256
  /// and a freshly generated 16-byte cryptographic salt. Never stores plaintext PIN.
  ///
  /// Throws [ArgumentError] if [pin] does not satisfy [isValidPinFormat].
  Future<void> setPin(String pin) async {
    if (!isValidPinFormat(pin)) {
      throw ArgumentError.value(
        '***',
        'pin',
        'PIN must be exactly $pinLength digits.',
      );
    }

    final salt = List<int>.generate(
      _saltLengthBytes,
      (_) => _secureRandom.nextInt(256),
      growable: false,
    );
    final derivedBytes = await _deriveHashBytes(
      pin: pin,
      salt: salt,
      iterations: _pbkdf2Iterations,
    );

    final credentialJson = jsonEncode(<String, Object>{
      'hash': base64Encode(derivedBytes),
      'salt': base64Encode(salt),
      'iterations': _pbkdf2Iterations,
    });

    await _keyStore.write(pinCredentialStorageKey, credentialJson);

    // Clean up any legacy split keys and reset lockout metadata.
    await _keyStore.delete(pinHashStorageKey);
    await _keyStore.delete(pinSaltStorageKey);
    await _keyStore.delete(pinIterationsStorageKey);
    await _clearLockoutState();
  }

  /// Verifies a candidate [pin] against the stored salted PBKDF2 hash.
  ///
  /// Hydrates persisted lockout state, enforces lockout cooldown before checking
  /// any hash, uses constant-time byte comparison, and persists consecutive
  /// failed attempts across restarts.
  Future<PinVerificationResult> verifyPin(String pin) async {
    await _hydrateLockoutState();
    final activeLockout = lockoutRemaining;
    if (activeLockout != null) {
      return PinVerificationResult(
        status: PinVerificationStatus.lockedOut,
        remainingAttempts: 0,
        lockoutRemaining: activeLockout,
      );
    }

    final credential = await _readValidCredential();
    if (credential == null) {
      return const PinVerificationResult(
        status: PinVerificationStatus.notConfigured,
        remainingAttempts: maxFailedAttempts,
      );
    }

    final candidateHashBytes = await _deriveHashBytes(
      pin: pin,
      salt: credential.saltBytes,
      iterations: credential.iterations,
    );

    if (_constantTimeEquals(candidateHashBytes, credential.hashBytes)) {
      await _clearLockoutState();
      return const PinVerificationResult(
        status: PinVerificationStatus.success,
        remainingAttempts: maxFailedAttempts,
      );
    }

    _failedAttempts++;
    if (_failedAttempts >= maxFailedAttempts) {
      _lockedUntil = _clock().toUtc().add(lockoutDuration);
      await _persistLockoutState();
      return const PinVerificationResult(
        status: PinVerificationStatus.lockedOut,
        remainingAttempts: 0,
        lockoutRemaining: lockoutDuration,
      );
    }

    await _persistLockoutState();
    return PinVerificationResult(
      status: PinVerificationStatus.invalidPin,
      remainingAttempts: maxFailedAttempts - _failedAttempts,
    );
  }

  /// Removes stored PIN credentials (current and legacy) and resets persisted
  /// lockout/attempt state.
  Future<void> clearPin() async {
    await _keyStore.delete(pinCredentialStorageKey);
    await _keyStore.delete(pinHashStorageKey);
    await _keyStore.delete(pinSaltStorageKey);
    await _keyStore.delete(pinIterationsStorageKey);
    await _clearLockoutState();
  }

  Future<_PinCredential?> _readValidCredential() async {
    final atomicRaw = await _keyStore.read(pinCredentialStorageKey);
    if (atomicRaw != null && atomicRaw.isNotEmpty) {
      return _parseAtomicCredential(atomicRaw);
    }
    return _readLegacyCredential();
  }

  _PinCredential? _parseAtomicCredential(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }

    if (decoded is! Map<String, dynamic>) return null;
    final hashRaw = decoded['hash'];
    final saltRaw = decoded['salt'];
    final iterationsRaw = decoded['iterations'];

    if (hashRaw is! String ||
        hashRaw.isEmpty ||
        saltRaw is! String ||
        saltRaw.isEmpty ||
        iterationsRaw is! int) {
      return null;
    }

    return _validateCredentialParts(
      hashRaw: hashRaw,
      saltRaw: saltRaw,
      iterations: iterationsRaw,
    );
  }

  Future<_PinCredential?> _readLegacyCredential() async {
    final storedHashRaw = await _keyStore.read(pinHashStorageKey);
    final storedSaltRaw = await _keyStore.read(pinSaltStorageKey);
    final storedIterationsRaw = await _keyStore.read(pinIterationsStorageKey);

    if (storedHashRaw == null ||
        storedHashRaw.isEmpty ||
        storedSaltRaw == null ||
        storedSaltRaw.isEmpty) {
      return null;
    }

    final int iterations;
    if (storedIterationsRaw == null || storedIterationsRaw.isEmpty) {
      iterations = defaultPbkdf2Iterations;
    } else {
      final parsed = int.tryParse(storedIterationsRaw);
      if (parsed == null) return null;
      iterations = parsed;
    }

    return _validateCredentialParts(
      hashRaw: storedHashRaw,
      saltRaw: storedSaltRaw,
      iterations: iterations,
    );
  }

  _PinCredential? _validateCredentialParts({
    required String hashRaw,
    required String saltRaw,
    required int iterations,
  }) {
    if (iterations < _minPbkdf2Iterations ||
        iterations > _maxPbkdf2Iterations) {
      return null;
    }

    final List<int> hashBytes;
    final List<int> saltBytes;
    try {
      hashBytes = base64Decode(hashRaw);
      saltBytes = base64Decode(saltRaw);
    } catch (_) {
      return null;
    }

    if (hashBytes.length != _hashLengthBytes ||
        saltBytes.length != _saltLengthBytes) {
      return null;
    }

    return _PinCredential(
      hashBytes: hashBytes,
      saltBytes: saltBytes,
      iterations: iterations,
    );
  }

  Future<void> _hydrateLockoutState() async {
    final raw = await _keyStore.read(pinLockoutStorageKey);
    if (raw == null || raw.isEmpty) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return;
    }

    if (decoded is! Map<String, dynamic>) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return;
    }

    final failedAttempts = decoded['failedAttempts'];
    final lockedUntilUtcMs = decoded['lockedUntilUtcMs'];

    if (failedAttempts is! int || failedAttempts < 0) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return;
    }

    if (lockedUntilUtcMs == null) {
      _failedAttempts = failedAttempts;
      _lockedUntil = null;
      return;
    }

    if (lockedUntilUtcMs is! int) {
      _failedAttempts = 0;
      _lockedUntil = null;
      return;
    }

    final lockedUntil = DateTime.fromMillisecondsSinceEpoch(
      lockedUntilUtcMs,
      isUtc: true,
    );
    if (!_clock().toUtc().isBefore(lockedUntil)) {
      await _clearLockoutState();
      return;
    }

    _failedAttempts = failedAttempts;
    _lockedUntil = lockedUntil;
  }

  Future<void> _persistLockoutState() async {
    final payload = jsonEncode(<String, Object?>{
      'failedAttempts': _failedAttempts,
      'lockedUntilUtcMs': _lockedUntil?.toUtc().millisecondsSinceEpoch,
    });
    await _keyStore.write(pinLockoutStorageKey, payload);
  }

  Future<void> _clearLockoutState() async {
    _failedAttempts = 0;
    _lockedUntil = null;
    await _keyStore.delete(pinLockoutStorageKey);
  }

  Future<List<int>> _deriveHashBytes({
    required String pin,
    required List<int> salt,
    required int iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: _hashBits,
    );
    final secretKey = await pbkdf2.deriveKeyFromPassword(
      password: pin,
      nonce: salt,
    );
    return secretKey.extractBytes();
  }

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// Provider exposing [PinLockService] backed by [secureKeyStoreProvider].
final pinLockServiceProvider = Provider<PinLockService>((ref) {
  return PinLockService(ref.watch(secureKeyStoreProvider));
});
