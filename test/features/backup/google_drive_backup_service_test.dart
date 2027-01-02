import 'dart:convert';
import 'dart:typed_data';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/database/app_database.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/services/backup_crypto_service.dart';
import 'package:domora/core/services/google_auth_service.dart';
import 'package:domora/core/services/recovery_key_service.dart';
import 'package:domora/core/services/secure_key_store.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/backup/data/backup_repository_impl.dart';
import 'package:domora/features/backup/data/google_drive_backup_service.dart';
import 'package:domora/features/backup/data/local_archive_files.dart';
import 'package:domora/features/backup/presentation/backup_sheet.dart';
import 'package:domora/features/bills/data/bill_repository_impl.dart';
import 'package:domora/features/bills/domain/bill_item.dart';
import 'package:domora/features/categories/data/category_repository_impl.dart';
import 'package:domora/features/expenses/data/expense_repository_impl.dart';
import 'package:domora/features/expenses/domain/expense_item.dart';
import 'package:domora/features/records/data/record_repository_impl.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/tasks/data/task_repository_impl.dart';
import 'package:domora/features/tasks/domain/task_item.dart';
import 'package:domora/features/vault/data/document_repository_impl.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:domora/features/workspaces/data/workspace_repository_impl.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StubGoogleAuthService extends GoogleAuthService {
  _StubGoogleAuthService({
    this.headersToReturn,
  });

  Map<String, String>? headersToReturn;
  String? errorToReport;
  int getAuthHeadersCalls = 0;

  @override
  String? get lastError => errorToReport;

  @override
  Future<Map<String, String>?> getAuthorizationHeaders({
    bool promptIfNecessary = true,
  }) async {
    getAuthHeadersCalls++;
    return headersToReturn;
  }
}

class _MockDriveFile {
  final String id;
  final String name;
  final List<String> parents;
  String content;
  DateTime modifiedTime;

  _MockDriveFile({
    required this.id,
    required this.name,
    required this.parents,
    required this.content,
    required this.modifiedTime,
  });

  Map<String, dynamic> toMetadataJson() => {
        'id': id,
        'name': name,
        'modifiedTime': modifiedTime.toUtc().toIso8601String(),
        'size': utf8.encode(content).length.toString(),
      };
}

class _RecordedHttpCall {
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final String body;

  const _RecordedHttpCall({
    required this.method,
    required this.url,
    required this.headers,
    required this.body,
  });
}

/// Stateful in-memory simulator of Google Drive v3 `appDataFolder` REST endpoints.
class _MockGoogleDriveServer {
  final String expectedBearerToken;
  final Map<String, _MockDriveFile> files = <String, _MockDriveFile>{};
  final List<_RecordedHttpCall> requests = <_RecordedHttpCall>[];
  bool failPreviousUpload = false;
  int _nextId = 1;

  _MockGoogleDriveServer({this.expectedBearerToken = 'valid-oauth-token'});

