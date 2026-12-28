import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import 'card_tile.dart';
import 'minimize.dart';
import 'step_arrow.dart';

/// Binder pages of 9 or 12 pockets, each card once with all its variants;
/// swipe to turn the page. Empty pockets on
/// the last page are drawn like a real binder.
class BinderGallery extends StatefulWidget {
  const BinderGallery({super.key, required this.cards, required this.layout, this.selection, this.shown = const {CardDetail.variant, CardDetail.price, CardDetail.page}});

  final List<OwnedCard> cards;
  final BinderLayout layout;

  /// Touch and hold picks cards.
  final CardSelection? selection;

  /// The cards' badges, and the page count under them.
  final Set<CardDetail> shown;

  /// The page count's row.
  static const countHeight = 40.0;

  static int pageCount(int cards, BinderLayout layout) =>
      math.max(1, (cards / layout.perPage).ceil());

  /// Narrowest pocket worth drawing; below it the page scrolls instead of
  /// shrinking (landscape, user 0.5.2).
  static const minPocketWidth = 90.0;

  /// Widest pocket when the page scrolls, so landscape doesn't blow a card
  /// up to the full screen width.
  static const maxScrollingPocketWidth = 160.0;

  /// Pocket width for a page area [width] × [height] (inside margins), and
  /// whether the page scrolls. Fits the whole page when that leaves pockets
  /// at least [minPocketWidth] wide (portrait phones).
  static ({double pocketWidth, bool scrolls}) pocketSize({
    required double width,
    required double height,
    required BinderLayout layout,
    double gap = 8,
  }) {
    final byWidth = (width - gap * (layout.columns - 1)) / layout.columns;
    final byHeight = (height - gap * (layout.rows - 1)) / layout.rows * 63 / 88;
    final fit = math.min(byWidth, byHeight);
    if (fit >= minPocketWidth || byWidth <= minPocketWidth) {
      return (pocketWidth: fit, scrolls: false);
    }
    return (
      pocketWidth: math.min(byWidth, maxScrollingPocketWidth),
      scrolls: true,
    );
  }

  @override
  State<BinderGallery> createState() => _BinderGalleryState();
}

class _BinderGalleryState extends State<BinderGallery> {
  var _pages = PageController();
  int _page = 0;

  late List<CardGroup> _cards = groupByCard(widget.cards);

  /// The page shown before a 9 ↔ 12 switch, for the new page's glide; only
  /// for the frame the switch lands in.
  _SwitchedFrom? _switchedFrom;

  /// The pager's room, for placing pockets when the layout switches.
  BoxConstraints? _room;

  /// The scroll position of each page built, by page; only a page that
  /// scrolls (landscape) uses its.
  var _scrolls = <int, ScrollController>{};

  /// One key per pocket (card index), so a pocket's picture moves to the
  /// new pager in a switch instead of being built anew: new pictures fade
  /// in, and every card flashed (0.25.2 host render).
  final _pocketKeys = <int, GlobalKey>{};
  GlobalKey _pocketKey(int i) => _pocketKeys.putIfAbsent(i, GlobalKey.new);

