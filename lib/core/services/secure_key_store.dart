import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstraction over platform-backed secure key/value storage (Android Keystore,
/// iOS Keychain, etc.) so cryptographic secrets can be tested cleanly without
/// platform channel dependencies.
abstract class SecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<void> deleteAll();
}

/// In-memory [SecureKeyStore] implementation used in tests and as the default
/// provider fallback when platform secure storage is not wired.
class InMemorySecureKeyStore implements SecureKeyStore {
  final Map<String, String> _values;

  InMemorySecureKeyStore([Map<String, String>? initialValues])
      : _values = initialValues == null ? <String, String>{} : Map<String, String>.from(initialValues);

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _values.clear();
  }
}

/// Production [SecureKeyStore] backed by [FlutterSecureStorage].
class FlutterSecureKeyStore implements SecureKeyStore {
  final FlutterSecureStorage _storage;

  FlutterSecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(aOptions: AndroidOptions());

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// Provider exposing the active [SecureKeyStore].
/// Overridden in `main.dart` with [FlutterSecureKeyStore].
final secureKeyStoreProvider = Provider<SecureKeyStore>((ref) {
  return InMemorySecureKeyStore();
});