  MockClient createClient() {
    return MockClient((http.Request request) async {
      final rawBody = utf8.decode(request.bodyBytes);
      requests.add(
        _RecordedHttpCall(
          method: request.method,
          url: request.url,
          headers: Map<String, String>.from(request.headers),
          body: rawBody,
        ),
      );

      final authHeader = request.headers['Authorization'] ?? request.headers['authorization'];
      if (authHeader != 'Bearer $expectedBearerToken') {
        return http.Response(
          jsonEncode({
            'error': {'code': 401, 'message': 'Invalid Credentials'},
          }),
          401,
          headers: {'content-type': 'application/json'},
        );
      }

      // 1. List files in appDataFolder: GET /drive/v3/files
      if (request.method == 'GET' && request.url.path == '/drive/v3/files') {
        final spaces = request.url.queryParameters['spaces'];
        if (spaces != 'appDataFolder') {
          return http.Response(
            jsonEncode({
              'error': {'code': 400, 'message': 'Expected spaces=appDataFolder'},
            }),
            400,
          );
        }

        final query = request.url.queryParameters['q'] ?? '';
        final matched = files.values.where((f) {
          if (!f.parents.contains('appDataFolder')) return false;
          if (query.isEmpty) return true;
          return query.contains("'${f.name}'");
        }).toList()
          ..sort((a, b) => b.modifiedTime.compareTo(a.modifiedTime));

        return http.Response(
          jsonEncode({
            'files': matched.map((f) => f.toMetadataJson()).toList(),
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // 2. Download media: GET /drive/v3/files/{id}?alt=media
      if (request.method == 'GET' &&
          request.url.path.startsWith('/drive/v3/files/') &&
          request.url.queryParameters['alt'] == 'media') {
        final fileId = Uri.decodeComponent(
          request.url.path.substring('/drive/v3/files/'.length),
        );
        final file = files[fileId];
        if (file == null) {
          return http.Response(
            jsonEncode({
              'error': {'code': 404, 'message': 'File not found: $fileId'},
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response.bytes(
          utf8.encode(file.content),
          200,
          headers: {'content-type': 'application/json; charset=UTF-8'},
        );
      }

      // 3. Create new multipart file: POST /upload/drive/v3/files?uploadType=multipart
      if (request.method == 'POST' &&
          request.url.path == '/upload/drive/v3/files' &&
          request.url.queryParameters['uploadType'] == 'multipart') {
        final contentType = request.headers['Content-Type'] ?? request.headers['content-type'] ?? '';
        final boundaryMatch = RegExp(r'boundary=([^;\s]+)').firstMatch(contentType);
        if (!contentType.startsWith('multipart/related') || boundaryMatch == null) {
          return http.Response(
            jsonEncode({
              'error': {'code': 400, 'message': 'Invalid multipart/related Content-Type'},
            }),
            400,
          );
        }

        final boundary = boundaryMatch.group(1)!;
        final parts = rawBody
            .split('--$boundary')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty && p != '--')
            .toList();

        if (parts.length < 2) {
          return http.Response(
            jsonEncode({
              'error': {'code': 400, 'message': 'Expected 2 multipart parts'},
            }),
            400,
          );
        }

        String extractPartBody(String rawPart) {
          final sepIndex = rawPart.indexOf('\r\n\r\n');
          if (sepIndex != -1) {
            return rawPart.substring(sepIndex + 4).trim();
          }
          final lfIndex = rawPart.indexOf('\n\n');
          if (lfIndex != -1) {
            return rawPart.substring(lfIndex + 2).trim();
          }
          return rawPart.trim();
        }

        final metadataMap =
            jsonDecode(extractPartBody(parts[0])) as Map<String, dynamic>;
        final mediaBody = extractPartBody(parts[1]);

        final parents = (metadataMap['parents'] as List<dynamic>? ?? const [])
            .cast<String>();
        final name = metadataMap['name'] as String;
        if (failPreviousUpload && name == GoogleDriveBackupService.previousBackupFileName) {
          return http.Response(
            jsonEncode({
              'error': {'code': 500, 'message': 'Rotation failed'},
            }),
            500,
            headers: {'content-type': 'application/json'},
          );
        }

        final fileId = 'drive-file-${_nextId++}';
        final stored = _MockDriveFile(
          id: fileId,
          name: name,
          parents: parents,
          content: mediaBody,
          modifiedTime: DateTime.now().toUtc(),
        );
        files[fileId] = stored;

        return http.Response(
          jsonEncode(stored.toMetadataJson()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // 4. Update existing file in place: PATCH /upload/drive/v3/files/{id}?uploadType=media
      if (request.method == 'PATCH' &&
          request.url.path.startsWith('/upload/drive/v3/files/') &&
          request.url.queryParameters['uploadType'] == 'media') {
        final fileId = Uri.decodeComponent(
          request.url.path.substring('/upload/drive/v3/files/'.length),
        );
        final existing = files[fileId];
        if (existing == null) {
          return http.Response(
            jsonEncode({
              'error': {'code': 404, 'message': 'File not found: $fileId'},
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }

        existing.content = rawBody;
        existing.modifiedTime = DateTime.now().toUtc().add(const Duration(seconds: 1));

        return http.Response(
          jsonEncode(existing.toMetadataJson()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response(
        jsonEncode({
          'error': {
            'code': 404,
            'message': 'Unhandled mock endpoint: ${request.method} ${request.url}',
          },
        }),
        404,
        headers: {'content-type': 'application/json'},
      );
    });
  }
}

void main() {
  group('GoogleDriveBackupService Full Round-Trip & Error Paths', () {
    late AppDatabase db;
    late WorkspaceRepositoryImpl workspaceRepo;
    late CategoryRepositoryImpl categoryRepo;
    late RecordRepositoryImpl recordRepo;
    late TaskRepositoryImpl taskRepo;
    late DocumentRepositoryImpl documentRepo;
    late ExpenseRepositoryImpl expenseRepo;
    late BillRepositoryImpl billRepo;
    late BackupRepositoryImpl backupRepo;
    late BackupCryptoService cryptoService;
    late RecoveryKeyService recoveryKeyService;
    late _StubGoogleAuthService authService;
    late _MockGoogleDriveServer mockServer;
    late GoogleDriveBackupService driveService;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      workspaceRepo = WorkspaceRepositoryImpl(db);
      categoryRepo = CategoryRepositoryImpl(db);
      recordRepo = RecordRepositoryImpl(db);
      taskRepo = TaskRepositoryImpl(db);
      documentRepo = DocumentRepositoryImpl(db);
      expenseRepo = ExpenseRepositoryImpl(db);
      billRepo = BillRepositoryImpl(db);
      backupRepo = BackupRepositoryImpl(db);
      cryptoService = BackupCryptoService(pbkdf2Iterations: 1000);
      recoveryKeyService = RecoveryKeyService(InMemorySecureKeyStore());
      authService = _StubGoogleAuthService(
        headersToReturn: const {'Authorization': 'Bearer valid-oauth-token'},
      );
      mockServer = _MockGoogleDriveServer(expectedBearerToken: 'valid-oauth-token');
      driveService = GoogleDriveBackupService(
        authService: authService,
        backupRepository: backupRepo,
        cryptoService: cryptoService,
        httpClient: mockServer.createClient(),
      );

      final ws = await workspaceRepo.getOrCreateDefaultWorkspace();
      await categoryRepo.seedDefaultCategories(ws.id);
    });

    tearDown(() async {
      await db.close();
    });

    Future<void> seedRichHouseholdData() async {
      final now = DateTime.utc(2026, 11, 26, 8, 0, 0);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-solar-inverter',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-electronics',
          recordType: 'asset',
          title: 'Deye Hybrid Solar Inverter 8kW',
          description: 'Roof solar array inverter in utility room',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(
          recordId: 'asset-solar-inverter',
          brand: 'Deye',
          model: 'SUN-8K-SG01LP1',
          serialNumber: 'SN-DEYE-998877',
          condition: 'Excellent',
          purchaseAmountMinor: 9500000,
          purchaseCurrency: 'PHP',
          locationDescription: 'Utility Room Wall',
        ),
      );

      await taskRepo.createTaskRecord(
        record: Record(
          id: 'task-panel-wash',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'task',
          title: 'Clean Rooftop Solar Panels',
          createdAt: now,
          updatedAt: now,
        ),
        task: TaskItem(
          recordId: 'task-panel-wash',
          priority: 'medium',
          status: 'pending',
          dueDate: now.add(const Duration(days: 30)),
          recurrenceRule: 'quarterly',
          assetRecordId: 'asset-solar-inverter',
        ),
      );

      await documentRepo.createDocumentRecord(
        record: Record(
          id: 'doc-inverter-warranty',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'document',
          title: 'Deye 5-Year Warranty Certificate',
          createdAt: now,
          updatedAt: now,
        ),
        document: const DocumentItem(
          recordId: 'doc-inverter-warranty',
          fileName: 'deye_warranty.pdf',
          filePath: '/vault/docs/deye_warranty.pdf',
          documentType: 'warranty',
          fileSizeBytes: 512000,
          mimeType: 'application/pdf',
          linkedAssetRecordId: 'asset-solar-inverter',
        ),
      );

      await billRepo.createBillRecord(
        record: Record(
          id: 'bill-meralco-nov',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'bill',
          title: 'November Household Electricity',
          createdAt: now,
          updatedAt: now,
        ),
        bill: BillItem(
          recordId: 'bill-meralco-nov',
          utilityType: 'electricity',
          providerName: 'Meralco Electric Utility Corp',
          accountNumber: 'ACCT-44556677',
          dueDate: now.add(const Duration(days: 10)),
          amountDueMinor: 425000,
          currencyCode: 'PHP',
          paymentStatus: 'unpaid',
          recurrenceCycle: BillRecurrenceCycle.monthly.value,
          autoLogPayment: true,
          linkedAssetRecordId: 'asset-solar-inverter',
        ),
      );

      await expenseRepo.createExpenseRecord(
        record: Record(
          id: 'expense-surge-protector',
          workspaceId: AppConstants.defaultWorkspaceId,
          recordType: 'expense',
          title: 'DC Surge Arrestor Replacement',
          createdAt: now,
          updatedAt: now,
        ),
        expense: ExpenseItem(
          recordId: 'expense-surge-protector',
          amountMinor: 185000,
          currencyCode: 'PHP',
          transactionDate: now,
          paymentMethod: 'card',
          expenseCategory: 'maintenance',
          linkedAssetRecordId: 'asset-solar-inverter',
          linkedTaskRecordId: 'task-panel-wash',
        ),
      );
    }

    Future<void> wipeLocalDatabase() async {
      await db.transaction(() async {
        await db.delete(db.fieldValues).go();
        await db.delete(db.fieldDefinitions).go();
        await db.delete(db.bills).go();
        await db.delete(db.expenses).go();
        await db.delete(db.documents).go();
        await db.delete(db.tasks).go();
        await db.delete(db.assets).go();
        await db.delete(db.records).go();
        await db.delete(db.categories).go();
        await db.delete(db.workspaces).go();
      });
    }

    test('full encrypted upload (POST then PATCH), zero plaintext leakage, wrong-key rejection, and full restore round-trip', () async {
      await seedRichHouseholdData();

      final correctWords = await recoveryKeyService.getOrCreateRecoveryKey();
      final correctPassphrase = correctWords.join(' ');

      List<String> wrongWords;
      do {
        wrongWords = recoveryKeyService.generateMnemonicWords();
      } while (wrongWords.join(' ') == correctPassphrase);
      final wrongPassphrase = wrongWords.join(' ');

      // Initially no backup exists in appDataFolder
      expect(await driveService.getLatestBackupMetadata(), isNull);

      // 1. First upload issues POST multipart to appDataFolder with Bearer token
      final firstMeta = await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: correctPassphrase,
      );

      expect(firstMeta.fileId, 'drive-file-1');
      expect(firstMeta.fileName, GoogleDriveBackupService.backupFileName);
      expect(firstMeta.sizeBytes, greaterThan(0));
      expect(firstMeta.modifiedTime, isNotNull);
      expect(mockServer.files.length, 1);

      final postRequest = mockServer.requests.firstWhere((r) => r.method == 'POST');
      expect(postRequest.url.toString(), contains('/upload/drive/v3/files'));
      expect(postRequest.url.queryParameters['uploadType'], 'multipart');
      expect(postRequest.headers['Authorization'], 'Bearer valid-oauth-token');
      expect(postRequest.headers['Content-Type'], startsWith('multipart/related; boundary='));
      expect(postRequest.body, contains('"parents":["appDataFolder"]'));

      // Verify uploaded payload is an encrypted envelope with ZERO plaintext leakage
      final storedFile = mockServer.files[firstMeta.fileId]!;
      expect(storedFile.parents, contains('appDataFolder'));
      expect(BackupCryptoService.isEncryptedEnvelope(storedFile.content), isTrue);
      expect(postRequest.body, isNot(contains('Deye Hybrid Solar Inverter 8kW')));
      expect(postRequest.body, isNot(contains('SN-DEYE-998877')));
      expect(postRequest.body, isNot(contains('Meralco Electric Utility Corp')));
      expect(postRequest.body, isNot(contains('ACCT-44556677')));
      expect(postRequest.body, isNot(contains('DC Surge Arrestor Replacement')));
      expect(storedFile.content, isNot(contains('Deye Hybrid Solar Inverter 8kW')));
      expect(storedFile.content, isNot(contains('Meralco Electric Utility Corp')));

      // Verify getLatestBackupMetadata finds the uploaded file
      final latestMeta = await driveService.getLatestBackupMetadata();
      expect(latestMeta, isNotNull);
      expect(latestMeta!.fileId, firstMeta.fileId);
      expect(latestMeta.fileName, GoogleDriveBackupService.backupFileName);

      // 2. Second upload rotates prior current into previous (POST) and updates current in place (PATCH)
      final secondMeta = await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: correctPassphrase,
      );

      expect(secondMeta.fileId, equals(firstMeta.fileId));
      expect(mockServer.files.length, 2);

      final previousMeta = await driveService.getPreviousBackupMetadata();
      expect(previousMeta, isNotNull);
      expect(previousMeta!.fileName, GoogleDriveBackupService.previousBackupFileName);
      expect(previousMeta.fileId, isNot(equals(firstMeta.fileId)));

      final storedPreviousFile = mockServer.files[previousMeta.fileId]!;
      expect(storedPreviousFile.parents, contains('appDataFolder'));
      expect(BackupCryptoService.isEncryptedEnvelope(storedPreviousFile.content), isTrue);
      expect(storedPreviousFile.content, isNot(contains('Deye Hybrid Solar Inverter 8kW')));
      expect(storedPreviousFile.content, isNot(contains('Meralco Electric Utility Corp')));

      final postRequests = mockServer.requests.where((r) => r.method == 'POST').toList();
      expect(postRequests.length, 2);
      expect(postRequests.last.body, contains(GoogleDriveBackupService.previousBackupFileName));
      expect(postRequests.last.body, isNot(contains('Deye Hybrid Solar Inverter 8kW')));
      expect(postRequests.last.body, isNot(contains('Meralco Electric Utility Corp')));

      final patchRequests = mockServer.requests.where((r) => r.method == 'PATCH').toList();
      expect(patchRequests.length, 1);
      expect(patchRequests.first.url.path, '/upload/drive/v3/files/${firstMeta.fileId}');
      expect(patchRequests.first.url.queryParameters['uploadType'], 'media');
      expect(patchRequests.first.body, isNot(contains('Deye Hybrid Solar Inverter 8kW')));
      expect(patchRequests.first.body, isNot(contains('Meralco Electric Utility Corp')));

      // 3. Wipe local DB completely
      await wipeLocalDatabase();
      expect(await db.select(db.workspaces).get(), isEmpty);
      expect(await db.select(db.categories).get(), isEmpty);
      expect(await db.select(db.records).get(), isEmpty);
      expect(await db.select(db.assets).get(), isEmpty);
      expect(await db.select(db.bills).get(), isEmpty);
      expect(await db.select(db.expenses).get(), isEmpty);

      // 4. Restore with WRONG 12-word recovery key fails cleanly and keeps DB empty
      await expectLater(
        () => driveService.restoreFromCloud(recoveryPassphrase: wrongPassphrase),
        throwsA(
          isA<BackupCryptoException>().having(
            (e) => e.code,
            'code',
            BackupCryptoErrorCode.decryptionFailed,
          ),
        ),
      );
      expect(await db.select(db.workspaces).get(), isEmpty);
      expect(await db.select(db.records).get(), isEmpty);

      // 5. Restore with CORRECT 12-word recovery key downloads, decrypts, verifies SHA-256, and restores everything
      final restoreResult = await driveService.restoreFromCloud(
        recoveryPassphrase: correctPassphrase,
      );

      expect(restoreResult.metadata.fileId, firstMeta.fileId);
      expect(restoreResult.manifest.workspaceId, AppConstants.defaultWorkspaceId);
      expect(restoreResult.manifest.counts.workspaces, 1);
      expect(restoreResult.manifest.counts.categories, 13);
      expect(restoreResult.manifest.counts.records, 5);
      expect(restoreResult.manifest.counts.assets, 1);
      expect(restoreResult.manifest.counts.tasks, 1);
      expect(restoreResult.manifest.counts.documents, 1);
      expect(restoreResult.manifest.counts.bills, 1);
      expect(restoreResult.manifest.counts.expenses, 1);

      // Verify restored Drift records match original data identically
      final restoredAsset = await recordRepo.getRecordWithAsset('asset-solar-inverter');
      expect(restoredAsset, isNotNull);
      expect(restoredAsset!.record.title, 'Deye Hybrid Solar Inverter 8kW');
      expect(restoredAsset.asset?.serialNumber, 'SN-DEYE-998877');
      expect(restoredAsset.asset?.purchaseAmountMinor, 9500000);

      final restoredBill = await billRepo.getBillById('bill-meralco-nov');
      expect(restoredBill, isNotNull);
      expect(restoredBill!.record.title, 'November Household Electricity');
      expect(restoredBill.bill.providerName, 'Meralco Electric Utility Corp');
      expect(restoredBill.bill.accountNumber, 'ACCT-44556677');
      expect(restoredBill.bill.amountDueMinor, 425000);
      expect(restoredBill.bill.recurrenceCycle, 'monthly');
      expect(restoredBill.bill.autoLogPayment, isTrue);

      final restoredExpenses = await expenseRepo
          .watchExpensesByWorkspace(AppConstants.defaultWorkspaceId)
          .first;
      expect(restoredExpenses.length, 1);
      expect(restoredExpenses.first.record.title, 'DC Surge Arrestor Replacement');
      expect(restoredExpenses.first.expense.amountMinor, 185000);
      expect(restoredExpenses.first.expense.linkedAssetRecordId, 'asset-solar-inverter');

      final restoredTasks = await taskRepo
          .watchTasksByWorkspace(AppConstants.defaultWorkspaceId)
          .first;
      expect(restoredTasks.length, 1);
      expect(restoredTasks.first.record.title, 'Clean Rooftop Solar Panels');

      final restoredDocs = await documentRepo
          .watchDocumentsByWorkspace(AppConstants.defaultWorkspaceId)
          .first;
      expect(restoredDocs.length, 1);
      expect(restoredDocs.first.document.fileName, 'deye_warranty.pdf');

      final restoredCategories = await db.select(db.categories).get();
      expect(restoredCategories.length, 13);
    });

    test('throws notAuthenticated when auth headers are null', () async {
      authService.headersToReturn = null;
      authService.errorToReport = 'Not signed in to Google.';

      await expectLater(
        () => driveService.getLatestBackupMetadata(),
        throwsA(
          isA<GoogleDriveBackupException>()
              .having((e) => e.code, 'code', GoogleDriveBackupErrorCode.notAuthenticated)
              .having((e) => e.message, 'message', contains('Not signed in')),
        ),
      );

      final passphrase = recoveryKeyService.generateMnemonicWords().join(' ');
      await expectLater(
        () => driveService.uploadEncryptedBackup(
          workspaceId: AppConstants.defaultWorkspaceId,
          recoveryPassphrase: passphrase,
        ),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.notAuthenticated,
          ),
        ),
      );

      await expectLater(
        () => driveService.restoreFromCloud(recoveryPassphrase: passphrase),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.notAuthenticated,
          ),
        ),
      );
    });

    test('uploadEncryptedBackup checks auth before exporting or encrypting (fail-fast)', () async {
      authService.headersToReturn = null;
      authService.errorToReport = 'Not signed in to Google.';

      // Pass an intentionally invalid/empty passphrase; if auth is checked first,
      // notAuthenticated is thrown instead of a crypto/export error.
      await expectLater(
        () => driveService.uploadEncryptedBackup(
          workspaceId: 'non-existent-workspace-id',
          recoveryPassphrase: '',
        ),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.notAuthenticated,
          ),
        ),
      );
      expect(mockServer.requests, isEmpty);
    });

    test('maps HTTP 401 to unauthorized exception', () async {
      authService.headersToReturn = const {'Authorization': 'Bearer expired-token'};

      await expectLater(
        () => driveService.getLatestBackupMetadata(),
        throwsA(
          isA<GoogleDriveBackupException>()
              .having((e) => e.code, 'code', GoogleDriveBackupErrorCode.unauthorized)
              .having((e) => e.statusCode, 'statusCode', 401),
        ),
      );
    });

    test('maps HTTP 500 to apiError exception with status code and detail', () async {
      final failingClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'error': {'code': 500, 'message': 'Backend Error'},
          }),
          500,
        );
      });
      final failingService = GoogleDriveBackupService(
        authService: authService,
        backupRepository: backupRepo,
        cryptoService: cryptoService,
        httpClient: failingClient,
      );

      await expectLater(
        () => failingService.getLatestBackupMetadata(),
        throwsA(
          isA<GoogleDriveBackupException>()
              .having((e) => e.code, 'code', GoogleDriveBackupErrorCode.apiError)
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', contains('Backend Error')),
        ),
      );
    });

    test('maps HTTP client transport failure to networkError', () async {
      final networkErrorClient = MockClient((_) async {
        throw http.ClientException('Socket closed unexpectedly');
      });
      final failingService = GoogleDriveBackupService(
        authService: authService,
        backupRepository: backupRepo,
        cryptoService: cryptoService,
        httpClient: networkErrorClient,
      );

      await expectLater(
        () => failingService.getLatestBackupMetadata(),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.networkError,
          ),
        ),
      );
    });

