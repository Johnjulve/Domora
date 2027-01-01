import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/app_constants.dart';

/// Signature for opening a local file via the platform installer/handler.
typedef OpenApkFile = Future<OpenResult> Function(String filePath, {String? type});

/// Metadata for a downloadable `.apk` asset attached to a GitHub release.
class ApkAssetInfo {
  const ApkAssetInfo({
    required this.downloadUrl,
    required this.fileName,
    this.sizeBytes,
  });

  final String downloadUrl;
  final String fileName;
  final int? sizeBytes;
}

/// Parsed GitHub release information relevant to in-app update flows.
class ReleaseUpdateInfo {
  const ReleaseUpdateInfo({
    required this.tagName,
    required this.htmlUrl,
    this.apkAsset,
    this.isPrerelease = false,
  });

  final String tagName;

  /// GitHub release page URL, always preserved separately from [apkAsset].
  final String htmlUrl;
  final ApkAssetInfo? apkAsset;
  final bool isPrerelease;

  String? get apkDownloadUrl => apkAsset?.downloadUrl;
  bool get hasApkAsset => apkAsset != null;
}

/// Outcome category for [AppUpdateService.checkForUpdates].
enum UpdateCheckStatus {
  updateAvailable,
  upToDate,
  noReleasesFound,
  error,
}

/// Result returned by [AppUpdateService.checkForUpdates].
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.message,
    this.release,
  });

  final UpdateCheckStatus status;
  final String message;
  final ReleaseUpdateInfo? release;

  bool get hasUpdate =>
      status == UpdateCheckStatus.updateAvailable && release != null;
}

/// Streaming progress snapshot reported during APK downloads.
class ApkDownloadProgress {
  const ApkDownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
  });

  final int receivedBytes;
  final int? totalBytes;

  /// Download progress in `[0.0, 1.0]`, or `null` when total size is unknown.
  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0);
  }
}

/// Result of downloading and launching an Android APK installer.
class ApkInstallOutcome {
  const ApkInstallOutcome({
    required this.succeeded,
    this.filePath,
    this.errorMessage,
    this.isPermissionDenied = false,
  });

  final bool succeeded;
  final String? filePath;
  final String? errorMessage;
  final bool isPermissionDenied;
}

/// Checks GitHub Releases for newer Domora versions and installs APK updates.
class AppUpdateService {
  AppUpdateService({
    http.Client? httpClient,
    OpenApkFile? openFile,
    Future<Directory> Function()? tempDirProvider,
    this.currentVersion = AppConstants.appVersion,
    this.currentReleaseChannel = AppConstants.appReleaseChannel,
    this.repositoryOwner = 'Johnjulve',
    this.repositoryName = 'Domora',
    this.checkTimeout = const Duration(seconds: 8),
    this.downloadTimeout = const Duration(minutes: 3),
  })  : _openFile = openFile ?? _defaultOpenFile,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _injectedHttpClient = httpClient;

  static const String _userAgent = 'Domora-App';
  static const String _githubAcceptHeader = 'application/vnd.github.v3+json';
  static const String _apkMimeType = 'application/vnd.android.package-archive';
  static const String updatesDirName = 'domora_updates';
  static const String _fallbackApkFileName = 'domora-update.apk';
  static const int _maxSanitizedFileNameLength = 120;
  static const int _maxRedirects = 5;

  /// Exact HTTPS hosts allowed for GitHub release pages (`html_url`).
  static const Set<String> allowedReleasePageHosts = <String>{
    'github.com',
  };

  /// Exact HTTPS hosts allowed for APK downloads and redirects.
  static const Set<String> allowedApkDownloadHosts = <String>{
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  static const Set<int> _redirectStatusCodes = <int>{
    301,
    302,
    303,
    307,
    308,
  };

  final http.Client? _injectedHttpClient;
  final OpenApkFile _openFile;
  final Future<Directory> Function() _tempDirProvider;

  final String currentVersion;
  final String currentReleaseChannel;
  final String repositoryOwner;
  final String repositoryName;
  final Duration checkTimeout;
  final Duration downloadTimeout;

  static Future<OpenResult> _defaultOpenFile(String filePath, {String? type}) {
    return OpenFilex.open(filePath, type: type);
  }

  /// Returns `true` when [rawUrl] is a valid `http` or `https` URL with a host.
  static bool isValidHttpUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Returns `true` when [rawUrl] is an HTTPS URL with no userInfo pointing to
  /// an exact host in [allowedReleasePageHosts].
  static bool isTrustedReleasePageUrl(String rawUrl) {
    return _isTrustedHttpsUrl(rawUrl, allowedReleasePageHosts);
  }

  /// Returns `true` when [rawUrl] is an HTTPS URL with no userInfo pointing to
  /// an exact host in [allowedApkDownloadHosts].
  static bool isTrustedApkDownloadUrl(String rawUrl) {
    return _isTrustedHttpsUrl(rawUrl, allowedApkDownloadHosts);
  }

  static bool _isTrustedHttpsUrl(String rawUrl, Set<String> allowedHosts) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    if (uri.host.isEmpty) return false;
    if (uri.userInfo.isNotEmpty) return false;
    return allowedHosts.contains(uri.host.toLowerCase());
  }

