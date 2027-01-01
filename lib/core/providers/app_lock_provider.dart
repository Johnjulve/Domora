import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_preferences.dart';
import '../services/pin_lock_service.dart';
import '../services/secure_key_store.dart';

/// Secure-storage mirror key recording whether App Lock is enabled, so
/// biometrics-only users without a Fallback PIN still fail closed when
/// `app_preferences.json` is corrupted.
const String appLockEnabledStorageKey = 'domora_app_lock_enabled_v1';

/// Best-effort mirror of the App Lock preference into [SecureKeyStore].
Future<void> syncAppLockFlag(SecureKeyStore keyStore, bool enabled) async {
  try {
    await keyStore.write(appLockEnabledStorageKey, enabled ? 'true' : 'false');
  } catch (e) {
    debugPrint('Failed to sync app lock flag to secure storage: $e');
  }
}

/// Returns `true` when corrupt preferences should fail closed to AppLockScreen:
/// either the mirrored App Lock flag is `'true'`, a Fallback PIN is configured,
/// or secure storage cannot be read safely.
Future<bool> shouldFailClosedOnCorruptPrefs(SecureKeyStore keyStore) async {
  try {
    final flag = await keyStore.read(appLockEnabledStorageKey);
    if (flag == 'true') return true;
    return await PinLockService(keyStore).hasPin();
  } catch (e) {
    debugPrint('Failed to verify app lock state on corrupt prefs: $e');
    return true;
  }
}

/// Notifier tracking whether the sanctuary vault is locked with biometrics.
/// Defaults to true if biometrics are enabled in user preferences, false otherwise.
final appLockedProvider = NotifierProvider<AppLockedNotifier, bool>(
  AppLockedNotifier.new,
);

class AppLockedNotifier extends Notifier<bool> {
  @override
  bool build() {
    try {
      final prefs = ref.watch(appPreferencesProvider);
      return prefs.isBiometricsEnabled;
    } catch (_) {
      return false;
    }
  }

  void lock() => state = true;
  void unlock() => state = false;
  void setLocked(bool locked) => state = locked;
}
