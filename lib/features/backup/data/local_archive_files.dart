import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final localArchiveFilesProvider = Provider((ref) => LocalArchiveFiles());

/// The platform dialog writes the bytes directly, including to Android content URIs.
class LocalArchiveFiles {
  Future<bool> save(String fileName, Uint8List bytes) async {
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes);
    return uri != null;
  }

  Future<Uint8List?> open() async {
    // Android may not have a MIME mapping for .domora.
    final file = await FilePicker.pickFile();
    if (file == null) return null;
    if (!file.name.toLowerCase().endsWith('.domora')) {
      throw const FormatException('Choose a .domora file.');
    }
    return file.readAsBytes();
  }
}
