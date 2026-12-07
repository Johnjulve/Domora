import 'package:bip39_mnemonic/bip39_mnemonic.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'secure_key_store.dart';

/// Generates, validates, and securely persists the household's 12-word
/// English BIP-39 recovery key.
class RecoveryKeyService {
  static const String recoveryKeyStorageKey = 'domora_recovery_key_v1';
  static const int _expectedWordCount = 12;

  final SecureKeyStore _keyStore;

  RecoveryKeyService(this._keyStore);

  /// Generates a fresh, cryptographically random 12-word English BIP-39 mnemonic.
  List<String> generateMnemonicWords() {
    final mnemonic = Mnemonic.generate(
      Language.english,
      length: MnemonicLength.words12,
    );
    return List<String>.unmodifiable(mnemonic.words);
  }

  /// Normalizes user-entered passphrase text into lowercase whitespace-separated words.
  List<String> normalizeWords(String passphrase) {
    final trimmed = passphrase.trim().toLowerCase();
    if (trimmed.isEmpty) return const <String>[];
    return trimmed
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
  }

  /// Validates that [passphrase] contains 12 valid English BIP-39 words with a
  /// valid checksum.
  bool isValidMnemonic(String passphrase) {
    final words = normalizeWords(passphrase);
    if (words.length != _expectedWordCount) return false;
    try {
      Mnemonic.fromWords(words: words, language: Language.english);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Reads and validates the persisted 12-word recovery key, or returns `null`
  /// if no valid key is currently stored.
  Future<List<String>?> getRecoveryKey() async {
    final storedSentence = await _keyStore.read(recoveryKeyStorageKey);
    if (storedSentence == null || storedSentence.trim().isEmpty) {
      return null;
    }
    final words = normalizeWords(storedSentence);
    if (words.length != _expectedWordCount) {
      return null;
    }
    try {
      Mnemonic.fromWords(words: words, language: Language.english);
      return List<String>.unmodifiable(words);
    } catch (_) {
      return null;
    }
  }

  /// Returns the existing valid recovery key from secure storage, or generates,
  /// persists, and returns a new 12-word BIP-39 key.
  Future<List<String>> getOrCreateRecoveryKey() async {
    final existing = await getRecoveryKey();
    if (existing != null) {
      return existing;
    }
    final generated = generateMnemonicWords();
    await saveRecoveryKey(generated);
    return generated;
  }

  /// Validates and persists a 12-word BIP-39 recovery key into secure storage.
  /// Throws [ArgumentError] if the wordlist or checksum is invalid.
  Future<void> saveRecoveryKey(List<String> words) async {
    final normalized = words
        .map((word) => word.trim().toLowerCase())
        .where((word) => word.isNotEmpty)
        .toList(growable: false);

    if (normalized.length != _expectedWordCount) {
      throw ArgumentError.value(
        words.length,
        'words',
        'Recovery key must contain exactly $_expectedWordCount BIP-39 words.',
      );
    }

    try {
      Mnemonic.fromWords(words: normalized, language: Language.english);
    } catch (e) {
      throw ArgumentError('Invalid 12-word BIP-39 recovery key: $e');
    }

    await _keyStore.write(recoveryKeyStorageKey, normalized.join(' '));
  }

  /// Removes the persisted recovery key from secure storage.
  Future<void> clearRecoveryKey() {
    return _keyStore.delete(recoveryKeyStorageKey);
  }
}

/// Provider exposing [RecoveryKeyService] backed by [secureKeyStoreProvider].
final recoveryKeyServiceProvider = Provider<RecoveryKeyService>((ref) {
  return RecoveryKeyService(ref.watch(secureKeyStoreProvider));
});
