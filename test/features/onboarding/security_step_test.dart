import 'package:domora/core/services/pin_lock_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/onboarding/presentation/widgets/security_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets('Optional PIN setup at 360x800 in ${theme.brightness}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pins = PinLockService(InMemorySecureKeyStore(), pbkdf2Iterations: 1000);
      var continued = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [pinLockServiceProvider.overrideWithValue(pins)],
          child: MaterialApp(
            theme: theme,
            home: Scaffold(body: SecurityStep(onContinue: () => continued = true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recommended backup unlock'), findsOneWidget);
      await tap(tester, find.byIcon(Icons.fingerprint).first);
      await tap(tester, find.text('Set up 6-digit Fallback PIN'));
      await tap(tester, find.text('Cancel'));
      expect(await pins.hasPin(), isFalse);
      expect(find.text('Recommended backup unlock'), findsOneWidget);

      await tap(tester, find.text('Set up 6-digit Fallback PIN'));
      await tester.enterText(find.byKey(const Key('new_pin_field')), '246810');
      await tester.enterText(find.byKey(const Key('confirm_pin_field')), '246810');
      await tap(tester, find.byKey(const Key('save_pin_button')));
      expect(find.text('Fallback PIN configured'), findsOneWidget);
      expect((await pins.verifyPin('246810')).isSuccess, isTrue);
      expect(continued, isFalse);

      await tap(tester, find.byKey(const Key('onboarding_fallback_pin')));
      expect(find.byKey(const Key('current_pin_field')), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      await tap(tester, find.text('Biometrics Enabled • Continue'));
      expect(continued, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
