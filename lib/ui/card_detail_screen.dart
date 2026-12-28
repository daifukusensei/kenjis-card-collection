import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';
import '../data/models.dart';
import '../prices/price_models.dart';
import '../prices/price_providers.dart';
import '../providers.dart';
import '../settings/app_settings.dart';
import 'card_route.dart';
import 'card_pager.dart';
import 'catalog_offline.dart';
import 'gallery/card_actions.dart';
import 'gallery/card_tile.dart';
import 'gallery/minimize.dart';
import 'gallery/card_viewer.dart';
import 'last_picks.dart';
import 'prices/price_pull.dart';
import 'prices/price_chart.dart';
import 'section_sheet.dart';
import 'tour/tour.dart';
import 'widgets/add_dialog.dart';
import 'widgets/card_image.dart';
import 'widgets/cut_line.dart';
import 'widgets/dialogs.dart';
import 'widgets/error_view.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/messages.dart';
import 'widgets/screen_bar.dart';
import 'widgets/owned_rows.dart';

/// Opens the card page of an owned card: what a tap on a card does in every
/// gallery view. From Find ([fromFind]) ⋮ "Add…" goes back to
/// Find afterwards, calling [onAdded]. [browse]: the collection's cards in
/// the gallery's order, or Find's tab results in their order (user,
/// 0.21.0), so the page swipes and steps to the others (user, 0.20.0);
/// [onShown] gets the index of each card swiped to ([CardPager.onShown]).
///
/// What the page draws from the phone is read first ([loadCardPage], a few
/// ms), so it draws whole instead of filling in (user, 0.18.1).
Future<void> openCardPage(
  BuildContext context,
  OwnedCard card, {
  bool fromFind = false,
  bool anyRow = false,
  int? addTo,
  VoidCallback? onAdded,
  List<OwnedCard>? browse,
  ValueChanged<int>? onShown,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // The tour asks to touch and hold the card, not to open it.
  if (container.read(tourProvider)?.phase == TourPhase.select) {
    container.read(tourProvider.notifier).ignored.value++;
    return;
  }
  try {
    await loadCardPage(container, card.ref.key).timeout(const Duration(milliseconds: 400));
  } on Object {
    // Slow or failed: open anyway; the page fills in when they arrive.
  }
  if (!context.mounted) return;
  final at = browse?.indexWhere((c) => c.id == card.id) ?? -1;
  await Navigator.of(context).push(
    CardRoute<void>(
      builder: (_) => browse != null && at >= 0 && browse.length > 1
          ? CardPager(
              cards: [for (final c in browse) PagerCard.owned(c)],
              initial: at,
              onShown: onShown,
              fromFind: fromFind,
              anyRow: anyRow,
              addTo: addTo,
              onAdded: onAdded,
            )
          : CardDetailScreen.owned(card, fromFind: fromFind, anyRow: anyRow, addTo: addTo, onAdded: onAdded),
    ),
  );
}

/// Reads all an owned card's page draws from the phone: its saved prices and
/// details, every owned row ("Own ×n", the Price tabs, "Your n copies"), the
/// collections' names, the exchange rates and, when its tab is the one kept,
/// the price history. The owned rows were left out: until Find or a first
/// card page had loaded them, that page opened as "Not in a collection" for
/// a moment (user, 0.36.2).
Future<void> loadCardPage(ProviderContainer container, String key) => Future.wait([
  container.read(cardNoteProvider(key).future),
  container.read(storedCardProvider(key).future),
  container.read(allOwnedCardsProvider.future),
  container.read(collectionsProvider.future),
  container.read(rateHistoryProvider.future),
  if (container.read(settingsProvider).priceHistoryTab) container.read(cardHistoryProvider(key).future),
]);

/// After a pull on an owned card's page or scan result: [save]s what TCGdex
/// just said of it and refreshes every view of its price.
Future<void> keepPulledCard(ProviderContainer container, CatalogCard card, {bool save = true}) async {
  if (save) {
    final prices = container.read(priceRepositoryProvider);
    await prices.save(card.ref.key, card.prices);
    await prices.saveDetails(card);
  }
  container.invalidate(collectionPricesProvider);
  container.invalidate(collectionDetailsProvider);
  container.invalidate(allValuesProvider);
  container.invalidate(allOwnedPricesProvider);
  container.invalidate(storedCardProvider(card.ref.key));
  container.invalidate(cardHistoryProvider(card.ref.key));
}

/// Opens Find's All cards result [at] (user, 0.21.0): its pages step
/// through the tab's results, owned cards as owned ([PagerCard.owned]).
void openFoundPages(
  BuildContext context,
  List<PagerCard> cards,
  int at, {
  int? addTo,
  VoidCallback? onAdded,
  ValueChanged<int>? onShown,
}) {
  Navigator.of(context).push(
    CardRoute<void>(
      builder: (_) => cards.length > 1
          ? CardPager(cards: cards, initial: at, onShown: onShown, fromFind: true, anyRow: true, addTo: addTo, onAdded: onAdded)
          : cards[at].page(fromFind: true, anyRow: true, addTo: addTo, onAdded: onAdded),
    ),
  );
}

/// The card page, one layout for every card: picture, price, the
/// market chart, variants with their prices and the copies owned, what the
/// card is and says. No bottom bar (user, 0.18.5): ⋮ has "Add…" for every
/// card (variant, how many, where) and, for an owned
/// card ([CardDetailScreen.owned]), photo, move or copy, remove. It
/// shows at once from the phone's data; TCGdex adds the variants, card text
/// and the latest prices when it answers. A tap on the picture shows it full
/// screen, without actions.
class CardDetailScreen extends ConsumerStatefulWidget {
  const CardDetailScreen({super.key, required this.card, this.addTo, this.onAdded, this.nav}) : owned = null, fromFind = true, anyRow = true;

  CardDetailScreen.owned(OwnedCard this.owned, {super.key, this.fromFind = false, this.anyRow = false, this.addTo, this.onAdded, this.nav})
    : card = owned.ref;

  /// Opened from Find (or a TCGdex card): after "Add…" the page goes back to
  /// Find.
  final bool fromFind;

  /// [owned] only stands for the card, whichever collection it is in (a tile
  /// of Find): Move or copy may start From the last one instead.
  final bool anyRow;

  /// From Find: the collection Find was opened in, picked at first in Add's
  /// To; null from Home. From a gallery it is [owned]'s collection.
  final int? addTo;

  final CardRef card;

  /// The owned row the page was opened for; null from Find's All cards.
  final OwnedCard? owned;

  /// Called after the card was added, before this screen closes.
  final VoidCallback? onAdded;

  /// In a [CardPager]: "n of m" under the name and ‹ › in the app bar
  /// (user, 0.21.0); null: neither.
  final CardPageNav? nav;

  @override
  ConsumerState<CardDetailScreen> createState() => _CardDetailScreenState();
}

class _CardDetailScreenState extends ConsumerState<CardDetailScreen> {
  late final _id = (cardId: widget.card.cardId, language: widget.card.language);

  /// TCGdex's answer when it is already known this session (another tile
  /// of the same card, a cover flow back): drawn in the first frame, so the
  /// page doesn't fill in (user, 0.18.1).
  CatalogCard? _known;
  late Future<CatalogCard> _card;

  @override
  void initState() {
    super.initState();
    // Keeps the shared answer alive while the page is open.
    ref.listenManual(catalogCardProvider(_id), (_, _) {});
    ref.listenManual(noteDraftsProvider, (_, _) {});
    // Each automatic try while TCGdex is unreachable, and its first answer
    // to any page: ask again if this page couldn't load (user, 0.21.1).
    ref.listenManual(catalogOfflineProvider, (_, next) {
      if (_unreachable) {
        if (!_fetching) _retry();
      } else if (next != null) {
        // Drawn from an answer: only asks whether TCGdex is back.
        _checkReach();
      }
    });
    _known = ref.read(catalogCardProvider(_id)).value ?? ref.read(seenCardsProvider)[_id];
    _card = _load();
    if (_known != null) _checkReach();
  }

  /// Drawn from this session's answer, the page asks TCGdex nothing, so it
  /// couldn't tell it is offline (user, 0.21.4: the first card opened had no
  /// band, the next ones did). One quiet ask says whether TCGdex answers;
  /// the page keeps what it shows either way.
  Future<void> _checkReach() async {
    if (_checking) return;
    _checking = true;
    final offline = ref.read(catalogOfflineProvider.notifier);
    try {
      await ref.read(catalogProvider).card(widget.card.cardId, widget.card.language);
      offline.answered();
    } on CatalogNotFound {
      offline.answered();
    } on Object {
      offline.failed();
    } finally {
      _checking = false;
    }
  }

  bool _checking = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The last ask failed for want of a connection, and one is under way.
  bool _unreachable = false, _fetching = false;

  final _scroll = ScrollController();

  CardVariant? _variant;
  bool _closing = false;

  /// Asks TCGdex again: a failed answer stays in the shared provider while
  /// this page listens to it.
  void _retry() {
    ref.invalidate(catalogCardProvider(_id));
    // Block body: an arrow would hand setState the Future (debug assert).
    setState(() {
      // Handled: an automatic try can fail before the next frame's
      // FutureBuilder listens, which Dart reports as uncaught; the
      // FutureBuilder still gets the error.
      _card = _load()..ignore();
    });
  }

  Future<CatalogCard> _load() async {
    // Only a real answer says TCGdex is back, not one kept from earlier.
    final asking = !ref.read(catalogCardProvider(_id)).hasValue;
    final offline = ref.read(catalogOfflineProvider.notifier);
    // A page with something to show takes the answer once it has opened.
    final shown = widget.owned != null || ref.read(catalogCardProvider(_id)).hasValue;
    final opened = shown ? CardRoute.opened(context) : Future<void>.value();
    final CatalogCard card;
    _fetching = true;
    try {
      try {
        card = await ref.read(catalogCardProvider(_id).future);
      } finally {
        await opened;
      }
      _unreachable = false;
    } on CatalogNotFound {
      _unreachable = false;
      rethrow;
    } catch (_) {
      _unreachable = true;
      offline.failed();
      rethrow;
    } finally {
      _fetching = false;
    }
    if (asking) offline.answered();
    // An owned card: keep what TCGdex just said (prices with yesterday's
    // average, details), so the next visit draws it all at once (0.17.3).
    if (widget.owned case final owned?) {
      final prices = ref.read(priceRepositoryProvider);
      await prices.save(card.ref.key, card.prices);
      await prices.saveDetails(card);
      ref.invalidate(collectionPricesProvider(owned.collectionId));
      ref.invalidate(collectionDetailsProvider(owned.collectionId));
      ref.invalidate(storedCardProvider(card.ref.key));
    }
    return card;
  }

  /// The owned row as it is now; null once it left the collection (removed
  /// or moved), and the page closes.
  OwnedCard? _liveOwned(OwnedCard given) {
    final list = ref.watch(collectionCardsProvider(given.collectionId)).value;
    if (list == null) return given;
    final live = list.where((c) => c.id == given.id).firstOrNull;
    if (live == null && !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
    return live;
  }

  @override
  Widget build(BuildContext context) {
    final given = widget.owned;
    final owned = widget.fromFind ? _ownedAnywhere() : given == null ? null : _liveOwned(given) ?? given;
    return FutureBuilder<CatalogCard>(
      future: _card,
      initialData: _known,
      builder: (context, snap) {
        // Asked again and failed (a pull while offline): the last answer stays
        // (user, 0.48.1: the page of a card nobody owns gave way to the error).
        final card = snap.data ?? ref.read(seenCardsProvider)[_id];
        // Owned card, TCGdex unreachable: the page draws from the phone, and
        // a grey line at its top says so, with Try again, like Find's price
        // line; it scrolls away (user, 0.21.0; was a cloud icon in the app
        // bar, 0.18.4). Not found: the phone's data is all there is, nothing
        // to retry.
        // Also while this page still asks and another already found
        // TCGdex unreachable: the line doesn't wait for each card's own
        // failure (user, 0.21.1).
        // Any page with something to show, while TCGdex is unreachable: its
        // own ask failed, or another page's did (also one drawn from the
        // session's answer: user, 0.21.4, the first card had no band).
        final offline = (owned != null || card != null) &&
            (snap.hasError && snap.error is! CatalogNotFound || ref.watch(catalogOfflineProvider) != null);
        final add = owned != null
            ? () {
                final (facts, variant) = _ownedFacts(owned, snap);
                return (card: snap.data ?? facts.asCatalogCard(), variants: facts.variants, variant: variant);
              }()
            : card == null
            ? null
            : (card: card, variants: card.variants, variant: _variant ?? card.variants.first);
        // In a pager the bar is the pager's, over all its pages, so it
        // never slides away (user, 0.23.1); alone, the page draws it.
        final actions = _actions(owned, add);
        final report = widget.nav?.onActions;
        report?.call(actions);
        final body = () {
            if (owned != null) return _ownedBody(owned, snap, offline: offline);
            // A card nobody owns: kept from earlier this session, under the
            // band while offline; never seen, the full-page error (user,
            // 0.21.4: kept as it was).
            if (card != null) return _catalogBody(card, offline: offline);
            if (snap.hasError) return ErrorView(error: snap.error!, onRetry: _retry);
            return const Center(child: CircularProgressIndicator());
          }();
        return Scaffold(
          appBar: _appBar(),
          body: report != null ? body : Stack(children: [Positioned.fill(child: body), cardActionBar(actions)]),
        );
      },
    );
  }

  /// X closes (user, 0.21.0: no back arrow); the name, and in a pager
  /// "n of m" under it with ‹ ›, greyed at the ends. No ⋮: its actions are
  /// on the floating bar (user, 0.23.0).
  PreferredSizeWidget _appBar() {
    final nav = widget.nav;
    final scheme = Theme.of(context).colorScheme;
    final name = Text(widget.card.name, overflow: TextOverflow.ellipsis);
    return AppBar(
      leading: const CloseButton(),
      title: nav == null
          ? name
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                name,
                Text(
                  '${nav.index + 1} of ${nav.count}',
                  key: const ValueKey('page-position'),
                  style: Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
      actions: [
        if (nav != null) ...[
          IconButton(
            tooltip: 'Previous card',
            icon: const Icon(Icons.chevron_left),
            onPressed: nav.index > 0 ? nav.previous : null,
          ),
          IconButton(
            tooltip: 'Next card',
            icon: const Icon(Icons.chevron_right),
            onPressed: nav.index + 1 < nav.count ? nav.next : null,
          ),
        ],
      ],
    );
  }

  /// Something to see full screen: TCGdex's picture (or not known yet that it
  /// has none), or the user's own.
  bool _hasPicture(CardRef card) =>
      !ref.read(imageStoreProvider).without(card) || ref.read(ownPhotosProvider).containsKey(card.key);

  Widget _catalogBody(CatalogCard card, {bool offline = false}) {
    final facts = CardFacts.ofCatalog(card);
    final variant = _variant != null && card.variants.contains(_variant) ? _variant! : card.variants.first;
    return _page(rows: [
      CardHeader(
        facts: facts,
        picture: Semantics(
          button: true,
          label: 'Show full screen',
          child: GestureDetector(
            onTap: () => openCatalogCardViewer(context, card),
            child: TourTarget(
              TourSpot.picture,
              when: () => _hasPicture(card.ref),
              child: Hero(
                tag: catalogHeroTag(card.ref),
                child: CardImage(
                  card: card.ref,
                  face: CardFace.ofCatalog(card),
                ),
              ),
            ),
          ),
        ),
      ),
      ...cardSections(
        facts: facts,
        variant: variant,
        onVariant: (v) => setState(() => _variant = v),
        onOffline: _offlineTap(offline),
      ),
    ]);
  }

  Widget _page({required List<Widget> rows}) {
    final list = ListView(
      controller: _scroll,
      physics: StillWhileOpening(context),
      // The end scrolls up above the floating bar.
      padding: EdgeInsets.only(top: 16, bottom: BottomBar.space),
      children: [
        for (final r in rows) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: r),
      ],
    );
    // At rest on whole screen pixels: between two, small text drew its
    // letters a little differently (user, 0.21.1: "r" and "d" in the
    // offline line changed when scrolled a bit).
    // Pull down from the top asks TCGdex again: this card's prices
    // (user, 0.26.0), dimmed as in a collection, no words (one card: too
    // quick to read, user 0.26.5). Stopping only lifts the dim: one answer
    // on its way does no harm.
    return UpdatePull(
      onRefresh: _pullRefresh,
      onStop: () {},
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (n) {
          if (n.depth == 0) _snapScroll();
          return false;
        },
        child: list,
      ),
    );
  }

  /// The page's ask again, and for an owned card every view of its price
  /// (values, Find's My cards, its history). A failure shows as the
  /// page's offline chip, as on opening.
  Future<void> _pullRefresh() async {
    _retry();
    final CatalogCard card;
    try {
      card = await _card;
    } on Object {
      return;
    }
    if (!mounted || ref.read(allOwnedCardsProvider).value?.any((c) => c.ref.key == widget.card.key) != true) return;
    // Opened from Find, an owned card isn't saved by the page's ask.
    await keepPulledCard(ProviderScope.containerOf(context, listen: false), card, save: widget.owned == null);
  }

  /// Offline: Price's "Offline" chip says it (user's pick D of host
  /// mock-ups, 0.21.5: no band; only prices go stale), and a tap explains at
  /// the top. No Try again there: pulling down does that (user, 0.37.12).
  VoidCallback? _offlineTap(bool offline) => !offline
      ? null
      : () => ref.read(messagesProvider.notifier).show(OfflineChip.message);

  /// TCGdex answered or couldn't be reached: the page shows what it has from
  /// then on. Offline, the automatic tries put the spinners back every few
  /// seconds (user, 0.37.10).
  bool _settled = false;

  /// What the page knows of an owned card, and the variant picked on it.
  (CardFacts, CardVariant) _ownedFacts(OwnedCard owned, AsyncSnapshot<CatalogCard> snap) {
    final kept = ref.watch(storedCardProvider(owned.ref.key)).value;
    _settled |= snap.connectionState == ConnectionState.done || ref.watch(catalogOfflineProvider) != null;
    final facts = CardFacts.ofOwned(
      owned,
      catalog: snap.data,
      stored: kept?.prices,
      details: kept?.details,
      asking: !_settled,
    );
    final variant = _variant != null && facts.variants.contains(_variant) ? _variant! : owned.variant;
    return (facts, variant);
  }

  Widget _ownedBody(OwnedCard owned, AsyncSnapshot<CatalogCard> snap, {required bool offline}) {
    final (facts, variant) = _ownedFacts(owned, snap);
    final rows = <Widget>[
        CardHeader(
          facts: facts,
          picture: Semantics(
            button: true,
            label: 'Show full screen',
            child: GestureDetector(
              onTap: () => openOwnedCardViewer(context, owned),
              child: TourTarget(TourSpot.picture, when: () => _hasPicture(owned.ref), child: Stack(
                children: [
                  Positioned.fill(
                    child: Hero(
                      tag: heroTag(owned),
                      child: CardImage(
                        card: owned.ref,
                        face: CardFace.ofOwned(owned),
                      ),
                    ),
                  ),
                ],
              )),
            ),
          ),
        ),
        ...cardSections(
          facts: facts,
          variant: variant,
          onVariant: (v) => setState(() => _variant = v),
          onOffline: _offlineTap(offline),
        ),
    ];
    return _page(rows: rows);
  }

  void _snapScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final snapped = ((p.pixels * dpr).round() / dpr).clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((snapped - p.pixels).abs() < 1e-6) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients && !_scroll.position.isScrollingNotifier.value) _scroll.jumpTo(snapped);
    });
  }

  /// ⋮ "Add…" (user, 0.18.5: no bottom bar): asks variant, how many and
  /// where ([addWithMessage]), the collection the page was opened in picked.
  /// The page stays open (user, 0.20.5; it went back to Find before). A card
  /// not owned before becomes owned on the page ([_ownedAnywhere]).
  Future<void> _add(({CatalogCard card, List<CardVariant> variants, CardVariant variant}) add) async {
    final added = await addWithMessage(
      context,
      card: add.card,
      variants: add.variants,
      variant: add.variant,
      // More copies here is the usual reason to tap Add (user, 0.38.0).
      to: widget.fromFind ? widget.addTo : widget.owned?.collectionId,
    );
    if (!added || !mounted) return;
    if (widget.fromFind) widget.onAdded?.call();
  }

  /// One [_addLater] waits; more taps meanwhile are ignored.
  bool _addingLater = false;

  /// Add tapped before TCGdex described a card nobody owns: waits for its
  /// answer, then asks as [_add]. Offline, says so (the page shows the
  /// error with Try again); a failed answer is the page's to show.
  Future<void> _addLater() async {
    if (_addingLater) return;
    if (ref.read(catalogOfflineProvider) != null) {
      ref.read(messagesProvider.notifier).show("Can't reach the card database. Check the internet connection.");
      return;
    }
    final CatalogCard card;
    _addingLater = true;
    try {
      card = await _card;
    } on Object {
      return;
    } finally {
      _addingLater = false;
    }
    if (!mounted) return;
    final variant = _variant != null && card.variants.contains(_variant) ? _variant! : card.variants.first;
    await _add((card: card, variants: card.variants, variant: variant));
  }

  /// Opened from Find: the page follows every copy of the card, not one row
  /// (user, 0.20.6: removing the copy just added made the page say "not
  /// owned" while another collection still had one). Owned while any row is
  /// left, the given row first; none: a card not owned, and the page stays.
  OwnedCard? _ownedAnywhere() {
    final given = widget.owned;
    if (ref.watch(allOwnedCardsProvider).value == null) return given;
    final rows = OwnedRows.watch(ref, widget.card.key).rows;
    return rows.where((c) => c.id == given?.id).firstOrNull ?? rows.firstOrNull;
  }

  /// The card page's actions on a floating bar as on the scan result (user,
  /// 0.23.0; were in ⋮): Remove, then Move or copy, for an owned card; Add
  /// for every card, filled and last as the scan's Add (order: user). Never
  /// greyed, as the scan's (user, 0.23.1): while the card's variants are
  /// unknown, Add waits for them ([_addLater]). The photo actions are on the
  /// full-screen picture (0.18.10).
  CardBarActions _actions(OwnedCard? card, ({CatalogCard card, List<CardVariant> variants, CardVariant variant})? add) {
    if (add == null) return CardBarActions(add: _addLater);
    // Move and Remove start on the variant picked on the page (user,
    // 0.18.9), from anywhere: that variant's row in this row's collection
    // if it has one, else wherever it is owned (user, 0.27.5: from a
    // collection without it, they stayed on the opened row's variant).
    OwnedCard start(OwnedCard card) {
      if (add.variant == card.variant) return card;
      final variant = add.variant;
      final where = OwnedRows(
        [
          for (final c in ref.read(allOwnedCardsProvider).value ?? const <OwnedCard>[])
            if (c.ref.key == card.ref.key) c,
        ],
        ref.read(collectionsProvider).value ?? const <Collection>[],
      );
      final of = where.rowsOf(variant);
      return of.isEmpty ? card : where.rowAfterVariant(variant, card);
    }

    // Move or copy: the row opened, as [start]. One that only stands for the
    // card, or a collection without the variant: the last From, if it has the
    // variant (user, 0.45.0).
    OwnedCard startMove(OwnedCard card) {
      final row = start(card);
      final opened = !widget.anyRow && card.id == widget.owned?.id;
      if (opened && row.collectionId == card.collectionId) return row;
      final last = ref.read(lastPicksProvider).moveFrom;
      return (ref.read(allOwnedCardsProvider).value ?? const <OwnedCard>[])
              .where((c) => c.collectionId == last && c.ref.key == row.ref.key && c.variant == row.variant)
              .firstOrNull ??
          row;
    }

    return CardBarActions(
      add: () => _add(add),
      remove: card == null ? null : () => removeSomeWithUndo(context, [start(card)]),
      move: card == null ? null : () => moveOrCopyWithUndo(context, [startMove(card)]),
    );
  }
}

