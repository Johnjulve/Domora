import 'dart:convert';

import 'package:domora/core/services/backup_crypto_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InMemorySecureKeyStore', () {
    test('supports read, write, delete, deleteAll, and defensive cloning', () async {
      final initial = <String, String>{'k1': 'v1'};
      final store = InMemorySecureKeyStore(initial);

      // Mutating caller map must not affect internal store state
      initial['k1'] = 'mutated';
      initial['k2'] = 'injected';

      expect(await store.read('k1'), 'v1');
      expect(await store.read('k2'), isNull);

      await store.write('k2', 'v2');
      expect(await store.read('k2'), 'v2');

      await store.delete('k1');
      expect(await store.read('k1'), isNull);
      expect(await store.read('k2'), 'v2');

      await store.deleteAll();
      expect(await store.read('k2'), isNull);
    });
  });

  group('RecoveryKeyService', () {
    late InMemorySecureKeyStore keyStore;
    late RecoveryKeyService service;

    setUp(() {
      keyStore = InMemorySecureKeyStore();
      service = RecoveryKeyService(keyStore);
    });

    test('generateMnemonicWords creates valid 12-word English BIP-39 keys that differ', () {
      final first = service.generateMnemonicWords();
      final second = service.generateMnemonicWords();

      expect(first.length, 12);
      expect(second.length, 12);
      expect(service.isValidMnemonic(first.join(' ')), isTrue);
      expect(service.isValidMnemonic(second.join(' ')), isTrue);
      expect(first.join(' '), isNot(equals(second.join(' '))));
    });

    test('normalizeWords trims, lowercases, and splits arbitrary whitespace', () {
      expect(
        service.normalizeWords('  Alpha   BETA\n\tGamma  '),
        equals(['alpha', 'beta', 'gamma']),
      );
      expect(service.normalizeWords('   \n\t  '), isEmpty);
    });

    test('isValidMnemonic rejects invalid length, non-wordlist words, and invalid checksums', () {
      final valid = service.generateMnemonicWords();

      expect(service.isValidMnemonic(valid.join(' ')), isTrue);
      expect(service.isValidMnemonic('  ${valid.join('   ').toUpperCase()}  '), isTrue);

      // Wrong word count
      expect(service.isValidMnemonic(valid.take(11).join(' ')), isFalse);
      expect(service.isValidMnemonic(''), isFalse);

      // Non-BIP-39 words
      final nonWordlist = List<String>.from(valid)..[0] = 'notabipword';
      expect(service.isValidMnemonic(nonWordlist.join(' ')), isFalse);

      // Invalid checksum (12x "abandon" has invalid checksum; valid test vector ends in "about")
      expect(
        service.isValidMnemonic(
          'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon',
        ),
        isFalse,
      );
      expect(
        service.isValidMnemonic(
          'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
        ),
        isTrue,
      );
    });

    test('getOrCreateRecoveryKey persists key and returns identical key on subsequent reads', () async {
      expect(await service.getRecoveryKey(), isNull);

      final created = await service.getOrCreateRecoveryKey();
      expect(created.length, 12);
      expect(service.isValidMnemonic(created.join(' ')), isTrue);

      final persisted = await keyStore.read(RecoveryKeyService.recoveryKeyStorageKey);
      expect(persisted, equals(created.join(' ')));

      final loaded = await service.getRecoveryKey();
      expect(loaded, equals(created));

      final secondCall = await service.getOrCreateRecoveryKey();
      expect(secondCall, equals(created));
    });

    test('getRecoveryKey returns null if stored value is corrupted', () async {
      await keyStore.write(RecoveryKeyService.recoveryKeyStorageKey, 'corrupted not valid words');
      expect(await service.getRecoveryKey(), isNull);
    });

    test('saveRecoveryKey validates BIP-39 and throws ArgumentError on invalid input', () async {
      const validWords = [
        'ABANDON',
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
        'ABOUT',
      ];

      await service.saveRecoveryKey(validWords);
      final stored = await service.getRecoveryKey();
      expect(
        stored,
        equals([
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
        ]),
      );

      await expectLater(
        () => service.saveRecoveryKey(['only', 'two']),
        throwsArgumentError,
      );
      await expectLater(
        () => service.saveRecoveryKey(List<String>.filled(12, 'abandon')),
        throwsArgumentError,
      );

      await service.clearRecoveryKey();
      expect(await service.getRecoveryKey(), isNull);
    });
  });

  group('BackupCryptoService', () {
    const samplePassphrase =
        'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    const samplePlaintext =
        '{"schemaVersion":10,"workspace":{"name":"Miller Home"},"notes":"Café & Sanctuary 🏡"}';

    test('constructor rejects out-of-range PBKDF2 iteration counts', () {
      expect(() => BackupCryptoService(pbkdf2Iterations: 999), throwsArgumentError);
      expect(() => BackupCryptoService(pbkdf2Iterations: 0), throwsArgumentError);
      expect(() => BackupCryptoService(pbkdf2Iterations: 2000001), throwsArgumentError);
    });

    test('encryptJson and decryptJson round-trip with normalized whitespace and casing', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);

      final envelopeJson = await crypto.encryptJson(
        plaintextJson: samplePlaintext,
        recoveryPassphrase: samplePassphrase,
      );

      expect(BackupCryptoService.isEncryptedEnvelope(envelopeJson), isTrue);
      expect(BackupCryptoService.isEncryptedEnvelope(samplePlaintext), isFalse);
      expect(BackupCryptoService.isEncryptedEnvelope('not json'), isFalse);
      expect(BackupCryptoService.isEncryptedEnvelope('[]'), isFalse);

      final parsed = jsonDecode(envelopeJson) as Map<String, dynamic>;
      expect(parsed['format'], BackupCryptoService.formatId);
      expect(parsed['version'], BackupCryptoService.currentEnvelopeVersion);
      expect(parsed['kdf'], 'PBKDF2-HMAC-SHA256');
      expect(parsed['iterations'], 1000);
      expect(parsed['cipher'], 'AES-256-GCM');
      expect(base64Decode(parsed['salt'] as String).length, BackupCryptoService.saltLengthBytes);
      expect(base64Decode(parsed['nonce'] as String).length, BackupCryptoService.nonceLengthBytes);
      expect(base64Decode(parsed['mac'] as String).length, 16);
      expect(DateTime.tryParse(parsed['createdAt'] as String), isNotNull);
      expect(envelopeJson, isNot(contains('Miller Home')));

      // Exact passphrase decrypts
      final decryptedExact = await crypto.decryptJson(
        envelopeJson: envelopeJson,
        recoveryPassphrase: samplePassphrase,
      );
      expect(decryptedExact, equals(samplePlaintext));

      // Whitespace/case normalized passphrase also decrypts
      final messyPassphrase = '  ${samplePassphrase.split(' ').join('   \n\t ').toUpperCase()}  ';
      final decryptedNormalized = await crypto.decryptJson(
        envelopeJson: envelopeJson,
        recoveryPassphrase: messyPassphrase,
      );
      expect(decryptedNormalized, equals(samplePlaintext));
    });

    test('encrypting identical plaintext twice produces distinct salts, nonces, and ciphertexts', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);

      final first = jsonDecode(
        await crypto.encryptJson(
          plaintextJson: samplePlaintext,
          recoveryPassphrase: samplePassphrase,
        ),
      ) as Map<String, dynamic>;

      final second = jsonDecode(
        await crypto.encryptJson(
          plaintextJson: samplePlaintext,
          recoveryPassphrase: samplePassphrase,
        ),
      ) as Map<String, dynamic>;

      expect(first['salt'], isNot(equals(second['salt'])));
      expect(first['nonce'], isNot(equals(second['nonce'])));
      expect(first['ciphertext'], isNot(equals(second['ciphertext'])));
    });

    test('round-trips successfully with default 100,000 PBKDF2 iterations', () async {
      final crypto = BackupCryptoService();
      final envelopeJson = await crypto.encryptJson(
        plaintextJson: samplePlaintext,
        recoveryPassphrase: samplePassphrase,
      );

      final parsed = jsonDecode(envelopeJson) as Map<String, dynamic>;
      expect(parsed['iterations'], BackupCryptoService.defaultPbkdf2Iterations);

      final decrypted = await crypto.decryptJson(
        envelopeJson: envelopeJson,
        recoveryPassphrase: samplePassphrase,
      );
      expect(decrypted, equals(samplePlaintext));
    });

    test('fails with invalidPassphrase when passphrase is empty or whitespace-only', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);

      await expectLater(
        () => crypto.encryptJson(
          plaintextJson: samplePlaintext,
          recoveryPassphrase: '   \t\n ',
        ),
        throwsA(
          isA<BackupCryptoException>().having(
            (e) => e.code,
            'code',
            BackupCryptoErrorCode.invalidPassphrase,
          ),
        ),
      );

      final envelopeJson = await crypto.encryptJson(
        plaintextJson: samplePlaintext,
        recoveryPassphrase: samplePassphrase,
      );

      await expectLater(
        () => crypto.decryptJson(
          envelopeJson: envelopeJson,
          recoveryPassphrase: '   ',
        ),
        throwsA(
          isA<BackupCryptoException>().having(
            (e) => e.code,
            'code',
            BackupCryptoErrorCode.invalidPassphrase,
          ),
        ),
      );
    });

    test('fails with decryptionFailed on wrong passphrase', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);
      final envelopeJson = await crypto.encryptJson(
        plaintextJson: samplePlaintext,
        recoveryPassphrase: samplePassphrase,
      );

      const wrongPassphrase =
          'legal winner thank year wave sausage worth useful legal winner thank yellow';

      await expectLater(
        () => crypto.decryptJson(
          envelopeJson: envelopeJson,
          recoveryPassphrase: wrongPassphrase,
        ),
        throwsA(
          isA<BackupCryptoException>().having(
            (e) => e.code,
            'code',
            BackupCryptoErrorCode.decryptionFailed,
          ),
        ),
      );
    });

    test('fails with decryptionFailed on tampered ciphertext, MAC, or nonce', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);
      final envelopeJson = await crypto.encryptJson(
        plaintextJson: samplePlaintext,
        recoveryPassphrase: samplePassphrase,
      );

      String flipFirstByte(String base64Field) {
        final bytes = base64Decode(base64Field).toList();
        bytes[0] = bytes[0] ^ 0xFF;
        return base64Encode(bytes);
      }

      for (final field in ['ciphertext', 'mac', 'nonce']) {
        final tampered = jsonDecode(envelopeJson) as Map<String, dynamic>;
        tampered[field] = flipFirstByte(tampered[field] as String);

        await expectLater(
          () => crypto.decryptJson(
            envelopeJson: jsonEncode(tampered),
            recoveryPassphrase: samplePassphrase,
          ),
          throwsA(
            isA<BackupCryptoException>().having(
              (e) => e.code,
              'code',
              BackupCryptoErrorCode.decryptionFailed,
            ),
          ),
          reason: 'Tampering with "$field" must fail authentication',
        );
      }
    });

    test('fails with unsupportedVersion when envelope version is newer than supported', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);
      final envelope = jsonDecode(
        await crypto.encryptJson(
          plaintextJson: samplePlaintext,
          recoveryPassphrase: samplePassphrase,
        ),
      ) as Map<String, dynamic>;
      envelope['version'] = BackupCryptoService.currentEnvelopeVersion + 1;

      await expectLater(
        () => crypto.decryptJson(
          envelopeJson: jsonEncode(envelope),
          recoveryPassphrase: samplePassphrase,
        ),
        throwsA(
          isA<BackupCryptoException>().having(
            (e) => e.code,
            'code',
            BackupCryptoErrorCode.unsupportedVersion,
          ),
        ),
      );
    });

    test('fails with invalidFormat on malformed envelopes and invalid metadata', () async {
      final crypto = BackupCryptoService(pbkdf2Iterations: 1000);
      final validEnvelope = jsonDecode(
        await crypto.encryptJson(
          plaintextJson: samplePlaintext,
          recoveryPassphrase: samplePassphrase,
        ),
      ) as Map<String, dynamic>;

      final invalidPayloads = <String>[
        'not valid json',
        '["array-not-map"]',
        jsonEncode({...validEnvelope, 'format': 'wrong-format'}),
        jsonEncode({...validEnvelope, 'version': 0}),
        jsonEncode({...validEnvelope, 'version': '1'}),
        jsonEncode({...validEnvelope, 'kdf': 'SCRYPT'}),
        jsonEncode({...validEnvelope, 'cipher': 'AES-128-CBC'}),
        jsonEncode({...validEnvelope, 'iterations': 10}),
        jsonEncode({...validEnvelope, 'iterations': 5000000}),
        jsonEncode({...validEnvelope, 'salt': '%%%not-base64%%%'}),
        jsonEncode({...validEnvelope, 'nonce': base64Encode([1, 2, 3])}),
        jsonEncode(Map<String, dynamic>.from(validEnvelope)..remove('mac')),
      ];

      for (final payload in invalidPayloads) {
        await expectLater(
          () => crypto.decryptJson(
            envelopeJson: payload,
            recoveryPassphrase: samplePassphrase,
          ),
          throwsA(
            isA<BackupCryptoException>().having(
              (e) => e.code,
              'code',
              BackupCryptoErrorCode.invalidFormat,
            ),
          ),
        );
      }
    });
  });
}