  /// A switch keeps the first card of the page in view: it lands on the
  /// page holding that card, and every card on either page glides from its
  /// old pocket to its new one (user, 0.25.1: on any page but the first the
  /// switch snapped, as its first card changed). A page that scrolls keeps
  /// the row most in view instead, where it is on the screen (user, 0.31.1:
  /// landscape jumped to the page's top); if the new page ends before that,
  /// the cards glide to where it can stop.
  @override
  void didUpdateWidget(BinderGallery old) {
    super.didUpdateWidget(old);
    final were = _cards.length;
    _cards = groupByCard(widget.cards);
    if (old.layout == widget.layout) return;
    final first = _page * old.layout.perPage;
    var anchor = first;
    var scroll = 0.0, scrolled = 0.0;
    if (_room case final room?) {
      final from = _PageGeometry(old.layout, room), to = _PageGeometry(widget.layout, room);
      final controller = _scrolls[_page];
      if (from.scrolls && controller != null && controller.hasClients) scrolled = controller.offset;
      double top(_PageGeometry g, int k) => g.frame.top + g.pocket(k).top;
      if (from.scrolls) {
        var most = 0.0;
        for (var k = 0; k < old.layout.perPage && first + k < math.min(were, _cards.length); k += old.layout.columns) {
          final y = top(from, k) - scrolled;
          final seen = math.min(y + from.pocketH, room.maxHeight) - math.max(y, 0);
          // The upper of two rows seen as much (but for rounding).
          if (seen > most + 0.5) (most, anchor) = (seen, first + k);
        }
      }
      if (to.scrolls) {
        final y = top(from, anchor - first) - scrolled;
        scroll = (top(to, anchor % widget.layout.perPage) - y).clamp(0.0, to.area.height - room.maxHeight);
      }
    }
    _switchedFrom = (layout: old.layout, first: first, scrolled: scrolled, scroll: scroll);
    _page = anchor ~/ widget.layout.perPage;
    _scrolls = {};
    // A new pager (keyed by layout) opens on that page with fresh page
    // states that glide in from [_switchedFrom].
    final gone = _pages;
    _pages = PageController(initialPage: _page);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      gone.dispose();
      _switchedFrom = null;
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final pages = BinderGallery.pageCount(_cards.length, layout);
    if (_page >= pages) _page = pages - 1;
    return LayoutBuilder(builder: (context, box) => Column(
      children: [
        Expanded(
          child: LayoutBuilder(builder: (context, room) {
            _room = room;
            return PageView.builder(
              key: ValueKey(layout),
              controller: _pages,
              itemCount: pages,
              onPageChanged: (p) => setState(() => _page = p),
              itemBuilder: (context, p) => _BinderPage(
                cards: _cards,
                first: p * layout.perPage,
                layout: layout,
                from: p == _page ? _switchedFrom : null,
                page: p,
                scrolls: _scrolls,
                pocketKey: _pocketKey,
                selection: widget.selection,
                shown: widget.shown,
                fullHeight: box.maxHeight,
                // The page of the card swiped to on its card page (user, 0.20.3).
                onShown: (i) {
                  final page = i ~/ layout.perPage;
                  if (_pages.hasClients && page != _page) _pages.jumpToPage(page);
                },
              ),
            );
          }),
        ),
        MinimizeAway(minimized: !widget.shown.contains(CardDetail.page), child: SizedBox(
          height: BinderGallery.countHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final by in [-1, 1]) ...[
                if (by > 0) Text('${_page + 1} of $pages'),
                StepArrow(
                  by: by,
                  index: _page,
                  count: pages,
                  what: 'page',
                  onStep: (by) => _pages.animateToPage(_page + by, duration: _BinderPage.glide, curve: Curves.easeOut),
                ),
              ],
            ],
          ),
        )),
      ],
    ));
  }
}

/// The page a 9 ↔ 12 switch left: its layout, first card and scroll offset,
/// and the offset the new page opens at ([scroll]).
typedef _SwitchedFrom = ({BinderLayout layout, int first, double scrolled, double scroll});

/// One page. Switching between 9 and 12 pockets glides (user, 0.25.0: it
/// snapped; motion as the full-screen picture's): each pocket keeps its card
/// and slides and resizes to its new place, the page frame with them. The
/// cards new to the page come out from under its bottom edge (the grid
/// carried on below it), cards leaving tuck under it, fading as they go
/// (user, 0.25.1: they stood still while the page moved past them). Cards
/// before the page's first fade where they are, or on a page that scrolls
/// (landscape) come out from under its top edge, the grid carried on above.
class _BinderPage extends StatefulWidget {
  const _BinderPage({
    required this.cards,
    required this.first,
    required this.layout,
    this.from,
    required this.page,
    required this.scrolls,
    required this.pocketKey,
    this.selection,
    this.onShown,
    required this.shown,
    required this.fullHeight,
  });