/// What the card page's floating bar does for the card shown; [remove] and
/// [move] null: not owned.
class CardBarActions {
  const CardBarActions({required this.add, this.remove, this.move});

  final VoidCallback add;
  final VoidCallback? remove, move;

  bool get owned => remove != null;
}

/// The card page's bottom bar for [actions] (was the
/// floating bar). No "…" (user, 0.23.0). Shares follow the labels ("Move or
/// copy" whole); narrower, or with a larger font, a label shrinks
/// ([BarLabel]). A card nobody owns keeps Remove and Move or copy, disabled
/// (user, 0.27.2: they come into use on this page once it is added, and Add
/// stays put); they turn on as the card becomes owned.
Widget cardActionBar(CardBarActions actions) => BottomBar.place(
  BottomBar.actions([
    (icon: Icons.delete_outline, label: 'Remove', tip: 'Remove', onTap: actions.remove, primary: false, key: const ValueKey('bar-remove')),
    (icon: Icons.drive_file_move_outlined, label: 'Move or copy', tip: 'Move or copy', onTap: actions.move, primary: false, key: const ValueKey('bar-move')),
    (icon: Icons.library_add, label: 'Add', tip: 'Add', onTap: actions.add, primary: true, key: const ValueKey('bar-add')),
  ], spots: const {'Add': TourSpot.add}, leaving: const {'Remove', 'Move or copy'}),
);

