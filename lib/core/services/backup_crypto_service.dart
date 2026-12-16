import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Categorized error codes for encrypted backup envelope operations.
enum BackupCryptoErrorCode {
  invalidFormat,
  unsupportedVersion,
  invalidPassphrase,
  decryptionFailed,
}

/// Exception thrown when encrypted backup envelope creation or decryption fails.
class BackupCryptoException implements Exception {
  final BackupCryptoErrorCode code;
  final String message;

  const BackupCryptoException(this.code, this.message);

  @override
  String toString() => 'BackupCryptoException(${code.name}): $message';
}

/// Authenticated AES-256-GCM backup encryption service using PBKDF2-HMAC-SHA256
/// key derivation from the household's 12-word recovery passphrase.
class BackupCryptoService {
  static const String formatId = 'domora-encrypted-backup';
  static const int currentEnvelopeVersion = 1;
  static const int defaultPbkdf2Iterations = 100000;
  static const int saltLengthBytes = 16;
  static const int nonceLengthBytes = 12;

  static const String _kdfId = 'PBKDF2-HMAC-SHA256';
  static const String _cipherId = 'AES-256-GCM';
  static const int _minPbkdf2Iterations = 1000;
  static const int _maxPbkdf2Iterations = 2000000;

  final int _pbkdf2Iterations;
  final Random _secureRandom;

  BackupCryptoService({
    int pbkdf2Iterations = defaultPbkdf2Iterations,
    Random? secureRandom,
  })  : _pbkdf2Iterations = pbkdf2Iterations,
        _secureRandom = secureRandom ?? Random.secure() {
    if (_pbkdf2Iterations < _minPbkdf2Iterations ||
        _pbkdf2Iterations > _maxPbkdf2Iterations) {
      throw ArgumentError.value(
        pbkdf2Iterations,
        'pbkdf2Iterations',
        'Iterations must be between $_minPbkdf2Iterations and $_maxPbkdf2Iterations.',
      );
    }
  }

  /// Returns `true` if [content] is a JSON object identifying a Domora
  /// encrypted backup envelope.
  static bool isEncryptedEnvelope(String content) {
    try {
      final decoded = jsonDecode(content);
      return decoded is Map && decoded['format'] == formatId;
    } catch (_) {
      return false;
    }
  }

  /// Encrypts [plaintextJson] using AES-256-GCM with a 256-bit key derived via
  /// PBKDF2-HMAC-SHA256 from [recoveryPassphrase].
  Future<String> encryptJson({
    required String plaintextJson,
    required String recoveryPassphrase,
  }) async {
    final normalizedPassphrase = _normalizePassphrase(recoveryPassphrase);

    final salt = _generateRandomBytes(saltLengthBytes);
    final nonce = _generateRandomBytes(nonceLengthBytes);

    final secretKey = await _deriveKey(
      normalizedPassphrase: normalizedPassphrase,
      salt: salt,
      iterations: _pbkdf2Iterations,
    );

    final cipher = AesGcm.with256bits();
    final secretBox = await cipher.encrypt(
      utf8.encode(plaintextJson),
      secretKey: secretKey,
      nonce: nonce,
    );

    final envelope = <String, dynamic>{
      'format': formatId,
      'version': currentEnvelopeVersion,
      'kdf': _kdfId,
      'iterations': _pbkdf2Iterations,
      'cipher': _cipherId,
      'salt': base64Encode(salt),
      'nonce': base64Encode(secretBox.nonce),
      'ciphertext': base64Encode(secretBox.cipherText),
      'mac': base64Encode(secretBox.mac.bytes),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };

    return jsonEncode(envelope);
  }