  final List<CardGroup> cards;
  final int first;
  final BinderLayout layout;

  /// The page this one replaces in a 9 ↔ 12 switch: it glides in from it.
  final _SwitchedFrom? from;

  /// This page's number, its key in [scrolls], where its scroll position is
  /// for the gallery to read.
  final int page;
  final Map<int, ScrollController> scrolls;

  /// The gallery's key for pocket i (card index).
  final GlobalKey Function(int i) pocketKey;
  final CardSelection? selection;
  final ValueChanged<int>? onShown;
  final Set<CardDetail> shown;

  /// The page's height without the page count: pictures are decoded for it,
  /// not anew for each frame as Minimize glides.
  final double fullHeight;

  static const glide = Duration(milliseconds: 350);
  static const curve = Curves.easeInOutCubicEmphasized;

  /// Trimmed from 12 and 10 so 12 pockets keep their size above
  /// the floating bar.
  static const margin = 8.0, pad = 7.0, gap = 7.0;

  @override
  State<_BinderPage> createState() => _BinderPageState();
}

/// Where a page's frame and pockets go in a [box], for one layout.
class _PageGeometry {
  factory _PageGeometry(BinderLayout layout, BoxConstraints box) {
    const margin = _BinderPage.margin, pad = _BinderPage.pad, gap = _BinderPage.gap;
    // Largest pocket that fits both ways, unless that is too small to see:
    // then legible pockets and a page that scrolls.
    final size = BinderGallery.pocketSize(
      width: box.maxWidth - 2 * (margin + pad),
      height: box.maxHeight - 2 * (margin + pad),
      layout: layout,
      gap: gap,
    );
    final w = size.pocketWidth, h = w * 88 / 63;
    final frameW = layout.columns * w + (layout.columns - 1) * gap + 2 * pad;
    final frameH = layout.rows * h + (layout.rows - 1) * gap + 2 * pad;
    // Centred; a page that scrolls is as tall as its frame.
    final area = Size(box.maxWidth, size.scrolls ? frameH + 2 * margin : box.maxHeight);
    return _PageGeometry._(
      Rect.fromLTWH((area.width - frameW) / 2, (area.height - frameH) / 2, frameW, frameH),
      w,
      h,
      area,
      size.scrolls,
      layout.columns,
    );
  }

  const _PageGeometry._(this.frame, this.pocketW, this.pocketH, this.area, this.scrolls, this.columns);

  final Rect frame;
  final double pocketW, pocketH;
  final Size area;
  final bool scrolls;
  final int columns;

  /// Pocket [k] of the page (from 0) inside the frame; past the layout's
  /// last row, or before its first ([k] < 0), the grid carries on past the
  /// frame's edge.
  Rect pocket(int k) => Rect.fromLTWH(
    _BinderPage.pad + (k % columns) * (pocketW + _BinderPage.gap),
    _BinderPage.pad + (k / columns).floor() * (pocketH + _BinderPage.gap),
    pocketW,
    pocketH,
  );
}

class _BinderPageState extends State<_BinderPage> with SingleTickerProviderStateMixin {
  /// 0 → 1 over the glide in from [_BinderPage.from]; 1 at rest.
  late final _switch = AnimationController(
    vsync: this,
    duration: _BinderPage.glide,
    value: widget.from == null ? 1 : 0,
  );
  late final _t = CurvedAnimation(parent: _switch, curve: _BinderPage.curve);

  /// The page glided in from; null once it has landed.
  late var _from = widget.from;

  late final _scroll = ScrollController(initialScrollOffset: widget.from?.scroll ?? 0);

  @override
  void initState() {
    super.initState();
    widget.scrolls[widget.page] = _scroll;
    if (_from != null) {
      _switch.forward().whenComplete(() {
        if (mounted) setState(() => _from = null);
      });
    }
  }

