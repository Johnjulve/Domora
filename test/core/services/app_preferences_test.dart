import 'dart:convert';
import 'dart:io';

import 'package:domora/core/services/app_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late File prefsFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('domora_app_prefs_test_');
    prefsFile = File(p.join(tempDir.path, 'app_preferences.json'));
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('missing file returns empty non-corrupted preferences', () async {
    final prefs = await AppPreferences.loadFromFile(prefsFile);

    expect(prefs.isCorrupted, isFalse);
    expect(prefs.isBiometricsEnabled, isFalse);
    expect(prefs.isOnboardingCompleted, isFalse);
    expect(prefs.themeMode, 'system');
    expect(prefsFile.existsSync(), isFalse);
  });

  test('atomic write persists data, leaves no .tmp file, and reloads identically', () async {
    final prefs = await AppPreferences.loadFromFile(prefsFile);

    await prefs.setHouseholdName('Rivera Household');
    await prefs.setBiometricsEnabled(true);
    await prefs.setThemeMode('dark');
    await prefs.setOnboardingCompleted(true);

    final tmpFile = File('${prefsFile.path}.tmp');
    expect(prefsFile.existsSync(), isTrue);
    expect(tmpFile.existsSync(), isFalse);

    final reloaded = await AppPreferences.loadFromFile(prefsFile);
    expect(reloaded.isCorrupted, isFalse);
    expect(reloaded.householdName, 'Rivera Household');
    expect(reloaded.isBiometricsEnabled, isTrue);
    expect(reloaded.themeMode, 'dark');
    expect(reloaded.isOnboardingCompleted, isTrue);
  });

  test('rapid concurrent writes serialize through save queue and preserve all updates', () async {
    final prefs = await AppPreferences.loadFromFile(prefsFile);

    await Future.wait([
      prefs.setHouseholdName('Oakwood'),
      prefs.setHouseholdAddress('123 Maple Ave'),
      prefs.setStorageMode('hybrid'),
      prefs.setBiometricsEnabled(true),
      prefs.setAutoLockDuration('After 5 minutes'),
      prefs.setReminderTime('7:15 AM'),
      prefs.setThemeMode('dark'),
      prefs.setAcceptedTerms(true),
      prefs.setOnboardingCompleted(true),
      prefs.setGoogleDriveBackupEnabled(true),
      prefs.setGoogleAccountEmail('family@example.com'),
      prefs.setBackupWifiOnly(false),
      prefs.setLastBackupTimestamp('2026-12-24 10:00'),
    ]);

    final tmpFile = File('${prefsFile.path}.tmp');
    expect(tmpFile.existsSync(), isFalse);

    final decoded = jsonDecode(await prefsFile.readAsString()) as Map<String, dynamic>;
    expect(decoded['household_name'], 'Oakwood');
    expect(decoded['household_address'], '123 Maple Ave');
    expect(decoded['storage_mode'], 'hybrid');
    expect(decoded['biometrics_enabled'], isTrue);
    expect(decoded['auto_lock_duration'], 'After 5 minutes');
    expect(decoded['reminder_time'], '7:15 AM');
    expect(decoded['theme_mode'], 'dark');
    expect(decoded['has_accepted_terms'], isTrue);
    expect(decoded['onboarding_completed'], isTrue);
    expect(decoded['google_drive_backup_enabled'], isTrue);
    expect(decoded['google_account_email'], 'family@example.com');
    expect(decoded['backup_wifi_only'], isFalse);
    expect(decoded['last_backup_timestamp'], '2026-12-24 10:00');
  });

  test('corrupt/truncated JSON sets isCorrupted without overwriting file on load and supports enforceLockForSession + resetAll', () async {
    const corruptPayload = '{"biometrics_enabled": true, "theme_mode": ';
    await prefsFile.writeAsString(corruptPayload);

    final prefs = await AppPreferences.loadFromFile(prefsFile);

    expect(prefs.isCorrupted, isTrue);
    expect(prefs.isBiometricsEnabled, isFalse);
    expect(await prefsFile.readAsString(), corruptPayload);

    prefs.enforceLockForSession();
    expect(prefs.isBiometricsEnabled, isTrue);
    expect(await prefsFile.readAsString(), corruptPayload);

    await prefs.resetAll();
    expect(prefs.isCorrupted, isFalse);
    expect(prefs.isBiometricsEnabled, isFalse);
    expect(File('${prefsFile.path}.tmp').existsSync(), isFalse);
    expect(jsonDecode(await prefsFile.readAsString()), <String, dynamic>{});
  });

  test('non-object JSON sets isCorrupted without overwriting file', () async {
    const arrayPayload = '[1, 2, 3]';
    await prefsFile.writeAsString(arrayPayload);

    final prefs = await AppPreferences.loadFromFile(prefsFile);

    expect(prefs.isCorrupted, isTrue);
    expect(await prefsFile.readAsString(), arrayPayload);
  });

  test('setBiometricsEnabled(false) clears enforced session lock', () async {
    await prefsFile.writeAsString('{broken');
    final prefs = await AppPreferences.loadFromFile(prefsFile);
    prefs.enforceLockForSession();
    expect(prefs.isBiometricsEnabled, isTrue);

    await prefs.setBiometricsEnabled(false);
    expect(prefs.isBiometricsEnabled, isFalse);
  });

  test('failed write does not break subsequent queued writes', () async {
    final prefs = await AppPreferences.loadFromFile(prefsFile);
    final blockingDir = Directory('${prefsFile.path}.tmp');
    await blockingDir.create();

    await prefs.setHouseholdName('First Attempt');
    await blockingDir.delete();

    await prefs.setHouseholdName('Recovered');

    final reloaded = await AppPreferences.loadFromFile(prefsFile);
    expect(reloaded.isCorrupted, isFalse);
    expect(reloaded.householdName, 'Recovered');
    expect(blockingDir.existsSync(), isFalse);
  });
}