  /// Validates and decrypts an encrypted backup [envelopeJson] using
  /// [recoveryPassphrase], returning the original UTF-8 plaintext JSON string.
  Future<String> decryptJson({
    required String envelopeJson,
    required String recoveryPassphrase,
  }) async {
    final Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(envelopeJson);
      if (decoded is! Map<String, dynamic>) {
        throw const BackupCryptoException(
          BackupCryptoErrorCode.invalidFormat,
          'Encrypted backup payload must be a JSON object.',
        );
      }
      envelope = decoded;
    } on BackupCryptoException {
      rethrow;
    } catch (_) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Encrypted backup payload is not valid JSON.',
      );
    }

    if (envelope['format'] != formatId) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Unrecognized backup envelope format.',
      );
    }

    final version = envelope['version'];
    if (version is! int || version < 1) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Invalid backup envelope version.',
      );
    }
    if (version > currentEnvelopeVersion) {
      throw BackupCryptoException(
        BackupCryptoErrorCode.unsupportedVersion,
        'Backup envelope version $version is newer than supported version $currentEnvelopeVersion.',
      );
    }

    if (envelope['kdf'] != _kdfId || envelope['cipher'] != _cipherId) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Unsupported encryption parameters in backup envelope.',
      );
    }

    final iterations = envelope['iterations'];
    if (iterations is! int ||
        iterations < _minPbkdf2Iterations ||
        iterations > _maxPbkdf2Iterations) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Invalid KDF iteration count in backup envelope.',
      );
    }

    final saltBytes = _decodeBase64Field(envelope, 'salt');
    final nonceBytes = _decodeBase64Field(envelope, 'nonce');
    final cipherBytes = _decodeBase64Field(envelope, 'ciphertext');
    final macBytes = _decodeBase64Field(envelope, 'mac');

    if (saltBytes.isEmpty || nonceBytes.length != nonceLengthBytes || macBytes.isEmpty) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Invalid cryptographic metadata length in backup envelope.',
      );
    }

    final normalizedPassphrase = _normalizePassphrase(recoveryPassphrase);

    final secretKey = await _deriveKey(
      normalizedPassphrase: normalizedPassphrase,
      salt: saltBytes,
      iterations: iterations,
    );

    final cipher = AesGcm.with256bits();
    try {
      final clearBytes = await cipher.decrypt(
        SecretBox(
          cipherBytes,
          nonce: nonceBytes,
          mac: Mac(macBytes),
        ),
        secretKey: secretKey,
      );
      return utf8.decode(clearBytes);
    } on SecretBoxAuthenticationError {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.decryptionFailed,
        'Could not decrypt backup. Verify your 12-word recovery key and ensure the archive is intact.',
      );
    } catch (_) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.decryptionFailed,
        'Could not decrypt backup. Verify your 12-word recovery key and ensure the archive is intact.',
      );
    }
  }

  String _normalizePassphrase(String passphrase) {
    final normalized = passphrase.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty) {
      throw const BackupCryptoException(
        BackupCryptoErrorCode.invalidPassphrase,
        'Recovery key passphrase cannot be empty.',
      );
    }
    return normalized;
  }

  List<int> _generateRandomBytes(int length) {
    return List<int>.generate(length, (_) => _secureRandom.nextInt(256), growable: false);
  }

  Future<SecretKey> _deriveKey({
    required String normalizedPassphrase,
    required List<int> salt,
    required int iterations,
  }) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(
      password: normalizedPassphrase,
      nonce: salt,
    );
  }

  List<int> _decodeBase64Field(Map<String, dynamic> envelope, String fieldName) {
    final value = envelope[fieldName];
    if (value is! String) {
      throw BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Missing or invalid "$fieldName" field in backup envelope.',
      );
    }
    try {
      return base64Decode(value);
    } catch (_) {
      throw BackupCryptoException(
        BackupCryptoErrorCode.invalidFormat,
        'Invalid base64 encoding for "$fieldName" field in backup envelope.',
      );
    }
  }
}

/// Provider exposing [BackupCryptoService].
final backupCryptoServiceProvider = Provider<BackupCryptoService>((ref) {
  return BackupCryptoService();
});