/// What the card page shows of a card, from TCGdex, from the phone (an
/// owned card offline), or both.
class CardFacts {
  const CardFacts({
    required this.ref,
    required this.setName,
    required this.numberLabel,
    required this.variants,
    this.setOfficialCount,
    this.setTotalCount,
    this.rarity,
    this.illustrator,
    this.prices,
    this.text,
    this.variantsKnown = true,
    this.variantsPending = false,
  });

  factory CardFacts.ofCatalog(CatalogCard c) => CardFacts(
    ref: c.ref,
    setName: c.setName,
    numberLabel: c.numberLabel,
    setOfficialCount: c.setOfficialCount,
    setTotalCount: c.setTotalCount,
    rarity: c.rarity,
    variants: c.variants,
    illustrator: c.illustrator,
    prices: c.prices,
    text: c.text,
  );

  /// TCGdex's answer when there is one (its prices are the latest), else
  /// the phone's: the owned row, the prices and details stored with it.
  /// [asking]: TCGdex has neither answered nor failed yet.
  factory CardFacts.ofOwned(
    OwnedCard o, {
    CatalogCard? catalog,
    CardPrices? stored,
    CardDetails? details,
    bool asking = false,
  }) => CardFacts(
    variantsKnown: catalog != null || details?.variants != null,
    variantsPending: asking && catalog == null && details?.variants == null,
    ref: o.ref,
    setName: catalog?.setName ?? o.setName,
    numberLabel: catalog?.numberLabel ?? o.numberLabel,
    setOfficialCount: catalog?.setOfficialCount ?? o.setOfficialCount,
    setTotalCount: catalog?.setTotalCount,
    rarity: catalog?.rarity ?? o.rarity,
    // Before TCGdex answers, the variants kept with the details (schema v9),
    // so the list doesn't grow when it does (user, 0.18.1).
    variants: [
      ...?(catalog?.variants ?? details?.variants),
      if (!((catalog?.variants ?? details?.variants)?.contains(o.variant) ?? false)) o.variant,
    ],
    illustrator: catalog?.illustrator ?? details?.illustrator,
    prices: catalog?.prices ?? stored,
    text: catalog?.text ?? details?.text,
  );

