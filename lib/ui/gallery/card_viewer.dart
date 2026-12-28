import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../system_bars.dart';
import '../tour/tour.dart';
import '../widgets/card_image.dart';
import '../widgets/bottom_bar.dart';
import 'card_actions.dart';
import 'card_tile.dart';

/// Hero tag of a catalog card's picture on its page and full screen.
String catalogHeroTag(CardRef card) => 'catalog-${card.key}';

/// Opens a catalog card's picture full screen from its page (user, 0.15.1),
/// with the photo actions too: a card not owned yet can have its own photo
/// (user, 0.19.7). [owned]: the variant owned, named as on
/// [openOwnedCardViewer].
void openCatalogCardViewer(BuildContext context, CatalogCard card, {CardVariant? owned}) => openPictureViewer(
  context,
  card: card.ref,
  face: CardFace.ofCatalog(card),
  heroTag: catalogHeroTag(card.ref),
  subtitle: [card.setName, card.numberLabel, ?owned?.label, card.ref.language.code].join(' · '),
);

/// Opens an owned card's picture full screen from its card page,
/// with the photo actions on its bar.
void openOwnedCardViewer(BuildContext context, OwnedCard card) => openPictureViewer(
  context,
  card: card.ref,
  face: CardFace.ofOwned(card),
  heroTag: heroTag(card),
  subtitle: '${card.setName} · ${card.numberLabel} · ${card.variant.label} · ${card.ref.language.code}',
);

/// The picture's actions on the docked bar, the same three for every card
/// (user): Replace takes the user's own photo, over TCGdex's
/// picture, the placeholder or an earlier photo; Remove drops that photo (back
/// to TCGdex's picture, or the placeholder) and is disabled without one; Save
/// puts what is shown in the phone's gallery, a placeholder too. Short labels
/// so three fit; the tooltips say it whole.
class PhotoBar extends ConsumerStatefulWidget {
  const PhotoBar({super.key, required this.card, required this.face});

  final CardRef card;

  /// As on the placeholder shown, for saving it.
  final CardFace face;

  @override
  ConsumerState<PhotoBar> createState() => _PhotoBarState();
}

class _PhotoBarState extends ConsumerState<PhotoBar> {
  late final _store = ref.read(imageStoreProvider);

  /// The card's picture is still being looked up or downloaded: Save waits
  /// for it, disabled (user's pick of three, 0.37.6).
  bool _loading = false;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    if (_store.cached(widget.card) != null) return;
    // Known already (the card page asked): enabled from the first frame, not
    // grey while the picture opens (user, 0.37.7).
    _loading = !_store.unchecked(widget.card) && !_store.without(widget.card);
    _asked = true;
    _store.picture(widget.card).whenComplete(() {
      if (mounted) setState(() => _loading = false);
    }).ignore();
  }

  @override
  void dispose() {
    if (_asked) _store.release(widget.card);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final hasOwn = ref.watch(ownPhotosProvider.select((m) => m.containsKey(card.key)));
    final loading = _loading && !hasOwn;
    BarAction act(String key, IconData icon, String label, String tip, VoidCallback? onTap) =>
        (icon: icon, label: label, tip: tip, onTap: onTap, primary: false, key: ValueKey(key));
    // "Image", not "photo"; saving always last (user, 0.20.4).
    return BottomBar.place(
      BottomBar.actions([
        act('photo-replace', Icons.photo_camera_outlined, 'Replace', 'Replace image', () => takeOwnPhoto(context, card)),
        act('photo-remove', Icons.no_photography_outlined, 'Remove', 'Remove image', hasOwn ? () => removePhotoWithUndo(context, card) : null),
        act('photo-save', Icons.download_outlined, 'Save', 'Save image to device', loading ? null : () => savePictureToDevice(context, card, widget.face)),
      ], leaving: const {'Replace', 'Remove'}),
    );
  }
}

void openPictureViewer(
  BuildContext context, {
  required CardRef card,
  required CardFace face,
  required Object heroTag,
  required String subtitle,
}) {
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      // The viewer paints its own black, so a swipe down can fade it out
      // over the page.
      barrierColor: Colors.transparent,
      pageBuilder: (context, _, _) => AppDarkTheme.wrap(
        context,
        TourTarget(
          TourSpot.fullScreen,
          child: PictureViewer(card: card, face: face, heroTag: heroTag, subtitle: subtitle),
        ),
        always: false,
      ),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}

