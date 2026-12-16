import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/services/app_update_service.dart';
import 'package:domora/core/services/external_url_launcher.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/today/presentation/settings_sheet.dart';

class _FakeAppUpdateService extends AppUpdateService {
  _FakeAppUpdateService({
    required this.onCheckForUpdates,
    this.onDownloadAndInstall,
  });

  final Future<UpdateCheckResult> Function() onCheckForUpdates;
  final Future<ApkInstallOutcome> Function(
    String apkUrl, {
    String? fileName,
    void Function(ApkDownloadProgress progress)? onProgress,
  })? onDownloadAndInstall;

  final List<({String apkUrl, String? fileName})> downloadCalls = [];

  @override
  Future<UpdateCheckResult> checkForUpdates() => onCheckForUpdates();

  @override
  Future<ApkInstallOutcome> downloadAndInstallApk(
    String apkUrl, {
    String? fileName,
    void Function(ApkDownloadProgress progress)? onProgress,
  }) async {
    downloadCalls.add((apkUrl: apkUrl, fileName: fileName));
    final handler = onDownloadAndInstall;
    if (handler != null) {
      return handler(apkUrl, fileName: fileName, onProgress: onProgress);
    }
    return const ApkInstallOutcome(succeeded: true, filePath: '/tmp/update.apk');
  }
}

class _FakeExternalUrlLauncher extends ExternalUrlLauncher {
  final List<String> openedUrls = [];

  @override
  Future<String?> openHttpUrl(String rawUrl) async {
    openedUrls.add(rawUrl);
    return null;
  }
}