  /// Extracts the first valid `.apk` asset from a GitHub release JSON object.
  static ApkAssetInfo? extractApkAsset(Map<String, dynamic> releaseData) {
    final rawAssets = releaseData['assets'];
    if (rawAssets is! List) return null;

    for (final item in rawAssets) {
      if (item is! Map) continue;

      final rawName = item['name'];
      final rawUrl = item['browser_download_url'];
      if (rawName is! String || rawUrl is! String) continue;

      final fileName = rawName.trim();
      final downloadUrl = rawUrl.trim();
      if (!fileName.toLowerCase().endsWith('.apk')) continue;
      if (!isTrustedApkDownloadUrl(downloadUrl)) continue;

      final rawSize = item['size'];
      final sizeBytes = rawSize is num && rawSize >= 0 ? rawSize.toInt() : null;

      return ApkAssetInfo(
        downloadUrl: downloadUrl,
        fileName: fileName,
        sizeBytes: sizeBytes,
      );
    }

    return null;
  }

  /// Returns `true` if [remoteTag] represents a strictly newer SemVer release
  /// than [currentVersion] + [currentReleaseChannel].
  static bool isTagNewer(
    String remoteTag, {
    String currentVersion = AppConstants.appVersion,
    String currentReleaseChannel = AppConstants.appReleaseChannel,
  }) {
    final remote = _ParsedReleaseVersion.tryParse(remoteTag);
    final currentTag = _combineVersionTag(currentVersion, currentReleaseChannel);
    final current = _ParsedReleaseVersion.tryParse(currentTag);
    if (remote == null || current == null) return false;
    return remote.compareTo(current) > 0;
  }

  /// Queries GitHub Releases and evaluates whether a newer version is available.
  Future<UpdateCheckResult> checkForUpdates() {
    return _withHttpClient((client) async {
      try {
        return await _checkForUpdatesWithClient(client);
      } on TimeoutException {
        return const UpdateCheckResult(
          status: UpdateCheckStatus.error,
          message: 'Update check timed out. Please try again.',
        );
      } catch (e) {
        return UpdateCheckResult(
          status: UpdateCheckStatus.error,
          message: 'Offline Sanctuary: Unable to connect ($e)',
        );
      }
    });
  }

  /// Downloads an APK from [apkUrl] into temporary storage and launches the
  /// Android package installer via `open_filex`.
  Future<ApkInstallOutcome> downloadAndInstallApk(
    String apkUrl, {
    String? fileName,
    void Function(ApkDownloadProgress progress)? onProgress,
  }) async {
    if (!isTrustedApkDownloadUrl(apkUrl)) {
      return const ApkInstallOutcome(
        succeeded: false,
        errorMessage:
            'Untrusted APK download URL. Only trusted HTTPS GitHub URLs are allowed. Please use View Release or Copy Link instead.',
      );
    }

    final targetFile = await _prepareTargetFile(fileName);
    if (targetFile == null) {
      return const ApkInstallOutcome(
        succeeded: false,
        errorMessage:
            'Unable to prepare temporary storage for the update. Please use View Release or Copy Link instead.',
      );
    }

    final downloadError = await _downloadVerifiedApk(
      Uri.parse(apkUrl.trim()),
      targetFile,
      onProgress: onProgress,
    );
    if (downloadError != null) {
      return ApkInstallOutcome(
        succeeded: false,
        errorMessage: downloadError,
      );
    }

    return _launchApkInstaller(targetFile.path);
  }

