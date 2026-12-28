import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/providers/database_providers.dart';
import '../../../core/services/backup_crypto_service.dart';
import '../../../core/services/google_auth_service.dart';
import '../domain/backup_manifest.dart';
import '../domain/backup_repository.dart';

/// Categorized error codes for Google Drive `appDataFolder` backup operations.
enum GoogleDriveBackupErrorCode {
  notAuthenticated,
  unauthorized,
  notFound,
  networkError,
  apiError,
  invalidBackup,
}

/// Exception thrown when a Google Drive cloud backup or restore operation fails.
class GoogleDriveBackupException implements Exception {
  final GoogleDriveBackupErrorCode code;
  final String message;
  final int? statusCode;

  const GoogleDriveBackupException(
    this.code,
    this.message, {
    this.statusCode,
  });

  @override
  String toString() {
    final statusSuffix = statusCode != null ? ' (HTTP $statusCode)' : '';
    return 'GoogleDriveBackupException(${code.name}$statusSuffix): $message';
  }
}

/// Metadata describing an encrypted Domora backup file stored in Google Drive `appDataFolder`.
class CloudBackupMetadata {
  final String fileId;
  final String fileName;
  final DateTime? modifiedTime;
  final int? sizeBytes;

  const CloudBackupMetadata({
    required this.fileId,
    required this.fileName,
    this.modifiedTime,
    this.sizeBytes,
  });

  factory CloudBackupMetadata.fromDriveJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw const GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.apiError,
        'Google Drive response is missing a valid file ID.',
      );
    }

    final name = json['name'] as String? ?? GoogleDriveBackupService.backupFileName;
    final modifiedRaw = json['modifiedTime'];
    final modifiedTime = modifiedRaw is String ? DateTime.tryParse(modifiedRaw) : null;

    final sizeRaw = json['size'];
    int? sizeBytes;
    if (sizeRaw is int) {
      sizeBytes = sizeRaw;
    } else if (sizeRaw is String) {
      sizeBytes = int.tryParse(sizeRaw);
    }

    return CloudBackupMetadata(
      fileId: id,
      fileName: name,
      modifiedTime: modifiedTime,
      sizeBytes: sizeBytes,
    );
  }
}

/// Result returned after downloading, decrypting, validating, and restoring a cloud backup.
class CloudBackupRestoreResult {
  final CloudBackupMetadata metadata;
  final BackupManifest manifest;

  const CloudBackupRestoreResult({
    required this.metadata,
    required this.manifest,
  });
}

/// Zero-knowledge Google Drive v3 `appDataFolder` backup & restore engine.
///
/// All workspace payloads are encrypted client-side with AES-256-GCM via
/// [BackupCryptoService] before any bytes are transmitted over HTTPS.
class GoogleDriveBackupService {
  static const String backupFileName = 'domora_vault_backup_v1.enc.json';
  static const String previousBackupFileName = 'domora_vault_backup_v1.prev.enc.json';
  static const String driveFilesBaseUrl = 'https://www.googleapis.com/drive/v3/files';
  static const String driveUploadBaseUrl = 'https://www.googleapis.com/upload/drive/v3/files';
  static const String _multipartBoundary = 'domora_drive_multipart_boundary_v1';
  static const Duration _requestTimeout = Duration(seconds: 30);