  @override
  void dispose() {
    if (widget.scrolls[widget.page] == _scroll) widget.scrolls.remove(widget.page);
    _scroll.dispose();
    _t.dispose();
    _switch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final to = _PageGeometry(widget.layout, box);
        final full = _PageGeometry(widget.layout, box.copyWith(maxHeight: widget.fullHeight));
        final old = _from;
        final from = old == null ? to : _PageGeometry(old.layout, box);
        final scrolling = from.scrolls || to.scrolls;
        // Where the old page's frame is on the new page's scroll position:
        // what was in view starts from where it was on the screen.
        final fromFrame = old == null ? to.frame : from.frame.translate(0, old.scroll - old.scrolled);
        final first = widget.first, count = widget.layout.perPage;
        // Every card of this page, and while gliding the old page's too.
        final indices = <int>{
          for (var k = 0; k < count; k++) first + k,
          if (old != null)
            for (var k = 0; k < old.layout.perPage; k++) old.first + k,
        }.toList()..sort();
        Rect start(int i) {
          if (old == null) return to.pocket(i - first);
          final k = i - old.first;
          // On the old page, or new to it: from below the old page's edge,
          // or, from before the page, above its edge if pages scroll, else
          // where it lands.
          return k >= 0 || scrolling ? from.pocket(k) : to.pocket(i - first);
        }

        Rect end(int i) {
          final k = i - first;
          return k >= 0 || scrolling ? to.pocket(k) : start(i);
        }

        final pockets = {
          for (final i in indices) i: KeyedSubtree(key: widget.pocketKey(i), child: _pocket(context, i, full.pocketW)),
        };
        final frameDecoration = BoxDecoration(
          // Device theme: a binder page in the surface tones.
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black26)],
        );
        final page = AnimatedBuilder(
          animation: _t,
          builder: (context, _) {
            final t = old == null ? 1.0 : _t.value;
            final frame = Rect.lerp(fromFrame, to.frame, t)!;
            return SizedBox(
              // Its final size at once: the scroll position needs the room.
              width: to.area.width,
              height: to.area.height,
              child: Stack(
                children: [
                  Positioned.fromRect(
                    rect: frame,
                    child: DecoratedBox(
                      decoration: frameDecoration,
                      // Pockets past the frame's edge are under it.
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          children: [
                            for (final MapEntry(key: i, value: pocket) in pockets.entries)
                              Positioned.fromRect(
                                rect: Rect.lerp(start(i), end(i), t)!,
                                child: _fading(i, old == null ? 1 : _switch.value, pocket),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
        if (!to.scrolls) return page;
        return SingleChildScrollView(controller: _scroll, child: page);
      },
    );
  }

  /// A card on only one of the two pages fades in as it comes, or out as it
  /// goes, and can't be tapped then. [linear] time: the glide's curve
  /// covers most of its way in the first quarter, which made the fade a
  /// blink.
  Widget _fading(int i, double linear, Widget pocket) {
    final old = _from;
    var opacity = 1.0;
    if (old != null) {
      final before = i >= old.first && i < old.first + old.layout.perPage;
      final after = i >= widget.first && i < widget.first + widget.layout.perPage;
      if (before != after) {
        opacity = after ? const Interval(0.2, 1).transform(linear) : 1 - const Interval(0, 0.8).transform(linear);
      }
    }
    // The same wrappers at rest too, so the pocket's picture isn't rebuilt.
    return IgnorePointer(
      ignoring: opacity < 1,
      child: Opacity(opacity: opacity, child: pocket),
    );
  }

  Widget _pocket(BuildContext context, int i, double width) {
    final cards = widget.cards;
    if (i >= cards.length) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(4),
        ),
      );
    }
    return galleryTile(
      context,
      cards: cards,
      i: i,
      cacheWidth: decodeWidth(context, width),
      selection: widget.selection,
      onShown: widget.onShown,
      shown: widget.shown,
    );
  }
}
