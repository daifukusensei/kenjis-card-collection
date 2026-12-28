import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../images/image_store.dart';
import '../../providers.dart';
import '../card_route.dart';
import '../catalog_offline.dart';
import '../tour/tour.dart';

/// Pokémon cards are 63 × 88 mm.
const cardAspectRatio = 63 / 88;

/// A card's picture. [stored] cards come from the on-phone image store
/// (fetched once, then offline); others use the TCGdex thumbnail directly.
/// Without any image it draws a placeholder with name and number.
class CardImage extends ConsumerStatefulWidget {
  const CardImage({
    super.key,
    required this.card,
    this.face,
    this.stored = true,
    this.cacheWidth,
    this.onNoPicture,
    this.onShown,
    this.drawnBefore = false,
  });

  /// A picture decoded for the first time fades in over this, so a gallery
  /// opened at launch appears softly instead of card by card (user, 0.19.1).
  static const fadeIn = Duration(milliseconds: 250);

  /// What was there before goes only once the new picture over it has faded
  /// in: both at half would let the page show through.
  static const fadeAfter = Duration(milliseconds: 500);
  static const afterCover = Interval(0.5, 1, curve: Curves.easeOut);

  /// A picture not ready after this shows the loading box; quicker ones go
  /// straight from nothing to the picture, with no box flashing in between.
  static const loadingAfter = Duration(milliseconds: 400);

  /// Cards found to have no picture this session: their placeholder is drawn
  /// at once next time, like a picture already in memory (no fade).
  static final _noPicture = <String>{};

  final CardRef card;

  /// What the placeholder prints besides the name; null: just the number.
  final CardFace? face;
  final bool stored;

  /// Decode width in pixels for small tiles (memory).
  final int? cacheWidth;

  /// Every source answered and none has a picture: the user's own photo can
  /// stand in. Not called while that is unknown (loading, offline).
  final VoidCallback? onNoPicture;

  /// Called once, after the frame where something is first drawn (the
  /// picture, a placeholder or the loading box), so a tile shows its badges
  /// with the picture. [instantly]: drawn at once from memory, no fade.
  final void Function({required bool instantly})? onShown;

  /// This place already showed the card ([CardHero]): it doesn't wait for
  /// the cards beside it again.
  final bool drawnBefore;

  @override
  ConsumerState<CardImage> createState() => _CardImageState();
}

/// A gallery card's picture, which flies to its card page and back. Hero
/// builds its child anew when the card lands: a placeholder then waited for
/// its batch like a card scrolled in, and flashed (user, 0.37.2). This
/// outlives the flight and remembers that the card was drawn.
class CardHero extends StatefulWidget {
  const CardHero({super.key, required this.tag, required this.card, this.face, this.cacheWidth, this.onShown, this.beside, this.enabled});

  /// Shows what lies on the card but doesn't fly with it (its badges): 0 from
  /// the frame the card takes off, back to 1 once it has landed.
  final AnimationController? beside;

  /// Whether the card may fly, where only one does (Cover flow's centre card);
  /// null: always. One that is away still counts, so that it comes back.
  final bool? enabled;

  final Object tag;
  final CardRef card;

  /// These as in [CardImage].
  final CardFace? face;
  final int? cacheWidth;
  final void Function({required bool instantly})? onShown;

  @override
  State<CardHero> createState() => _CardHeroState();
}

class _CardHeroState extends State<CardHero> {
  String? _drawn;

  /// Its place is held by an [_Away]. Flutter shows a card again only if its
  /// Hero is enabled as the page over it closes: one no longer in the centre
  /// by then (its page was swiped to the next card) stayed away, with only its
  /// reflection left (user, 0.47.4).
  bool _away = false;

  @override
  Widget build(BuildContext context) {
    final hero = _hero();
    final enabled = widget.enabled;
    return TourTarget(TourSpot.card, child: enabled == null ? hero : HeroMode(enabled: enabled || _away, child: hero));
  }