  final GoogleAuthService _authService;
  final BackupRepository _backupRepository;
  final BackupCryptoService _cryptoService;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  GoogleDriveBackupService({
    required this._authService,
    required this._backupRepository,
    required this._cryptoService,
    http.Client? httpClient,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null;

  /// Releases the underlying HTTP client if created by this service.
  void dispose() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  /// Queries Google Drive `appDataFolder` for the latest encrypted backup file metadata.
  ///
  /// Returns `null` if no cloud backup exists yet.
  Future<CloudBackupMetadata?> getLatestBackupMetadata({
    bool promptIfNecessary = false,
  }) async {
    final headers = await _requireAuthHeaders(promptIfNecessary: promptIfNecessary);
    return _findBackupFileByName(headers, backupFileName);
  }

  /// Queries Google Drive `appDataFolder` for the previous encrypted backup snapshot metadata.
  ///
  /// Returns `null` if no previous cloud backup exists yet.
  Future<CloudBackupMetadata?> getPreviousBackupMetadata({
    bool promptIfNecessary = false,
  }) async {
    final headers = await _requireAuthHeaders(promptIfNecessary: promptIfNecessary);
    return _findBackupFileByName(headers, previousBackupFileName);
  }

  /// Exports [workspaceId], encrypts the JSON client-side with [recoveryPassphrase],
  /// rotates any existing `current` snapshot into `previous` before overwriting,
  /// and uploads (or updates in-place) the encrypted envelope in Google Drive `appDataFolder`.
  Future<CloudBackupMetadata> uploadEncryptedBackup({
    required String workspaceId,
    required String recoveryPassphrase,
    bool promptIfNecessary = true,
  }) async {
    final authHeaders = await _requireAuthHeaders(promptIfNecessary: promptIfNecessary);
    final plaintextJson = await _backupRepository.exportBackupToJson(workspaceId);
    final encryptedEnvelopeJson = await _cryptoService.encryptJson(
      plaintextJson: plaintextJson,
      recoveryPassphrase: recoveryPassphrase,
    );
    final newMediaBytes = utf8.encode(encryptedEnvelopeJson);

    final existingCurrent = await _findBackupFileByName(authHeaders, backupFileName);
    if (existingCurrent != null) {
      // Rotate safely before touching current: preserve raw encrypted bytes without decrypting.
      final previousBytes = await _downloadFileBytes(authHeaders, existingCurrent.fileId);
      final existingPrevious = await _findBackupFileByName(authHeaders, previousBackupFileName);
      final http.Response rotateResponse;
      if (existingPrevious == null) {
        rotateResponse = await _uploadNewMultipartBackup(
          authHeaders: authHeaders,
          fileName: previousBackupFileName,
          mediaBytes: previousBytes,
        );
      } else {
        rotateResponse = await _updateExistingBackupMedia(
          authHeaders: authHeaders,
          fileId: existingPrevious.fileId,
          mediaBytes: previousBytes,
        );
      }
      _ensureSuccessStatus(rotateResponse, context: 'rotate previous backup');
    }

    final http.Response response;
    if (existingCurrent == null) {
      response = await _uploadNewMultipartBackup(
        authHeaders: authHeaders,
        fileName: backupFileName,
        mediaBytes: newMediaBytes,
      );
    } else {
      response = await _updateExistingBackupMedia(
        authHeaders: authHeaders,
        fileId: existingCurrent.fileId,
        mediaBytes: newMediaBytes,
      );
    }

    _ensureSuccessStatus(response, context: 'upload encrypted backup');
    final decoded = _decodeJsonObject(response.bodyBytes, context: 'upload response');
    return CloudBackupMetadata.fromDriveJson(decoded);
  }

  /// Downloads the encrypted backup from Google Drive `appDataFolder`,
  /// decrypts it with [recoveryPassphrase], validates its SHA-256 checksum,
  /// and atomically restores it into local SQLite.
  ///
  /// Set [usePrevious] to `true` to restore the rotated previous snapshot instead of current.
  ///
  /// Throws [BackupCryptoException] directly when decryption fails (for example,
  /// wrong 12-word recovery key) so callers can present targeted guidance.
  Future<CloudBackupRestoreResult> restoreFromCloud({
    required String recoveryPassphrase,
    bool clearExisting = true,
    bool promptIfNecessary = true,
    bool usePrevious = false,
  }) async {
    final authHeaders = await _requireAuthHeaders(promptIfNecessary: promptIfNecessary);
    final targetFileName = usePrevious ? previousBackupFileName : backupFileName;
    final metadata = await _findBackupFileByName(authHeaders, targetFileName);
    if (metadata == null) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.notFound,
        usePrevious
            ? 'No previous cloud backup found in Google Drive.'
            : 'No cloud backup found in Google Drive.',
      );
    }

    final bodyBytes = await _downloadFileBytes(authHeaders, metadata.fileId);

    final String encryptedEnvelopeJson;
    try {
      encryptedEnvelopeJson = utf8.decode(bodyBytes);
    } catch (_) {
      throw const GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.invalidBackup,
        'Downloaded cloud backup is not valid UTF-8 data.',
      );
    }