  Future<UpdateCheckResult> _checkForUpdatesWithClient(
    http.Client client,
  ) async {
    final latestResponse = await client
        .get(_latestReleaseUri, headers: _githubApiHeaders)
        .timeout(checkTimeout);

    if (latestResponse.statusCode != 200 && latestResponse.statusCode != 404) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.error,
        message: 'Update server responded with status ${latestResponse.statusCode}.',
      );
    }

    final candidates = <_ReleaseCandidate>[];
    if (latestResponse.statusCode == 200) {
      final latestCandidate = _parseSingleReleaseBody(latestResponse.body);
      if (latestCandidate == null) {
        return const UpdateCheckResult(
          status: UpdateCheckStatus.error,
          message: 'Received an invalid release payload from GitHub.',
        );
      }
      if (latestCandidate.candidate != null) {
        candidates.add(latestCandidate.candidate!);
      }
    }

    final shouldQueryReleaseList =
        latestResponse.statusCode == 404 || currentReleaseChannel.trim().isNotEmpty;

    if (shouldQueryReleaseList) {
      final listResult = await _fetchReleaseListCandidates(
        client,
        allowGracefulDegradation: candidates.isNotEmpty,
      );
      if (listResult.errorResult != null) {
        return listResult.errorResult!;
      }
      candidates.addAll(listResult.candidates);
    }

    if (candidates.isEmpty) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.noReleasesFound,
        message: 'No published releases found ($_currentDisplayTag).',
      );
    }

    final best = _selectHighestRelease(candidates);
    final isNewer = isTagNewer(
      best.info.tagName,
      currentVersion: currentVersion,
      currentReleaseChannel: currentReleaseChannel,
    );

    if (isNewer) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        message: 'New release available: ${best.info.tagName}',
        release: best.info,
      );
    }

    return UpdateCheckResult(
      status: UpdateCheckStatus.upToDate,
      message: 'Domora is up to date ($_currentDisplayTag)',
      release: best.info,
    );
  }

  Future<_ReleaseListFetchResult> _fetchReleaseListCandidates(
    http.Client client, {
    required bool allowGracefulDegradation,
  }) async {
    try {
      final listResponse = await client
          .get(_releasesListUri, headers: _githubApiHeaders)
          .timeout(checkTimeout);

      if (listResponse.statusCode == 404) {
        return const _ReleaseListFetchResult(candidates: []);
      }
      if (listResponse.statusCode != 200) {
        if (allowGracefulDegradation) {
          return const _ReleaseListFetchResult(candidates: []);
        }
        return _ReleaseListFetchResult(
          errorResult: UpdateCheckResult(
            status: UpdateCheckStatus.error,
            message:
                'Update server responded with status ${listResponse.statusCode}.',
          ),
        );
      }

      final decoded = jsonDecode(listResponse.body);
      if (decoded is! List) {
        if (allowGracefulDegradation) {
          return const _ReleaseListFetchResult(candidates: []);
        }
        return const _ReleaseListFetchResult(
          errorResult: UpdateCheckResult(
            status: UpdateCheckStatus.error,
            message: 'Received an invalid releases list from GitHub.',
          ),
        );
      }

      final parsed = <_ReleaseCandidate>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final candidate = _parseReleaseMap(Map<String, dynamic>.from(item));
        if (candidate != null) {
          parsed.add(candidate);
        }
      }
      return _ReleaseListFetchResult(candidates: parsed);
    } catch (e) {
      if (allowGracefulDegradation) {
        return const _ReleaseListFetchResult(candidates: []);
      }
      rethrow;
    }
  }

  _SingleReleaseParseOutcome? _parseSingleReleaseBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      return _SingleReleaseParseOutcome(
        candidate: _parseReleaseMap(Map<String, dynamic>.from(decoded)),
      );
    } catch (_) {
      return null;
    }
  }

  _ReleaseCandidate? _parseReleaseMap(Map<String, dynamic> data) {
    if (data['draft'] == true) return null;

    final rawTag = data['tag_name'];
    if (rawTag is! String) return null;

    final tagName = rawTag.trim();
    final version = _ParsedReleaseVersion.tryParse(tagName);
    if (version == null) return null;

    final rawHtmlUrl = data['html_url'];
    final htmlUrl =
        (rawHtmlUrl is String && isTrustedReleasePageUrl(rawHtmlUrl))
            ? rawHtmlUrl.trim()
            : _defaultReleasesHtmlUrl;

    return _ReleaseCandidate(
      version: version,
      info: ReleaseUpdateInfo(
        tagName: tagName,
        htmlUrl: htmlUrl,
        apkAsset: extractApkAsset(data),
        isPrerelease: data['prerelease'] == true,
      ),
    );
  }

  _ReleaseCandidate _selectHighestRelease(List<_ReleaseCandidate> candidates) {
    var best = candidates.first;
    for (final candidate in candidates.skip(1)) {
      final cmp = candidate.version.compareTo(best.version);
      if (cmp > 0 || (cmp == 0 && !best.info.hasApkAsset && candidate.info.hasApkAsset)) {
        best = candidate;
      }
    }
    return best;
  }

  Future<File?> _prepareTargetFile(String? fileName) async {
    try {
      final tempDir = await _tempDirProvider();
      final updatesDir = Directory(p.join(tempDir.path, updatesDirName));
      await updatesDir.create(recursive: true);
      final safeName = _sanitizeApkFileName(fileName);
      return File(p.join(updatesDir.path, safeName));
    } catch (_) {
      return null;
    }
  }

  Future<String?> _downloadVerifiedApk(
    Uri apkUri,
    File targetFile, {
    void Function(ApkDownloadProgress progress)? onProgress,
  }) {
    return _withHttpClient((client) async {
      final deadline = DateTime.now().add(downloadTimeout);
      var currentUri = apkUri;
      var redirectCount = 0;

      while (true) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          return 'APK download timed out. Please try again or use View Release / Copy Link.';
        }

        final request = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['Accept'] = 'application/octet-stream'
          ..headers['User-Agent'] = _userAgent;

        final http.StreamedResponse response;
        try {
          response = await client.send(request).timeout(remaining);
        } on TimeoutException {
          return 'APK download timed out. Please try again or use View Release / Copy Link.';
        } catch (_) {
          return 'Could not connect to download the APK. Please try again or use View Release / Copy Link.';
        }

        if (_redirectStatusCodes.contains(response.statusCode)) {
          await _cancelStreamSafely(response.stream);

          if (redirectCount >= _maxRedirects) {
            return 'APK download failed after too many redirects. Please use View Release or Copy Link instead.';
          }

          final rawLocation = _headerValue(response.headers, 'location');
          if (rawLocation == null || rawLocation.trim().isEmpty) {
            return 'APK download redirect was missing a Location header. Please use View Release or Copy Link instead.';
          }

          final Uri nextUri;
          try {
            nextUri = currentUri.resolve(rawLocation.trim());
          } on FormatException {
            return 'APK download redirected to an invalid URL. Only trusted HTTPS GitHub URLs are allowed.';
          }

          if (!isTrustedApkDownloadUrl(nextUri.toString())) {
            return 'APK download redirected to an untrusted URL. Only trusted HTTPS GitHub URLs are allowed.';
          }

          currentUri = nextUri;
          redirectCount++;
          continue;
        }

        if (response.statusCode != 200) {
          await _cancelStreamSafely(response.stream);
          return 'Download failed (HTTP ${response.statusCode}). Please use View Release or Copy Link instead.';
        }

        return _writeAndVerifyApkStream(
          response,
          targetFile,
          deadline: deadline,
          onProgress: onProgress,
        );
      }
    });
  }

  static String? _headerValue(Map<String, String> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) {
        return entry.value;
      }
    }
    return null;
  }

  Future<String?> _writeAndVerifyApkStream(
    http.StreamedResponse response,
    File targetFile, {
    required DateTime deadline,
    void Function(ApkDownloadProgress progress)? onProgress,
  }) async {
    final expectedBytes =
        (response.contentLength != null && response.contentLength! > 0)
            ? response.contentLength
            : null;
    final headerBytes = <int>[];
    var receivedBytes = 0;
    var verified = false;
    StreamIterator<List<int>>? iterator;
    IOSink? sink;

    try {
      sink = targetFile.openWrite();
      sink.done.ignore();
      iterator = StreamIterator<List<int>>(response.stream);

      while (true) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          throw TimeoutException('APK download timed out.');
        }

        final hasNext = await iterator.moveNext().timeout(remaining);
        if (!hasNext) break;

        final chunk = iterator.current;
        if (chunk.isEmpty) continue;

        for (final byte in chunk) {
          if (headerBytes.length >= 2) break;
          headerBytes.add(byte);
        }
        if (headerBytes.length >= 2 && !_hasZipMagicHeader(headerBytes)) {
          return 'Downloaded file is not a valid APK package. Please use View Release or Copy Link instead.';
        }

        sink.add(chunk);
        receivedBytes += chunk.length;
        onProgress?.call(
          ApkDownloadProgress(
            receivedBytes: receivedBytes,
            totalBytes: expectedBytes,
          ),
        );
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (receivedBytes == 0) {
        return 'Downloaded APK file was empty. Please retry or use View Release / Copy Link.';
      }
      if (!_hasZipMagicHeader(headerBytes)) {
        return 'Downloaded file is not a valid APK package. Please use View Release or Copy Link instead.';
      }
      if (expectedBytes != null && receivedBytes != expectedBytes) {
        return 'APK download was incomplete ($receivedBytes of $expectedBytes bytes). Please retry or use View Release.';
      }

      verified = true;
      return null;
    } on TimeoutException {
      return 'APK download timed out. Please try again or use View Release / Copy Link.';
    } catch (_) {
      return 'APK download failed unexpectedly. Please retry or use View Release / Copy Link.';
    } finally {
      if (iterator != null) {
        try {
          await iterator.cancel();
        } catch (_) {}
      }
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (!verified) {
        await _safeDelete(targetFile);
      }
    }
  }

  Future<ApkInstallOutcome> _launchApkInstaller(String filePath) async {
    final OpenResult result;
    try {
      result = await _openFile(filePath, type: _apkMimeType);
    } catch (_) {
      return ApkInstallOutcome(
        succeeded: false,
        filePath: filePath,
        errorMessage:
            'APK downloaded, but the installer could not be launched. Please use View Release or Copy Link instead.',
      );
    }

    switch (result.type) {
      case ResultType.done:
        return ApkInstallOutcome(
          succeeded: true,
          filePath: filePath,
        );
      case ResultType.permissionDenied:
        return ApkInstallOutcome(
          succeeded: false,
          filePath: filePath,
          isPermissionDenied: true,
          errorMessage:
              'Install permission required: enable "Install unknown apps" for Domora in Android Settings and try again, or use View Release.',
        );
      case ResultType.noAppToOpen:
        return ApkInstallOutcome(
          succeeded: false,
          filePath: filePath,
          errorMessage:
              'No package installer is available to open this APK. Please use View Release or Copy Link instead.',
        );
      case ResultType.fileNotFound:
        return ApkInstallOutcome(
          succeeded: false,
          filePath: filePath,
          errorMessage:
              'Downloaded APK could not be found by the installer. Please retry or use View Release / Copy Link.',
        );
      case ResultType.error:
        final detail = result.message.trim();
        final reason = detail.isNotEmpty ? ' ($detail)' : '';
        return ApkInstallOutcome(
          succeeded: false,
          filePath: filePath,
          errorMessage:
              'Could not launch the APK installer$reason. Please use View Release or Copy Link instead.',
        );
    }
  }

  Future<T> _withHttpClient<T>(
    Future<T> Function(http.Client client) action,
  ) async {
    final injected = _injectedHttpClient;
    final client = injected ?? http.Client();
    try {
      return await action(client);
    } finally {
      if (injected == null) {
        client.close();
      }
    }
  }

  static Future<void> _cancelStreamSafely(Stream<List<int>> stream) async {
    try {
      final subscription = stream.listen((_) {}, onError: (_) {});
      await subscription.cancel();
    } catch (_) {}
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static bool _hasZipMagicHeader(List<int> bytes) {
    return bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  }

  static String _sanitizeApkFileName(String? rawFileName) {
    if (rawFileName == null || rawFileName.trim().isEmpty) {
      return _fallbackApkFileName;
    }

    final segments = rawFileName
        .trim()
        .split(RegExp(r'[/\\]+'))
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) return _fallbackApkFileName;

    var cleaned = segments.last
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '.');

    final hasApkSuffix = cleaned.toLowerCase().endsWith('.apk');
    final suffix = hasApkSuffix ? cleaned.substring(cleaned.length - 4) : '.apk';
    final rawStem =
        hasApkSuffix ? cleaned.substring(0, cleaned.length - 4) : cleaned;
    final stem = rawStem
        .replaceFirst(RegExp(r'^[._-]+'), '')
        .replaceFirst(RegExp(r'[._-]+$'), '');
    if (stem.isEmpty) return _fallbackApkFileName;

    cleaned = '$stem$suffix';

    if (cleaned.length > _maxSanitizedFileNameLength) {
      const maxStemLength = _maxSanitizedFileNameLength - 4;
      final truncatedStem = stem.substring(0, maxStemLength);
      cleaned = '$truncatedStem$suffix';
    }

    return cleaned;
  }

  static String _combineVersionTag(String version, String releaseChannel) {
    final trimmedVersion = version.trim();
    final trimmedChannel = releaseChannel.trim();
    if (trimmedVersion.isEmpty) return '';

    final plusIndex = trimmedVersion.indexOf('+');
    final basePart =
        plusIndex >= 0 ? trimmedVersion.substring(0, plusIndex) : trimmedVersion;
    final buildPart = plusIndex >= 0 ? trimmedVersion.substring(plusIndex) : '';

    if (trimmedChannel.isEmpty || basePart.contains('-')) {
      return trimmedVersion;
    }
    final normalizedChannel = trimmedChannel.replaceFirst(RegExp(r'^-+'), '');
    if (normalizedChannel.isEmpty) return trimmedVersion;
    return '$basePart-$normalizedChannel$buildPart';
  }

  Map<String, String> get _githubApiHeaders => const {
        'Accept': _githubAcceptHeader,
        'User-Agent': _userAgent,
      };

  Uri get _latestReleaseUri => Uri.parse(
        'https://api.github.com/repos/$repositoryOwner/$repositoryName/releases/latest',
      );

  Uri get _releasesListUri => Uri.parse(
        'https://api.github.com/repos/$repositoryOwner/$repositoryName/releases?per_page=10',
      );

  String get _defaultReleasesHtmlUrl =>
      'https://github.com/$repositoryOwner/$repositoryName/releases';

  String get _currentDisplayTag {
    final combined = _combineVersionTag(currentVersion, currentReleaseChannel);
    if (combined.isEmpty) return AppConstants.fullVersionTag;
    return combined.startsWith('v') || combined.startsWith('V')
        ? combined
        : 'v$combined';
  }
}

