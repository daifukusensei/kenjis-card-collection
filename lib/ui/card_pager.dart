import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../catalog/catalog_models.dart';
import '../data/models.dart';
import '../providers.dart';
import 'card_detail_screen.dart';
import 'card_route.dart';

/// One page of a [CardPager]: an owned row, or a TCGdex card nobody owns
/// (Find's All cards).
class PagerCard {
  const PagerCard.owned(OwnedCard this.owned) : ref = null;
  const PagerCard.catalog(CardRef this.ref) : owned = null;

  final OwnedCard? owned;
  final CardRef? ref;

  CardRef get card => owned?.ref ?? ref!;

  /// Unique within one pager: Find's All cards has one entry per card.
  Key get key => ValueKey(owned != null ? 'owned-${owned!.id}' : 'catalog-${ref!.key}');

  CardDetailScreen page({bool fromFind = false, bool anyRow = false, int? addTo, VoidCallback? onAdded, CardPageNav? nav}) => owned != null
      ? CardDetailScreen.owned(owned!, key: key, fromFind: fromFind, anyRow: anyRow, addTo: addTo, onAdded: onAdded, nav: nav)
      : CardDetailScreen(card: ref!, key: key, addTo: addTo, onAdded: onAdded, nav: nav);
}

/// The card pages of a list of cards (a collection in the gallery's order,
/// or Find's tab results in theirs): swipe left or right, or tap ‹ › in the
/// app bar, for the next or previous card (user, 0.20.0; arrows in the app
/// bar instead of chevrons at the edges, 0.21.0). Each page is a whole
/// [CardDetailScreen], app bar included, so it slides as one.
class CardPager extends ConsumerStatefulWidget {
  const CardPager({
    super.key,
    required this.cards,
    required this.initial,
    this.onShown,
    this.fromFind = false,
    this.anyRow = false,
    this.addTo,
    this.onAdded,
  });

  final List<PagerCard> cards;
  final int initial;

  /// Each card swiped to, by index: the gallery (or Find's grid) behind
  /// moves to it at once, so Back flies the picture to its tile (user,
  /// 0.20.3).
  final ValueChanged<int>? onShown;

  /// Opened from Find: each page as Find opens one.
  final bool fromFind;

  /// [CardDetailScreen.anyRow] of each page.
  final bool anyRow;

  /// [CardDetailScreen.addTo] of each page.
  final int? addTo;
  final VoidCallback? onAdded;

  @override
  ConsumerState<CardPager> createState() => _CardPagerState();
}

class _CardPagerState extends ConsumerState<CardPager> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  /// No swiping or stepping until the page has opened: a swipe while the
  /// picture still flew in from the gallery carried it off screen (user,
  /// 0.20.4).
  bool _open = false;
  Animation<double>? _route;

  @override
  void initState() {
    super.initState();
    // Notes on cards not owned yet stay while swiping between them.
    ref.listenManual(noteDraftsProvider, (_, _) {});
    CardRoute.opened(context).then((_) {
      if (mounted) _prefetch(_index);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeStatusListener(_routeStatus);
    _route = route;
    route?.addStatusListener(_routeStatus);
    _routeStatus(route?.status ?? AnimationStatus.completed);
  }

  void _routeStatus(AnimationStatus status) {
    final open = status == AnimationStatus.completed;
    if (open != _open && mounted) setState(() => _open = open);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_routeStatus);
    _pages.dispose();
    super.dispose();
  }

  /// What the neighbours' pages draw from the phone ([loadCardPage]), so
  /// they draw whole when swiped to, as [openCardPage] does for the first (0.18.1).
  void _prefetch(int i) {
    final container = ProviderScope.containerOf(context, listen: false);
    for (final j in [i - 1, i + 1]) {
      if (j < 0 || j >= widget.cards.length) continue;
      loadCardPage(container, widget.cards[j].card.key).ignore();
    }
  }

  static const _step = Duration(milliseconds: 300);

  void _go(int by) {
    if (!_open || !_pages.hasClients) return;
    by < 0
        ? _pages.previousPage(duration: _step, curve: Curves.easeOut)
        : _pages.nextPage(duration: _step, curve: Curves.easeOut);
  }

  /// Each page's latest bar actions, by index (reported as it builds).
  final _actions = <int, CardBarActions>{};

  /// A page's actions: kept quietly; the bar redraws when the shown page's
  /// set of buttons changes (owned or not).
  void _report(int i, CardBarActions a) {
    final old = _actions[i];
    _actions[i] = a;
    if (i == _index && old?.owned != a.owned) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// The bar for the page shown (before it reports: owned or not, as the
  /// pager knows). Its buttons are never greyed and act on the page that
  /// lands, as the scan result's Add (user, 0.23.1): a tap mid-slide waits.
  CardBarActions _barActions() {
    final owned = _actions[_index]?.owned ?? widget.cards[_index].owned != null;
    return CardBarActions(
      add: () => _whenLanded((a) => a.add),
      remove: owned ? () => _whenLanded((a) => a.remove) : null,
      move: owned ? () => _whenLanded((a) => a.move) : null,
    );
  }

  /// A tap waits for the page to land; more taps meanwhile are ignored, as
  /// the scan's Add ignores them while it acts.
  bool _waiting = false;

  Future<void> _whenLanded(VoidCallback? Function(CardBarActions) pick) async {
    if (_waiting) return;
    _waiting = true;
    try {
      await _settle();
    } finally {
      _waiting = false;
    }
    final a = _actions[_index];
    if (a != null) pick(a)?.call();
  }

  /// Waits while a page is still moving (dragged, or sliding into place),
  /// as the scan result does.
  Future<void> _settle() async {
    if (!_pages.hasClients) return;
    final moving = _pages.position.isScrollingNotifier;
    if (moving.value) {
      final done = Completer<void>();
      void stopped() {
        if (!moving.value && !done.isCompleted) done.complete();
      }

      moving.addListener(stopped);
      await done.future;
      moving.removeListener(stopped);
    }
    final landed = (_pages.page ?? _index.toDouble()).round();
    if (!mounted) return;
    if (landed != _index) setState(() => _index = landed);
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  Widget build(BuildContext context) {
    // One bar over the pages, as on the scan result: the cards slide under
    // it and only its buttons move (user, 0.23.1).
    return Stack(children: [Positioned.fill(child: _pager()), cardActionBar(_barActions())]);
  }

  /// The pages made so far, by index. The same widget again is not rebuilt:
  /// [_open] changes in the first frames of the opening, and each time the
  /// whole page was built again, holding up the flying card (user, 0.37.9).
  final _built = <int, Widget>{};

  @override
  void didUpdateWidget(CardPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    _built.clear();
  }

  Widget _pager() {
    final cards = widget.cards;
    return PageView.builder(
      controller: _pages,
      itemCount: cards.length,
      physics: _open ? null : const NeverScrollableScrollPhysics(),
      onPageChanged: (i) {
        setState(() => _index = i);
        _prefetch(i);
        widget.onShown?.call(i);
      },
      // Only the card shown flies back to the gallery: a page kept alive
      // beside it flew too (user, 0.20.2: two cards returned).
      itemBuilder: (context, i) => HeroMode(
        enabled: i == _index,
        child: _built[i] ??= cards[i].page(
          fromFind: widget.fromFind,
          anyRow: widget.anyRow,
          addTo: widget.addTo,
          onAdded: widget.onAdded,
          nav: CardPageNav(
            index: i,
            count: cards.length,
            previous: () => _go(-1),
            next: () => _go(1),
            onActions: (a) => _report(i, a),
          ),
        ),
      ),
    );
  }
}
