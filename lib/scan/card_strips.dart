import 'dart:ui';

import 'ocr_page.dart';

/// The two parts of a card photo that say which card it is: the name at the
/// top, the number and set code at the bottom. Reading time grows with the
/// lines of text in the picture, so the attacks between them are left out.
/// The strips are put one above the other in one picture.
class CardStrips {
  const CardStrips._(this.top, this.bottom);

  /// [card]: the card's outline in the photo, in pixels, as the camera's frame
  /// has it: the card may lie a little off it, hence the margins.
  factory CardStrips(Rect card, Size photo) {
    final dx = card.width * _margin, dy = card.height * _margin;
    final all = Offset.zero & photo;
    return CardStrips._(
      Rect.fromLTRB(card.left - dx, card.top - dy, card.right + dx, card.top + card.height * _topEnd).intersect(all),
      Rect.fromLTRB(card.left - dx, card.top + card.height * _bottomStart, card.right + dx, card.bottom + dy)
          .intersect(all),
    );
  }

  // Narrower strips (0.15, 0.88) read the small number of old cards worse
  // (emulator, 2026-12-27).
  static const _margin = 0.08, _topEnd = 0.20, _bottomStart = 0.82;

  /// Between the strips in the picture, so no line spans both.
  static const _gap = 40.0;

  /// Where the strips are in the photo.
  final Rect top, bottom;

  Size get size => Size(top.width.roundToDouble(), (top.height + _gap + bottom.height).roundToDouble());

  /// Where the bottom strip starts in the picture.
  double get _bottomAt => top.height + _gap;

  void paint(Canvas canvas, Image photo) {
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas
      ..drawColor(const Color(0xFF808080), BlendMode.src)
      ..drawImageRect(photo, top, Offset.zero & top.size, paint)
      ..drawImageRect(photo, bottom, Offset(0, _bottomAt) & bottom.size, paint);
  }

  /// [read] off the picture, with every line back at its place in the photo:
  /// the parser goes by how high on the card a line is.
  OcrPage inPhoto(OcrPage read) => OcrPage([
    for (final l in read.lines)
      if (l.centreY < top.height + _gap / 2)
        _moved(l, top.topLeft)
      else
        _moved(l, bottom.topLeft - Offset(0, _bottomAt)),
  ]);

  static OcrLine _moved(OcrLine l, Offset by) =>
      OcrLine(l.text, l.left + by.dx, l.top + by.dy, l.right + by.dx, l.bottom + by.dy);
}