/// One card's picture on black: pinch or
/// double-tap to zoom, drag to pan; swipe down, ✕ or Back closes. A single
/// tap hides the bars, Android's too, for the picture alone, and shows them
/// again (user 0.24.0: it closed since 0.17.1); zooming in hides
/// them, back at full size they show. Only the photo actions ([PhotoBar]); no
/// swiping to other cards.
class PictureViewer extends StatefulWidget {
  const PictureViewer({
    super.key,
    required this.card,
    required this.face,
    required this.heroTag,
    required this.subtitle,
  });

  final CardRef card;
  final CardFace face;
  final Object heroTag;

  /// Under the name in the bar: set, number, variant, language.
  final String subtitle;

  @override
  State<PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends State<PictureViewer> {
  /// The bars show until a tap or a zoom hides them.
  bool _chrome = true;

  /// The card fills the screen: a tap hid the bars (user, 0.34.0: landscape
  /// left room above and below it). Not when zooming hides them: it would
  /// grow under the fingers.
  bool _filled = false;
  bool _closing = false;
  double _dismiss = 0;

  /// The room Android's bars took when last shown. The viewer's own bars keep
  /// clear of it while they fade out: Android gives its room up in one frame.
  EdgeInsets _room = EdgeInsets.zero;

  /// What is still taken with Android's bars hidden (a camera cutout).
  EdgeInsets _bare = EdgeInsets.zero;

  /// Android's bars were asked back and aren't there yet. The viewer's own
  /// fade in once they are, so in their final place, also after a turn.
  bool _awaiting = false;
  Timer? _awaitingEnds;

  /// Should Android's bars take no room at all, ours show after this.
  static const _longestWait = Duration(milliseconds: 300);

  /// The title bar in landscape with the status bar, about: fixed, so that
  /// nothing moves the card later.
  static const _titleRoom = toolbarHeight + 28;

  /// A gesture bar at most; three buttons take 48.
  static const _gestureBar = 32.0;

  /// Room a gesture bar takes at the bottom, the same in both orientations,
  /// noted once so that nothing moves the card later.
  double? _gestureRoom;

  /// This page's fade, and that of a page over it.
  ModalRoute<Object?>? _route;
  Listenable? _fade;

  /// Black in a dark app, the surface in a light one (user, 0.19.7).
  Color get _background {
    final theme = Theme.of(context);
    return theme.brightness == Brightness.dark ? Colors.black : theme.colorScheme.surface;
  }

  double get _opacity => 1 - _dismiss * 0.8;

  void _colourBehindBars() {
    if (!mounted) return;
    final shown = (_route?.animation?.value ?? 1) * (1 - (_route?.secondaryAnimation?.value ?? 0));
    behindSystemBars.value = shown == 0 ? null : _background.withValues(alpha: shown * _opacity);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _fade?.removeListener(_colourBehindBars);
      _route = route;
      _fade = Listenable.merge([route?.animation, route?.secondaryAnimation])..addListener(_colourBehindBars);
    }
    // Not while building: the app around this page listens.
    WidgetsBinding.instance.addPostFrameCallback((_) => _colourBehindBars());
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _systemBars(true);
    Navigator.of(context).pop();
  }

  void _setChrome(bool shown) {
    if (shown == _chrome) return;
    _awaitingEnds?.cancel();
    setState(() {
      _chrome = shown;
      // Nothing to wait for if hiding them freed no room.
      _awaiting = shown && _bare != _room;
    });
    if (_awaiting) {
      _awaitingEnds = Timer(_longestWait, () => setState(() => _awaiting = false));
    }
    _systemBars(shown);
  }

  /// Android's status and navigation bars go with the viewer's (full
  /// screen); a swipe from the edge shows them for a moment.
  /// Asked only on a change: shown again while they show, they restart from
  /// nothing and give up their room for a moment (user, 0.35.0: closing made
  /// them flicker and the page below jump).
  void _systemBars(bool shown) {
    if (shown == _systemShown) return;
    _systemShown = shown;
    showSystemBars(shown, fade: _barsFade);
  }

  bool _systemShown = true;

  /// The viewer's bars and Android's, together.
  static const _barsFade = Duration(milliseconds: 180);