  Widget _hero() {
    final key = widget.card.key;
    final beside = widget.beside;
    return Hero(
      tag: widget.tag,
      placeholderBuilder: beside == null && widget.enabled == null
          ? null
          : (_, size, child) => _Away(size: size, beside: beside, onAway: (away) => _away = away, child: child),
      child: CardImage(
        card: widget.card,
        face: widget.face,
        cacheWidth: widget.cacheWidth,
        drawnBefore: _drawn == key,
        onShown: ({required instantly}) {
          if (mounted && _drawn != key) setState(() => _drawn = key);
          widget.onShown?.call(instantly: instantly);
        },
      ),
    );
  }
}

/// Holds a flying card's place in its gallery, also while its page is open.
/// The picture stays in the tree, unseen, so it stays in memory.
class _Away extends StatefulWidget {
  const _Away({required this.size, required this.beside, required this.onAway, required this.child});

  final Size size;
  final AnimationController? beside;

  /// Told as the card leaves and as it is back; nothing is rebuilt for it.
  final ValueChanged<bool> onAway;
  final Widget child;

  @override
  State<_Away> createState() => _AwayState();
}

class _AwayState extends State<_Away> {
  Animation<double>? _pageOver;

  // Set while building, not a frame later: the page's snapshot for the
  // transition is taken in this frame. The controller only repaints a fade.
  @override
  void initState() {
    super.initState();
    widget.beside?.value = 0;
    widget.onAway(true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageOver = ModalRoute.of(context)?.secondaryAnimation;
  }

  @override
  void deactivate() {
    // Landed: fade in. Otherwise another card is flying back (its page was
    // swiped to) and this one is simply there again.
    if (_pageOver?.isDismissed ?? false) {
      widget.beside?.forward();
    } else {
      widget.beside?.value = 1;
    }
    widget.onAway(false);
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: widget.size,
    child: Offstage(child: TickerMode(enabled: false, child: widget.child)),
  );
}

class _CardImageState extends ConsumerState<CardImage> {
  Future<Picture>? _picture;

  /// What the store answered, or already knew when this view was made: drawn
  /// in its first frame, so a card flying to full screen and back doesn't go
  /// blank on the way (user, 0.37.1).
  Picture? _answer;

  /// The picture came while its stand-in was showing: they cross-fade.
  bool _late = false;

  /// The downloaded picture is being drawn, so the loading box under it can
  /// go. Until then it stays: it left while the picture was still being
  /// decoded, an empty moment before the card (user, 0.37.3).
  bool _covered = false;

  /// Views whose picture could not be checked. They ask again together once
  /// TCGdex answers; until then one of them at a time tries.
  static final _waiting = <_CardImageState>[];
  late final ProviderSubscription<int?> _offline;

  /// The user's own photo was there at [_load]: nothing was looked up.
  late bool _own;

  /// The stored file when it was already on the phone: drawn in the first
  /// frame instead of after a FutureBuilder round trip (which flashed the
  /// loading placeholder, or the previous card's image, for one frame).
  File? _ready;

  /// The store and card [_load] asked for, to release them again.
  (ImageStore, CardRef)? _asked;

  bool _toldShown = false;

  /// When [_load] began, this card was already known to have no picture.
  bool _knownNone = false;

  /// The stand-in was known in the first frame: no fade.
  bool _knownAtOnce = false;


  /// This picture's place in a [RevealGroup] still waiting, if any.
  VoidCallback? _groupDone;
  bool _joined = false;

  /// The batch this card came on screen with, after the group's first view
  /// (a new row, a binder page): drawn nearly invisible until the whole
  /// batch is ready, then faded in together.
  _Batch? _batch;
  bool _leftBatch = false;
  VoidCallback? _onBatchOpen;

  /// The group or batch fades in, so the picture itself does not.
  bool get _hidden => _groupDone != null || (_batch != null && !_batch!.go.value);