class _ReleaseCandidate {
  const _ReleaseCandidate({
    required this.version,
    required this.info,
  });

  final _ParsedReleaseVersion version;
  final ReleaseUpdateInfo info;
}

class _SingleReleaseParseOutcome {
  const _SingleReleaseParseOutcome({this.candidate});

  final _ReleaseCandidate? candidate;
}

class _ReleaseListFetchResult {
  const _ReleaseListFetchResult({
    this.candidates = const [],
    this.errorResult,
  });

  final List<_ReleaseCandidate> candidates;
  final UpdateCheckResult? errorResult;
}

class _ParsedReleaseVersion implements Comparable<_ParsedReleaseVersion> {
  const _ParsedReleaseVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.prereleaseTier,
    this.prereleaseNumber,
  });

  static final RegExp _versionPattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:-([A-Za-z]+)(?:\.?(\d+))?)?(?:\+[0-9A-Za-z.-]+)?$',
  );

  final int major;
  final int minor;
  final int patch;
  final String? prereleaseTier;
  final int? prereleaseNumber;

  static _ParsedReleaseVersion? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final match = _versionPattern.firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    if (major == null || minor == null || patch == null) return null;

    final rawTier = match.group(4);
    final rawNumber = match.group(5);
    final prereleaseNumber = rawNumber != null ? int.tryParse(rawNumber) : null;
    if (rawNumber != null && prereleaseNumber == null) return null;

    return _ParsedReleaseVersion(
      major: major,
      minor: minor,
      patch: patch,
      prereleaseTier: rawTier?.toLowerCase(),
      prereleaseNumber: prereleaseNumber,
    );
  }

  @override
  int compareTo(_ParsedReleaseVersion other) {
    final majorCmp = major.compareTo(other.major);
    if (majorCmp != 0) return majorCmp;

    final minorCmp = minor.compareTo(other.minor);
    if (minorCmp != 0) return minorCmp;

    final patchCmp = patch.compareTo(other.patch);
    if (patchCmp != 0) return patchCmp;

    final thisStable = prereleaseTier == null;
    final otherStable = other.prereleaseTier == null;
    if (thisStable && otherStable) return 0;
    if (thisStable) return 1;
    if (otherStable) return -1;

    final thisRank = _tierRank(prereleaseTier!);
    final otherRank = _tierRank(other.prereleaseTier!);
    if (thisRank != otherRank) return thisRank.compareTo(otherRank);

    final tierCmp = prereleaseTier!.compareTo(other.prereleaseTier!);
    if (tierCmp != 0) return tierCmp;

    return (prereleaseNumber ?? -1).compareTo(other.prereleaseNumber ?? -1);
  }

  static int _tierRank(String tier) {
    switch (tier) {
      case 'alpha':
        return 1;
      case 'beta':
        return 2;
      case 'rc':
        return 3;
      default:
        return 0;
    }
  }
}

/// Riverpod provider exposing [AppUpdateService].
final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(),
);