  final CardRef ref;
  final String setName;
  final String numberLabel;
  final int? setOfficialCount, setTotalCount;
  final String? rarity;
  final List<CardVariant> variants;
  final String? illustrator;
  final CardPrices? prices;
  final CardText? text;

  /// False while only the owned variant is known (no TCGdex answer, details
  /// kept before schema v9).
  final bool variantsKnown;

  /// The variants are not known yet and TCGdex is being asked: the chip and
  /// the Variants list show a spinner rather than a guess that could change
  /// (user, 0.18.3: "1 in Test" turned into "1 Reverse holo in Test").
  final bool variantsPending;

  /// Whether the variant must be named ("1 Reverse holo in Test"). Still
  /// unknown once TCGdex failed (offline, card gone) counts as yes: most cards
  /// have several, and it no longer changes.
  bool get hasVariants => !variantsKnown || variants.length > 1;

  /// For adding the card from the phone's data alone (offline).
  CatalogCard asCatalogCard() => CatalogCard(
    ref: ref,
    setName: setName,
    setOfficialCount: setOfficialCount,
    rarity: rarity,
    variants: variants,
    illustrator: illustrator,
    prices: prices,
  );
}

/// Everything under the header, shared by the card page and the scan result:
/// the same sections for every card, owned or not.
List<Widget> cardSections({
  required CardFacts facts,
  required CardVariant variant,
  required ValueChanged<CardVariant> onVariant,
  VoidCallback? onOffline,
}) => [
  const SizedBox(height: 12),
  Consumer(
    builder: (context, ref, _) {
      final settings = ref.watch(settingsProvider);
      // Each section folds (user, 0.18.8); "Edit sections" at the end hides
      // and moves them. All kept across launches, for every card.
      Widget? body(CardSection s) => switch (s) {
        CardSection.price => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PriceHeadline(facts: facts, variant: variant),
            MarketSection(facts: facts, variant: variant),
            SourceNote(prices: facts.prices),
          ],
        ),
        CardSection.variants => VariantList(facts: facts, selected: variant, onSelected: onVariant),
        CardSection.notes => NoteSection(card: facts.ref),
        CardSection.about => AboutCard(facts: facts),
        CardSection.text => CardTextSection.shows(facts.text) ? CardTextSection(text: facts.text) : null,
      };
      final order = CardSection.ordered(settings);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A new order fades in, as a gallery's new sort does; a section
          // shown or hidden glides.
          SwapFade(
            child: Column(
              key: ValueKey(order.map((s) => s.name).join(',')),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in order)
                  if (body(s) case final child?)
                    MinimizeAway(
                      key: ValueKey('card-section-${s.name}'),
                      minimized: settings.hiddenSections.contains(s.name),
                      child: CollapsibleSection(
                        section: s,
                        // Fades in and out (user, 0.37.12: it popped in). Without its
                        // key the chip would go at once: AnimatedSwitcher drops an old
                        // child whose key equals the new one's, null included.
                        trailing: s == CardSection.price
                            ? AnimatedSwitcher(
                                duration: ScreenBar.change,
                                child: onOffline != null ? OfflineChip(key: const ValueKey('offline-chip'), onTap: onOffline) : const SizedBox.shrink(),
                              )
                            : null,
                        child: child,
                      ),
                    ),
              ],
            ),
          ),
          const EditSectionsButton(),
        ],
      );
    },
  ),
];