  void _shown({bool instantly = false}) {
    if (_toldShown) return;
    _toldShown = true;
    final inGroup = _groupDone != null;
    // Called from build: setState elsewhere must wait for this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _leaveGroup();
      if (!mounted) return;
      final batch = _batch;
      if (batch != null && !batch.go.value) {
        // The badges fade in with the batch, not before it.
        void open() {
          batch.go.removeListener(open);
          _onBatchOpen = null;
          if (mounted) widget.onShown?.call(instantly: false);
        }
        _onBatchOpen = open;
        batch.go.addListener(open);
        return;
      }
      widget.onShown?.call(instantly: instantly || inGroup);
    });
  }

  void _leaveGroup() {
    final done = _groupDone;
    _groupDone = null;
    done?.call();
    if (_batch != null && !_leftBatch) {
      _leftBatch = true;
      _batch!.leave();
    }
  }

  /// Whether this build draws the card's picture at once: decoded in memory
  /// already (scrolling back). A placeholder still waits for its batch, or
  /// it would come before pictures beside it that must be decoded again.
  bool _drawsAtOnce(File? own) {
    File? file = own;
    if (file == null && widget.stored && !_own) file = _ready;
    if (file != null) return decodedInMemory(file, widget.cacheWidth);
    return false;
  }

  @override
  void initState() {
    super.initState();
    _offline = ref.listenManual(catalogOfflineProvider, (was, now) {
      if (was == now || !_waiting.contains(this)) return;
      // Back: all at once. An automatic try: one card, a different one each
      // time, as one page of cards would be many requests.
      if (now != null && !identical(_waiting[now % _waiting.length], this)) return;
      ref.read(imageStoreProvider).askAgain();
      _ask(back: now == null);
    });
    _load();
  }

  @override
  void didUpdateWidget(CardImage old) {
    super.didUpdateWidget(old);
    if (old.card.key != widget.card.key || old.stored != widget.stored) _load();
  }

  @override
  void dispose() {
    if (_onBatchOpen case final open?) _batch?.go.removeListener(open);
    _leaveGroup();
    _release();
    _waiting.remove(this);
    _offline.close();
    super.dispose();
  }

  void _release() {
    final asked = _asked;
    if (asked != null) asked.$1.release(asked.$2);
    _asked = null;
  }

  void _load() {
    _release();
    _ready = null;
    _picture = null;
    _answer = null;
    _late = false;
    _covered = false;
    _waiting.remove(this);
    _own = ref.read(ownPhotosProvider).containsKey(widget.card.key);
    _knownNone = CardImage._noPicture.contains(widget.card.key);
    if (_own || !widget.stored) return;
    final store = ref.read(imageStoreProvider);
    _ready = store.cached(widget.card);
    if (_ready != null) return;
    // The last lookup first: it may have failed since "none" was found.
    if (store.unchecked(widget.card)) {
      _answer = (file: null, none: false);
    } else if (_knownNone) {
      _answer = (file: null, none: true);
    }
    _knownAtOnce = _answer != null;
    _ask();
  }

  /// Asks the store for the picture; what shows stays until it answers.
  /// [back]: because TCGdex just answered. Failing then doesn't mean offline:
  /// with only its pictures out of reach, "offline" and "back" set each other
  /// off without a pause.
  void _ask({bool back = false}) {
    final store = ref.read(imageStoreProvider);
    final card = widget.card;
    final before = _asked;
    final picture = _picture = store.picture(card);
    _asked = (store, card);
    // Only now: a lookup nobody waits for is dropped.
    if (before != null) before.$1.release(before.$2);
    picture.then((p) {
      if (p.none) CardImage._noPicture.add(card.key);
      if (p.file != null) CardImage._noPicture.remove(card.key);
      if (!mounted || !identical(picture, _picture)) return;
      final unknown = p.file == null && !p.none;
      if (p != _answer) {
        setState(() {
          _late = _answer != null && p.file != null;
          _answer = p;
        });
      }
      _waiting.remove(this);
      if (unknown) _waiting.add(this);
      final offline = ref.read(catalogOfflineProvider.notifier);
      switch (store.reached(card)) {
        case true:
          offline.answered();
        case false when unknown && !back:
          offline.failed();
        default:
      }
      if (p.none) widget.onNoPicture?.call();
    }, onError: (_) {
      if (mounted && identical(picture, _picture)) setState(() => _answer = (file: null, none: false));
    });
  }

  @override
  Widget build(BuildContext context) {
    final own = ref.watch(ownPhotosProvider.select((m) => m[widget.card.key]));
    if ((own != null) != _own) _load();
    if (!_joined) {
      _joined = true;
      final joined = RevealGroup._join(context, atOnce: widget.drawnBefore || _drawsAtOnce(own));
      _groupDone = joined?.done;
      _batch = joined?.batch;
    }
    // A placeholder that comes after a wait fades in like a picture (user,
    // 0.19.3: they popped in while pictures faded); one known at once does not.
    // [waited]: drawn after a lookup or a failed decode, not in this build.
    final answer = _answer;
    final standIn = CardPlaceholder(card: widget.card, face: widget.face);
    Widget placeholderAfter({required bool waited}) {
      final instantly = !waited || _hidden || _knownAtOnce;
      return _FadeIn(
        onBuild: () => _shown(instantly: instantly),
        instantly: instantly,
        child: standIn,
      );
    }

    final placeholder = placeholderAfter(waited: true);
    Widget child;
    if (own != null) {
      child = ClipRRect(clipper: const CardCornerClipper(), child: _fileImage(own, placeholder));
    } else if (!widget.stored) {
      final url = widget.card.thumbUrl;
      child = url == null
          ? placeholderAfter(waited: false)
          : Image.network(
              url,
              cacheWidth: widget.cacheWidth,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => placeholder,
            );
    } else if (_ready != null) {
      child = _fileImage(_ready!, placeholder);
    } else {
      final content = switch (answer) {
        null => null,
        (file: final file?, none: _) => _fileImage(file, placeholder, over: _late ? standIn : null),
        _ => placeholderAfter(waited: true),
      };
      child = Stack(
        fit: StackFit.expand,
        children: [
          if (!_knownAtOnce)
            _DelayedLoading(
              key: ValueKey(widget.card.key),
              card: widget.card,
              gone: _covered || (answer != null && answer.file == null),
              onVisible: _shown,
            ),
          ?content,
        ],
      );
    }
    if (_batch case final batch?) {
      child = ValueListenableBuilder<bool>(
        valueListenable: batch.go,
        builder: (_, go, c) => AnimatedOpacity(
          // Painted while waiting, as in [RevealGroup].
          opacity: go ? 1 : RevealGroup.waitingOpacity,
          duration: CardImage.fadeIn,
          curve: Curves.easeOut,
          child: c,
        ),
        child: child,
      );
    }
    return AspectRatio(aspectRatio: cardAspectRatio, child: child);
  }

  /// The sizes each file was drawn at this session.
  static final _drawnAt = <String, Set<int?>>{};

  /// The file [_smaller] was looked up for.
  String? _smallerOf;
  Widget? _smaller;

  /// [f] at another size that is in memory while this one isn't decoded yet:
  /// the gallery's, under the card page's full-size picture. The card flying
  /// to its page was empty until that was decoded (user, 0.37.4).
  Widget? _otherSize(File f) {
    if (_smallerOf == f.path) return _smaller;
    _smallerOf = f.path;
    _smaller = null;
    if (decodedInMemory(f, widget.cacheWidth)) return null;
    for (final width in _drawnAt[f.path] ?? const <int?>{}) {
      if (width != widget.cacheWidth && decodedInMemory(f, width)) {
        return _smaller = Image.file(f, cacheWidth: width, fit: BoxFit.contain);
      }
    }
    return null;
  }

  /// [over]: the stand-in it takes the place of, gone once it has faded in.
  Widget _fileImage(File f, Widget placeholder, {Widget? over}) {
    final under = over ?? _otherSize(f);
    return _image(f, placeholder, under);
  }

  /// The file this view has drawn, at whatever size.
  String? _drawnPath;

  Widget _image(File f, Widget placeholder, Widget? over) => Image.file(
    f,
    // The same picture at another size (List's and Grid's sizes, 9 ↔ 12
    // pockets): the old one stays until the new one is decoded. It went blank
    // and faded in, the first time and again once Android had emptied the
    // memory cache while another app was open (user, 0.39.1).
    key: ValueKey(f.path),
    gaplessPlayback: true,
    cacheWidth: widget.cacheWidth,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) => placeholder,
    frameBuilder: (context, child, frame, synchronously) {
      if ((synchronously || frame != null) && !_covered) {
        _covered = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      }
      if (synchronously || frame != null) {
        (_drawnAt[f.path] ??= {}).add(widget.cacheWidth);
      } else if (_drawnPath == f.path) {
        return child;
      }
      // Already decoded (scrolling back, a Hero flight): no fade.
      if (synchronously) {
        _shown(instantly: true);
        _drawnPath = f.path;
        return child;
      }
      if (frame != null) {
        _shown();
        _drawnPath = f.path;
      }
      Widget fade(bool shown, Widget child) => AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: _hidden ? Duration.zero : CardImage.fadeIn,
        curve: Curves.easeOut,
        child: child,
      );
      final picture = fade(frame != null, child);
      if (over == null) return picture;
      return Stack(
        fit: StackFit.expand,
        children: [
          AnimatedOpacity(
            opacity: frame == null ? 1 : 0,
            duration: CardImage.fadeAfter,
            curve: CardImage.afterCover,
            child: over,
          ),
          picture,
        ],
      );
    },
  );
}