    test('throws notFound when restoring with no cloud backup present', () async {
      final passphrase = recoveryKeyService.generateMnemonicWords().join(' ');

      await expectLater(
        () => driveService.restoreFromCloud(recoveryPassphrase: passphrase),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.notFound,
          ),
        ),
      );
    });

    test('throws invalidBackup when decrypted cloud payload fails checksum validation', () async {
      final passphrase = recoveryKeyService.generateMnemonicWords().join(' ');
      final corruptedPlaintext = jsonEncode({
        'manifest': {
          'version': 1,
          'appVersion': AppConstants.appVersion,
          'exportedAt': DateTime.now().toUtc().toIso8601String(),
          'workspaceId': AppConstants.defaultWorkspaceId,
          'workspaceName': 'Personal',
          'counts': {
            'workspaces': 0,
            'categories': 0,
            'records': 0,
            'assets': 0,
            'tasks': 0,
            'documents': 0,
            'expenses': 0,
          },
          'payloadChecksum': 'tampered-checksum-mismatch',
        },
        'data': {
          'workspaces': [],
          'categories': [],
          'records': [],
          'assets': [],
          'tasks': [],
          'documents': [],
          'expenses': [],
        },
      });

      final encryptedBadPayload = await cryptoService.encryptJson(
        plaintextJson: corruptedPlaintext,
        recoveryPassphrase: passphrase,
      );

      mockServer.files['corrupt-file-1'] = _MockDriveFile(
        id: 'corrupt-file-1',
        name: GoogleDriveBackupService.backupFileName,
        parents: const ['appDataFolder'],
        content: encryptedBadPayload,
        modifiedTime: DateTime.now().toUtc(),
      );

      await expectLater(
        () => driveService.restoreFromCloud(recoveryPassphrase: passphrase),
        throwsA(
          isA<GoogleDriveBackupException>()
              .having((e) => e.code, 'code', GoogleDriveBackupErrorCode.invalidBackup)
              .having((e) => e.message, 'message', contains('Cryptographic checksum mismatch')),
        ),
      );
    });

    test('rotates v1 to previous on v2 upload and supports rollback and current restores', () async {
      final passphrase = (await recoveryKeyService.getOrCreateRecoveryKey()).join(' ');
      final now = DateTime.utc(2026, 12, 1, 9, 0, 0);

      // Dataset A (v1)
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-v1',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-electronics',
          recordType: 'asset',
          title: 'Dataset A Inverter v1',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(
          recordId: 'asset-v1',
          serialNumber: 'SN-V1-ALPHA',
        ),
      );

      final v1Meta = await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );
      expect(v1Meta.fileName, GoogleDriveBackupService.backupFileName);
      expect(await driveService.getPreviousBackupMetadata(), isNull);
      expect(mockServer.files.length, 1);

      // Dataset B (v2)
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-v2',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-electronics',
          recordType: 'asset',
          title: 'Dataset B Battery v2',
          createdAt: now.add(const Duration(minutes: 5)),
          updatedAt: now.add(const Duration(minutes: 5)),
        ),
        asset: const Asset(
          recordId: 'asset-v2',
          serialNumber: 'SN-V2-BETA',
        ),
      );

      await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );

      final latestMeta = await driveService.getLatestBackupMetadata();
      final prevMeta = await driveService.getPreviousBackupMetadata();
      expect(latestMeta, isNotNull);
      expect(prevMeta, isNotNull);
      expect(latestMeta!.fileName, GoogleDriveBackupService.backupFileName);
      expect(prevMeta!.fileName, GoogleDriveBackupService.previousBackupFileName);
      expect(mockServer.files.length, 2);

      // Both snapshots are encrypted envelopes with zero plaintext leakage
      final currentContent = mockServer.files[latestMeta.fileId]!.content;
      final previousContent = mockServer.files[prevMeta.fileId]!.content;
      expect(BackupCryptoService.isEncryptedEnvelope(currentContent), isTrue);
      expect(BackupCryptoService.isEncryptedEnvelope(previousContent), isTrue);
      expect(currentContent, isNot(contains('Dataset B Battery v2')));
      expect(currentContent, isNot(contains('SN-V2-BETA')));
      expect(previousContent, isNot(contains('Dataset A Inverter v1')));
      expect(previousContent, isNot(contains('SN-V1-ALPHA')));

      // Wipe local DB and restore PREVIOUS (Dataset A)
      await wipeLocalDatabase();
      final rollbackResult = await driveService.restoreFromCloud(
        recoveryPassphrase: passphrase,
        usePrevious: true,
      );
      expect(rollbackResult.metadata.fileName, GoogleDriveBackupService.previousBackupFileName);
      expect(await recordRepo.getRecordWithAsset('asset-v1'), isNotNull);
      expect(await recordRepo.getRecordWithAsset('asset-v2'), isNull);

      // Restore CURRENT (Dataset B)
      final currentResult = await driveService.restoreFromCloud(
        recoveryPassphrase: passphrase,
      );
      expect(currentResult.metadata.fileName, GoogleDriveBackupService.backupFileName);
      expect(await recordRepo.getRecordWithAsset('asset-v1'), isNotNull);
      expect(await recordRepo.getRecordWithAsset('asset-v2'), isNotNull);
    });

    test('third upload updates previous in place without file buildup and rolls back to v2', () async {
      final passphrase = (await recoveryKeyService.getOrCreateRecoveryKey()).join(' ');
      final now = DateTime.utc(2026, 12, 1, 10, 0, 0);

      Future<void> addAsset(String id, String title) {
        return recordRepo.createAssetRecord(
          record: Record(
            id: id,
            workspaceId: AppConstants.defaultWorkspaceId,
            categoryId: 'cat-electronics',
            recordType: 'asset',
            title: title,
            createdAt: now,
            updatedAt: now,
          ),
          asset: Asset(recordId: id),
        );
      }

      // v1
      await addAsset('asset-1', 'Snapshot One');
      await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );

      // v2
      await addAsset('asset-2', 'Snapshot Two');
      await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );
      final prevIdAfterV2 = (await driveService.getPreviousBackupMetadata())!.fileId;

      // v3
      await addAsset('asset-3', 'Snapshot Three');
      await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );

      expect(mockServer.files.length, 2);
      final latestMeta = await driveService.getLatestBackupMetadata();
      final prevMeta = await driveService.getPreviousBackupMetadata();
      expect(latestMeta!.fileName, GoogleDriveBackupService.backupFileName);
      expect(prevMeta!.fileName, GoogleDriveBackupService.previousBackupFileName);
      expect(prevMeta.fileId, prevIdAfterV2);

      // Restoring previous yields v2 (asset-1 and asset-2, NOT asset-3)
      await wipeLocalDatabase();
      await driveService.restoreFromCloud(
        recoveryPassphrase: passphrase,
        usePrevious: true,
      );
      expect(await recordRepo.getRecordWithAsset('asset-1'), isNotNull);
      expect(await recordRepo.getRecordWithAsset('asset-2'), isNotNull);
      expect(await recordRepo.getRecordWithAsset('asset-3'), isNull);
    });

    test('does not modify current backup if rotating previous fails with HTTP 500', () async {
      final passphrase = (await recoveryKeyService.getOrCreateRecoveryKey()).join(' ');
      final now = DateTime.utc(2026, 12, 1, 11, 0, 0);

      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-safe-v1',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-electronics',
          recordType: 'asset',
          title: 'Protected Snapshot v1',
          createdAt: now,
          updatedAt: now,
        ),
        asset: const Asset(recordId: 'asset-safe-v1'),
      );

      // Upload v1 cleanly
      final v1Meta = await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );
      final originalCurrentContent = mockServer.files[v1Meta.fileId]!.content;

      // Modify local DB for v2
      await recordRepo.createAssetRecord(
        record: Record(
          id: 'asset-unsaved-v2',
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: 'cat-electronics',
          recordType: 'asset',
          title: 'Should Not Overwrite Current',
          createdAt: now.add(const Duration(minutes: 1)),
          updatedAt: now.add(const Duration(minutes: 1)),
        ),
        asset: const Asset(recordId: 'asset-unsaved-v2'),
      );

      // Simulate HTTP 500 failure when uploading previousBackupFileName
      mockServer.failPreviousUpload = true;

      await expectLater(
        () => driveService.uploadEncryptedBackup(
          workspaceId: AppConstants.defaultWorkspaceId,
          recoveryPassphrase: passphrase,
        ),
        throwsA(
          isA<GoogleDriveBackupException>()
              .having((e) => e.code, 'code', GoogleDriveBackupErrorCode.apiError)
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', contains('Rotation failed')),
        ),
      );

      // Current snapshot bytes are completely untouched and still restore v1
      expect(mockServer.files[v1Meta.fileId]!.content, equals(originalCurrentContent));
      await wipeLocalDatabase();
      await driveService.restoreFromCloud(recoveryPassphrase: passphrase);
      expect(await recordRepo.getRecordWithAsset('asset-safe-v1'), isNotNull);
      expect(await recordRepo.getRecordWithAsset('asset-unsaved-v2'), isNull);
    });

    test('throws notFound when restoring previous backup and none exists', () async {
      final passphrase = (await recoveryKeyService.getOrCreateRecoveryKey()).join(' ');

      await seedRichHouseholdData();
      await driveService.uploadEncryptedBackup(
        workspaceId: AppConstants.defaultWorkspaceId,
        recoveryPassphrase: passphrase,
      );
      expect(await driveService.getPreviousBackupMetadata(), isNull);

      await expectLater(
        () => driveService.restoreFromCloud(
          recoveryPassphrase: passphrase,
          usePrevious: true,
        ),
        throwsA(
          isA<GoogleDriveBackupException>().having(
            (e) => e.code,
            'code',
            GoogleDriveBackupErrorCode.notFound,
          ),
        ),
      );
    });
  });

  group('BackupSheet Encrypted Archive UI', () {
    late _ArchiveFiles files;
    late AppDatabase db;
    late BackupRepositoryImpl backupRepo;
    late BackupCryptoService cryptoService;
    late RecoveryKeyService recoveryKeyService;

    setUp(() async {
      files = _ArchiveFiles();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      backupRepo = BackupRepositoryImpl(db);
      cryptoService = BackupCryptoService(pbkdf2Iterations: 1000);
      recoveryKeyService = RecoveryKeyService(InMemorySecureKeyStore());

      final ws = await WorkspaceRepositoryImpl(db).getOrCreateDefaultWorkspace();
      await CategoryRepositoryImpl(db).seedDefaultCategories(ws.id);
    });

    tearDown(() async {
      await db.close();
    });

    Widget buildSheet({ThemeData? theme}) {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          backupRepositoryProvider.overrideWithValue(backupRepo),
          backupCryptoServiceProvider.overrideWithValue(cryptoService),
          recoveryKeyServiceProvider.overrideWithValue(recoveryKeyService),
          localArchiveFilesProvider.overrideWithValue(files),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.lightTheme,
          home: const Scaffold(body: BackupSheet()),
        ),
      );
    }

    Future<void> tap(WidgetTester tester, String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('encryption failure never offers bytes to the file picker', (tester) async {
      cryptoService = _FailingCrypto();
      await tester.pumpWidget(buildSheet());
      await tester.pumpAndSettle();
      await tap(tester, 'Save encrypted backup');
      expect(files.name, isNull);
      expect(find.textContaining('Could not encrypt'), findsOneWidget);
      expect(find.text('Copy JSON'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('cancel and file errors do not report success', (tester) async {
      files.cancel = true;
      await tester.pumpWidget(buildSheet());
      await tester.pumpAndSettle();
      await tap(tester, 'Save encrypted backup');
      expect(find.text('Save canceled.'), findsOneWidget);
      files.fail = true;
      await tap(tester, 'Save encrypted backup');
      expect(find.textContaining('Could not encrypt or save'), findsOneWidget);
      expect(find.text('Encrypted backup saved.'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('plaintext is rejected as a file and accepted only via explicit legacy import', (tester) async {
      final plain = await backupRepo.exportBackupToJson(AppConstants.defaultWorkspaceId);
      files.bytes = utf8.encode(plain);
      await tester.pumpWidget(buildSheet());
      await tester.pumpAndSettle();
      await tap(tester, 'Restore Vault');
      await tap(tester, 'Open .domora backup');
      expect(find.textContaining('Choose an encrypted'), findsOneWidget);
      expect(find.text('Restore Vault Now'), findsNothing);
      expect(find.byKey(const Key('restore_archive_json_field')), findsNothing);
      await tap(tester, 'Import legacy JSON');
      await tester.enterText(find.byKey(const Key('restore_archive_json_field')), plain);
      await tester.pumpAndSettle();
      await tap(tester, 'Validate Archive Integrity');
      expect(find.text('Archive Integrity Verified'), findsOneWidget);
      await tap(tester, 'Use .domora file');
      expect(find.text('Restore Vault Now'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('saves an encrypted .domora file and validates it with the original key', (tester) async {
      await tester.pumpWidget(buildSheet(theme: AppTheme.darkTheme));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('export_encrypt_toggle')), findsNothing);
      await tap(tester, 'Save encrypted backup');
      expect(find.text('Encrypted backup saved.'), findsOneWidget);
      expect(find.text('Copy Encrypted JSON'), findsNothing);
      expect(files.name, endsWith('.domora'));
      final envelope = utf8.decode(files.bytes!);
      expect(BackupCryptoService.isEncryptedEnvelope(envelope), isTrue);
      final passphrase = (await recoveryKeyService.getRecoveryKey())!.join(' ');
      expect(envelope, isNot(contains(passphrase)));
      expect(envelope, isNot(contains(AppConstants.defaultWorkspaceId)));

      await tap(tester, 'Restore Vault');
      await tap(tester, 'Open .domora backup');
      expect(find.byKey(const Key('restore_recovery_key_field')), findsOneWidget);
      expect(find.text('Encrypted archive detected (AES-256-GCM)'), findsOneWidget);

      // Wrong recovery key shows clear decryption error
      await tester.enterText(
        find.byKey(const Key('restore_recovery_key_field')),
        'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
      );
      await tester.pumpAndSettle();

      final validateBtn = find.byKey(const Key('validate_archive_button'));
      await tester.ensureVisible(validateBtn);
      await tester.tap(validateBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not decrypt backup'), findsOneWidget);

      // Correct recovery key decrypts and verifies archive integrity
      await tester.enterText(
        find.byKey(const Key('restore_recovery_key_field')),
        passphrase,
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(validateBtn);
      await tester.tap(validateBtn);
      await tester.pumpAndSettle();

      expect(find.text('Archive Integrity Verified'), findsOneWidget);

      await tap(tester, 'Import legacy JSON');
      await tester.enterText(find.byKey(const Key('restore_archive_json_field')), envelope);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('restore_recovery_key_field')), passphrase);
      await tester.pumpAndSettle();
      expect(find.text('Decrypt & Validate Archive'), findsOneWidget);
      // Settle the scroll after editing before hit-testing the whole button.
      await tester.ensureVisible(validateBtn);
      await tester.pumpAndSettle();
      await tester.tap(validateBtn.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Archive Integrity Verified'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}

class _ArchiveFiles implements LocalArchiveFiles {
  String? name;
  Uint8List? bytes;
  bool cancel = false;
  bool fail = false;

  @override
  Future<bool> save(String fileName, Uint8List content) async {
    name = fileName;
    if (fail) throw StateError('Save failed');
    if (cancel) return false;
    bytes = content;
    return true;
  }

  @override
  Future<Uint8List?> open() async => bytes;
}

class _FailingCrypto extends BackupCryptoService {
  @override
  Future<String> encryptJson({
    required String plaintextJson,
    required String recoveryPassphrase,
  }) async => throw StateError('Encryption failed');
}