  @override
  void dispose() {
    _awaitingEnds?.cancel();
    _fade?.removeListener(_colourBehindBars);
    WidgetsBinding.instance.addPostFrameCallback((_) => behindSystemBars.value = null);
    _systemBars(true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final bar = AppBar(
      backgroundColor: scheme.surfaceContainer.withValues(alpha: 0.85),
      scrolledUnderElevation: 0,
      leading: CloseButton(onPressed: _close),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.card.name, overflow: TextOverflow.ellipsis),
          Text(
            widget.subtitle,
            style: text.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
            overflow: TextOverflow.ellipsis,
          ),
          ],
      ),
    );
    // Android's bars come back as the page starts to close, also with Back:
    // after it, the page below had moved up into their room (user, 0.35.0).
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _systemBars(true);
      },
      child: Scaffold(
      backgroundColor: _background.withValues(alpha: _opacity),
      // Rebuilt in the very layout in which Android's bars give up or take
      // back their room (systemBarFit resizes this page).
      body: LayoutBuilder(
        builder: (context, _) {
          final media = MediaQuery.of(context);
          final view = View.of(context);
          final now = EdgeInsets.fromViewPadding(view.padding, view.devicePixelRatio);
          final screen = view.physicalSize / view.devicePixelRatio;
          if (!_chrome) {
            _bare = now;
          } else {
            if (_awaiting && now != _bare) _awaiting = false;
            if (!_awaiting) _room = now;
          }
          _gestureRoom ??= now.bottom <= _gestureBar ? now.bottom : 0;
          final chrome = _chrome && !_awaiting && _dismiss == 0;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              // Placed on the whole screen, whatever Android's bars take of
              // it: they can come and go without moving the card.
              Positioned(
                left: -now.left,
                top: 0,
                width: screen.width,
                height: screen.height,
                child: _ZoomableCard(
                  card: widget.card,
                  face: widget.face,
                  heroTag: widget.heroTag,
                  insets: screen.width > screen.height
                      ? EdgeInsets.fromLTRB(8, _titleRoom, 8, BottomBar.space + _gestureRoom!)
                      : const EdgeInsets.symmetric(horizontal: 8, vertical: 96),
                  filled: _filled,
                  onTap: (zoomed) {
                    _setChrome(!_chrome);
                    if (!zoomed) setState(() => _filled = !_chrome);
                  },
                  onZoomOut: () {
                    _setChrome(true);
                    setState(() => _filled = false);
                  },
                  onZoomIn: () => _setChrome(false),
                  onDismissDrag: (p) {
                    setState(() => _dismiss = p);
                    _colourBehindBars();
                  },
                  onDismiss: _close,
                ),
              ),
              // Both bars in one fade, where they are.
              Positioned(
                left: _room.left - now.left,
                top: 0,
                right: _room.right - now.right,
                bottom: _room.bottom - now.bottom,
                child: IgnorePointer(
                  ignoring: !chrome,
                  child: AnimatedOpacity(
                    opacity: chrome ? 1 : 0,
                    duration: _barsFade,
                    child: MediaQuery(
                      data: media.copyWith(padding: media.padding.copyWith(top: _room.top)),
                      child: Stack(
                        children: [
                          // Android's standard top app bar, as on every other
                          // page (user, 0.26.11: the hand-made row was 48 dp
                          // with a smaller title), see-through over the
                          // picture. Sized as a Scaffold sizes it: on its own
                          // an AppBar takes all the height it is given.
                          Positioned(
                            left: 0,
                            top: 0,
                            right: 0,
                            height: _room.top + AppBar.preferredHeightFor(context, bar.preferredSize),
                            child: bar,
                          ),
                          // Closed while hidden, it doesn't fly to the card
                          // page's bar: that one fades in with its page (it
                          // was there at once, 0.35.1).
                          HeroMode(
                            enabled: _chrome,
                            child: PhotoBar(card: widget.card, face: widget.face),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
      ),
    );
  }
}

class _ZoomableCard extends StatefulWidget {
  const _ZoomableCard({
    required this.card,
    required this.face,
    required this.heroTag,
    required this.insets,
    required this.filled,
    required this.onTap,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onDismissDrag,
    required this.onDismiss,
  });

  final CardRef card;
  final CardFace face;
  final Object heroTag;

  /// Space around the card at rest, kept free for the controls.
  final EdgeInsets insets;

  /// Grown into [insets], up to a small margin; glides there and back.
  final bool filled;

  static const margin = EdgeInsets.all(8);
  static const grow = Duration(milliseconds: 250);

  /// A single tap; whether the card is zoomed in.
  final ValueChanged<bool> onTap;

  /// The card was zoomed in (pinch or double-tap): controls hide.
  final VoidCallback onZoomIn;

  /// Back at the size it opened at (double-tap or pinched in again).
  final VoidCallback onZoomOut;

  /// Dragged down to close: progress 0..1 (0 again when it springs back).
  final ValueChanged<double> onDismissDrag;
  final VoidCallback onDismiss;

  @override
  State<_ZoomableCard> createState() => _ZoomableCardState();
}

/// What a one-finger gesture turned out to be, decided after a few pixels.
enum _Drag { undecided, swipe, dismiss }

class _ZoomableCardState extends State<_ZoomableCard>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _tween;
  Offset _doubleTapAt = Offset.zero;

  /// What the current gesture is, decided as it goes: a swipe or a drag
  /// down until a second finger lands (then a pinch for the rest of it).
  _Drag _drag = _Drag.undecided;
  Offset _pending = Offset.zero;
  bool _pinched = false;

  /// How far the card is dragged down; animates back when let go short.
  double _dy = 0;
  bool _dragging = false;

  static const doubleTapScale = 2.5;

  /// Drag down this far (or flick) to close.
  static const dismissDistance = 120.0;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() => _transform.value = _tween!.value);
  }

  @override
  void dispose() {
    _anim.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.01;

  void _animateTo(Matrix4 target) {
    _tween = Matrix4Tween(
      begin: _transform.value,
      end: target,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward(from: 0);
  }

  void _onDoubleTap() {
    if (_isZoomed) {
      _animateTo(Matrix4.identity());
      widget.onZoomOut();
    } else {
      widget.onZoomIn();
      final p = _doubleTapAt;
      _animateTo(
        Matrix4.identity()
          ..translateByDouble(
            -p.dx * (doubleTapScale - 1),
            -p.dy * (doubleTapScale - 1),
            0,
            1,
          )
          ..scaleByDouble(doubleTapScale, doubleTapScale, 1, 1),
      );
    }
  }

  void _onStart(ScaleStartDetails d) {
    _pinched = d.pointerCount > 1;
    _drag = _Drag.undecided;
    _pending = Offset.zero;
  }

  void _endDrag(double vx, double vy) {
    switch (_drag) {
      case _Drag.swipe:
        break;
      case _Drag.dismiss:
        if (_dy > dismissDistance || vy > 700) {
          widget.onDismiss();
        } else {
          setState(() {
            _dragging = false;
            _dy = 0;
          });
          widget.onDismissDrag(0);
        }
      case _Drag.undecided:
        break;
    }
    _drag = _Drag.undecided;
  }

  void _onUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount > 1 && !_pinched) {
      _pinched = true;
      _endDrag(0, 0); // back to this card, then zoom
    }
    if (_pinched) {
      if (d.scale > 1.01) widget.onZoomIn();
      return;
    }
    if (_isZoomed) return;
    if (_drag == _Drag.undecided) {
      _pending += d.focalPointDelta;
      if (_pending.distance < 8) return;
      _drag = _pending.dy > _pending.dx.abs() ? _Drag.dismiss : _Drag.swipe;
    }
    final delta = _pending == Offset.zero ? d.focalPointDelta : _pending;
    _pending = Offset.zero;
    if (_drag == _Drag.dismiss) {
      setState(() {
        _dragging = true;
        _dy = (_dy + delta.dy).clamp(0, double.infinity);
      });
      widget.onDismissDrag((_dy / (dismissDistance * 2)).clamp(0, 1));
    }
  }

  void _onEnd(ScaleEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    _endDrag(v.dx, v.dy);
    if (_pinched && !_isZoomed) widget.onZoomOut();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => widget.onTap(_isZoomed),
      onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        maxScale: 6,
        onInteractionStart: _onStart,
        onInteractionUpdate: _onUpdate,
        onInteractionEnd: _onEnd,
        child: AnimatedContainer(
          duration: _dragging ? Duration.zero : const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(0, _dy, 0),
          child: Center(
            // Only the share is animated, so a turn of the phone, which
            // changes the insets, doesn't glide.
            child: TweenAnimationBuilder(
              tween: Tween<double>(end: widget.filled ? 1 : 0),
              duration: _ZoomableCard.grow,
              curve: Curves.easeInOut,
              builder: (_, t, child) => Padding(
                padding: EdgeInsets.lerp(widget.insets, _ZoomableCard.margin, t)!,
                child: child,
              ),
              child: Hero(
                tag: widget.heroTag,
                child: CardImage(card: widget.card, face: widget.face),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