/// Shows [child] (a whole gallery) only once every [CardImage] in its first
/// frame has drawn something, or after [wait], then fades it all in at once.
/// Pictures decode at different speeds: fading each on its own still looked
/// like cards jumping in one by one, and the binder's empty page came first
/// (user, 0.19.1). Pictures that come later (scrolling) fade in on their own.
///
/// On a page that is opening, the page slides in as a snapshot, which hid the
/// fade: the gallery popped in at the end (user, 0.37.12). Drawn in the page's
/// first frame, it comes in with the page; later, it fades once that is open.
class RevealGroup extends StatefulWidget {
  const RevealGroup({super.key, required this.child});

  final Widget child;

  /// Longest wait: a picture still downloading then shows its loading box.
  static const wait = Duration(milliseconds: 1200);

  /// The whole view's fade: slower than one picture's, to read as a fade.
  static const fadeIn = Duration(milliseconds: 500);

  /// Opacity while waiting: painted, but not visible.
  static const waitingOpacity = 0.01;

  /// Longest a batch of cards that came on screen together waits for its
  /// slowest picture.
  static const batchWait = Duration(milliseconds: 500);

  /// Joins the group above [context]: while its first view waits, [done]
  /// says this picture is drawn; later, a card not drawn [atOnce] joins the
  /// [batch] of cards built in the same frame (user, 0.19.4: placeholders,
  /// known at once, appeared before the pictures beside them).
  static ({VoidCallback? done, _Batch? batch})? _join(BuildContext context, {required bool atOnce}) {
    final group = context.getInheritedWidgetOfExactType<_RevealScope>()?.state;
    if (group == null) return null;
    if (!group._revealed) return (done: group._join(), batch: null);
    if (atOnce) return null;
    return (done: null, batch: group._joinBatch());
  }

