/// Text found in a photo, independent of the OCR engine so parsing runs in
/// host tests with recorded pages (`test/fixtures/ocr_*.json`).
library;

class OcrLine {
  const OcrLine(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left, top, right, bottom;

  double get height => bottom - top;
  double get centreY => (top + bottom) / 2;

  Map<String, Object> toJson() => {
    'text': text,
    'box': [left, top, right, bottom],
  };

  factory OcrLine.fromJson(Map<String, dynamic> j) {
    final b = (j['box'] as List).cast<num>();
    return OcrLine(j['text'] as String, b[0].toDouble(), b[1].toDouble(), b[2].toDouble(), b[3].toDouble());
  }
}

class OcrPage {
  const OcrPage(this.lines);

  final List<OcrLine> lines;

  Map<String, Object> toJson() => {'lines': [for (final l in lines) l.toJson()]};

  factory OcrPage.fromJson(Map<String, dynamic> j) => OcrPage([
    for (final l in (j['lines'] as List).cast<Map<String, dynamic>>()) OcrLine.fromJson(l),
  ]);

  /// Bounding box of all text: a stand-in for the card's outline.
  ({double top, double bottom}) get extent {
    if (lines.isEmpty) return (top: 0, bottom: 1);
    var top = double.infinity, bottom = double.negativeInfinity;
    for (final l in lines) {
      if (l.top < top) top = l.top;
      if (l.bottom > bottom) bottom = l.bottom;
    }
    return (top: top, bottom: bottom <= top ? top + 1 : bottom);
  }
}
