import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Local JSON-backed persistence service for non-relational client state (e.g. onboarding completion).
class AppPreferences {
  final File _file;
  final Map<String, dynamic> _data;

  AppPreferences._(this._file, this._data);

  AppPreferences.forTesting([Map<String, dynamic>? initialData])
      : _file = File(''),
        _data = initialData ?? {};

  static Future<AppPreferences> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/app_preferences.json');
      if (await file.exists()) {
        final text = await file.readAsString();
        final map = jsonDecode(text) as Map<String, dynamic>;
        return AppPreferences._(file, map);
      }
      return AppPreferences._(file, {});
    } catch (_) {
      // In-memory fallback for test harnesses and platforms without path_provider bindings
      return AppPreferences._(File(''), {});
    }
  }

  bool get isOnboardingCompleted => _data['onboarding_completed'] == true;

  Future<void> setOnboardingCompleted(bool value) async {
    _data['onboarding_completed'] = value;
    await _save();
  }

  bool get hasAcceptedTerms => _data['has_accepted_terms'] == true;

  Future<void> setAcceptedTerms(bool value) async {
    _data['has_accepted_terms'] = value;
    await _save();
  }

  String get storageMode => _data['storage_mode'] as String? ?? 'offline';

  Future<void> setStorageMode(String mode) async {
    _data['storage_mode'] = mode;
    await _save();
  }

  bool get isBiometricsEnabled => _data['biometrics_enabled'] == true;

  Future<void> setBiometricsEnabled(bool enabled) async {
    _data['biometrics_enabled'] = enabled;
    await _save();
  }

  String get householdName {
    final name = (_data['household_name'] as String?)?.trim() ?? '';
    return name.isEmpty ? 'My Household' : name;
  }

  Future<void> setHouseholdName(String value) async {
    _data['household_name'] = value;
    await _save();
  }

  String get householdAddress => (_data['household_address'] as String?)?.trim() ?? '';

  Future<void> setHouseholdAddress(String value) async {
    _data['household_address'] = value;
    await _save();
  }

  String get autoLockDuration => _data['auto_lock_duration'] as String? ?? 'Immediately';

  Future<void> setAutoLockDuration(String value) async {
    _data['auto_lock_duration'] = value;
    await _save();
  }

  String get reminderTime => _data['reminder_time'] as String? ?? '8:30 AM';

  Future<void> setReminderTime(String value) async {
    _data['reminder_time'] = value;
    await _save();
  }

  String get themeMode => _data['theme_mode'] as String? ?? 'system';

  Future<void> setThemeMode(String value) async {
    _data['theme_mode'] = value;
    await _save();
  }

  bool get isGoogleDriveBackupEnabled => _data['google_drive_backup_enabled'] == true;

  Future<void> setGoogleDriveBackupEnabled(bool enabled) async {
    _data['google_drive_backup_enabled'] = enabled;
    await _save();
  }

  String? get googleAccountEmail => _data['google_account_email'] as String?;

  Future<void> setGoogleAccountEmail(String? email) async {
    _data['google_account_email'] = email;
    await _save();
  }

  bool get isBackupWifiOnly => _data['backup_wifi_only'] as bool? ?? true;

  Future<void> setBackupWifiOnly(bool wifiOnly) async {
    _data['backup_wifi_only'] = wifiOnly;
    await _save();
  }

  String? get lastBackupTimestamp => _data['last_backup_timestamp'] as String?;

  Future<void> setLastBackupTimestamp(String? timestamp) async {
    _data['last_backup_timestamp'] = timestamp;
    await _save();
  }

  Future<void> resetAll() async {
    _data.clear();
    await _save();
  }

  Future<void> _save() async {
    try {
      if (_file.path.isNotEmpty) {
        await _file.writeAsString(jsonEncode(_data));
      }
    } catch (_) {}
  }
}

/// Provider exposing loaded [AppPreferences]. Defaults to in-memory instance for testing safety.
final appPreferencesProvider = Provider<AppPreferences>((ref) {
  return AppPreferences._(File(''), {});
});

/// Reactive notifier managing [ThemeMode] persisted to [AppPreferences].
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    try {
      final prefs = ref.watch(appPreferencesProvider);
      return _parseThemeMode(prefs.themeMode);
    } catch (_) {
      return ThemeMode.system;
    }
  }

  static ThemeMode _parseThemeMode(String mode) {
    switch (mode.toLowerCase()) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  Future<void> setThemeMode(String modeString) async {
    final newMode = _parseThemeMode(modeString);
    state = newMode;
    try {
      final prefs = ref.read(appPreferencesProvider);
      await prefs.setThemeMode(modeString.toLowerCase());
    } catch (_) {}
  }
}

/// Riverpod provider exposing reactive [ThemeMode].
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);
