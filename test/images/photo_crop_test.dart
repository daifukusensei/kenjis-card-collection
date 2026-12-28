import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kenjis_card_collection/images/photo_crop.dart';

Offset _apply(Float64List m, Offset p) {
  final w = m[3] * p.dx + m[7] * p.dy + m[15];
  return Offset((m[0] * p.dx + m[4] * p.dy + m[12]) / w, (m[1] * p.dx + m[5] * p.dy + m[13]) / w);
}

void _expectNear(Offset a, Offset b, [double within = 1e-6]) =>
    expect((a - b).distance, lessThan(within), reason: '$a is not $b');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the four corners land on the corners of the card', () {
    const size = Size(730, 1020);
    for (final quad in const [
      [Offset(10, 20), Offset(400, 20), Offset(400, 600), Offset(10, 600)],
      [Offset(120, 80), Offset(690, 140), Offset(640, 930), Offset(60, 850)], // tilted, in perspective
    ]) {
      final m = perspectiveToRect(quad, size);
      _expectNear(_apply(m, quad[0]), Offset.zero);
      _expectNear(_apply(m, quad[1]), const Offset(730, 0));
      _expectNear(_apply(m, quad[2]), const Offset(730, 1020));
      _expectNear(_apply(m, quad[3]), const Offset(0, 1020));
      // Straight lines stay straight: the diagonals still cross in the middle.
      final d1 = quad[2] - quad[0], d2 = quad[3] - quad[1], s = quad[1] - quad[0];
      final t = (s.dx * d2.dy - s.dy * d2.dx) / (d1.dx * d2.dy - d1.dy * d2.dx);
      _expectNear(_apply(m, quad[0] + d1 * t), const Offset(365, 510));
    }
  });

  group('crop', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('crop'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// A card with a differently coloured quarter per corner, on grey.
    const quad = [Offset(150, 100), Offset(520, 140), Offset(480, 700), Offset(110, 640)];
    img.Image photo() {
      final p = img.Image(width: 600, height: 800)..clear(img.ColorRgb8(128, 128, 128));
      final m = perspectiveToRect(quad, const Size(2, 2));
      final colours = [
        [img.ColorRgb8(255, 0, 0), img.ColorRgb8(0, 255, 0)],
        [img.ColorRgb8(255, 255, 0), img.ColorRgb8(0, 0, 255)],
      ];
      for (final px in p) {
        final c = _apply(m, Offset(px.x + .5, px.y + .5));
        if (c.dx > 0 && c.dx < 2 && c.dy > 0 && c.dy < 2) {
          p.setPixel(px.x, px.y, colours[c.dy.toInt()][c.dx.toInt()]);
        }
      }
      return p;
    }

    Future<void> expectCard(String path) async {
      final jpeg = await cropCardPhoto(path, [for (final c in quad) Offset(c.dx / 600, c.dy / 800)]);
      expect(jpeg.take(2), [0xFF, 0xD8]);
      final card = img.decodeJpg(jpeg)!;
      expect((card.width, card.height), (730, 1020));
      void colour(int x, int y, List<int> rgb) {
        final p = card.getPixel(x, y);
        for (final (i, v) in [p.r, p.g, p.b].indexed) {
          expect(v, closeTo(rgb[i], 40), reason: 'at $x,$y: $p');
        }
      }

      colour(25, 25, [255, 0, 0]);
      colour(705, 25, [0, 255, 0]);
      colour(25, 995, [255, 255, 0]);
      colour(705, 995, [0, 0, 255]);
      colour(340, 480, [255, 0, 0]);
      colour(390, 540, [0, 0, 255]);
    }

    test('cuts out and straightens a tilted card', () async {
      final f = File('${dir.path}/a.jpg')..writeAsBytesSync(img.encodeJpg(photo(), quality: 95));
      await expectCard(f.path);
    });

    test('a photo stored sideways (EXIF, as phones do) is read upright', () async {
      final sideways = img.copyRotate(photo(), angle: -90)..exif.imageIfd.orientation = 6;
      final f = File('${dir.path}/b.jpg')..writeAsBytesSync(img.encodeJpg(sideways, quality: 95));
      final read = await loadPhoto(f.path);
      expect((read.width, read.height), (600, 800));
      final small = await loadPhoto(f.path, maxSide: 400);
      expect((small.width, small.height), (300, 400));
      await expectCard(f.path);
    });
  });

  group('card frame in the photo', () {
    const area = Size(400, 800);
    final frame = Rect.fromCenter(center: const Offset(200, 360), width: 300, height: 420);

    test('photo shaped like the preview', () {
      // 9:16 preview: 400 × 711, centred.
      final c = guideCorners(frame: frame, area: area, previewAspect: 9 / 16, photo: const Size(1080, 1920));
      _expectNear(c[0], const Offset(50 / 400, (150 - 400 + 355.5555) / 711.1111), 1e-3);
      _expectNear(c[2], const Offset(350 / 400, (570 - 400 + 355.5555) / 711.1111), 1e-3);
    });

    test('a 3:4 photo of the same view is wider than the 9:16 preview', () {
      final c = guideCorners(frame: frame, area: area, previewAspect: 9 / 16, photo: const Size(1440, 1920));
      // Same height; the card takes a smaller share of the width, still centred.
      expect(c[0].dx + c[1].dx, closeTo(1, 1e-9));
      expect(c[1].dx - c[0].dx, closeTo(300 * (1920 / 711.1111) / 1440, 1e-3));
    });

    test('a photo turned another way falls back to a centred card', () {
      const photo = Size(1920, 1080);
      expect(guideCorners(frame: frame, area: area, previewAspect: 9 / 16, photo: photo), centredCorners(photo));
    });
  });

  test('usable corners: in order, not folded, not tiny', () {
    expect(isUsableQuad(centredCorners(const Size(1000, 1000))), isTrue);
    const a = Offset(.1, .1), b = Offset(.9, .1), c = Offset(.9, .9), d = Offset(.1, .9);
    expect(isUsableQuad(const [a, b, c, d]), isTrue);
    expect(isUsableQuad(const [b, a, c, d]), isFalse, reason: 'crossed');
    expect(isUsableQuad(const [a, b, Offset(.3, .3), d]), isFalse, reason: 'folded in');
    expect(isUsableQuad(const [a, Offset(.12, .1), Offset(.12, .12), Offset(.1, .12)]), isFalse);
  });
}
