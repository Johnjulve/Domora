import '../../records/domain/record.dart';
import 'document_item.dart';

/// Repository interface governing Document Vault persistence.
abstract class DocumentRepository {
  /// Creates a unified Record and its associated Document metadata within a database transaction.
  Future<void> createDocumentRecord({
    required Record record,
    required DocumentItem document,
  });

  /// Soft deletes a document record.
  Future<void> softDeleteDocument(String recordId);

  /// Atomically connects or disconnects a Vault document to/from an active asset record.
  Future<void> updateDocumentAssetLink({
    required String documentRecordId,
    required String? linkedAssetRecordId,
  });

  /// Atomically updates a Vault document's local file attachment metadata
  /// (e.g. when re-attaching a missing file after a cross-device restore).
  Future<void> updateDocumentFileAttachment({
    required String documentRecordId,
    required String fileName,
    required String? filePath,
    int? fileSizeBytes,
    String? mimeType,
  });

  /// Reactively observes active documents for a specific workspace.
  Stream<List<RecordWithDocument>> watchDocumentsByWorkspace(
    String workspaceId, {
    String? documentType,
    String? linkedAssetRecordId,
  });

  /// Queries active documents for a specific workspace.
  Future<List<RecordWithDocument>> getDocumentsByWorkspace(
    String workspaceId, {
    String? documentType,
    String? linkedAssetRecordId,
  });
}