  @override
  State<RevealGroup> createState() => _RevealGroupState();
}

class _RevealGroupState extends State<RevealGroup> {
  late final Timer _cap = Timer(RevealGroup.wait, _reveal);
  bool _revealed = false;

  /// Comes in with its page: no fade of its own.
  bool _withPage = false;
  bool _firstFrameDone = false;
  int _waiting = 0;

  @override
  void initState() {
    super.initState();
    _cap;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _firstFrameDone = true;
      _check();
    });
  }

  @override
  void dispose() {
    _cap.cancel();
    for (final b in _batches) {
      b._cap?.cancel();
    }
    super.dispose();
  }

  _Batch? _collecting;

  _Batch _joinBatch() {
    final batch = _collecting ??= _startBatch();
    batch.waiting++;
    return batch;
  }

  final _batches = <_Batch>{};

  _Batch _startBatch() {
    final batch = _Batch();
    _batches
      ..removeWhere((b) => b.go.value)
      ..add(batch);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _collecting = null;
      batch.close();
    });
    return batch;
  }

  VoidCallback? _join() {
    if (_revealed) return null;
    _waiting++;
    var done = false;
    return () {
      if (done) return;
      done = true;
      _waiting--;
      _check();
    };
  }

  void _check() {
    if (_firstFrameDone && _waiting == 0) _reveal();
  }

  void _reveal() {
    if (_revealed || !mounted) return;
    _cap.cancel();
    if (CardRoute.slidingIn(context)) {
      CardRoute.opened(context).then((_) => _reveal());
      return;
    }
    setState(() {
      _withPage = CardRoute.startingIn(context);
      _revealed = true;
    });
  }

  @override
  Widget build(BuildContext context) => _RevealScope(
    state: this,
    child: AnimatedOpacity(
      // Not 0 while waiting: at 0 nothing is painted, so the first visible
      // frame had to draw every picture at once and the fade was lost in
      // that long frame (user, 0.19.2: "still jumps in at once"). Nearly
      // invisible, the view is painted and its pictures uploaded beforehand.
      opacity: _revealed ? 1 : RevealGroup.waitingOpacity,
      duration: _withPage ? Duration.zero : RevealGroup.fadeIn,
      curve: Curves.easeInOut,
      child: widget.child,
    ),
  );
}

