import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/onboarding/presentation/onboarding_screen.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late InMemorySecureKeyStore keyStore;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    keyStore = InMemorySecureKeyStore();
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildTestableOnboarding({VoidCallback? onCompleted}) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStoreProvider.overrideWithValue(keyStore),
        workspaceRepositoryProvider.overrideWithValue(WorkspaceRepositoryImpl(db)),
        backupRepositoryProvider.overrideWithValue(BackupRepositoryImpl(db)),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: OnboardingScreen(onCompleted: onCompleted),
      ),
    );
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('First-Run Sanctuary Onboarding Tests', () {
    testWidgets('Complete 5-step walkthrough flow from Welcome to Finish', (WidgetTester tester) async {
      bool completedCalled = false;

      await tester.pumpWidget(
        buildTestableOnboarding(
          onCompleted: () => completedCalled = true,
        ),
      );
      await tester.pumpAndSettle();

      // Step 0: Welcome Screen
      expect(find.text('Domora'), findsOneWidget);
      expect(find.text('Your home & life, in one safe place'), findsOneWidget);
      expect(find.text('100% on-device encryption'), findsOneWidget);
      expect(find.text('Zero cloud tracking'), findsOneWidget);

      // Accept Terms & Conditions checkbox
      await tapVisible(tester, find.byKey(const Key('terms_acceptance_checkbox')));

      // Tap Get Started -> Step 1
      await tapVisible(tester, find.text('Get Started'));

      // Step 1: How Domora Works
      expect(find.text('How Domora works'), findsOneWidget);
      expect(find.text('STEP 1 OF 4'), findsOneWidget);
      expect(find.text('Keep everything together'), findsOneWidget);
      expect(find.text('Never miss a date'), findsOneWidget);
      expect(find.text('Private by design'), findsOneWidget);

      // Tap Continue -> Step 2
      await tapVisible(tester, find.text('Continue'));

      // Step 2: Storage Choice
      expect(find.text('How would you like to start?'), findsOneWidget);
      expect(find.text('STEP 2 OF 4'), findsOneWidget);
      expect(find.text('Continue with Google'), findsWidgets);
      expect(find.text('Continue without an account'), findsOneWidget);

      // Switch to Offline storage
      await tapVisible(tester, find.text('Continue without an account'));

      // Tap Continue Offline -> Step 3
      await tapVisible(tester, find.text('Continue Offline'));

      // Step 3: Protect Your Records (Biometrics)
      expect(find.text('Protect your records'), findsOneWidget);
      expect(find.text('STEP 3 OF 4'), findsOneWidget);
      expect(find.text('Instant app lock'), findsOneWidget);
      expect(find.text('Hardware protected'), findsOneWidget);
      expect(find.text('Turn on Biometrics'), findsOneWidget);

      // Tap Turn on Biometrics -> Step 4
      await tapVisible(tester, find.text('Turn on Biometrics'));

      // Step 4: Save Recovery Key
      expect(find.text('Save your recovery key'), findsOneWidget);
      expect(find.text('STEP 4 OF 4'), findsOneWidget);
      expect(find.text('Important Security Notice'), findsOneWidget);
      expect(find.text('12-Word Passphrase'), findsOneWidget);

      final recoveryService = RecoveryKeyService(keyStore);
      final persistedWords = await recoveryService.getRecoveryKey();
      expect(persistedWords, isNotNull);
      expect(persistedWords!.length, 12);
      expect(recoveryService.isValidMnemonic(persistedWords.join(' ')), isTrue);
      for (int i = 0; i < persistedWords.length; i++) {
        expect(find.byKey(Key('recovery_word_${i + 1}')), findsOneWidget);
        expect(find.text(persistedWords[i]), findsWidgets);
      }

      // Copy 12 words
      await tapVisible(tester, find.text('Copy 12 Words'));
      expect(find.text('Copied to Clipboard'), findsOneWidget);

      // Check the confirmation checkbox
      await tapVisible(tester, find.text("I've saved my recovery key"));

      // Tap Finish & Enter Domora
      expect(find.text('Finish & Enter Domora'), findsOneWidget);
      await tapVisible(tester, find.text('Finish & Enter Domora'));

      expect(completedCalled, isTrue);

      // Clean flush
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Choosing local backup on Welcome opens BackupSheet on Restore Vault', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableOnboarding());
      await tester.pumpAndSettle();

      // Accept Terms & Conditions checkbox
      await tapVisible(tester, find.byKey(const Key('terms_acceptance_checkbox')));

      await tapVisible(tester, find.text('I already have a backup'));
      expect(find.text('Restore from Google Drive'), findsOneWidget);
      await tapVisible(tester, find.text('Restore from Local Backup'));

      // BackupSheet opened
      expect(find.text('Sanctuary Archival'), findsOneWidget);
      expect(find.text('Restore Vault'), findsOneWidget);
      expect(find.text('Open .domora backup'), findsOneWidget);

      // Dismiss sheet
      Navigator.of(tester.element(find.text('Sanctuary Archival'))).pop();
      await tester.pumpAndSettle();

      // Clean flush
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Back button navigates to previous step correctly', (WidgetTester tester) async {
      await tester.pumpWidget(buildTestableOnboarding());
      await tester.pumpAndSettle();

      // Step 0 -> Step 1
      await tapVisible(tester, find.byKey(const Key('terms_acceptance_checkbox')));
      await tapVisible(tester, find.text('Get Started'));
      expect(find.text('STEP 1 OF 4'), findsOneWidget);

      // Back to Step 0
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Your home & life, in one safe place'), findsOneWidget);

      // Clean flush
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
