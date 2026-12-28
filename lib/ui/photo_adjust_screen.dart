import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../images/photo_crop.dart';
import 'widgets/bottom_bar.dart';

/// The photo with the card's four corners to drag into place. Pops
/// with the photo and its corners; null when the user goes back. Reset and
/// Done on the bottom bar (user, 0.45.1).
class PhotoAdjustScreen extends StatefulWidget {
  const PhotoAdjustScreen({super.key, required this.photo});

  final CardPhoto photo;

  @override
  State<PhotoAdjustScreen> createState() => _PhotoAdjustScreenState();
}

class _PhotoAdjustScreenState extends State<PhotoAdjustScreen> {
  ui.Image? _image;
  Object? _error;
  late List<Offset> _corners;

  /// Where the corners were when the screen opened, for Reset.
  late final List<Offset> _start;

  /// The corner being dragged.
  int? _held;

  /// A drag takes the nearest corner within this distance.
  static const _reach = 48.0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final image = await loadPhoto(widget.photo.path, maxSide: 1600);
      if (!mounted) return image.dispose();
      setState(() {
        _image = image;
        _corners = _start = widget.photo.corners ?? centredCorners(Size(image.width * 1.0, image.height * 1.0));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  void _grab(Offset at, Size size) {
    var best = _reach;
    for (final (i, c) in _corners.indexed) {
      final d = (Offset(c.dx * size.width, c.dy * size.height) - at).distance;
      if (d < best) {
        best = d;
        _held = i;
      }
    }
  }

  /// Moves by the finger's travel, not to the finger: started beside a corner,
  /// the drag leaves it visible.
  void _drag(Offset delta, Size size) {
    final i = _held;
    if (i == null) return;
    final c = _corners[i];
    setState(() {
      _corners = [..._corners]
        ..[i] = Offset(
          (c.dx + delta.dx / size.width).clamp(0.0, 1.0),
          (c.dy + delta.dy / size.height).clamp(0.0, 1.0),
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    // Light in a light app, as the full-screen picture; only the camera is
    // always dark (user, 0.45.2).
    final theme = Theme.of(context);
    final background = theme.brightness == Brightness.dark ? Colors.black : theme.colorScheme.surface;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text('Adjust photo'),
        backgroundColor: background,
      ),
      body: Stack(
        children: [
          Positioned.fill(bottom: BottomBar.height, child: _body(context, image)),
          BottomBar.place(
            BottomBar.actions([
              (
                icon: Icons.restart_alt,
                label: 'Reset',
                tip: 'Reset corners',
                onTap: image != null && !listEquals(_corners, _start) ? () => setState(() => _corners = _start) : null,
                primary: false,
                key: null,
              ),
              (
                icon: Icons.check,
                label: 'Done',
                tip: 'Use these corners',
                onTap: image != null && isUsableQuad(_corners)
                    ? () => Navigator.of(context).pop(CardPhoto(widget.photo.path, _corners))
                    : null,
                primary: true,
                key: null,
              ),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, ui.Image? image) => Column(
    children: [
      Expanded(
        child: Padding(
          // Corners at the photo's edge stay easy to reach.
          padding: const EdgeInsets.all(24),
          child: Center(
            child: _error != null
                ? Text('Could not open the photo: $_error')
                : image == null
                ? const CircularProgressIndicator()
                : _editor(context, image),
          ),
        ),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Text(
          "Drag the four corners onto the card's corners.",
          textAlign: TextAlign.center,
        ),
      ),
    ],
  );

  /// The dark theme's primary in a light app too: its own is lost on the
  /// darkened photo.
  static Color _lineColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark ? scheme.primary : scheme.inversePrimary;

  Widget _editor(BuildContext context, ui.Image image) => AspectRatio(
    aspectRatio: image.width / image.height,
    child: LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (d) => _grab(d.localPosition, size),
          onPanUpdate: (d) => _drag(d.delta, size),
          onPanEnd: (_) => _held = null,
          onPanCancel: () => _held = null,
          child: CustomPaint(
            foregroundPainter: _CornersPainter(_corners, _lineColor(Theme.of(context).colorScheme)),
            child: RawImage(image: image, fit: BoxFit.fill),
          ),
        );
      },
    ),
  );
}

class _CornersPainter extends CustomPainter {
  _CornersPainter(this.corners, this.color);

  final List<Offset> corners;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final points = [for (final c in corners) Offset(c.dx * size.width, c.dy * size.height)];
    final card = Path()..addPolygon(points, true);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addPath(card, Offset.zero),
      Paint()..color = const Color(0x88000000),
    );
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(card, line);
    // Rings, so the card's own corner shows inside.
    for (final p in points) {
      canvas.drawCircle(p, 14, Paint()..color = const Color(0x44000000));
      canvas.drawCircle(p, 14, line..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_CornersPainter old) => old.corners != corners || old.color != color;
}