void main() {
  Widget buildTestSettingsSheet({
    AppUpdateService? appUpdateService,
    ExternalUrlLauncher? externalUrlLauncher,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [
        if (appUpdateService != null)
          appUpdateServiceProvider.overrideWithValue(appUpdateService),
        if (externalUrlLauncher != null)
          externalUrlLauncherProvider.overrideWithValue(externalUrlLauncher),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        home: const Scaffold(
          body: SettingsSheet(),
        ),
      ),
    );
  }

  testWidgets('SettingsSheet displays app version, architecture, and update action', (tester) async {
    await tester.pumpWidget(buildTestSettingsSheet());
    await tester.pumpAndSettle();

    // App identity
    expect(find.text('Settings & Preferences'), findsOneWidget);
    expect(find.textContaining('Domora ${AppConstants.fullVersionTag}'), findsOneWidget);
    expect(find.text('Personal & Household Sanctuary OS'), findsOneWidget);

    // Architecture rows
    expect(find.text('Offline-First • Local SQLite (Drift v7)'), findsOneWidget);
    expect(find.text('100% On-Device • Zero Mandatory Cloud'), findsOneWidget);

    // Software updates card
    expect(find.text('Software Updates'), findsOneWidget);
    expect(find.text('Check for Updates'), findsOneWidget);

    // Sanctuary Archival shortcut
    expect(find.text('Sanctuary Archival & Backup'), findsOneWidget);
  });

  testWidgets(
    'Android update with APK streams progress, launches installer, and supports View Release and Copy Link',
    (tester) async {
      String? copiedClipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedClipboardText = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      const apkUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora-v0.2.0.apk';
      const releaseHtmlUrl = 'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0';

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final downloadCompleter = Completer<ApkInstallOutcome>();
        void Function(ApkDownloadProgress progress)? capturedProgress;

        final fakeUpdateService = _FakeAppUpdateService(
          onCheckForUpdates: () async => const UpdateCheckResult(
            status: UpdateCheckStatus.updateAvailable,
            message: 'New release available: v0.2.0',
            release: ReleaseUpdateInfo(
              tagName: 'v0.2.0',
              htmlUrl: releaseHtmlUrl,
              apkAsset: ApkAssetInfo(
                downloadUrl: apkUrl,
                fileName: 'domora-v0.2.0.apk',
                sizeBytes: 2726298,
              ),
            ),
          ),
          onDownloadAndInstall: (url, {fileName, onProgress}) {
            capturedProgress = onProgress;
            return downloadCompleter.future;
          },
        );
        final fakeLauncher = _FakeExternalUrlLauncher();

        await tester.pumpWidget(
          buildTestSettingsSheet(
            appUpdateService: fakeUpdateService,
            externalUrlLauncher: fakeLauncher,
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('check_updates_button')));
        await tester.tap(find.byKey(const Key('check_updates_button')));
        await tester.pumpAndSettle();

        expect(find.text('New release available: v0.2.0'), findsOneWidget);
        expect(find.byKey(const Key('release_action_button')), findsOneWidget);
        expect(find.text('Download APK'), findsOneWidget);
        expect(find.byKey(const Key('view_release_button')), findsOneWidget);
        expect(find.byKey(const Key('copy_release_link_button')), findsOneWidget);

        // Verify compact Wrap button sizing under AppTheme (not full-width 54px theme default)
        final primarySize = tester.getSize(find.byKey(const Key('release_action_button')));
        final viewSize = tester.getSize(find.byKey(const Key('view_release_button')));
        final copySize = tester.getSize(find.byKey(const Key('copy_release_link_button')));
        expect(primarySize.height, lessThan(48));
        expect(viewSize.height, lessThan(48));
        expect(copySize.height, lessThan(48));
        expect(primarySize.width, lessThan(260));
        expect(viewSize.width, lessThan(260));
        expect(copySize.width, lessThan(260));

        // Start APK download and verify progress bar updates live
        await tester.ensureVisible(find.byKey(const Key('release_action_button')));
        await tester.tap(find.byKey(const Key('release_action_button')));
        await tester.pump();

        expect(find.byKey(const Key('apk_download_progress_bar')), findsOneWidget);
        capturedProgress?.call(
          const ApkDownloadProgress(receivedBytes: 1258291, totalBytes: null),
        );
        await tester.pump();

        final progressBar = tester.widget<LinearProgressIndicator>(
          find.byKey(const Key('apk_download_progress_bar')),
        );
        expect(progressBar.value, isNull);
        expect(find.text('Downloading APK... 1.2 MB'), findsOneWidget);

        downloadCompleter.complete(
          const ApkInstallOutcome(succeeded: true, filePath: '/tmp/domora-v0.2.0.apk'),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('apk_download_progress_bar')), findsNothing);
        expect(
          find.text('Installer opened. Follow the prompt to finish updating Domora.'),
          findsOneWidget,
        );
        expect(fakeUpdateService.downloadCalls, hasLength(1));
        expect(fakeUpdateService.downloadCalls.single.apkUrl, apkUrl);
        expect(fakeUpdateService.downloadCalls.single.fileName, 'domora-v0.2.0.apk');

        // Verify View Release opens htmlUrl
        await tester.ensureVisible(find.byKey(const Key('view_release_button')));
        await tester.tap(find.byKey(const Key('view_release_button')));
        await tester.pumpAndSettle();
        expect(fakeLauncher.openedUrls, [releaseHtmlUrl]);

        // Verify Copy Link copies APK download URL and renders inline confirmation inside sheet
        await tester.ensureVisible(find.byKey(const Key('copy_release_link_button')));
        await tester.tap(find.byKey(const Key('copy_release_link_button')));
        await tester.pumpAndSettle();
        expect(copiedClipboardText, apkUrl);
        expect(find.byKey(const Key('copy_link_feedback')), findsOneWidget);
        expect(find.text('Download link copied to clipboard'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'Clipboard PlatformException surfaces user-facing error cleanly inside SettingsSheet',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard_error', message: 'Clipboard unavailable');
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final fakeUpdateService = _FakeAppUpdateService(
        onCheckForUpdates: () async => const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          message: 'New release available: v0.2.0',
          release: ReleaseUpdateInfo(
            tagName: 'v0.2.0',
            htmlUrl: 'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
            apkAsset: ApkAssetInfo(
              downloadUrl:
                  'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora-v0.2.0.apk',
              fileName: 'domora-v0.2.0.apk',
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        buildTestSettingsSheet(
          appUpdateService: fakeUpdateService,
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('check_updates_button')));
      await tester.tap(find.byKey(const Key('check_updates_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('copy_release_link_button')));
      await tester.tap(find.byKey(const Key('copy_release_link_button')));
      await tester.pumpAndSettle();

      expect(find.text('Unable to copy link to clipboard.'), findsOneWidget);
      expect(find.byKey(const Key('copy_link_feedback')), findsNothing);
    },
  );

  testWidgets(
    'Error state from checkForUpdates displays error banner cleanly without download actions',
    (tester) async {
      final fakeUpdateService = _FakeAppUpdateService(
        onCheckForUpdates: () async => const UpdateCheckResult(
          status: UpdateCheckStatus.error,
          message: 'Update check timed out. Please try again.',
        ),
      );

      await tester.pumpWidget(
        buildTestSettingsSheet(appUpdateService: fakeUpdateService),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('check_updates_button')));
      await tester.tap(find.byKey(const Key('check_updates_button')));
      await tester.pumpAndSettle();

      expect(find.text('Update check timed out. Please try again.'), findsOneWidget);
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.byKey(const Key('release_action_button')), findsNothing);
      expect(find.byKey(const Key('view_release_button')), findsNothing);
      expect(find.byKey(const Key('copy_release_link_button')), findsNothing);
      expect(find.byKey(const Key('apk_download_progress_bar')), findsNothing);
    },
  );
}
