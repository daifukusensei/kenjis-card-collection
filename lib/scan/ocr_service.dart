import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../images/photo_crop.dart';
import 'card_strips.dart';
import 'ocr_page.dart';

/// Reads text from a photo file. Interface so tests use recorded pages.
abstract interface class OcrService {
  Future<OcrPage> read(String imagePath);

  /// Only the card's name and number, in less time than [read]. [corners]: the
  /// card in the photo, as in [CardPhoto.corners].
  Future<OcrPage> readStrips(String imagePath, List<ui.Offset> corners);

  /// Loads the model, so the first photo doesn't wait for it.
  Future<void> warmUp();
  Future<void> dispose();
}

/// On-device ML Kit text recognition with the Japanese script model, which
/// also reads Latin text: one pass covers EN and JA cards.
class MlKitOcrService implements OcrService {
  final _recognizer = TextRecognizer(script: TextRecognitionScript.japanese);

  Future<void>? _warm;

  @override
  Future<void> warmUp() => _warm ??= _recognizer.processImage(_picture(Uint8List(64 * 64 * 4), 64, 64));

  @override
  Future<OcrPage> read(String imagePath) async =>
      _logged('OCR', await _read(InputImage.fromFilePath(imagePath)));

  @override
  Future<OcrPage> readStrips(String imagePath, List<ui.Offset> corners) async {
    final photo = await loadPhoto(imagePath);
    final size = ui.Size(photo.width * 1.0, photo.height * 1.0);
    final xs = [for (final c in corners) c.dx * size.width]..sort();
    final ys = [for (final c in corners) c.dy * size.height]..sort();
    final strips = CardStrips(ui.Rect.fromLTRB(xs.first, ys.first, xs.last, ys.last), size);
    final recorder = ui.PictureRecorder();
    strips.paint(ui.Canvas(recorder), photo);
    final drawing = recorder.endRecording();
    final w = strips.size.width.toInt(), h = strips.size.height.toInt();
    final image = await drawing.toImage(w, h);
    drawing.dispose();
    photo.dispose();
    final rgba = await image.toByteData();
    image.dispose();
    return _logged('OCR strips', strips.inPhoto(await _read(_picture(rgba!.buffer.asUint8List(), w, h))));
  }

  static InputImage _picture(Uint8List rgba, int w, int h) => InputImage.fromBitmap(bitmap: rgba, width: w, height: h);

  Future<OcrPage> _read(InputImage image) async {
    final text = await _recognizer.processImage(image);
    return OcrPage([
      for (final block in text.blocks)
        for (final line in block.lines)
          OcrLine(
            line.text,
            line.boundingBox.left,
            line.boundingBox.top,
            line.boundingBox.right,
            line.boundingBox.bottom,
          ),
    ]);
  }

  static OcrPage _logged(String what, OcrPage page) {
    // Logged in release too (print reaches logcat as I/flutter): the source
    // of recorded fixtures in test/fixtures/ocr_*.json.
    if (kReleaseMode || kDebugMode) {
      // ignore: avoid_print
      print('CardTracker $what ${jsonEncode(page.toJson())}');
    }
    return page;
  }

  @override
  Future<void> dispose() => _recognizer.close();
}
