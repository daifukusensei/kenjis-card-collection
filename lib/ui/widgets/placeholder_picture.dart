import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import 'card_image.dart';

/// [card]'s placeholder as a PNG, in the colours it has at [context], for
/// saving. Drawn off screen at [pixelRatio] rather than captured, so
/// it is as sharp as a picture (1008 × 1408) whatever the screen or zoom.
/// [context] is only used before the first await.
Future<Uint8List> placeholderPng(
  BuildContext context,
  CardRef card,
  CardFace? face, {
  double pixelRatio = 4,
}) async {
  const size = CardPlaceholder.canvas;
  final boundary = RenderRepaintBoundary();
  final view = RenderView(
    view: View.of(context),
    configuration: ViewConfiguration(
      logicalConstraints: BoxConstraints.tight(size),
      physicalConstraints: BoxConstraints.tight(size),
    ),
    child: RenderPositionedBox(child: boundary),
  );
  final pipeline = PipelineOwner()..rootNode = view;
  view.prepareInitialFrame();
  final focus = FocusManager();
  final owner = BuildOwner(focusManager: focus, onBuildScheduled: () {});
  final adapter = RenderObjectToWidgetAdapter<RenderBox>(
    container: boundary,
    child: MediaQuery(
      data: MediaQuery.of(context),
      child: Theme(
        data: Theme.of(context),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox.fromSize(size: size, child: CardPlaceholder(card: card, face: face)),
        ),
      ),
    ),
  );
  final root = adapter.attachToRenderTree(owner);
  try {
    owner.buildScope(root);
    pipeline
      ..flushLayout()
      ..flushCompositingBits()
      ..flushPaint();
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    // An empty tree, so the placeholder's elements are unmounted.
    RenderObjectToWidgetAdapter<RenderBox>(container: boundary).attachToRenderTree(owner, root);
    owner
      ..buildScope(root)
      ..finalizeTree();
    pipeline.rootNode = null;
    view.dispose();
    pipeline.dispose();
    focus.dispose();
  }
}