/// The card page's sections, in order (user, 0.18.8: "Price" holds the
/// current price too, not only its history). [name] is what Settings keeps.
enum CardSection {
  price('Price', Icons.sell_outlined),
  variants('Variants', Icons.layers_outlined),
  notes('Notes', Icons.sticky_note_2_outlined),
  about('About this card', Icons.info_outline),
  text('Card text', Icons.article_outlined);

  const CardSection(this.title, this.icon);

  final String title;

  /// Beside the title in the section's card (0.19.1).
  final IconData icon;

  /// Every section in the user's order: those [AppSettings.sectionOrder]
  /// names first, then any it doesn't (a new section, the default order).
  static List<CardSection> ordered(AppSettings settings) {
    final named = [
      for (final n in settings.sectionOrder)
        ?values.where((s) => s.name == n).firstOrNull,
    ];
    return [...named, ...values.where((s) => !named.contains(s))];
  }
}

/// A card page section with a header that folds it: tap the title row.
/// Open unless the user folded it, remembered in [AppSettings.collapsedSections].
/// Moved and hidden in the sheet of [EditSectionsButton] only.
class CollapsibleSection extends ConsumerWidget {
  const CollapsibleSection({super.key, required this.section, required this.child, this.trailing});

  /// Before the fold arrow: Price's [OfflineChip].
  final Widget? trailing;

  final CardSection section;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = !ref.watch(settingsProvider.select((s) => s.collapsedSections.contains(section.name)));
    final scheme = Theme.of(context).colorScheme;
    void toggle() {
      final settings = ref.read(settingsProvider);
      final folded = {...settings.collapsedSections};
      open ? folded.add(section.name) : folded.remove(section.name);
      ref.read(settingsProvider.notifier).update(settings.copyWith(collapsedSections: folded));
    }