/// Cards built in one frame after the first view: they wait for each other.
class _Batch {
  final go = ValueNotifier(false);
  int waiting = 0;
  bool _closed = false;
  Timer? _cap;

  void leave() {
    waiting--;
    _check();
  }

  void close() {
    _closed = true;
    _cap = Timer(RevealGroup.batchWait, _open);
    _check();
  }

  void _check() {
    if (_closed && waiting <= 0) _open();
  }

  void _open() {
    _cap?.cancel();
    go.value = true;
  }
}

class _RevealScope extends InheritedWidget {
  const _RevealScope({required this.state, required super.child});

  final _RevealGroupState state;

  @override
  bool updateShouldNotify(_RevealScope old) => false;
}

/// Tells its [onBuild] that [child] is on screen, and fades it in over
/// [CardImage.fadeIn] unless [instantly].
class _FadeIn extends StatefulWidget {
  const _FadeIn({required this.onBuild, required this.instantly, required this.child});

  final VoidCallback onBuild;
  final bool instantly;
  final Widget child;

  @override
  State<_FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<_FadeIn> {
  late bool _on = widget.instantly;

  @override
  void initState() {
    super.initState();
    if (!_on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _on = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    widget.onBuild();
    return AnimatedOpacity(
      opacity: _on ? 1 : 0,
      duration: widget.instantly ? Duration.zero : CardImage.fadeIn,
      curve: Curves.easeOut,
      child: widget.child,
    );
  }
}

/// Nothing for [CardImage.loadingAfter], then the loading box fades in: a
/// picture already on the phone is decoded before that, and a box flashing
/// up just before it was the "jump" of a gallery opened at launch.
class _DelayedLoading extends StatefulWidget {
  const _DelayedLoading({super.key, required this.card, required this.gone, required this.onVisible});

  final CardRef card;

  /// Something is drawn over it: fades out after that, if it showed at all.
  final bool gone;
  final VoidCallback onVisible;

  @override
  State<_DelayedLoading> createState() => _DelayedLoadingState();
}

class _DelayedLoadingState extends State<_DelayedLoading> {
  late final Timer _timer;
  bool _visible = false;

  /// Built visible at least once. The answer can come in the frame [_visible]
  /// turns true: with nothing to fade out, onEnd never came and the spinner
  /// ran on unseen (0.42.0).
  bool _drawn = false;

  /// Faded out: the spinner must not run on unseen.
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(CardImage.loadingAfter, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void didUpdateWidget(_DelayedLoading old) {
    super.didUpdateWidget(old);
    if (!widget.gone) return;
    _timer.cancel();
    if (!_drawn) _done = true;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return const SizedBox.shrink();
    final shown = _visible && !widget.gone;
    if (shown) {
      _drawn = true;
      widget.onVisible();
    }
    return AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: widget.gone ? CardImage.fadeAfter : CardImage.fadeIn,
      curve: widget.gone ? CardImage.afterCover : Curves.easeOut,
      onEnd: () {
        if (widget.gone) setState(() => _done = true);
      },
      child: CardPlaceholder(card: widget.card, loading: true),
    );
  }
}

/// Whether `Image.file(file, cacheWidth: cacheWidth)` would draw at once:
/// its picture is in the image cache. The cache is keyed by the provider's
/// *obtained* key ([ResizeImageKey] for a resized picture), not the provider:
/// asking with the provider said no for every grid tile, so a tile rebuilt
/// after closing its card page faded in again, a flash (user, 0.19.7).
bool decodedInMemory(File file, int? cacheWidth) {
  final provider = ResizeImage.resizeIfNeeded(cacheWidth, null, FileImage(file));
  Object? key;
  // File and resize keys come synchronously ([SynchronousFuture]).
  provider.obtainKey(ImageConfiguration.empty).then((k) => key = k);
  if (key == null) return false;
  // One still being decoded for another view is in the cache too, but draws
  // nothing yet (user, 0.37.6).
  final status = PaintingBinding.instance.imageCache.statusForKey(key!);
  return status.tracked && !status.pending;
}

/// A card's rounded corners (3 of 63 mm) at any size: a photo has the table
/// behind them, catalog pictures are transparent there.
class CardCornerClipper extends CustomClipper<RRect> {
  const CardCornerClipper();

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.width * 3 / 63));

