import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:domora/core/services/app_update_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      _handler;

  final List<http.BaseRequest> recordedRequests = [];
  bool wasClosed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    recordedRequests.add(request);
    return _handler(request);
  }

  @override
  void close() {
    wasClosed = true;
    super.close();
  }
}

http.StreamedResponse _jsonResponse(
  Object body, {
  int statusCode = 200,
}) {
  final bytes = utf8.encode(jsonEncode(body));
  return http.StreamedResponse(
    Stream<List<int>>.value(bytes),
    statusCode,
    contentLength: bytes.length,
    headers: const {'content-type': 'application/json'},
  );
}

http.StreamedResponse _streamedBytesResponse(
  List<List<int>> chunks, {
  int statusCode = 200,
  int? contentLength,
  Map<String, String> headers = const {},
}) {
  return http.StreamedResponse(
    Stream<List<int>>.fromIterable(chunks),
    statusCode,
    contentLength: contentLength,
    headers: headers,
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('domora_app_update_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Models and URL validation', () {
    test('ApkDownloadProgress.fraction computes clamped fraction or null', () {
      expect(
        const ApkDownloadProgress(receivedBytes: 50, totalBytes: 200).fraction,
        0.25,
      );
      expect(
        const ApkDownloadProgress(receivedBytes: 250, totalBytes: 200).fraction,
        1.0,
      );
      expect(
        const ApkDownloadProgress(receivedBytes: 50, totalBytes: null).fraction,
        isNull,
      );
      expect(
        const ApkDownloadProgress(receivedBytes: 50, totalBytes: 0).fraction,
        isNull,
      );
      expect(
        const ApkDownloadProgress(receivedBytes: 50, totalBytes: -10).fraction,
        isNull,
      );
    });

    test('UpdateCheckResult.hasUpdate requires updateAvailable and release', () {
      const release = ReleaseUpdateInfo(
        tagName: 'v0.1.0-alpha.15',
        htmlUrl: 'https://github.com/Johnjulve/Domora/releases/tag/v0.1.0-alpha.15',
      );
      expect(
        const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          message: 'New release',
          release: release,
        ).hasUpdate,
        isTrue,
      );
      expect(
        const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          message: 'Missing release',
        ).hasUpdate,
        isFalse,
      );
      expect(
        const UpdateCheckResult(
          status: UpdateCheckStatus.upToDate,
          message: 'Up to date',
          release: release,
        ).hasUpdate,
        isFalse,
      );
    });

    test('isValidHttpUrl accepts http/https and rejects invalid schemes', () {
      expect(
        AppUpdateService.isValidHttpUrl(
          '  https://github.com/Johnjulve/Domora/releases  ',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isValidHttpUrl('http://example.com/domora.apk'),
        isTrue,
      );

      for (final invalid in [
        '',
        '   ',
        'not a url',
        'ftp://example.com/app.apk',
        'file:///tmp/app.apk',
        'javascript:alert(1)',
        'https://',
        'http:///no-host',
      ]) {
        expect(
          AppUpdateService.isValidHttpUrl(invalid),
          isFalse,
          reason: 'Expected invalid URL: "$invalid"',
        );
      }
    });

    test(
        'isTrustedReleasePageUrl and isTrustedApkDownloadUrl enforce HTTPS and exact GitHub hosts',
        () {
      expect(
        AppUpdateService.isTrustedReleasePageUrl(
          'HTTPS://GITHUB.COM/Johnjulve/Domora/releases/tag/v0.2.0',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedApkDownloadUrl(
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/app.apk',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedApkDownloadUrl(
          'https://objects.githubusercontent.com/github-production-release-asset/123/app.apk',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTrustedApkDownloadUrl(
          'https://release-assets.githubusercontent.com/github-production-release-asset/123/app.apk',
        ),
        isTrue,
      );

      for (final untrusted in [
        '',
        '   ',
        'http://github.com/Johnjulve/Domora/releases/download/v0.2.0/app.apk',
        'https://evil.com/app.apk',
        'https://github.com.evil.com/app.apk',
        'https://github.com@evil.com/app.apk',
        'https://user:pass@github.com/Johnjulve/Domora/releases/download/v0.2.0/app.apk',
        'https://api.github.com/repos/Johnjulve/Domora/releases/assets/1',
        'ftp://github.com/Johnjulve/Domora/releases/download/v0.2.0/app.apk',
      ]) {
        expect(
          AppUpdateService.isTrustedApkDownloadUrl(untrusted),
          isFalse,
          reason: 'Expected untrusted APK URL: "$untrusted"',
        );
      }

      for (final untrustedPage in [
        '',
        '   ',
        'http://github.com/Johnjulve/Domora/releases',
        'https://evil.com/Johnjulve/Domora/releases',
        'https://github.com.evil.com/Johnjulve/Domora/releases',
        'https://github.com@evil.com/Johnjulve/Domora/releases',
        'https://objects.githubusercontent.com/github-production-release-asset/123/app.apk',
      ]) {
        expect(
          AppUpdateService.isTrustedReleasePageUrl(untrustedPage),
          isFalse,
          reason: 'Expected untrusted release page URL: "$untrustedPage"',
        );
      }
    });
  });

  group('AppUpdateService.isTagNewer', () {
    test('compares SemVer and prerelease tiers accurately', () {
      // alpha.14 -> alpha.15
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.15',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'alpha.14',
        ),
        isTrue,
      );

      // alpha.14 -> beta.1
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-beta.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'alpha.14',
        ),
        isTrue,
      );

      // beta.1 -> beta.2
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-beta.2',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'beta.1',
        ),
        isTrue,
      );

      // beta.2 -> beta.1 (older)
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-beta.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'beta.2',
        ),
        isFalse,
      );

      // 0.1.0-beta.1 -> 0.1.0 (stable > prerelease)
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'beta.1',
        ),
        isTrue,
      );

      // 0.1.0 -> 0.1.0-beta.2 (prerelease < stable)
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-beta.2',
          currentVersion: '0.1.0',
          currentReleaseChannel: '',
        ),
        isFalse,
      );

      // 0.1.0 -> 0.2.0-alpha.1 (higher base version wins over prerelease)
      expect(
        AppUpdateService.isTagNewer(
          '0.2.0-alpha.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: '',
        ),
        isTrue,
      );

      // compact prerelease syntax and rc tier ordering
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-rc1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'beta.9',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-beta.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'beta',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v1.0.0-alpha.1',
          currentVersion: '1.0.0',
          currentReleaseChannel: 'alpha',
        ),
        isTrue,
      );

      // Unknown prerelease tiers rank below alpha/beta/rc and tie-break lexically
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-dev.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'rc.1',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-nightly.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'alpha.1',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'nightly.5',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-nightly.1',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'dev.9',
        ),
        isTrue,
      );
    });

    test('handles SemVer +build metadata in currentVersion and remoteTag', () {
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.15',
          currentVersion: '0.1.0+14',
          currentReleaseChannel: 'alpha.14',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0',
          currentVersion: '0.1.0+14',
          currentReleaseChannel: 'alpha.14',
        ),
        isTrue,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.14',
          currentVersion: '0.1.0+14',
          currentReleaseChannel: 'alpha.14',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.15+15',
          currentVersion: '0.1.0+14',
          currentReleaseChannel: 'alpha.14',
        ),
        isTrue,
      );
    });

    test('returns false for equal, empty, or malformed tags', () {
      expect(
        AppUpdateService.isTagNewer(
          'v0.1.0-alpha.14',
          currentVersion: '0.1.0',
          currentReleaseChannel: 'alpha.14',
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isTagNewer(
          '0.1.0',
          currentVersion: '0.1.0',
          currentReleaseChannel: '',
        ),
        isFalse,
      );

      for (final malformed in [
        '',
        '   ',
        'latest',
        'v0.1',
        'v0.1.0-',
        'v0.1.0-alpha.',
        'not-a-semver',
      ]) {
        expect(
          AppUpdateService.isTagNewer(
            malformed,
            currentVersion: '0.1.0',
            currentReleaseChannel: 'alpha.14',
          ),
          isFalse,
          reason: 'Expected false for malformed tag "$malformed"',
        );
      }
    });
  });

  group('AppUpdateService.extractApkAsset', () {
    test('extracts valid .apk asset and parses sizeBytes', () {
      final asset = AppUpdateService.extractApkAsset({
        'assets': [
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/SHA256SUMS.txt',
            'size': 256,
          },
          {
            'name': 'domora-v0.1.0-alpha.15.apk',
            'browser_download_url':
                'https://github.com/Johnjulve/Domora/releases/download/v0.1.0-alpha.15/domora-v0.1.0-alpha.15.apk',
            'size': 42000123,
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.fileName, 'domora-v0.1.0-alpha.15.apk');
      expect(
        asset.downloadUrl,
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0-alpha.15/domora-v0.1.0-alpha.15.apk',
      );
      expect(asset.sizeBytes, 42000123);
    });

    test('matches uppercase .APK and safely skips non-Map items', () {
      final asset = AppUpdateService.extractApkAsset({
        'assets': [
          null,
          42,
          'not-a-map.apk',
          ['nested'],
          {
            'name': 'Domora-Release.APK',
            'browser_download_url':
                'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/Domora-Release.APK',
            'size': 12345.0,
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.fileName, 'Domora-Release.APK');
      expect(
        asset.downloadUrl,
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/Domora-Release.APK',
      );
      expect(asset.sizeBytes, 12345);
    });

    test('skips cleartext and untrusted APK hosts and picks later trusted asset',
        () {
      final asset = AppUpdateService.extractApkAsset({
        'assets': [
          {
            'name': 'cleartext.apk',
            'browser_download_url':
                'http://github.com/Johnjulve/Domora/releases/download/v0.1.0/cleartext.apk',
          },
          {
            'name': 'untrusted.apk',
            'browser_download_url': 'https://evil.com/untrusted.apk',
          },
          {
            'name': 'spoofed.apk',
            'browser_download_url': 'https://github.com@evil.com/spoofed.apk',
          },
          {
            'name': 'trusted.apk',
            'browser_download_url':
                'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/trusted.apk',
            'size': 999,
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.fileName, 'trusted.apk');
      expect(
        asset.downloadUrl,
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/trusted.apk',
      );
      expect(asset.sizeBytes, 999);
    });

    test('rejects invalid/non-http download URLs and handles malformed assets',
        () {
      final rejected = AppUpdateService.extractApkAsset({
        'assets': [
          {
            'name': 'bad-scheme.apk',
            'browser_download_url': 'javascript:alert(1)',
          },
          {
            'name': 'ftp-file.apk',
            'browser_download_url': 'ftp://example.com/app.apk',
          },
          {
            'name': 'empty-url.apk',
            'browser_download_url': '',
          },
        ],
      });
      expect(rejected, isNull);

      expect(AppUpdateService.extractApkAsset({}), isNull);
      expect(AppUpdateService.extractApkAsset({'assets': null}), isNull);
      expect(
        AppUpdateService.extractApkAsset({'assets': 'not-a-list'}),
        isNull,
      );
    });
  });

  group('AppUpdateService.checkForUpdates', () {
    test(
        'returns updateAvailable from /releases/latest and preserves both htmlUrl and apkAsset',
        () async {
      final client = _FakeHttpClient((request) async {
        expect(request.headers['Accept'], 'application/vnd.github.v3+json');
        expect(request.headers['User-Agent'], 'Domora-App');
        expect(
          request.url.toString(),
          'https://api.github.com/repos/Johnjulve/Domora/releases/latest',
        );

        return _jsonResponse({
          'tag_name': 'v0.2.0',
          'html_url': 'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
          'prerelease': false,
          'draft': false,
          'assets': [
            {
              'name': 'domora-v0.2.0.apk',
              'browser_download_url':
                  'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora-v0.2.0.apk',
              'size': 25000000,
            },
          ],
        });
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: '',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.hasUpdate, isTrue);
      expect(result.release, isNotNull);
      expect(result.release!.tagName, 'v0.2.0');
      expect(
        result.release!.htmlUrl,
        'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
      );
      expect(result.release!.hasApkAsset, isTrue);
      expect(
        result.release!.apkDownloadUrl,
        'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora-v0.2.0.apk',
      );
      expect(result.release!.apkAsset!.fileName, 'domora-v0.2.0.apk');
      expect(result.release!.apkAsset!.sizeBytes, 25000000);
      expect(result.release!.htmlUrl, isNot(result.release!.apkDownloadUrl));
      expect(client.wasClosed, isFalse);
    });

    test(
        'falls back to /releases?per_page=10 when /releases/latest returns 404 and ignores drafts',
        () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({'message': 'Not Found'}, statusCode: 404);
        }
        expect(
          request.url.toString(),
          'https://api.github.com/repos/Johnjulve/Domora/releases?per_page=10',
        );
        return _jsonResponse([
          {
            'tag_name': 'v9.9.9',
            'html_url': 'https://github.com/Johnjulve/Domora/releases/tag/v9.9.9',
            'draft': true,
            'prerelease': false,
            'assets': [],
          },
          {
            'tag_name': 'v0.1.0-alpha.15',
            'html_url':
                'https://github.com/Johnjulve/Domora/releases/tag/v0.1.0-alpha.15',
            'draft': false,
            'prerelease': true,
            'assets': [
              {
                'name': 'domora-alpha.15.apk',
                'browser_download_url':
                    'https://github.com/Johnjulve/Domora/releases/download/v0.1.0-alpha.15/domora-alpha.15.apk',
                'size': 15000000,
              },
            ],
          },
        ]);
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.hasUpdate, isTrue);
      expect(result.release!.tagName, 'v0.1.0-alpha.15');
      expect(result.release!.isPrerelease, isTrue);
      expect(
        result.release!.htmlUrl,
        'https://github.com/Johnjulve/Domora/releases/tag/v0.1.0-alpha.15',
      );
      expect(result.release!.hasApkAsset, isTrue);
    });

    test(
        'picks newer prerelease alpha.15 when on alpha.14 and /releases/latest returns older stable',
        () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({
            'tag_name': 'v0.0.9',
            'html_url': 'https://github.com/Johnjulve/Domora/releases/tag/v0.0.9',
            'draft': false,
            'prerelease': false,
            'assets': [],
          });
        }
        return _jsonResponse([
          {
            'tag_name': 'v0.1.0-alpha.15',
            'html_url':
                'https://github.com/Johnjulve/Domora/releases/tag/v0.1.0-alpha.15',
            'draft': false,
            'prerelease': true,
            'assets': [
              {
                'name': 'domora-v0.1.0-alpha.15.apk',
                'browser_download_url':
                    'https://github.com/Johnjulve/Domora/releases/download/v0.1.0-alpha.15/domora-v0.1.0-alpha.15.apk',
              },
            ],
          },
          {
            'tag_name': 'v0.1.0-alpha.14',
            'html_url':
                'https://github.com/Johnjulve/Domora/releases/tag/v0.1.0-alpha.14',
            'draft': false,
            'prerelease': true,
            'assets': [],
          },
        ]);
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.release!.tagName, 'v0.1.0-alpha.15');
      expect(client.recordedRequests, hasLength(2));
    });

    test(
        'degrades gracefully when secondary /releases call fails after /releases/latest succeeds',
        () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({
            'tag_name': 'v0.2.0',
            'html_url': 'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
            'draft': false,
            'prerelease': false,
            'assets': [],
          });
        }
        throw const SocketException('Temporary secondary outage');
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.release!.tagName, 'v0.2.0');
      expect(
        result.release!.htmlUrl,
        'https://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
      );
    });

    test('returns upToDate when highest release is not newer', () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({'message': 'Not Found'}, statusCode: 404);
        }
        return _jsonResponse([
          {
            'tag_name': 'v0.1.0-alpha.14',
            'html_url': 'invalid-url-should-fallback',
            'draft': false,
            'prerelease': true,
            'assets': [],
          },
        ]);
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.hasUpdate, isFalse);
      expect(result.release!.htmlUrl,
          'https://github.com/Johnjulve/Domora/releases');
    });

    test(
        'falls back to default releases URL when html_url is cleartext HTTP or untrusted host',
        () async {
      for (final badHtmlUrl in [
        'http://github.com/Johnjulve/Domora/releases/tag/v0.2.0',
        'https://evil.com/Johnjulve/Domora/releases/tag/v0.2.0',
        'https://github.com.evil.com/Johnjulve/Domora/releases/tag/v0.2.0',
      ]) {
        final client = _FakeHttpClient((request) async {
          return _jsonResponse({
            'tag_name': 'v0.2.0',
            'html_url': badHtmlUrl,
            'draft': false,
            'prerelease': false,
            'assets': [],
          });
        });

        final service = AppUpdateService(
          httpClient: client,
          currentVersion: '0.1.0',
          currentReleaseChannel: '',
        );

        final result = await service.checkForUpdates();

        expect(result.status, UpdateCheckStatus.updateAvailable);
        expect(
          result.release!.htmlUrl,
          'https://github.com/Johnjulve/Domora/releases',
          reason: 'Expected fallback for html_url="$badHtmlUrl"',
        );
      }
    });

    test('returns noReleasesFound on 404 + empty release list', () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({'message': 'Not Found'}, statusCode: 404);
        }
        return _jsonResponse([]);
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.noReleasesFound);
      expect(result.hasUpdate, isFalse);
      expect(result.release, isNull);
    });

    test('returns error on HTTP 500 response', () async {
      final client = _FakeHttpClient(
        (_) async => _jsonResponse({'message': 'Internal Error'}, statusCode: 500),
      );

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.error);
      expect(result.hasUpdate, isFalse);
      expect(result.message, contains('500'));
    });

    test('returns error on network exception', () async {
      final client = _FakeHttpClient(
        (_) async => throw const SocketException('No route to host'),
      );

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.error);
      expect(result.hasUpdate, isFalse);
      expect(result.message, isNotEmpty);
    });

    test(
        'returns error when /releases/latest yields no usable candidate and secondary /releases fails',
        () async {
      final client = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({
            'tag_name': 'nightly-unparseable',
            'html_url': 'https://github.com/Johnjulve/Domora/releases',
            'draft': false,
            'prerelease': false,
            'assets': [],
          });
        }
        return _jsonResponse({'message': 'Server Error'}, statusCode: 500);
      });

      final service = AppUpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      );

      final result = await service.checkForUpdates();

      expect(result.status, UpdateCheckStatus.error);
      expect(result.hasUpdate, isFalse);
      expect(result.message, contains('500'));
    });

    test('returns error on malformed/non-JSON payloads from GitHub API',
        () async {
      final malformedLatestClient = _FakeHttpClient(
        (_) async => _streamedBytesResponse(
          [utf8.encode('not valid json')],
          statusCode: 200,
        ),
      );
      final latestResult = await AppUpdateService(
        httpClient: malformedLatestClient,
        currentVersion: '0.1.0',
        currentReleaseChannel: '',
      ).checkForUpdates();
      expect(latestResult.status, UpdateCheckStatus.error);

      final malformedListClient = _FakeHttpClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return _jsonResponse({'message': 'Not Found'}, statusCode: 404);
        }
        return _jsonResponse({'unexpected': 'object-instead-of-list'});
      });
      final listResult = await AppUpdateService(
        httpClient: malformedListClient,
        currentVersion: '0.1.0',
        currentReleaseChannel: 'alpha.14',
      ).checkForUpdates();
      expect(listResult.status, UpdateCheckStatus.error);
    });
  });

  group('AppUpdateService.downloadAndInstallApk', () {
    test('rejects invalid/non-http URL without calling HTTP or openFile',
        () async {
      var httpCalled = false;
      var openFileCalled = false;
      final client = _FakeHttpClient((_) async {
        httpCalled = true;
        return _streamedBytesResponse([]);
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk('file:///tmp/app.apk');

      expect(outcome.succeeded, isFalse);
      expect(outcome.errorMessage, isNotNull);
      expect(outcome.filePath, isNull);
      expect(httpCalled, isFalse);
      expect(openFileCalled, isFalse);
    });

    test(
        'rejects cleartext HTTP and untrusted hosts without calling HTTP or openFile',
        () async {
      for (final badUrl in [
        'http://github.com/Johnjulve/Domora/releases/download/v0.1.0/app.apk',
        'https://evil.com/app.apk',
        'https://github.com.evil.com/app.apk',
        'https://github.com@evil.com/app.apk',
        'https://api.github.com/repos/Johnjulve/Domora/releases/assets/1',
      ]) {
        var httpCalled = false;
        var openFileCalled = false;
        final client = _FakeHttpClient((_) async {
          httpCalled = true;
          return _streamedBytesResponse([]);
        });

        final service = AppUpdateService(
          httpClient: client,
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async {
            openFileCalled = true;
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );

        final outcome = await service.downloadAndInstallApk(badUrl);

        expect(outcome.succeeded, isFalse, reason: badUrl);
        expect(outcome.errorMessage, contains('trusted HTTPS GitHub'),
            reason: badUrl);
        expect(outcome.filePath, isNull, reason: badUrl);
        expect(httpCalled, isFalse, reason: badUrl);
        expect(openFileCalled, isFalse, reason: badUrl);
      }
    });

    test(
        'follows valid 302 redirect from github.com to objects.githubusercontent.com with followRedirects disabled',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x10, 0x20];
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';
      const redirectUrl =
          'https://objects.githubusercontent.com/github-production-release-asset/123/domora.apk?token=abc';

      var redirectStreamCancelled = false;
      final client = _FakeHttpClient((request) async {
        expect(request.followRedirects, isFalse);
        if (request.url.toString() == startUrl) {
          final stream = StreamController<List<int>>(
            onCancel: () {
              redirectStreamCancelled = true;
            },
          );
          addTearDown(stream.close);
          return http.StreamedResponse(
            stream.stream,
            302,
            headers: const {'Location': redirectUrl},
          );
        }
        expect(request.url.toString(), redirectUrl);
        return _streamedBytesResponse(
          [apkBytes],
          statusCode: 200,
          contentLength: apkBytes.length,
        );
      });

      String? openedPath;
      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openedPath = filePath;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-redirect.apk',
      );

      final expectedPath =
          p.join(tempDir.path, 'domora_updates', 'domora-redirect.apk');
      expect(outcome.succeeded, isTrue);
      expect(outcome.filePath, expectedPath);
      expect(openedPath, expectedPath);
      expect(redirectStreamCancelled, isTrue);
      expect(client.recordedRequests, hasLength(2));
      expect(File(expectedPath).readAsBytesSync(), apkBytes);
    });

    test(
        'rejects redirect downgrade, untrusted redirect host, missing Location, and redirect loop without following bad target',
        () async {
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';

      // Case 1: HTTPS -> HTTP downgrade
      // Case 2: Untrusted redirect host
      // Case 3: Spoofed userInfo
      // Case 4: Missing Location header
      // Case 5: Blank Location header
      final badRedirectCases = <(String, Map<String, String>, String)>[
        (
          'HTTP downgrade',
          const {
            'location':
                'http://objects.githubusercontent.com/github-production-release-asset/123/domora.apk',
          },
          'untrusted',
        ),
        (
          'untrusted host',
          const {'location': 'https://evil.com/domora.apk'},
          'untrusted',
        ),
        (
          'spoofed userInfo',
          const {
            'location':
                'https://objects.githubusercontent.com@evil.com/domora.apk',
          },
          'untrusted',
        ),
        (
          'missing Location',
          const {},
          'Location',
        ),
        (
          'blank Location',
          const {'location': '   '},
          'Location',
        ),
      ];

      for (final (label, headers, expectedSnippet) in badRedirectCases) {
        var openFileCalled = false;
        final client = _FakeHttpClient((request) async {
          expect(request.followRedirects, isFalse, reason: label);
          if (request.url.toString() != startUrl) {
            fail('Must not follow bad redirect target for $label: ${request.url}');
          }
          return _streamedBytesResponse(
            const [],
            statusCode: 302,
            headers: headers,
          );
        });

        final service = AppUpdateService(
          httpClient: client,
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async {
            openFileCalled = true;
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );

        final outcome = await service.downloadAndInstallApk(
          startUrl,
          fileName: 'domora-bad-redirect.apk',
        );

        expect(outcome.succeeded, isFalse, reason: label);
        expect(outcome.errorMessage, contains(expectedSnippet), reason: label);
        expect(outcome.filePath, isNull, reason: label);
        expect(openFileCalled, isFalse, reason: label);
        expect(client.recordedRequests, hasLength(1), reason: label);
      }

      // Redirect loop exceeding _maxRedirects (5)
      var openFileCalled = false;
      final loopClient = _FakeHttpClient((request) async {
        expect(request.followRedirects, isFalse);
        return _streamedBytesResponse(
          const [],
          statusCode: 302,
          headers: const {'location': startUrl},
        );
      });

      final loopService = AppUpdateService(
        httpClient: loopClient,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final loopOutcome = await loopService.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-loop.apk',
      );

      expect(loopOutcome.succeeded, isFalse);
      expect(loopOutcome.errorMessage, contains('too many redirects'));
      expect(loopOutcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      // 1 initial request + 5 redirects = 6 total requests; 6th redirect is rejected
      expect(loopClient.recordedRequests, hasLength(6));
    });

    test(
        'follows relative Location redirect on github.com and downloads cleanly',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x22, 0x33];
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';
      const relativeLocation =
          '/Johnjulve/Domora/releases/download/v0.2.0/next.apk';
      const expectedNextUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/next.apk';

      final client = _FakeHttpClient((request) async {
        expect(request.followRedirects, isFalse);
        if (request.url.toString() == startUrl) {
          return _streamedBytesResponse(
            const [],
            statusCode: 302,
            headers: const {'location': relativeLocation},
          );
        }
        expect(request.url.toString(), expectedNextUrl);
        return _streamedBytesResponse(
          [apkBytes],
          statusCode: 200,
          contentLength: apkBytes.length,
        );
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async =>
            OpenResult(type: ResultType.done, message: 'done'),
      );

      final outcome = await service.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-rel.apk',
      );

      expect(outcome.succeeded, isTrue);
      expect(client.recordedRequests, hasLength(2));
      expect(
        File(p.join(tempDir.path, 'domora_updates', 'domora-rel.apk'))
            .readAsBytesSync(),
        apkBytes,
      );
    });

    test(
        'accepts trusted protocol-relative redirect and rejects untrusted protocol-relative redirect',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x44, 0x55];
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';
      const trustedProtoRel =
          '//objects.githubusercontent.com/github-production-release-asset/123/domora.apk';
      const expectedTrustedUrl = 'https:$trustedProtoRel';

      final okClient = _FakeHttpClient((request) async {
        expect(request.followRedirects, isFalse);
        if (request.url.toString() == startUrl) {
          return _streamedBytesResponse(
            const [],
            statusCode: 302,
            headers: const {'location': trustedProtoRel},
          );
        }
        expect(request.url.toString(), expectedTrustedUrl);
        return _streamedBytesResponse(
          [apkBytes],
          statusCode: 200,
          contentLength: apkBytes.length,
        );
      });

      final okService = AppUpdateService(
        httpClient: okClient,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async =>
            OpenResult(type: ResultType.done, message: 'done'),
      );

      final okOutcome = await okService.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-proto-ok.apk',
      );
      expect(okOutcome.succeeded, isTrue);
      expect(okClient.recordedRequests, hasLength(2));

      var evilOpenCalled = false;
      final badClient = _FakeHttpClient((request) async {
        if (request.url.toString() != startUrl) {
          fail('Must not follow untrusted protocol-relative redirect: ${request.url}');
        }
        return _streamedBytesResponse(
          const [],
          statusCode: 302,
          headers: const {'location': '//evil.com/domora.apk'},
        );
      });

      final badService = AppUpdateService(
        httpClient: badClient,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          evilOpenCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final badOutcome = await badService.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-proto-bad.apk',
      );
      expect(badOutcome.succeeded, isFalse);
      expect(badOutcome.errorMessage, contains('untrusted'));
      expect(badOutcome.filePath, isNull);
      expect(evilOpenCalled, isFalse);
      expect(badClient.recordedRequests, hasLength(1));
    });

    test(
        'returns clean error on malformed Location header without calling openFile',
        () async {
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';
      var openFileCalled = false;

      final client = _FakeHttpClient((request) async {
        return _streamedBytesResponse(
          const [],
          statusCode: 302,
          headers: const {'location': 'http://[::1'},
        );
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        startUrl,
        fileName: 'domora-malformed-redirect.apk',
      );

      expect(outcome.succeeded, isFalse);
      expect(outcome.errorMessage, contains('invalid URL'));
      expect(outcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      expect(client.recordedRequests, hasLength(1));
    });

    test('handles non-302 redirect status codes (301, 303, 307, 308) cleanly',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x66, 0x77];
      const startUrl =
          'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/domora.apk';
      const redirectUrl =
          'https://objects.githubusercontent.com/github-production-release-asset/123/domora.apk';

      for (final statusCode in [301, 303, 307, 308]) {
        final client = _FakeHttpClient((request) async {
          expect(request.followRedirects, isFalse, reason: 'status $statusCode');
          if (request.url.toString() == startUrl) {
            return _streamedBytesResponse(
              const [],
              statusCode: statusCode,
              headers: const {'location': redirectUrl},
            );
          }
          expect(request.url.toString(), redirectUrl, reason: 'status $statusCode');
          return _streamedBytesResponse(
            [apkBytes],
            statusCode: 200,
            contentLength: apkBytes.length,
          );
        });

        final service = AppUpdateService(
          httpClient: client,
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async =>
              OpenResult(type: ResultType.done, message: 'done'),
        );

        final outcome = await service.downloadAndInstallApk(
          startUrl,
          fileName: 'domora-$statusCode.apk',
        );

        expect(outcome.succeeded, isTrue, reason: 'status $statusCode');
        expect(client.recordedRequests, hasLength(2), reason: 'status $statusCode');
      }
    });

    test('succeeds at exact _maxRedirects boundary (5 redirects ending in 200 OK)',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x88, 0x99];
      var hop = 0;

      final client = _FakeHttpClient((request) async {
        expect(request.followRedirects, isFalse);
        if (hop < 5) {
          hop++;
          return _streamedBytesResponse(
            const [],
            statusCode: 302,
            headers: {
              'location':
                  'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/hop$hop.apk',
            },
          );
        }
        return _streamedBytesResponse(
          [apkBytes],
          statusCode: 200,
          contentLength: apkBytes.length,
        );
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async =>
            OpenResult(type: ResultType.done, message: 'done'),
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.2.0/hop0.apk',
        fileName: 'domora-max-hops.apk',
      );

      expect(outcome.succeeded, isTrue);
      // 1 initial request + 5 redirects = 6 total requests
      expect(client.recordedRequests, hasLength(6));
    });

    test('untrusted URL rejection does not create domora_updates directory',
        () async {
      final updatesDir = Directory(p.join(tempDir.path, 'domora_updates'));
      expect(updatesDir.existsSync(), isFalse);

      final service = AppUpdateService(
        httpClient: _FakeHttpClient((_) async {
          fail('HTTP must not be called for untrusted URL');
        }),
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          fail('openFile must not be called for untrusted URL');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        'https://evil.com/domora.apk',
      );

      expect(outcome.succeeded, isFalse);
      expect(updatesDir.existsSync(), isFalse);
    });

    test(
        'streams valid PK APK chunks, reports progress, sanitizes fileName, verifies bytes, and calls openFile',
        () async {
      final chunk1 = <int>[0x50, 0x4B, 0x03, 0x04, 0x14, 0x00];
      final chunk2 = <int>[0x08, 0x00, 0x08, 0x00, 0xAA, 0xBB];
      final expectedBytes = [...chunk1, ...chunk2];

      final client = _FakeHttpClient((request) async {
        expect(request.method, 'GET');
        expect(request.headers['Accept'], 'application/octet-stream');
        expect(request.headers['User-Agent'], 'Domora-App');
        return _streamedBytesResponse(
          [chunk1, chunk2],
          statusCode: 200,
          contentLength: expectedBytes.length,
        );
      });

      String? openedPath;
      String? openedType;
      final progressEvents = <ApkDownloadProgress>[];

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openedPath = filePath;
          openedType = type;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0-alpha.15/app.apk',
        fileName: '../../evil.apk',
        onProgress: progressEvents.add,
      );

      final expectedPath = p.join(tempDir.path, 'domora_updates', 'evil.apk');
      expect(outcome.succeeded, isTrue);
      expect(outcome.isPermissionDenied, isFalse);
      expect(outcome.errorMessage, isNull);
      expect(outcome.filePath, expectedPath);

      expect(openedPath, expectedPath);
      expect(openedType, 'application/vnd.android.package-archive');

      final savedFile = File(expectedPath);
      expect(savedFile.existsSync(), isTrue);
      expect(savedFile.readAsBytesSync(), expectedBytes);

      expect(progressEvents, hasLength(2));
      expect(progressEvents[0].receivedBytes, chunk1.length);
      expect(progressEvents[0].totalBytes, expectedBytes.length);
      expect(progressEvents[0].fraction, closeTo(0.5, 0.001));
      expect(progressEvents[1].receivedBytes, expectedBytes.length);
      expect(progressEvents[1].fraction, 1.0);
      expect(client.wasClosed, isFalse);
    });

    test('rejects HTML error page on HTTP 200 and deletes temp file', () async {
      final htmlBytes = utf8.encode('<html><body>Not an APK</body></html>');
      var openFileCalled = false;

      final client = _FakeHttpClient(
        (_) async => _streamedBytesResponse(
          [htmlBytes],
          statusCode: 200,
          contentLength: htmlBytes.length,
        ),
      );

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/fake.apk',
        fileName: 'domora-bad.apk',
      );

      final targetFile =
          File(p.join(tempDir.path, 'domora_updates', 'domora-bad.apk'));
      expect(outcome.succeeded, isFalse);
      expect(outcome.errorMessage, isNotNull);
      expect(outcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      expect(targetFile.existsSync(), isFalse);
    });

    test('rejects truncated download and deletes temp file', () async {
      final partialBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x01, 0x02];
      var openFileCalled = false;

      final client = _FakeHttpClient(
        (_) async => _streamedBytesResponse(
          [partialBytes],
          statusCode: 200,
          contentLength: 1024,
        ),
      );

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/truncated.apk',
        fileName: 'domora-truncated.apk',
      );

      final targetFile =
          File(p.join(tempDir.path, 'domora_updates', 'domora-truncated.apk'));
      expect(outcome.succeeded, isFalse);
      expect(outcome.errorMessage, contains('incomplete'));
      expect(outcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      expect(targetFile.existsSync(), isFalse);
    });

    test('rejects HTTP 404 and 500 without leaving any corrupt file', () async {
      for (final status in [404, 500]) {
        var openFileCalled = false;
        final client = _FakeHttpClient(
          (_) async => _streamedBytesResponse(
            [utf8.encode('error')],
            statusCode: status,
          ),
        );

        final service = AppUpdateService(
          httpClient: client,
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async {
            openFileCalled = true;
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );

        final fileName = 'domora-http-$status.apk';
        final outcome = await service.downloadAndInstallApk(
          'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/$fileName',
          fileName: fileName,
        );

        final targetFile =
            File(p.join(tempDir.path, 'domora_updates', fileName));
        expect(outcome.succeeded, isFalse);
        expect(outcome.errorMessage, contains('$status'));
        expect(outcome.filePath, isNull);
        expect(openFileCalled, isFalse);
        expect(targetFile.existsSync(), isFalse);
      }
    });

    test(
        'maps ResultType.permissionDenied cleanly and keeps the valid downloaded APK',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x11, 0x22, 0x33, 0x44];
      final client = _FakeHttpClient(
        (_) async => _streamedBytesResponse(
          [apkBytes],
          statusCode: 200,
          contentLength: apkBytes.length,
        ),
      );

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async => OpenResult(
          type: ResultType.permissionDenied,
          message: 'Permission denied',
        ),
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/domora.apk',
        fileName: 'domora-perm.apk',
      );

      final expectedPath =
          p.join(tempDir.path, 'domora_updates', 'domora-perm.apk');
      expect(outcome.succeeded, isFalse);
      expect(outcome.isPermissionDenied, isTrue);
      expect(outcome.filePath, expectedPath);
      expect(outcome.errorMessage, contains('Install unknown apps'));
      expect(File(expectedPath).existsSync(), isTrue);
      expect(File(expectedPath).readAsBytesSync(), apkBytes);
    });

    test(
        'maps ResultType.noAppToOpen and thrown openFile exceptions cleanly without deleting valid APK',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, 0x55, 0x66];

      final noAppService = AppUpdateService(
        httpClient: _FakeHttpClient(
          (_) async => _streamedBytesResponse(
            [apkBytes],
            statusCode: 200,
            contentLength: apkBytes.length,
          ),
        ),
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async => OpenResult(
          type: ResultType.noAppToOpen,
          message: 'No APP found',
        ),
      );

      final noAppOutcome = await noAppService.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/domora.apk',
        fileName: 'domora-noapp.apk',
      );
      final noAppPath =
          p.join(tempDir.path, 'domora_updates', 'domora-noapp.apk');
      expect(noAppOutcome.succeeded, isFalse);
      expect(noAppOutcome.isPermissionDenied, isFalse);
      expect(noAppOutcome.filePath, noAppPath);
      expect(noAppOutcome.errorMessage, contains('View Release'));
      expect(File(noAppPath).existsSync(), isTrue);

      final throwingService = AppUpdateService(
        httpClient: _FakeHttpClient(
          (_) async => _streamedBytesResponse(
            [apkBytes],
            statusCode: 200,
            contentLength: apkBytes.length,
          ),
        ),
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async =>
            throw StateError('Installer crash'),
      );

      final thrownOutcome = await throwingService.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/domora.apk',
        fileName: 'domora-throw.apk',
      );
      final thrownPath =
          p.join(tempDir.path, 'domora_updates', 'domora-throw.apk');
      expect(thrownOutcome.succeeded, isFalse);
      expect(thrownOutcome.isPermissionDenied, isFalse);
      expect(thrownOutcome.filePath, thrownPath);
      expect(thrownOutcome.errorMessage, contains('Copy Link'));
      expect(File(thrownPath).existsSync(), isTrue);
    });

    test(
        'enforces total downloadTimeout when stream stalls mid-body and deletes partial file',
        () async {
      var openFileCalled = false;
      final controller = StreamController<List<int>>();
      addTearDown(controller.close);

      final client = _FakeHttpClient((_) async {
        // Emit a valid initial PK chunk, then stall past downloadTimeout
        Future<void>.delayed(const Duration(milliseconds: 20), () {
          if (!controller.isClosed) {
            controller.add(<int>[0x50, 0x4B, 0x03, 0x04]);
          }
        });
        return http.StreamedResponse(
          controller.stream,
          200,
          contentLength: 1000,
        );
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        downloadTimeout: const Duration(milliseconds: 90),
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final stopwatch = Stopwatch()..start();
      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/stalled.apk',
        fileName: 'domora-stalled.apk',
      );
      stopwatch.stop();

      final targetFile =
          File(p.join(tempDir.path, 'domora_updates', 'domora-stalled.apk'));
      expect(outcome.succeeded, isFalse);
      expect(outcome.errorMessage, contains('timed out'));
      expect(outcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      expect(targetFile.existsSync(), isFalse);
      expect(stopwatch.elapsedMilliseconds, lessThan(400));
    });

    test('deletes partial temp file on mid-stream HTTP error after valid PK chunk',
        () async {
      var openFileCalled = false;
      final client = _FakeHttpClient((_) async {
        final stream = Stream<List<int>>.multi((controller) {
          controller.add(<int>[0x50, 0x4B, 0x03, 0x04, 0x01, 0x02]);
          controller.addError(const SocketException('Connection reset'));
          controller.close();
        });
        return http.StreamedResponse(stream, 200, contentLength: 2048);
      });

      final service = AppUpdateService(
        httpClient: client,
        tempDirProvider: () async => tempDir,
        openFile: (filePath, {type}) async {
          openFileCalled = true;
          return OpenResult(type: ResultType.done, message: 'done');
        },
      );

      final outcome = await service.downloadAndInstallApk(
        'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/reset.apk',
        fileName: 'domora-reset.apk',
      );

      final targetFile =
          File(p.join(tempDir.path, 'domora_updates', 'domora-reset.apk'));
      expect(outcome.succeeded, isFalse);
      expect(outcome.filePath, isNull);
      expect(openFileCalled, isFalse);
      expect(targetFile.existsSync(), isFalse);
    });

    test('rejects 0-byte and 1-byte HTTP 200 responses and deletes temp file',
        () async {
      for (final entry in <(String, List<List<int>>)>[
        ('empty.apk', const []),
        ('one-byte.apk', const [
          [0x50],
        ]),
      ]) {
        var openFileCalled = false;
        final client = _FakeHttpClient(
          (_) async => _streamedBytesResponse(entry.$2, statusCode: 200),
        );

        final service = AppUpdateService(
          httpClient: client,
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async {
            openFileCalled = true;
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );

        final outcome = await service.downloadAndInstallApk(
          'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/${entry.$1}',
          fileName: entry.$1,
        );

        final targetFile =
            File(p.join(tempDir.path, 'domora_updates', entry.$1));
        expect(outcome.succeeded, isFalse, reason: entry.$1);
        expect(outcome.filePath, isNull, reason: entry.$1);
        expect(openFileCalled, isFalse, reason: entry.$1);
        expect(targetFile.existsSync(), isFalse, reason: entry.$1);
      }
    });

    test('sanitizes tricky fileName inputs including backslashes and empty stems',
        () async {
      final apkBytes = <int>[0x50, 0x4B, 0x03, 0x04];
      final cases = <(String?, String)>[
        (null, 'domora-update.apk'),
        ('', 'domora-update.apk'),
        ('..', 'domora-update.apk'),
        ('...apk', 'domora-update.apk'),
        (r'..\..\win.apk', 'win.apk'),
      ];

      for (final (rawName, expectedName) in cases) {
        String? openedPath;
        final service = AppUpdateService(
          httpClient: _FakeHttpClient(
            (_) async => _streamedBytesResponse(
              [apkBytes],
              statusCode: 200,
              contentLength: apkBytes.length,
            ),
          ),
          tempDirProvider: () async => tempDir,
          openFile: (filePath, {type}) async {
            openedPath = filePath;
            return OpenResult(type: ResultType.done, message: 'done');
          },
        );

        final outcome = await service.downloadAndInstallApk(
          'https://github.com/Johnjulve/Domora/releases/download/v0.1.0/domora.apk',
          fileName: rawName,
        );

        final expectedPath =
            p.join(tempDir.path, 'domora_updates', expectedName);
        expect(outcome.succeeded, isTrue, reason: 'rawName=$rawName');
        expect(outcome.filePath, expectedPath, reason: 'rawName=$rawName');
        expect(openedPath, expectedPath, reason: 'rawName=$rawName');
        expect(File(expectedPath).existsSync(), isTrue);
      }
    });
  });

  group('appUpdateServiceProvider', () {
    test('returns default AppUpdateService and supports overrides', () async {
      final defaultContainer = ProviderContainer();
      addTearDown(defaultContainer.dispose);
      expect(
        defaultContainer.read(appUpdateServiceProvider),
        isA<AppUpdateService>(),
      );

      final customClient = _FakeHttpClient(
        (_) async => _jsonResponse({
          'tag_name': 'v0.1.0-alpha.14',
          'html_url': 'https://github.com/Johnjulve/Domora/releases',
          'draft': false,
          'prerelease': false,
          'assets': [],
        }),
      );
      final overrideService = AppUpdateService(
        httpClient: customClient,
        currentVersion: '0.1.0',
        currentReleaseChannel: '',
      );

      final overrideContainer = ProviderContainer(
        overrides: [
          appUpdateServiceProvider.overrideWithValue(overrideService),
        ],
      );
      addTearDown(overrideContainer.dispose);

      expect(
        overrideContainer.read(appUpdateServiceProvider),
        same(overrideService),
      );
      final result =
          await overrideContainer.read(appUpdateServiceProvider).checkForUpdates();
      expect(result.status, UpdateCheckStatus.upToDate);
    });
  });
}
