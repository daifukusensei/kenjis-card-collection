import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';

import '../app_info.dart';
import '../catalog/catalog_models.dart';

/// Puts a card picture in the phone's gallery (user, 0.20.0: "Save to
/// device"). Interface so widget tests don't call the platform.
abstract interface class PictureSaver {
  /// Saves [bytes] (the JPEG of an own photo or TCGdex's WebP, as they are, or a
  /// placeholder's PNG)
  /// as [name] in the gallery's album [album]. Throws [PictureSaveError].
  Future<void> save(Uint8List bytes, String name);

  /// Where it lands, for the message: "Pictures › Kenji's Card Collection".
  String get album;
}

/// Why a save failed, worded for the message line.
class PictureSaveError implements Exception {
  const PictureSaveError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// MediaStore through the gal plugin: no permission on Android 11 and later;
/// Android 7–10 ask once for storage (manifest, maxSdkVersion 29).
class GalleryPictureSaver implements PictureSaver {
  @override
  String get album => appName;

  @override
  Future<void> save(Uint8List bytes, String name) async {
    try {
      if (!await Gal.hasPermission(toAlbum: true) && !await Gal.requestPermission(toAlbum: true)) {
        throw const PictureSaveError('No permission to save pictures');
      }
      await Gal.putImageBytes(bytes, album: album, name: name);
    } on GalException catch (e) {
      // The whole cause, as on every on-screen error (conventions).
      throw PictureSaveError(switch (e.type) {
        GalExceptionType.permissionDenied => 'No permission to save pictures',
        GalExceptionType.notEnoughSpace => 'Not enough space on the phone',
        _ => '${e.type.message}: ${e.platformException.message ?? e.platformException.code}',
      });
    }
  }
}

final pictureSaverProvider = Provider<PictureSaver>((ref) => GalleryPictureSaver());

/// The gallery file name of [card]'s picture, without extension: name, set
/// and number, language ("Pikachu sv1-25 EN"). Characters a file name can't
/// hold become spaces.
String pictureFileName(CardRef card) {
  final raw = '${card.name} ${card.cardId} ${card.language.code}';
  return raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}
