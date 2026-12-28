import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../images/photo_crop.dart';
import '../providers.dart';
import 'card_detail_screen.dart' show loadCardPage;
import 'last_picks.dart';
import 'photo_adjust_screen.dart';
import 'scan_result_screen.dart';
import 'tour/tour.dart';
import 'widgets/card_image.dart';
import 'widgets/messages.dart';

/// Camera with a card-shaped guide. Take a photo (or pick one) → OCR →
/// matches → confirm screen, price first; Add and "Scan again" both come
/// back here: the camera stays open wherever it was opened from (user,
/// 0.22.2).
/// [ScanScreen.photo] only takes a photo of a known card.
class ScanScreen extends ConsumerStatefulWidget {
  /// [collectionId]: the collection scanned from; null from Home (the
  /// confirm screen asks where to add).
  const ScanScreen({super.key, this.collectionId}) : photoOnly = false, review = false;

  /// Pops with a [CardPhoto] instead of identifying the card. [review]: show
  /// the corners to adjust first; photos from the gallery always do.
  const ScanScreen.photo({super.key, this.review = false}) : collectionId = null, photoOnly = true;

  final int? collectionId;

  /// Only take a photo of a known card.
  final bool photoOnly;
  final bool review;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _cameraError;
  bool _busy = false;

  /// The camera is in use by the retake screen on top of this one.
  bool _lent = false;

  /// The camera area, to find the card frame in the photo.
  Size _area = Size.zero;

  /// The last screen's camera closing: two open at once fail.
  static Future<void> _closing = Future.value();

  late final LastPicks _picks;

  @override
  void initState() {
    super.initState();
    _picks = ref.read(lastPicksProvider);
    WidgetsBinding.instance.addObserver(this);
    _startCamera();
    if (!widget.photoOnly) ref.read(scanServiceProvider).warmUp();
  }

  @override
  void dispose() {
    // Not the camera for a card's own photo: Find or a collection is still open.
    if (!widget.photoOnly) _picks.reset();
    WidgetsBinding.instance.removeObserver(this);
    if (_camera case final c?) _closing = c.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _camera;
    if (state == AppLifecycleState.inactive) {
      _camera = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && c == null && !_lent) {
      _startCamera();
    }
  }

