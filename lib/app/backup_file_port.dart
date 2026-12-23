import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Port over the system "save as" and "open" screens.
abstract class BackupFilePort {
  /// Returns false when the user cancelled.
  Future<bool> save({required String fileName, required Uint8List bytes});

  /// Returns null when the user cancelled.
  Future<Uint8List?> open();
}

class SystemBackupFilePort implements BackupFilePort {
  static const int maxBytes = 50 * 1024 * 1024;

  const SystemBackupFilePort();

  @override
  Future<bool> save(
      {required String fileName, required Uint8List bytes}) async {
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes);
    return uri != null;
  }

  @override
  Future<Uint8List?> open() async {
    // Any type: Android has no MIME type for .mysenc files. The header is
    // validated on import.
    final file = await FilePicker.pickFile();
    if (file == null) return null;
    final size = await file.length();
    if (size != null && size > maxBytes) {
      throw const FormatException('file is too large to be a backup');
    }
    return file.readAsBytes();
  }
}
