import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../app_info.dart';

/// Moving backup files in and out of the app. Interface so widget tests
/// don't open system pickers.
abstract interface class BackupFiles {
  /// "Save as" dialog; false when cancelled.
  Future<bool> save(String fileName, String json);

  /// Android share sheet (Drive, email, …).
  Future<void> share(String fileName, String json);

  /// File picker; null when cancelled.
  Future<String?> pick();
}

class PlatformBackupFiles implements BackupFiles {
  @override
  Future<bool> save(String fileName, String json) async {
    final uri = await FilePicker.saveFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(json)),
      mimeType: 'application/json',
      dialogTitle: 'Save backup',
    );
    return uri != null;
  }

  @override
  Future<void> share(String fileName, String json) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsString(json, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: 'application/json')], subject: '$appName backup'),
    );
  }

  @override
  Future<String?> pick() async {
    // FileType.any: Android's JSON mime filter hides files some apps saved as
    // text/plain or octet-stream.
    final files = await FilePicker.pickFiles(dialogTitle: 'Choose a backup');
    if (files.isEmpty) return null;
    return utf8.decode(await files.first.readAsBytes(), allowMalformed: true);
  }
}

final backupFilesProvider = Provider<BackupFiles>((ref) => PlatformBackupFiles());