    // Let BackupCryptoException propagate directly so wrong recovery key errors stay explicit.
    final plaintextJson = await _cryptoService.decryptJson(
      envelopeJson: encryptedEnvelopeJson,
      recoveryPassphrase: recoveryPassphrase,
    );

    final validation = await _backupRepository.validateBackup(plaintextJson);
    if (!validation.isValid || validation.payload == null || validation.manifest == null) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.invalidBackup,
        validation.errorMessage ?? 'Invalid backup archive.',
      );
    }

    await _backupRepository.restoreBackup(
      validation.payload!,
      clearExisting: clearExisting,
    );

    return CloudBackupRestoreResult(
      metadata: metadata,
      manifest: validation.manifest!,
    );
  }

  Future<Map<String, String>> _requireAuthHeaders({
    required bool promptIfNecessary,
  }) async {
    final headers = await _authService.getAuthorizationHeaders(
      promptIfNecessary: promptIfNecessary,
    );
    if (headers == null || headers.isEmpty) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.notAuthenticated,
        _authService.lastError ??
            'Google Drive authentication is required. Please reconnect Google Drive.',
      );
    }
    return headers;
  }

  Future<CloudBackupMetadata?> _findBackupFileByName(
    Map<String, String> authHeaders,
    String fileName,
  ) async {
    final uri = Uri.parse(driveFilesBaseUrl).replace(
      queryParameters: <String, String>{
        'spaces': 'appDataFolder',
        'q': "name = '$fileName' and trashed = false",
        'fields': 'files(id,name,modifiedTime,size)',
        'orderBy': 'modifiedTime desc',
        'pageSize': '1',
      },
    );

    final response = await _sendRequest(
      () => _httpClient.get(uri, headers: authHeaders),
    );
    _ensureSuccessStatus(response, context: 'list cloud backups');

    final decoded = _decodeJsonObject(response.bodyBytes, context: 'file list');
    final files = decoded['files'];
    if (files is! List || files.isEmpty) {
      return null;
    }

    final first = files.first;
    if (first is! Map<String, dynamic>) {
      throw const GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.apiError,
        'Unexpected file metadata format returned by Google Drive.',
      );
    }

    return CloudBackupMetadata.fromDriveJson(first);
  }

  Future<List<int>> _downloadFileBytes(
    Map<String, String> authHeaders,
    String fileId,
  ) async {
    final encodedId = Uri.encodeComponent(fileId);
    final downloadUri = Uri.parse('$driveFilesBaseUrl/$encodedId').replace(
      queryParameters: const <String, String>{'alt': 'media'},
    );

    final response = await _sendRequest(
      () => _httpClient.get(downloadUri, headers: authHeaders),
    );
    _ensureSuccessStatus(response, context: 'download cloud backup');
    return response.bodyBytes;
  }

  Future<http.Response> _uploadNewMultipartBackup({
    required Map<String, String> authHeaders,
    required String fileName,
    required List<int> mediaBytes,
  }) {
    final uri = Uri.parse(driveUploadBaseUrl).replace(
      queryParameters: const <String, String>{
        'uploadType': 'multipart',
        'fields': 'id,name,modifiedTime,size',
      },
    );

    final metadataJson = jsonEncode(<String, dynamic>{
      'name': fileName,
      'parents': const <String>['appDataFolder'],
      'mimeType': 'application/json',
    });

    final prefixBytes = utf8.encode(
      '--$_multipartBoundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$metadataJson'
      '\r\n--$_multipartBoundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n',
    );
    final suffixBytes = utf8.encode('\r\n--$_multipartBoundary--');
    final bodyBytes = <int>[...prefixBytes, ...mediaBytes, ...suffixBytes];

    final headers = <String, String>{
      ...authHeaders,
      'Content-Type': 'multipart/related; boundary=$_multipartBoundary',
    };

    return _sendRequest(
      () => _httpClient.post(
        uri,
        headers: headers,
        body: bodyBytes,
      ),
    );
  }

  Future<http.Response> _updateExistingBackupMedia({
    required Map<String, String> authHeaders,
    required String fileId,
    required List<int> mediaBytes,
  }) {
    final encodedId = Uri.encodeComponent(fileId);
    final uri = Uri.parse('$driveUploadBaseUrl/$encodedId').replace(
      queryParameters: const <String, String>{
        'uploadType': 'media',
        'fields': 'id,name,modifiedTime,size',
      },
    );

    final headers = <String, String>{
      ...authHeaders,
      'Content-Type': 'application/json; charset=UTF-8',
    };

    return _sendRequest(
      () => _httpClient.patch(
        uri,
        headers: headers,
        body: mediaBytes,
      ),
    );
  }

  Future<http.Response> _sendRequest(
    Future<http.Response> Function() requestFn,
  ) async {
    try {
      return await requestFn().timeout(_requestTimeout);
    } on GoogleDriveBackupException {
      rethrow;
    } on TimeoutException {
      throw const GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.networkError,
        'Google Drive request timed out. Check your internet connection and try again.',
      );
    } on http.ClientException catch (e) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.networkError,
        'Network error while communicating with Google Drive: ${e.message}',
      );
    } catch (e) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.networkError,
        'Unable to reach Google Drive: $e',
      );
    }
  }

  void _ensureSuccessStatus(
    http.Response response, {
    required String context,
  }) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) {
      return;
    }

    if (status == 401 || status == 403) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.unauthorized,
        'Google Drive authorization expired or access was denied. Please reconnect Google Drive.',
        statusCode: status,
      );
    }

    if (status == 404) {
      throw GoogleDriveBackupException(
        GoogleDriveBackupErrorCode.notFound,
        'Cloud backup file was not found in Google Drive.',
        statusCode: status,
      );
    }

    final detail = _extractApiErrorMessage(response.bodyBytes);
    final message = detail != null
        ? 'Google Drive failed to $context: $detail'
        : 'Google Drive failed to $context (HTTP $status).';

    throw GoogleDriveBackupException(
      GoogleDriveBackupErrorCode.apiError,
      message,
      statusCode: status,
    );
  }

  Map<String, dynamic> _decodeJsonObject(
    List<int> bodyBytes, {
    required String context,
  }) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      // Fall through to apiError below.
    }
    throw GoogleDriveBackupException(
      GoogleDriveBackupErrorCode.apiError,
      'Google Drive returned an invalid JSON $context.',
    );
  }

  String? _extractApiErrorMessage(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];
        if (error is Map<String, dynamic>) {
          final message = error['message'];
          if (message is String && message.trim().isNotEmpty) {
            return message.trim();
          }
        }
      }
    } catch (_) {
      // Ignore unparseable error payloads.
    }
    return null;
  }
}

/// Riverpod provider exposing [GoogleDriveBackupService].
final googleDriveBackupServiceProvider = Provider<GoogleDriveBackupService>((ref) {
  final service = GoogleDriveBackupService(
    authService: ref.watch(googleAuthServiceProvider),
    backupRepository: ref.watch(backupRepositoryProvider),
    cryptoService: ref.watch(backupCryptoServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
