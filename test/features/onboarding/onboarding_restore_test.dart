import 'dart:convert';
import 'dart:typed_data';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/app_preferences.dart';
import 'package:domora/core/services/backup_crypto_service.dart';
import 'package:domora/core/services/google_auth_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/backup/data/google_drive_backup_service.dart';
import 'package:domora/features/backup/data/local_archive_files.dart';
import 'package:domora/features/navigation/app_shell.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:domora/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Account extends Fake implements GoogleSignInAccount {
  @override
  String get email => 'household@example.com';
}

class _Auth extends GoogleAuthService {
  bool cancel = false;
  String? failure;

  @override
  String? get lastError => failure;

  @override
  Future<GoogleSignInAccount?> signIn() async =>
      cancel || failure != null ? null : _Account();

  @override
  Future<Map<String, String>> getAuthorizationHeaders({bool promptIfNecessary = true}) async =>
      {'Accept': 'application/json'};
}

class _KeyStore extends InMemorySecureKeyStore {
  bool failWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('Storage unavailable');
    await super.write(key, value);
  }
}

class _Files extends LocalArchiveFiles {
  _Files(this.archive);
  final String archive;

  @override
  Future<Uint8List?> open() async => utf8.encode(archive);
}

void main() {
  final crypto = BackupCryptoService(pbkdf2Iterations: 1000);
  late String plain;
  late String archive;
  late List<String> words;
  late _Auth auth;
  late _KeyStore store;
  late AppDatabase db;
  late AppPreferences prefs;
  late String? remote;
  late int downloads;

  setUpAll(() async {
    final source = AppDatabase.forTesting(NativeDatabase.memory());
    await WorkspaceRepositoryImpl(source).getOrCreateDefaultWorkspace();
    plain = await BackupRepositoryImpl(source).exportBackupToJson(AppConstants.defaultWorkspaceId);
    await source.close();
    words = RecoveryKeyService(InMemorySecureKeyStore()).generateMnemonicWords();
    archive = await crypto.encryptJson(plaintextJson: plain, recoveryPassphrase: words.join(' '));
  });

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    auth = _Auth();
    store = _KeyStore();
    prefs = AppPreferences.forTesting();
    remote = archive;
    downloads = 0;
  });
  tearDown(() => db.close());

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openRestore(WidgetTester tester, {bool drive = true, bool dark = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await prefs.setThemeMode(dark ? 'dark' : 'light');
    final client = MockClient((request) async {
      if (request.url.queryParameters['spaces'] == 'appDataFolder') {
        return http.Response(remote == null ? '{"files":[]}' : '{"files":[{"id":"snapshot"}]}', 200);
      }
      downloads++;
      return http.Response(remote!, 200);
    });
    addTearDown(client.close);
    final driveService = GoogleDriveBackupService(
      authService: auth,
      backupRepository: BackupRepositoryImpl(db),
      cryptoService: crypto,
      httpClient: client,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appPreferencesProvider.overrideWithValue(prefs),
        secureKeyStoreProvider.overrideWithValue(store),
        googleAuthServiceProvider.overrideWithValue(auth),
        googleDriveBackupServiceProvider.overrideWithValue(driveService),
        backupCryptoServiceProvider.overrideWithValue(crypto),
        localArchiveFilesProvider.overrideWithValue(_Files(archive)),
      ],
      child: const DomoraApp(),
    ));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('terms_acceptance_checkbox')));
    await tap(tester, find.text('I already have a backup'));
    await tap(tester, find.text(drive ? 'Restore from Google Drive' : 'Restore from Local Backup'));
    expect(prefs.hasAcceptedTerms, isTrue);
    expect(prefs.isOnboardingCompleted, isFalse);
  }

  Future<void> verifyHome(WidgetTester tester, {bool legacy = false}) async {
    expect(find.byType(AppShell), findsOneWidget);
    expect(prefs.isOnboardingCompleted, isTrue);
    expect(prefs.isGoogleDriveBackupEnabled, isFalse);
    expect(await RecoveryKeyService(store).getRecoveryKey(), legacy ? isNull : equals(words));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  }

  final connect = find.byKey(const Key('connect_google_account_button'));
  final phrase = find.byKey(const Key('cloud_restore_recovery_key_field'));
  final confirm = find.byKey(const Key('confirm_cloud_restore_button'));

  testWidgets('Drive cancellation and auth failure stay inline on Welcome', (tester) async {
    auth.cancel = true;
    await openRestore(tester);
    await tap(tester, connect);
    expect(find.textContaining('sign-in cancelled'), findsOneWidget);
    auth.cancel = false;
    auth.failure = 'Could not connect to Google.';
    await tap(tester, connect);
    expect(find.text(auth.failure!), findsOneWidget);
    await tap(tester, find.text('Not now'));
    expect(find.text('I already have a backup'), findsOneWidget);
    expect(prefs.isOnboardingCompleted, isFalse);
    expect(prefs.googleAccountEmail, isNull);
    expect(downloads, 0);
  });

  testWidgets('Signed-in restore rejects invalid words, missing, corrupt and wrong-key backups', (tester) async {
    auth.recordSignedInAccount(_Account());
    await openRestore(tester, dark: true);
    expect(find.byKey(const Key('connect_google_drive_sheet')), findsNothing);
    await tap(tester, confirm);
    expect(find.textContaining('valid 12-word'), findsOneWidget);
    await tester.enterText(phrase, RecoveryKeyService(store).generateMnemonicWords().join(' '));
    remote = null;
    await tap(tester, confirm);
    expect(find.textContaining('No cloud backup found'), findsOneWidget);
    remote = 'broken archive';
    await tap(tester, confirm);
    expect(find.textContaining('not valid JSON'), findsOneWidget);
    remote = archive;
    await tap(tester, confirm);
    expect(find.textContaining('Could not decrypt backup'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(prefs.isOnboardingCompleted, isFalse);
    expect(await RecoveryKeyService(store).getRecoveryKey(), isNull);
    expect(await db.select(db.workspaces).get(), isEmpty);
  });

  testWidgets('Drive restores on a fresh device and retries key storage without another import', (tester) async {
    store.failWrites = true;
    await openRestore(tester);
    await tap(tester, connect);
    expect(prefs.googleAccountEmail, isNull);
    expect(prefs.isGoogleDriveBackupEnabled, isFalse);
    await tester.enterText(phrase, words.join('  ').toUpperCase());
    await tap(tester, confirm);
    expect(find.textContaining('recovery key could not be saved'), findsOneWidget);
    expect(prefs.isOnboardingCompleted, isFalse);
    expect(await db.select(db.workspaces).get(), hasLength(1));
    store.failWrites = false;
    await tap(tester, confirm);
    expect(downloads, 1);
    expect(prefs.storageMode, 'google');
    expect(prefs.googleAccountEmail, _Account().email);
    await verifyHome(tester);
  });

  for (final legacy in [false, true]) {
    testWidgets('Local ${legacy ? "legacy JSON" : ".domora"} requires confirmation and enters home', (tester) async {
      await openRestore(tester, drive: false, dark: !legacy);
      if (legacy) {
        await tap(tester, find.text('Import legacy JSON'));
        await tester.enterText(find.byKey(const Key('restore_archive_json_field')), plain);
      } else {
        await tap(tester, find.text('Open .domora backup'));
        await tester.enterText(find.byKey(const Key('restore_recovery_key_field')), words.join(' '));
      }
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('validate_archive_button')));
      await tap(tester, find.text('Restore Vault Now'));
      await tap(tester, find.text('Cancel'));
      expect(prefs.isOnboardingCompleted, isFalse);
      expect(await RecoveryKeyService(store).getRecoveryKey(), isNull);
      await tap(tester, find.text('Restore Vault Now'));
      await tap(tester, find.widgetWithText(ElevatedButton, 'Restore Vault'));
      expect(prefs.storageMode, 'offline');
      await verifyHome(tester, legacy: legacy);
    });
  }
}
