import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Size of a stored own photo: a card's 63 × 88 mm, about as sharp as the
/// catalog's pictures.
const cardPhotoSize = ui.Size(730, 1020);

const _cardAspect = 63 / 88;

/// A photo of a card: the file, and where the card is in it.
class CardPhoto {
  const CardPhoto(this.path, [this.corners]);

  final String path;

  /// Top left, top right, bottom right, bottom left, as fractions of the
  /// upright photo. Null when unknown (a photo from the gallery).
  final List<ui.Offset>? corners;
}

/// Reads [path] upright (EXIF rotation applied), at most [maxSide] pixels on
/// its long side.
Future<ui.Image> loadPhoto(String path, {int maxSide = 2400}) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final scale = math.min(1.0, maxSide / math.max(w, h));
      return ui.TargetImageSize(width: (w * scale).round(), height: (h * scale).round());
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// The card cut out of [path] at [corners] and straightened, as a JPEG.
Future<Uint8List> cropCardPhoto(String path, List<ui.Offset> corners) async {
  final photo = await loadPhoto(path);
  final w = cardPhotoSize.width.toInt(), h = cardPhotoSize.height.toInt();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder, ui.Offset.zero & cardPhotoSize)
    ..transform(
      perspectiveToRect([
        for (final c in corners) ui.Offset(c.dx * photo.width, c.dy * photo.height),
      ], cardPhotoSize),
    )
    ..drawImage(photo, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.medium);
  final picture = recorder.endRecording();
  final cut = await picture.toImage(w, h);
  picture.dispose();
  photo.dispose();
  final rgba = await cut.toByteData();
  cut.dispose();
  return _encodeInBackground(rgba!.buffer.asUint8List(), w, h);
}

Future<Uint8List> _encodeInBackground(Uint8List rgba, int w, int h) =>
    Isolate.run(() => _encodeJpeg(rgba, w, h));

Uint8List _encodeJpeg(Uint8List rgba, int w, int h) => img.encodeJpg(
  img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, numChannels: 4),
  quality: 88,
);

/// The transform that takes [quad] (top left, top right, bottom right, bottom
/// left) to a rectangle of [size], as a column-major 4 × 4 matrix.
Float64List perspectiveToRect(List<ui.Offset> quad, ui.Size size) {
  final [p0, p1, p2, p3] = quad;
  // Unit square to quad (Heckbert 1989), then inverted.
  final d1 = p1 - p2, d2 = p3 - p2, s = p0 - p1 + p2 - p3;
  final det = d1.dx * d2.dy - d2.dx * d1.dy;
  final g = (s.dx * d2.dy - d2.dx * s.dy) / det;
  final h = (d1.dx * s.dy - s.dx * d1.dy) / det;
  final a = p1.dx - p0.dx + g * p1.dx, b = p3.dx - p0.dx + h * p3.dx, c = p0.dx;
  final d = p1.dy - p0.dy + g * p1.dy, e = p3.dy - p0.dy + h * p3.dy, f = p0.dy;
  final k = a * (e - f * h) - b * (d - f * g) + c * (d * h - e * g);
  final sx = size.width / k, sy = size.height / k;
  return Float64List(16)
    ..[0] = (e - f * h) * sx
    ..[4] = (c * h - b) * sx
    ..[12] = (b * f - c * e) * sx
    ..[1] = (f * g - d) * sy
    ..[5] = (a - c * g) * sy
    ..[13] = (c * d - a * f) * sy
    ..[3] = (d * h - e * g) / k
    ..[7] = (b * g - a * h) / k
    ..[15] = (a * e - b * d) / k
    ..[10] = 1;
}

/// A card shape that can be straightened: corners in order, no crossing or
/// folded-in corner, not tiny.
bool isUsableQuad(List<ui.Offset> q) {
  for (var i = 0; i < 4; i++) {
    final a = q[(i + 1) % 4] - q[i], b = q[(i + 2) % 4] - q[(i + 1) % 4];
    if (a.dx * b.dy - a.dy * b.dx < 0.005) return false;
  }
  return true;
}

List<ui.Offset> _fractions(ui.Rect r, ui.Size photo) => [
  for (final c in [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft])
    ui.Offset((c.dx / photo.width).clamp(0.0, 1.0), (c.dy / photo.height).clamp(0.0, 1.0)),
];

/// A card in the middle of the photo: the start for adjusting by hand.
List<ui.Offset> centredCorners(ui.Size photo) {
  final h = 0.9 * math.min(photo.height, photo.width / _cardAspect);
  return _fractions(
    ui.Rect.fromCenter(center: photo.center(ui.Offset.zero), width: h * _cardAspect, height: h),
    photo,
  );
}

/// Where the camera's card [frame] is in the photo. The preview, of
/// [previewAspect] (width / height), is fitted into the middle of [area]. The
/// photo can have another shape than the preview: both show the same long side
/// of the sensor, around the same centre.
List<ui.Offset> guideCorners({
  required ui.Rect frame,
  required ui.Size area,
  required double previewAspect,
  required ui.Size photo,
}) {
  // Turned another way than the screen: the frame says nothing.
  if ((photo.width > photo.height) != (previewAspect > 1)) return centredCorners(photo);
  final previewWidth = math.min(area.width, area.height * previewAspect);
  final previewLong = math.max(previewWidth, previewWidth / previewAspect);
  final scale = photo.longestSide / previewLong;
  final centre = photo.center(ui.Offset.zero) + (frame.center - area.center(ui.Offset.zero)) * scale;
  return _fractions(
    ui.Rect.fromCenter(center: centre, width: frame.width * scale, height: frame.height * scale),
    photo,
  );
}