    final text = Theme.of(context).textTheme;
    // Each section a filled card with an icon by its title (user's pick of
    // host mock-ups, 0.19.1: the dividers didn't set sections apart).
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card.filled(
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: open,
              child: InkWell(
                key: ValueKey('section-${section.name}'),
                onTap: toggle,
                child: ConstrainedBox(
                  // Material's least height for a tap target.
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      // In line with the section's content.
                      const SizedBox(width: 16),
                      Icon(section.icon, size: 22, color: scheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(section.title, style: text.titleMedium!.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      ?trailing,
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Icon(open ? Icons.expand_less : Icons.expand_more, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: open
                  ? Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), child: child)
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

/// A section's title, small and in the accent colour.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall!.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

/// The picture beside name, set, rarity and how many you have, on every card
/// page and the scan result. Always the picture's height, so the
/// sections below never move: name, set and rarity keep one line each, cut
/// with … and a tap shows them whole over the page ([CutLine]); only the
/// number is never cut (user, 2026-12-19). [note] goes in the space left at
/// the bottom of the column (the scan's photo link).
class CardHeader extends ConsumerStatefulWidget {
  const CardHeader({super.key, required this.facts, required this.picture, this.note});

  final CardFacts facts;
  final Widget picture;
  final Widget? note;

  /// The picture's width; its height (and the header's) follows from the
  /// card's shape.
  static const pictureWidth = 140.0;
  static const height = pictureWidth / cardAspectRatio;

  @override
  ConsumerState<CardHeader> createState() => _CardHeaderState();
}

class _CardHeaderState extends ConsumerState<CardHeader> {
  final _lines = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final facts = widget.facts;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final where = OwnedRows.watch(ref, facts.ref.key);
    final total = where.total;
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final number = ' · ${facts.numberLabel}';
    final rarity = [?facts.rarity, facts.ref.language.code].join(' · ');
    void expand() => showHeaderFacts(
      context,
      anchor: _lines,
      lines: [(facts.ref.name, text.headlineSmall), ('${facts.setName}$number', null), (rarity, muted)],
    );
    return SizedBox(
      height: CardHeader.height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: CardHeader.pictureWidth,
            child: AspectRatio(aspectRatio: cardAspectRatio, child: widget.picture),
          ),
          const SizedBox(width: 16),
          Expanded(
            // A very large text size could still outgrow the picture's
            // height: then the bottom is clipped, the sections stay put.
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxHeight: double.infinity,
                child: SizedBox(
                  height: CardHeader.height,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        key: _lines,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CutLine(text: facts.ref.name, style: text.headlineSmall, onExpand: expand),
                          const SizedBox(height: 4),
                          CutLine(text: facts.setName, keep: number, onExpand: expand),
                          CutLine(text: rarity, style: muted, onExpand: expand),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (total > 0 && facts.variantsPending)
                        Chip(
                          key: const ValueKey('own-waiting'),
                          label: const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          backgroundColor: scheme.secondaryContainer,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                        )
                      else if (total > 0)
                        // Which variants and where: in its popup.
                        OwnButton(where: where)
                      else
                        const Chip(label: Text('Not in a collection'), visualDensity: VisualDensity.compact),
                      if (widget.note != null) ...[const Spacer(), widget.note!],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chosen variant's Cardmarket trend price, large, with its change on
/// the 30-day average beside it.
class PriceHeadline extends ConsumerWidget {
  const PriceHeadline({super.key, required this.facts, required this.variant});

  final CardFacts facts;
  final CardVariant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final prices = facts.prices;
    final price = prices?.forVariant(variant);
    if (price == null) return Text('No price on Cardmarket', style: text.bodyLarge);
    final change = priceChange(prices!, variant);
    final color = change == null || change >= 0 ? scheme.primary : scheme.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text(
              money.format(price)!,
              key: const ValueKey('headline-price'),
              style: text.displaySmall!.copyWith(fontWeight: FontWeight.w500),
            ),
            if (change != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(change >= 0 ? Icons.trending_up : Icons.trending_down, size: 20, color: color),
                  const SizedBox(width: 4),
                  // "vs 30-day avg" here, so the caption stays one line and
                  // nothing below moves on a variant switch (user, option B).
                  Text(
                    '${change >= 0 ? '+' : '−'}${change.abs().toStringAsFixed(0)}% vs 30-day avg',
                    key: const ValueKey('headline-change'),
                    style: text.titleMedium!.copyWith(color: color),
                  ),
                ],
              ),
          ],
        ),
        Text(
          '${variant.label} · Cardmarket trend',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Percent change of [variant]'s price on its 30-day average; null when
/// unknown or the same.
double? priceChange(CardPrices prices, CardVariant variant) {
  final price = prices.forVariant(variant);
  final avg30 = prices.statsFor(variant).avg30;
  if (price == null || avg30 == null || avg30 == price) return null;
  return (price - avg30) / avg30 * 100;
}

/// Cardmarket's 30-day, 7-day and 1-day averages and the trend as bars, the
/// same for every card. A card you own also has "Since you added it": the
/// prices saved on the phone each day (the old price screen's
/// chart). Under the chart, the lowest offer and what your copies are worth.
class MarketSection extends ConsumerStatefulWidget {
  const MarketSection({super.key, required this.facts, required this.variant});

  final CardFacts facts;
  final CardVariant variant;

  @override
  ConsumerState<MarketSection> createState() => _MarketSectionState();
}

class _MarketSectionState extends ConsumerState<MarketSection> with SingleTickerProviderStateMixin {
  /// Underlined tabs like Find's (user, 0.17.1: the segmented button wrapped
  /// "Market, last 30 days" onto two lines).
  /// Opens on the tab picked last, on any card (user, 0.19.6).
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: ref.read(settingsProvider).priceHistoryTab ? 1 : 0,
    )..addListener(_tabChanged);
  }

  void _tabChanged() {
    setState(() {});
    if (_tabs.indexIsChanging) return;
    final settings = ref.read(settingsProvider);
    if (settings.priceHistoryTab != _history) {
      ref.read(settingsProvider.notifier).update(settings.copyWith(priceHistoryTab: _history));
    }
  }

  bool get _history => _tabs.index == 1;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final money = ref.watch(moneyProvider);
    final scheme = Theme.of(context).colorScheme;
    final key = widget.facts.ref.key;
    final variant = widget.variant;
    // Only owned cards have saved prices (refreshed with their collection).
    final ownedAnywhere = (ref.watch(allOwnedCardsProvider).value ?? const <OwnedCard>[]).any((c) => c.ref.key == key);
    final prices = widget.facts.prices;
    final stats = prices?.statsFor(variant);
    final price = prices?.forVariant(variant);
    final bars = [
      for (final (label, eur) in [
        ('30-day avg', stats?.avg30),
        ('7-day avg', stats?.avg7),
        ('Yesterday', stats?.avg1),
        ('Trend now', price),
      ])
        (label: label, value: eur == null ? null : money.convert(eur), text: money.format(eur) ?? '–'),
    ];
    final known = bars.where((b) => b.value != null).length;
    if (known < 2 && !ownedAnywhere) return const SizedBox.shrink();
    final change = prices == null ? null : priceChange(prices, variant);
    final history = _history && ownedAnywhere;

    final Widget chart;
    if (history) {
      final points = [
        for (final p in ref.watch(cardHistoryProvider(key)).value ?? const <PricePoint>[])
          if (p.forVariant(variant) case final eur?) (day: p.day, value: money.convert(eur, on: p.day)),
      ];
      chart = PriceChart(points: points, format: money.formatConverted, height: 120);
    } else if (known >= 2) {
      chart = PriceBars(bars: bars, highlight: change != null && change < 0 ? scheme.error : scheme.primary);
    } else {
      chart = const ChartMessage('No Cardmarket averages for this card.');
    }

    final low = stats?.low;
    // Every copy, in every collection and variant ("here" was the
    // row the page was opened for, unclear from Find).
    final mine = [
      for (final c in ref.watch(allOwnedCardsProvider).value ?? const <OwnedCard>[])
        if (c.ref.key == key) c,
    ];
    final copies = mine.fold(0, (n, c) => n + c.quantity);
    final priced = [for (final c in mine) if (prices?.forVariant(c.variant) case final p?) p * c.quantity];
    final worth = priced.isEmpty ? null : priced.fold(0.0, (a, b) => a + b);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (ownedAnywhere)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TabBar(
                controller: _tabs,
                tabs: const [
                  Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Market, last 30 days'))),
                  Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Since you added it'))),
                ],
              ),
            )
          else
            const SectionTitle('Market, last 30 days'),
          chart,
          if (low != null || worth != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                if (low != null) Expanded(child: _Tile(label: 'Lowest offer', value: money.format(low)!)),
                if (low != null && worth != null) const SizedBox(width: 8),
                if (worth != null)
                  Expanded(
                    child: _Tile(
                      label: 'Your $copies cop${copies == 1 ? 'y' : 'ies'}',
                      value: money.format(worth)!,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value});

  final String label, value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card.filled(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: text.bodySmall!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            Text(value, style: text.titleMedium),
          ],
        ),
      ),
    );
  }
}

/// One row per variant, the chosen one filled (were chips); at the
/// right "Own ×n", whose popup lists that variant's collections, or "Not
/// owned".
class VariantList extends ConsumerWidget {
  const VariantList({super.key, required this.facts, required this.selected, required this.onSelected});