  @override
  bool shouldReclip(CardCornerClipper old) => false;
}

/// Catalog details printed on a [CardPlaceholder].
class CardFace {
  const CardFace({required this.setName, required this.number, this.rarity});

  CardFace.ofOwned(OwnedCard c) : this(setName: c.setName, number: c.numberLabel, rarity: c.rarity);
  CardFace.ofCatalog(CatalogCard c) : this(setName: c.setName, number: c.numberLabel, rarity: c.rarity);

  final String setName;

  /// `025/198`.
  final String number;
  final String? rarity;
}

/// Stands in for a card without a picture, or (user, 0.37.12) one TCGdex could
/// not be asked about yet: name, set, number and
/// rarity laid out like a card. Drawn on a fixed canvas and scaled, like a
/// picture, so it looks the same from a binder pocket to full screen.
class CardPlaceholder extends StatelessWidget {
  const CardPlaceholder({super.key, required this.card, this.face, this.loading = false});

  final CardRef card;
  final CardFace? face;
  final bool loading;

  /// The size it is laid out at (63:88).
  static const canvas = Size(252, 352);

  /// The app icon's three elements, where a card has its art. The drop fills
  /// more of its box than the others: at the same size it looked larger (user,
  /// 0.8.0), so it is drawn smaller to match the flame's height.
  static const _symbols = [
    (Icons.water_drop, 50.0),
    (Icons.local_fire_department, 56.0),
    (Icons.eco, 56.0),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (loading) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: const Center(
          child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    // One of the theme's accents per set, so a set's cards match.
    final set = card.effectiveSetId.codeUnits.fold(0, (a, b) => a + b);
    final (box, ink, strong) = [
      (scheme.primaryContainer, scheme.onPrimaryContainer, scheme.primary),
      (scheme.secondaryContainer, scheme.onSecondaryContainer, scheme.secondary),
      (scheme.tertiaryContainer, scheme.onTertiaryContainer, scheme.tertiary),
    ][set % 3];
    // Full styles, not a merge: in a Hero flight the card is drawn outside any
    // Material, where the inherited style is MaterialApp's yellow
    // double-underlined error style.
    final base = Theme.of(context).textTheme.bodyMedium!.copyWith(
      decoration: TextDecoration.none,
      height: 1.15,
      letterSpacing: 0,
    );
    Widget t(String s, double size, Color c, {bool bold = false, int lines = 1}) =>
        RichText(
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          text: TextSpan(
            text: s,
            style: base.copyWith(fontSize: size, color: c, fontWeight: bold ? FontWeight.w700 : FontWeight.w500),
          ),
        );
    final number = face?.number ?? card.localId;
    final setName = face?.setName ?? card.effectiveSetId;
    final rarity = face?.rarity;

    final design = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: strong, borderRadius: BorderRadius.circular(14)),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(6)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 64,
              child: Align(
                alignment: Alignment.centerLeft,
                child: t(card.name, 27, scheme.onSurface, bold: true, lines: 2),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                decoration: BoxDecoration(color: box, borderRadius: BorderRadius.circular(4)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final (icon, size) in _symbols) Icon(icon, size: size, color: ink.withValues(alpha: 0.4)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            t(setName, 20, scheme.onSurfaceVariant),
            if (rarity != null) t(rarity, 18, scheme.onSurfaceVariant),
            const SizedBox(height: 6),
            Align(alignment: Alignment.centerRight, child: t(number, 26, scheme.onSurface, bold: true)),
          ],
        ),
      ),
    );
    return FittedBox(child: SizedBox.fromSize(size: canvas, child: design));
  }
}
