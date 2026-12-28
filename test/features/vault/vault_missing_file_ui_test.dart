import 'dart:async';
import 'dart:io';

import 'package:domora/core/constants/app_constants.dart';
import 'package:domora/core/providers/database_providers.dart';
import 'package:domora/core/theme/app_theme.dart';
import 'package:domora/features/records/domain/record.dart';
import 'package:domora/features/vault/domain/document_item.dart';
import 'package:domora/features/vault/presentation/vault_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

RecordWithDocument _buildDoc({
  required String id,
  required String title,
  String fileName = 'warranty.pdf',
  String? filePath,
  String documentType = 'warranty',
}) {
  final now = DateTime.utc(2026, 1, 1);
  return RecordWithDocument(
    record: Record(
      id: id,
      workspaceId: AppConstants.defaultWorkspaceId,
      recordType: 'document',
      title: title,
      createdAt: now,
      updatedAt: now,
    ),
    document: DocumentItem(
      recordId: id,
      fileName: fileName,
      filePath: filePath,
      documentType: documentType,
      fileSizeBytes: 2048,
      mimeType: 'application/pdf',
    ),
  );
}

Widget _wrapVaultScreen({
  required List<RecordWithDocument> docs,
  Future<bool> Function(String path)? fileExistsOverride,
  ThemeMode themeMode = ThemeMode.light,
}) {
  return ProviderScope(
    overrides: [
      activeDocumentsStreamProvider.overrideWith((ref) => Stream.value(docs)),
      dashboardDocumentsStreamProvider.overrideWith((ref) => Stream.value(docs)),
      activeAssetsStreamProvider.overrideWith((ref) => Stream.value(const [])),
      workspaceLicensePlatesStreamProvider.overrideWith((ref) => Stream.value(const {})),
      localFileExistsProvider.overrideWith(
        (ref, path) => fileExistsOverride != null ? fileExistsOverride(path) : Future.value(false),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: const VaultScreen(),
    ),
  );
}

void main() {
  group('Vault missing-file UX', () {
    testWidgets('shows missing-file badge and detail banner with re-attach button in light mode',
        (tester) async {
      const missingPath = '/restored/vault/missing_warranty.pdf';
      final missingDoc = _buildDoc(
        id: 'doc-missing',
        title: 'Fridge Warranty',
        filePath: missingPath,
      );

      await tester.pumpWidget(
        _wrapVaultScreen(
          docs: [missingDoc],
          fileExistsOverride: (_) => Future.value(false),
          themeMode: ThemeMode.light,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_badge_doc-missing')), findsOneWidget);
      expect(find.text('FILE MISSING'), findsOneWidget);

      await tester.tap(find.text('Fridge Warranty'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsOneWidget);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsOneWidget);
      expect(find.text('Open / View Document'), findsNothing);
    });

    testWidgets('shows missing-file badge and detail banner with re-attach button in dark mode',
        (tester) async {
      const missingPath = '/restored/vault/dark_missing.pdf';
      final missingDoc = _buildDoc(
        id: 'doc-dark-missing',
        title: 'Car OR/CR',
        filePath: missingPath,
      );

      await tester.pumpWidget(
        _wrapVaultScreen(
          docs: [missingDoc],
          fileExistsOverride: (_) => Future.value(false),
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_badge_doc-dark-missing')), findsOneWidget);

      await tester.tap(find.text('Car OR/CR'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsOneWidget);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsOneWidget);
      expect(find.text('Open / View Document'), findsNothing);
    });

    testWidgets('metadata-only docs show no missing-file badge, banner, or open button',
        (tester) async {
      final nullPathDoc = _buildDoc(
        id: 'doc-meta-null',
        title: 'Metadata Null Doc',
        filePath: null,
      );
      final emptyPathDoc = _buildDoc(
        id: 'doc-meta-empty',
        title: 'Metadata Empty Doc',
        filePath: '',
      );
      final whitespacePathDoc = _buildDoc(
        id: 'doc-meta-whitespace',
        title: 'Metadata Whitespace Doc',
        filePath: '   ',
      );

      await tester.pumpWidget(
        _wrapVaultScreen(
          docs: [nullPathDoc, emptyPathDoc, whitespacePathDoc],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_badge_doc-meta-null')), findsNothing);
      expect(find.byKey(const Key('vault_missing_file_badge_doc-meta-empty')), findsNothing);
      expect(find.byKey(const Key('vault_missing_file_badge_doc-meta-whitespace')), findsNothing);
      expect(find.text('FILE MISSING'), findsNothing);

      await tester.tap(find.text('Metadata Null Doc'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsNothing);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsNothing);
      expect(find.text('Open / View Document'), findsNothing);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Metadata Empty Doc'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsNothing);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsNothing);
      expect(find.text('Open / View Document'), findsNothing);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Metadata Whitespace Doc'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsNothing);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsNothing);
      expect(find.text('Open / View Document'), findsNothing);
    });

    testWidgets('present file shows no missing-file badge and keeps Open / View Document action',
        (tester) async {
      const presentPath = '/local/vault/present_manual.pdf';
      final presentDoc = _buildDoc(
        id: 'doc-present',
        title: 'Dryer Manual',
        filePath: presentPath,
      );

      await tester.pumpWidget(
        _wrapVaultScreen(
          docs: [presentDoc],
          fileExistsOverride: (_) => Future.value(true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_badge_doc-present')), findsNothing);
      expect(find.text('FILE MISSING'), findsNothing);

      await tester.tap(find.text('Dryer Manual'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vault_missing_file_banner')), findsNothing);
      expect(find.byKey(const Key('vault_reattach_file_button')), findsNothing);
      expect(find.text('Open / View Document'), findsOneWidget);
    });

    testWidgets('does not show FILE MISSING while existence check is loading or errors',
        (tester) async {
      const loadingPath = '/local/vault/loading.pdf';
      const errorPath = '/local/vault/error.pdf';
      final loadingCompleter = Completer<bool>();

      await tester.pumpWidget(
        _wrapVaultScreen(
          docs: [
            _buildDoc(id: 'doc-loading', title: 'Loading Doc', filePath: loadingPath),
            _buildDoc(id: 'doc-error', title: 'Error Doc', filePath: errorPath),
          ],
          fileExistsOverride: (path) => path == errorPath
              ? Future<bool>.error(Exception('disk read failed'))
              : loadingCompleter.future,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('vault_missing_file_badge_doc-loading')), findsNothing);
      expect(find.byKey(const Key('vault_missing_file_badge_doc-error')), findsNothing);
      expect(find.text('FILE MISSING'), findsNothing);
    });

    test('localFileExistsProvider propagates I/O errors as AsyncError instead of false', () async {
      final container = ProviderContainer(retry: (_, _) => null);
      addTearDown(container.dispose);

      const unreadablePath = '/unreadable/vault/doc.pdf';
      await IOOverrides.runZoned(
        () async {
          final sub = container.listen(localFileExistsProvider(unreadablePath), (_, _) {});
          addTearDown(sub.close);

          await expectLater(
            container.read(localFileExistsProvider(unreadablePath).future),
            throwsA(isA<FileSystemException>()),
          );
          expect(container.read(localFileExistsProvider(unreadablePath)).hasError, isTrue);
        },
        createFile: (path) => _ThrowingExistsFile(path),
      );
    });
  });
}

class _ThrowingExistsFile implements File {
  _ThrowingExistsFile(this.path);

  @override
  final String path;

  @override
  Future<bool> exists() => Future.error(FileSystemException('Permission denied', path));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