  Future<void> _startCamera() async {
    try {
      await _closing;
      final cams = await availableCameras();
      if (cams.isEmpty) {
        throw CameraException('none', 'No camera on this device');
      }
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final c = CameraController(back, ResolutionPreset.veryHigh, enableAudio: false);
      await c.initialize();
      await c.setFlashMode(FlashMode.off);
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _camera = c;
        _cameraError = null;
      });
    } on CameraException catch (e) {
      if (mounted) {
        setState(
          () => _cameraError = e.code == 'CameraAccessDenied'
              ? 'Camera permission denied. Allow it in Android settings, or pick a photo.'
              : 'Camera unavailable: ${e.code}: ${e.description}',
        );
      }
    }
  }

  Future<void> _capture() async {
    final c = _camera;
    if (c == null || !c.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      final aspect = c.value.aspectRatio;
      final area = _area;
      final watch = Stopwatch()..start();
      final file = await c.takePicture();
      // ignore: avoid_print
      print('CardTracker scan: photo taken in ${watch.elapsedMilliseconds} ms');
      final corners = await _frameIn(file.path, area, area.width > area.height ? aspect : 1 / aspect);
      await _process(CardPhoto(file.path, corners));
    } on CameraException catch (e) {
      _notify('Photo failed: ${e.code}: ${e.description}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      await _process(CardPhoto(file.path));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The card frame's corners in the photo at [path]; null when it can't be
  /// read, which must not stop a scan.
  Future<List<Offset>?> _frameIn(String path, Size area, double previewAspect) async {
    try {
      final photo = await loadPhoto(path, maxSide: 400);
      final size = Size(photo.width * 1.0, photo.height * 1.0);
      photo.dispose();
      return guideCorners(frame: scanGuideFrame(area), area: area, previewAspect: previewAspect, photo: size);
    } catch (_) {
      return null;
    }
  }

  /// Back to the camera when the corners are not confirmed: that is how to
  /// take the photo again.
  Future<void> _finishPhoto(CardPhoto photo) async {
    CardPhoto? done = photo;
    if (widget.review || photo.corners == null) {
      done = await Navigator.of(context)
          .push<CardPhoto>(MaterialPageRoute(builder: (_) => PhotoAdjustScreen(photo: photo)));
    }
    if (done != null && mounted) Navigator.of(context).pop(done);
  }

  /// A new photo for the card on the confirm screen, with the camera lent to
  /// the screen that takes it.
  Future<CardPhoto?> _retake() async {
    _lent = true;
    final c = _camera;
    setState(() => _camera = null);
    if (c != null) await (_closing = c.dispose());
    if (!mounted) return null;
    final route = MaterialPageRoute<CardPhoto>(builder: (_) => const ScanScreen.photo());
    // Once that screen is gone and has let go of the camera, not when it starts
    // to leave.
    unawaited(
      route.completed.whenComplete(() async {
        await WidgetsBinding.instance.endOfFrame;
        _lent = false;
        if (mounted) _startCamera();
      }),
    );
    return Navigator.of(context).push(route);
  }

  Future<void> _process(CardPhoto photo) async {
    if (widget.photoOnly) {
      if (mounted) await _finishPhoto(photo);
      return;
    }
    try {
      final outcome = await ref.read(scanServiceProvider).scan(photo.path, corners: photo.corners);
      if (!mounted) return;
      // The pages draw whole, the owned variant picked from the start.
      final container = ProviderScope.containerOf(context, listen: false);
      try {
        await Future.wait([for (final m in outcome.matches) loadCardPage(container, m.card.ref.key)]);
      } on Object {
        // Each page shows what it can.
      }
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ScanResultScreen(
            outcome: outcome,
            collectionId: widget.collectionId,
            photo: photo,
            onRetake: _retake,
          ),
        ),
      );
    } catch (e) {
      _notify('Scan failed: $e');
    }
  }

  void _notify(String msg) {
    if (!mounted) return;
    ref.read(messagesProvider.notifier).show(msg);
  }

  @override
  Widget build(BuildContext context) {
    final c = _camera;
    // Always on black: the device's dark theme, so controls stay visible.
    return AppDarkTheme.wrap(
      context,
      Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(widget.photoOnly ? 'Take photo' : 'Scan card'),
          backgroundColor: Colors.black,
        ),
        body: LayoutBuilder(
          builder: (context, box) {
            _area = box.biggest;
            return _layout(
              c,
              landscape: MediaQuery.orientationOf(context) == Orientation.landscape,
              camera: [
                if (c != null && c.value.isInitialized)
                  Center(child: CameraPreview(c))
                else if (!_busy)
                  // Centred in the card frame too, and not under "Reading
                  // card…" for a picked photo (user, 0.45.2).
                  Positioned.fromRect(
                    rect: scanGuideFrame(box.biggest).deflate(16),
                    // A long error at a large font shrinks to stay inside.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: scanGuideFrame(box.biggest).width - 32),
                        child: Text(
                          _cameraError ?? 'Starting camera…',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    ),
                  ),
                IgnorePointer(child: _CardGuide(numberHint: !widget.photoOnly)),
                if (_busy) ...[
                  const ColoredBox(color: Colors.black54),
                  // In the middle of the card frame, not of the screen (user,
                  // 0.45.1).
                  Positioned.fromRect(
                    rect: scanGuideFrame(box.biggest),
                    child: Center(
                      child: Column(
                        key: const ValueKey('scan-busy'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            widget.photoOnly ? 'One moment…' : 'Reading card…',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

extension on _ScanScreenState {
  /// Camera with the guide, and the gallery and shutter buttons: a row over
  /// the bottom in portrait; in landscape a column at the right edge, beside
  /// the hint (user, 0.6.1: the shutter covered it). Frame and hint stay
  /// centred on the whole screen (user, 0.6.2).
  Widget _layout(CameraController? c, {required bool landscape, required List<Widget> camera}) {
    final buttons = [
      IconButton.filledTonal(
        tooltip: 'Pick a photo',
        onPressed: _busy ? null : _pick,
        icon: const Icon(Icons.photo_library_outlined),
      ),
      SizedBox.square(
        dimension: 72,
        child: TourTarget(
          _busy || widget.photoOnly ? null : TourSpot.shutter,
          child: FloatingActionButton(
            heroTag: null,
            tooltip: 'Take photo',
            shape: const CircleBorder(),
            onPressed: (_busy || c == null) ? null : _capture,
            child: const Icon(Icons.camera_alt, size: 32),
          ),
        ),
      ),
      const SizedBox.square(dimension: 48),
    ];
    if (landscape) {
      return Stack(
        fit: StackFit.expand,
        children: [
          ...camera,
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: scanControlsWidth,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: buttons.reversed.toList(),
              ),
            ),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ...camera,
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: scanControlsHeight - 72),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: buttons),
            ),
          ),
        ),
      ],
    );
  }
}

/// Width of the button column on the right of the camera in landscape.
const scanControlsWidth = 104.0;

/// Height of the shutter row over the bottom in portrait: the shutter and the
/// room below it.
const scanControlsHeight = 72.0 + 24;

/// Room for the two-line hint under the frame.
const scanHintHeight = 48.0;

/// Bottom of the room for frame and hint: the screen's, or the shutter's top.
double _guideBottom(Size size) => size.width > size.height ? size.height : size.height - scanControlsHeight;

/// Where the card frame sits on a camera area of [size]: as much room above it
/// as between it, the hint and the shutter (user, 0.49.0). Portrait: 78% of
/// the width, less on a short screen. Landscape: as tall as leaves room for
/// the hint.
Rect scanGuideFrame(Size size) {
  final room = _guideBottom(size) - scanHintHeight;
  final double h;
  var top = 0.0;
  if (size.width > size.height) {
    h = (room - 24) * 0.9;
  } else {
    h = [size.width * 0.78 / cardAspectRatio, size.height * 0.62, room - 3 * 12].reduce(math.min);
    // Inside the 16:9 preview, which a tall screen has black bars around.
    top = (size.height - size.width * 16 / 9) / 2 + 8;
  }
  top = math.max(top, (room - h) / 3);
  final w = h * cardAspectRatio;
  return Rect.fromLTWH((size.width - w) / 2, top, w, h);
}

class _CardGuide extends StatelessWidget {
  const _CardGuide({required this.numberHint});

  /// Scanning reads the card's number.
  final bool numberHint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final frame = scanGuideFrame(box.biggest);
        return Stack(
          children: [
            CustomPaint(size: box.biggest, painter: _GuidePainter(frame)),
            Positioned.fromRect(rect: frame, child: const TourTarget(TourSpot.scanFrame, child: SizedBox.expand())),
            Positioned(
              left: 16,
              right: 16,
              top: frame.bottom,
              height: _guideBottom(box.biggest) - frame.bottom,
              child: Center(
                child: Text(
                  numberHint
                      ? 'Fill the frame with the card.\nKeep the number at the bottom sharp.'
                      : 'Fill the frame with the card.\nAvoid glare.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _GuidePainter extends CustomPainter {
  _GuidePainter(this.frame);

  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final window = RRect.fromRectAndRadius(frame, const Radius.circular(12));
    final scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(window);
    canvas.drawPath(scrim, Paint()..color = const Color(0x88000000));
    canvas.drawRRect(
      window,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.frame != frame;
}