  final CardFacts facts;
  final CardVariant selected;
  final ValueChanged<CardVariant> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final where = OwnedRows.watch(ref, facts.ref.key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Only the owned one is known yet: no list that grows (0.18.3).
        if (facts.variantsPending)
          const SizedBox(
            key: ValueKey('variants-waiting'),
            height: 48,
            child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else
        for (final v in facts.variants)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Semantics(
              selected: v == selected,
              child: Material(
                color: v == selected ? scheme.secondaryContainer : Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: v == selected ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('variant-${v.id}'),
                  onTap: () => onSelected(v),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 28,
                          child: v == selected ? Icon(Icons.check, size: 20, color: scheme.onSecondaryContainer) : null,
                        ),
                        Expanded(
                          child: Text(
                            v.label,
                            style: text.titleSmall!.copyWith(
                              color: v == selected ? scheme.onSecondaryContainer : null,
                            ),
                          ),
                        ),
                        // No price: the Price section shows the picked one's
                        // (user, 0.18.10).
                        // Fixed height, so owned and not owned rows match.
                        SizedBox(
                          height: 40,
                          child: Center(
                            child: where.totalOf(v) > 0
                                ? OwnButton(where: where, variant: v, selected: v == selected)
                                : Text('Not owned', style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Set, number, rarity, what kind of card, illustrator, language and (with
/// [id]) the card id: the card page's "About this card" and the back of a
/// cover flow card.
List<(String, String)> aboutRows(CardFacts facts, {SetInfo? set, bool id = true}) {
  final t = facts.text;
  final kind = switch (t?.category) {
    'Pokemon' => (
      'Pokémon',
      // TCGdex writes `Stage2`, `VSTAR`: a space before the number.
      [?t!.stage?.replaceAllMapped(RegExp(r'([a-z])(\d)'), (m) => '${m[1]} ${m[2]}'), if (t.types.isNotEmpty) t.types.join(' / '), if (t.hp != null) 'HP ${t.hp}'].join(' · '),
    ),
    'Trainer' => ('Trainer', t!.trainerType ?? 'Trainer'),
    'Energy' => ('Energy', t!.energyType ?? 'Energy'),
    _ => null,
  };
  return [
    ('Set', facts.setName),
    ('Number', facts.numberLabel),
    if ((facts.setOfficialCount, facts.setTotalCount ?? set?.totalCount) case (final o?, final all?) when all > o)
      ('Set size', '$o ($all with secret rares)'),
    if (set?.series case final s?) ('Series', s),
    if (set?.released case final d?) ('Released', dateText(d)),
    if (facts.rarity case final r?) ('Rarity', r),
    if (kind != null && kind.$2.isNotEmpty) kind,
    if (t != null && t.dexIds.isNotEmpty) ('Pokédex no.', t.dexIds.join(', ')),
    if (t?.evolvesFrom case final e?) ('Evolves from', e),
    if (facts.illustrator case final i?) ('Illustrator', i),
    if (t?.regulationMark case final m?) ('Regulation', m),
    ('Language', facts.ref.language == CardLanguage.ja ? 'Japanese' : 'English'),
    if (id) ('Card id', facts.ref.cardId),
  ];
}

/// The rows of [aboutRows] as a two-column table, labels muted.
class AboutTable extends StatelessWidget {
  const AboutTable({super.key, required this.rows, this.style});

  final List<(String, String)> rows;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final muted = base.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final gap = (base.fontSize ?? 14) / 5;
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      children: [
        for (final (label, value) in rows)
          TableRow(
            children: [
              Padding(padding: EdgeInsets.fromLTRB(0, gap, 14, gap), child: Text(label, style: muted)),
              Padding(padding: EdgeInsets.symmetric(vertical: gap), child: Text(value, style: base)),
            ],
          ),
      ],
    );
  }
}

/// "About this card" on the card page.
class AboutCard extends ConsumerWidget {
  const AboutCard({super.key, required this.facts});

  final CardFacts facts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final set = ref.watch(setInfoProvider((setId: facts.ref.effectiveSetId, language: facts.ref.language))).value;
    // The set's rows come in with a glide the first time.
    return GlideSize(child: AboutTable(rows: aboutRows(facts, set: set)));
  }
}

/// Abilities, attacks, or a Trainer's or Energy's rules, then weakness,
/// resistance and retreat cost, and the Pokédex entry, as TCGdex has them (in
/// the card's language). Nothing when it has none.
class CardTextSection extends StatelessWidget {
  const CardTextSection({super.key, required this.text});

  final CardText? text;

  /// Whether [text] has anything to show (else the section is left out).
  static bool shows(CardText? text) =>
      text != null && (text.abilities.isNotEmpty || text.attacks.isNotEmpty || text.effect != null || text.retreat != null || text.flavour != null);

  @override
  Widget build(BuildContext context) {
    final t = text;
    if (t == null || !shows(t)) return const SizedBox.shrink();
    final rules = t.abilities.isNotEmpty || t.attacks.isNotEmpty || t.effect != null;
    final foot = t.weaknesses.isNotEmpty || t.resistances.isNotEmpty || t.retreat != null;
    final theme = Theme.of(context).textTheme;
    final muted = theme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget move(CardMove m) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text([?m.kind, m.name].join(' · '), style: theme.titleSmall),
              ),
              if (m.damage case final d?) Text(d, style: theme.titleSmall),
            ],
          ),
          if (m.cost.isNotEmpty) Text(m.cost.join(' · '), style: theme.labelSmall!.copyWith(color: muted.color)),
          if (m.effect case final e?) Text(e, style: muted),
        ],
      ),
    );
    return Card.filled(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final a in t.abilities) move(a),
            for (final a in t.attacks) move(a),
            if (t.effect case final e?) Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(e, style: muted)),
            if (foot) ...[
              if (rules) const Divider(height: 17),
              // Side by side at the foot of the text, as printed on the card.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (label, value) in [
                    ('Weakness', t.weaknesses.join(', ')),
                    ('Resistance', t.resistances.join(', ')),
                    ('Retreat cost', '${t.retreat ?? ''}'),
                  ])
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: theme.labelMedium!.copyWith(color: muted.color)),
                          Text(value.isEmpty ? 'None' : value, style: theme.bodyMedium),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
            ],
            if (t.flavour case final f?) ...[
              if (rules || foot) const Divider(height: 17),
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(f, style: muted.copyWith(fontStyle: FontStyle.italic)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Where the prices come from, and their date.
class SourceNote extends StatelessWidget {
  const SourceNote({super.key, required this.prices});

  final CardPrices? prices;

  @override
  Widget build(BuildContext context) {
    if (prices == null) return const SizedBox.shrink();
    final updated = prices?.updated;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        'Prices: Cardmarket via TCGdex${updated == null ? '' : ', ${dayKey(updated.toLocal())}'}.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// Where a card page sits in its [CardPager], and how to step.
class CardPageNav {
  const CardPageNav({required this.index, required this.count, required this.previous, required this.next, this.onActions});

  final int index;
  final int count;
  final VoidCallback previous;
  final VoidCallback next;

  /// Gets the page's bar actions on each build: the pager draws the one bar
  /// (user, 0.23.1: it never leaves the screen).
  final void Function(CardBarActions)? onActions;
}

/// "Offline" on Price's header while TCGdex is unreachable: the prices shown
/// are the saved ones (user's pick D, 0.21.5). Compact, so the header keeps
/// its height and nothing moves; a tap explains.
class OfflineChip extends StatelessWidget {
  const OfflineChip({super.key, required this.onTap});

  static const message = 'Offline: showing saved price data';

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: ActionChip(
        key: const ValueKey('price-offline'),
        onPressed: onTap,
        tooltip: message,
        avatar: Icon(Icons.cloud_off, size: 16, color: scheme.onSurfaceVariant),
        label: Text('Offline', style: Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: Colors.transparent,
      ),
    );
  }
}

/// The user's note on the card, the same in every collection; the
/// pencil, or "Add a note", opens it for editing, the bin removes it. Goes with the
/// card's last copy. On a card nobody owns yet it waits in [noteDraftsProvider]
/// until the card is added (user, 0.48.0).
class NoteSection extends ConsumerWidget {
  const NoteSection({super.key, required this.card});

  final CardRef card;

  Future<void> _edit(BuildContext context, WidgetRef ref, String initial) async {
    // The page may be gone by the end.
    final container = ProviderScope.containerOf(context, listen: false);
    final note = await askNote(context, initial);
    if (note == null) return;
    await _save(container, note, was: initial);
  }

  /// The bin beside the note: asks first or offers Undo, as Settings say for
  /// every removal.
  Future<void> _remove(BuildContext context, WidgetRef ref, String note) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (container.read(settingsProvider).confirmRemove &&
        !await confirmRemoval(context, 'Remove your note on ${card.name}?', untilGone: true)) {
      return;
    }
    await _save(container, '', was: note);
  }

  Future<void> _write(ProviderContainer container, String note) async {
    if (!(await container.read(allOwnedCardsProvider.future)).any((c) => c.ref.key == card.key)) {
      container.read(noteDraftsProvider.notifier).set(card.key, note);
      return;
    }
    await container.read(collectionRepositoryProvider).saveNote(card.key, note);
    container.invalidate(cardNoteProvider(card.key));
  }

  /// An empty [note] removes it, with Undo; [was]: the note until now.
  Future<void> _save(ProviderContainer container, String note, {required String was}) async {
    final messages = container.read(messagesProvider.notifier);
    final repo = container.read(collectionRepositoryProvider);
    try {
      await _write(container, note);
    } catch (e) {
      messages.show('Note not saved: $e');
      return;
    }
    if (note.trim().isNotEmpty || was.isEmpty || !container.read(settingsProvider).offerUndo) return;
    messages.showRemoved('note on ${card.name}', onUndo: () async {
      // One written since stays.
      if (await repo.note(card.key) != null || container.read(noteDraftsProvider).containsKey(card.key)) return;
      await _write(container, was);
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(noteDraftsProvider.select((d) => d[card.key]));
    final note = ref.watch(cardNoteProvider(card.key)).value ?? draft ?? '';
    void edit() => _edit(context, ref, note);
    // The old and the new fade through while the section glides to its size
    // (user, 0.47.4: a note just popped in).
    return GlideSize(
      child: SwapFade(through: true, child: note.isEmpty
          ? Align(
              key: const ValueKey(''),
              alignment: Alignment.centerLeft,
              child: TourBlock(
                child: TextButton.icon(
                  key: const ValueKey('add-note'),
                  onPressed: edit,
                  icon: const Icon(Icons.add),
                  label: const Text('Add a note'),
                ),
              ),
            )
          : Row(
              key: ValueKey(note),
              children: [
                Expanded(child: Text(note, style: Theme.of(context).textTheme.bodyLarge)),
                TourBlock(
                  child: IconButton(
                    key: const ValueKey('edit-note'),
                    tooltip: 'Edit note',
                    onPressed: edit,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ),
                TourBlock(
                  child: IconButton(
                    key: const ValueKey('remove-note'),
                    tooltip: 'Remove note',
                    onPressed: () => _remove(context, ref, note),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
              ],
            )),
    );
  }
}
