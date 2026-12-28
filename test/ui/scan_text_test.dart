import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/app.dart';
import 'package:kenjis_card_collection/ui/scan_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The scan screen's hint stays below the card frame; "Starting camera…" and
/// the progress after a photo sit in the middle of it (user, 0.45.1–0.45.2).
void main() {
  late CameraPlatform real;
  setUp(() {
    real = CameraPlatform.instance;
    CameraPlatform.instance = _FakeCamera();
  });
  tearDown(() => CameraPlatform.instance = real);

  // One test for all four: the screen waits for the last one's camera to close
  // (a static future), which never ends across two tests' fake clocks.
  testWidgets('hint below the frame; "Reading card…" and "One moment…" in its middle', (tester) async {
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    for (final (physical, screen, text) in const [
      (Size(1080, 2400), ScanScreen(), 'Reading card…'),
      (Size(1080, 2400), ScanScreen.photo(), 'One moment…'),
      (Size(2400, 1080), ScanScreen(), 'Reading card…'),
      (Size(2400, 1080), ScanScreen.photo(), 'One moment…'),
    ]) {
      final reason = '$text $physical';
      tester.view.physicalSize = physical;
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(builder: (context, child) => systemBarFit(context, child!), home: screen),
      ));
      final top = tester.getRect(find.byType(AppBar)).bottom;
      final size = physical / 2.625;
      final frame = scanGuideFrame(Size(size.width, size.height - top)).shift(Offset(0, top));
      final starting = tester.getRect(find.text('Starting camera…'));
      expect(starting.center.dx, closeTo(frame.center.dx, 1), reason: reason);
      expect(starting.center.dy, closeTo(frame.center.dy, 1), reason: reason);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final hint = tester.getRect(find.textContaining('Fill the frame'));
      expect(hint.top, greaterThanOrEqualTo(frame.bottom), reason: 'nothing over the card: $reason');

      await tester.tap(find.byTooltip('Take photo'));
      await tester.pump();
      expect(find.text(text), findsOneWidget);
      final busy = tester.getRect(find.byKey(const ValueKey('scan-busy')));
      expect(busy.center.dx, closeTo(frame.center.dx, 1), reason: reason);
      expect(busy.center.dy, closeTo(frame.center.dy, 1), reason: reason);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}

class _FakeCamera extends CameraPlatform {
  @override
  Future<List<CameraDescription>> availableCameras() async =>
      const [CameraDescription(name: 'back', lensDirection: CameraLensDirection.back, sensorOrientation: 90)];

  @override
  Future<int> createCameraWithSettings(CameraDescription description, MediaSettings settings) async => 1;

  @override
  Future<void> initializeCamera(int id, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int id) =>
      Stream.value(const CameraInitializedEvent(1, 1920, 1080, ExposureMode.auto, true, FocusMode.auto, true));

  // Open streams: the controller waits for a first event.
  @override
  Stream<CameraErrorEvent> onCameraError(int id) => StreamController<CameraErrorEvent>.broadcast().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>.broadcast().stream;

  @override
  Future<void> setFlashMode(int id, FlashMode mode) async {}

  /// Never done: the screen stays busy.
  @override
  Future<XFile> takePicture(int id) => Completer<XFile>().future;

  @override
  Future<void> dispose(int id) async {}

  @override
  Widget buildPreview(int id) => const ColoredBox(color: Colors.brown);
}
