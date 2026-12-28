import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';
import '../data/models.dart';
import '../data/name_order.dart';
import '../data/owned_filter.dart';
import '../data/search_sort.dart';
import '../prices/price_providers.dart';
import '../prices/price_service.dart';
import '../prices/search_prices.dart';
import '../providers.dart';
import 'card_detail_screen.dart';
import 'card_pager.dart';
import 'catalog_offline.dart';
import 'gallery/card_tile.dart';
import 'last_picks.dart';
import 'tour/tour.dart';
import 'widgets/card_image.dart';
import 'widgets/error_view.dart';
import 'widgets/offline_band.dart';
import 'widgets/owned_rows.dart';
import 'widgets/quantity_badge.dart';

/// One search box for everything, its results in two tabs:
/// **My cards** from every collection, and **All cards** on
/// TCGdex, both as the same grid and in the same order, picked from the sort
/// button. The language follows the typed text ([searchLanguage]); own cards
/// of the collection it was opened from come first in "Best match".
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.collectionId, this.initialQuery, this.onAdded});

  /// The collection it was opened from: its cards come first, and a TCGdex
  /// card is added there. Null from Home: Add asks where.
  final int? collectionId;

  /// Prefilled from a scan that didn't match ("Not this card"); opens on All
  /// cards.
  final String? initialQuery;

  /// Called after each card added from the results. Set only by the scan
  /// result: Find is then part of that scan.
  final VoidCallback? onAdded;

  /// Searches TCGdex while typing, after a pause: every search is a request,
  /// so not one per keystroke (user, 0.6.2). Own cards follow every keystroke.
  static const typingPause = Duration(milliseconds: 500);

  /// Tab picked last, and each tab's own order (user, 0.23.2: My cards
  /// and All cards sort independently), kept while the app runs; All cards
  /// first.
  static int lastTab = allCardsTab;
  static List<SearchSort> lastSort = [SearchSort.bestMatch, SearchSort.bestMatch];
  static const myCardsTab = 0, allCardsTab = 1;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> with SingleTickerProviderStateMixin {
  late final _query = TextEditingController(text: widget.initialQuery);
  late final TabController _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.initialQuery != null ? SearchScreen.allCardsTab : SearchScreen.lastTab,
  )..addListener(() => SearchScreen.lastTab = _tabs.index);
  /// Each tab's order, by tab index.
  late final _sorts = [...SearchScreen.lastSort];
  SearchSort get _mineSort => _sorts[SearchScreen.myCardsTab];
  SearchSort get _allSort => _sorts[SearchScreen.allCardsTab];
  bool get _anyByRelease => _sorts.any((s) => s.byRelease);

  /// TCGdex results for [_searched]; [_generation] tells a newer search.
  List<CardBrief>? _found;
  Object? _error;
  bool _searching = false;
  int _generation = 0;
  CardLanguage _language = CardLanguage.en;

  Timer? _typing;
  String _searched = '';

  late final _prices = SearchPrices(ref.read(catalogProvider));
  ({int done, int total})? _priceProgress;

  /// Which price load is current: a new search or sort abandons the running
  /// one, whose bar must not stay (user, 0.16.0: frozen or jumping bar).
  int _priceLoad = 0;

  void _abandonPrices() {
    _priceLoad++;
    _priceProgress = null;
  }

  /// Position of each set in its language's release order, 0 (oldest) to 1
  /// (newest): comparable across English and Japanese sets.
  final _released = <String, double>{};
  bool _loadingRelease = false;

  /// Why the release order, or All cards' prices, could not be loaded; each
  /// tab shows the one its sort needs.
  CatalogException? _releaseError, _priceError;

  CatalogException? _sortErrorOf(int tab) {
    final sort = _sorts[tab];
    if (sort.byRelease) return _releaseError;
    if (sort.byPrice && tab == SearchScreen.allCardsTab) return _priceError;
    return null;
  }

  bool get _anySortError => _sortErrorOf(SearchScreen.myCardsTab) != null || _sortErrorOf(SearchScreen.allCardsTab) != null;

  late final LastPicks _picks;

  @override
  void initState() {
    super.initState();
    _picks = ref.read(lastPicksProvider);
    if (worthSearching(_query.text.trim())) _search();
    if (_anyByRelease) _loadReleaseOrder();
    // A failed sort asks again by itself, with the card pages, every
    // few seconds while TCGdex is unreachable (user,
    // 0.21.2); the band stays up meanwhile, no flicker.
    ref.listenManual(catalogOfflineProvider, (_, _) {
      if (_anySortError && _priceProgress == null && !_loadingRelease) _askSortAgain();
    });
  }

  void _askSortAgain() {
    if (_anyByRelease) _loadReleaseOrder();
    if (_allSort.byPrice) _loadPrices();
  }

  /// What the sort's requests found: unreachable starts the automatic
  /// tries; an answer ends them everywhere.
  void _reportReach(CatalogException? error) {
    final offline = ref.read(catalogOfflineProvider.notifier);
    error == null ? offline.answered() : offline.failed();
  }

  /// Each tab's results scroll and grid, so a card page stepped to from
  /// there can show its tile behind it, for Back (user, 0.21.0).
  final _ownedScroll = ScrollController(), _catalogScroll = ScrollController();
  final _ownedGrid = _GridPlace(), _catalogGrid = _GridPlace();

  @override
  void dispose() {
    // Opened from a scan: Scan is still open and forgets them.
    if (widget.onAdded == null) _picks.reset();
    _typing?.cancel();
    _ownedScroll.dispose();
    _catalogScroll.dispose();
    _tabs.dispose();
    _query.dispose();
    super.dispose();
  }

  void _search() {
    _typing?.cancel();
    final q = _query.text.trim();
    if (q.isEmpty) return;
    _searched = q;
    _language = searchLanguage(q);
    final generation = ++_generation;
    setState(() {
      _found = null;
      _error = null;
      _searching = true;
      _abandonPrices();
    });
    // Names only (user, 0.6.2): set + number (`CardSearch`) tried up to 12
    // card ids per search, too many requests while typing.
    ref
        .read(catalogProvider)
        .search(q, _language)
        .then(
          (list) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _found = list;
              _searching = false;
            });
            if (_allSort.byPrice) _loadPrices();
          },
          onError: (Object e) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _error = e;
              _searching = false;
            });
          },
        );
  }

  void _onTyping(String text) {
    _typing?.cancel();
    final q = text.trim();
    setState(() {
      if (!worthSearching(q)) {
        _generation++;
        _found = null;
        _error = null;
        _searching = false;
        _searched = '';
        _abandonPrices();
      }
    });
    if (q == _searched || !worthSearching(q)) return;
    _typing = Timer(SearchScreen.typingPause, _search);
  }

  void _clear() {
    _query.clear();
    _onTyping('');
  }

  void _setSort(int tab, SearchSort sort) {
    final all = tab == SearchScreen.allCardsTab;
    setState(() {
      _sorts[tab] = sort;
      if (sort.byRelease) _releaseError = null;
      if (all) {
        _priceError = null;
        _abandonPrices();
      }
    });
    SearchScreen.lastSort[tab] = sort;
    if (sort.byRelease) _loadReleaseOrder();
    if (all && sort.byPrice) _loadPrices();
  }

  void _retrySort(int tab) => _setSort(tab, _sorts[tab]);

  /// Both languages' set lists (one request each, kept by the catalog): own
  /// cards can be either.
  Future<void> _loadReleaseOrder() async {
    if (_loadingRelease) return;
    final catalog = ref.read(catalogProvider);
    final missing = [
      for (final l in CardLanguage.values)
        if (!_released.keys.any((k) => k.startsWith('${l.name}:'))) l,
    ];
    if (missing.isEmpty) return;
    setState(() => _loadingRelease = true);
    CatalogException? error;
    for (final l in missing) {
      try {
        // Not the catalog's minute of retries: the bar must not hang.
        final ids = await catalog
            .setsByRelease(l)
            .timeout(
              const Duration(seconds: 8),
              onTimeout: () => throw CatalogException('TCGdex unreachable: no answer in 8 s'),
            );
        for (var i = 0; i < ids.length; i++) {
          _released['${l.name}:${ids[i]}'] = 1 - i / ids.length;
        }
      } on CatalogException catch (e) {
        error ??= e;
      }
    }
    if (!mounted) return;
    _reportReach(error);
    setState(() {
      _loadingRelease = false;
      _releaseError = error;
    });
  }

  double? _releaseOf(CardRef r) => _released['${r.language.name}:${r.effectiveSetId}'];

  /// Price sort chosen, but too many results to load every price
  /// ([SearchPrices.maxSorted]): they stay in best-match order.
  bool get _tooManyToPrice => _allSort.byPrice && (_found?.length ?? 0) > SearchPrices.maxSorted;

  Future<void> _loadPrices() async {
    final found = _found;
    if (found == null || _tooManyToPrice) return;
    final refs = [for (final b in found) b.ref];
    final unknown = refs.where((r) => !_prices.known.containsKey(r.key)).length;
    if (unknown == 0) return;
    final load = ++_priceLoad;
    bool current() => mounted && load == _priceLoad;
    // The count load reports: known prices are not asked again (it showed
    // "0 of 3", then "1 of 2").
    setState(() => _priceProgress = (done: 0, total: unknown));
    final error = await _prices.load(
      refs,
      onProgress: (done, total) {
        if (current()) setState(() => _priceProgress = (done: done, total: total));
      },
      stale: () => !current(),
    );
    if (!current()) return;
    _reportReach(error);
    setState(() {
      _priceProgress = null;
      _priceError = error;
    });
  }

  /// My cards searches this collection; null: every collection. Starts on
  /// the collection Find was opened from, every collection from Home (user's
  /// pick B of host mock-ups, 0.19.7).
  late int? _collection = widget.collectionId;
  final _collectionKey = GlobalKey<PopupMenuButtonState<_Pick>>();

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim();
    final owned = ref.watch(allOwnedCardsProvider);
    final ownedAll = owned.value == null ? null : ownedSearchResults(owned.value!, q, widget.collectionId);
    final ownedFound = ownedAll == null || _collection == null
        ? ownedAll
        : [for (final c in ownedAll) if (c.collectionId == _collection) c];
    return Scaffold(
      // The keyboard comes and goes over the page, which never moves for it
      // (user, 0.36.0: the text jumped up as it opened). [_KeyboardRoom]
      // keeps what it covers within reach.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(title: const Text('Find & add cards')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TourTarget(TourSpot.findField, child: TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onTyping,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Name, set or number',
                border: const OutlineInputBorder(),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(tooltip: 'Clear', icon: const Icon(Icons.clear), onPressed: _clear),
              ),
            )),
          ),
          TabBar(
            controller: _tabs,
            tabs: [
              Tab(child: _TabLabel('My cards', q.isEmpty ? null : ownedFound?.length)),
              Tab(child: _TabLabel('All cards', q.isEmpty ? null : _found?.length)),
            ],
          ),
          Expanded(
            child: q.isEmpty
                ? const _FromTop(
                    TourTarget(
                      TourSpot.findHint,
                      child: EmptyView(
                        icon: Icons.manage_search,
                        message: 'Find cards you own, or those on TCGdex to add to a collection',
                        hint: 'By name, set or number. A Japanese name (ピカチュウ) finds Japanese cards on TCGdex.',
                      ),
                    ),
                  )
                : TabBarView(
                    controller: _tabs,
                    children: [_ownedTab(context, owned, ownedFound, ownedAll ?? const []), _catalogTab(context)],
                  ),
          ),
        ],
      ),
    );
  }

  /// The line above the results: what they are, and the sort button; under
  /// it, one fixed-height line for the sort's progress or its error, so one
  /// replaces the other without moving the cards (user, 0.15.1). Above the
  /// scrolling cards, never scrolled away (user, 0.23.2).
  Widget _bar(int tab, String note, {Widget? lead}) {
    final loadingPrices = tab == SearchScreen.allCardsTab;
    final progress = loadingPrices ? _priceProgress : null;
    final error = _sortErrorOf(tab);
    final loadingRelease = _loadingRelease && _sorts[tab].byRelease;
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.labelMedium!;
    Widget? status;
    if (loadingPrices && _tooManyToPrice) {
      status = Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Over ${SearchPrices.maxSorted} cards: narrow search to sort by price',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      );
    } else if (error != null) {
      // The card page's offline band, in red: the sort asked for failed
      // (user, 0.21.2; was a plain red line).
      status = OfflineBand(key: const ValueKey('sort-error'), text: shortError(error), onRetry: () => _retrySort(tab), error: true);
    } else if (progress != null || loadingRelease) {
      status = Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: progress == null || progress.total == 0 ? null : progress.done / progress.total,
            ),
          ),
          if (progress != null) ...[
            const SizedBox(width: 8),
            Text('Prices ${progress.done} of ${progress.total}', style: small.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ],
      );
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ResultsBar(note: note, lead: lead, sort: _sorts[tab], onSort: (s) => _setSort(tab, s)),
          if (status is OfflineBand)
            status
          else if (status != null)
            SizedBox(
              height: statusHeight,
              child: Padding(padding: const EdgeInsets.only(left: 16, right: 8), child: status),
            ),
          // Under either line, so the band sits as far from the sort's text
          // as from the cards, and progress and error swap without moving
          // the cards (user, 0.21.3).
          if (status != null) const SizedBox(height: statusBelow),
        ],
    );
  }

  /// [bar] stays put above [results] (user, 0.23.2: the sort scrolled away).
  Widget _pinned(Widget bar, Widget results) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [bar, Expanded(child: results)],
  );

  /// Height of the progress or error line.
  static const statusHeight = OfflineBand.height;

  /// Space under that line: the sort's text box ends 14 above it, the
  /// cards' padding gives 4 under it.
  static const statusBelow = 10.0;

  Widget _ownedTab(BuildContext context, AsyncValue<List<OwnedCard>> owned, List<OwnedCard>? found, List<OwnedCard> everywhere) {
    if (found == null) {
      return _FromTop(owned.hasError ? ErrorView(error: owned.error!) : const _Loading());
    }
    final prices = ref.watch(allOwnedPricesProvider).value ?? const {};
    double? price(OwnedCard c) => priceOf(c, prices);
    // One tile per card with all its copies, like All cards: which copies
    // are where is on the card page (user, 0.18.7). The first row found
    // stands for the card (this collection's, at best match).
    final totals = ownedTotals(found);
    final seen = <String>{};
    final cards = [
      for (final c in found)
        if (seen.add(c.ref.key)) c,
    ];
    final sorted = sortFound(cards, _mineSort, ref: (c) => c.ref, releaseRank: _releaseOf, price: price);
    return _pinned(
      _bar(SearchScreen.myCardsTab, '', lead: _collectionPicker(everywhere)),
      CustomScrollView(
      controller: _ownedScroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (sorted.isEmpty)
          SliverToBoxAdapter(child: _Note('None of your cards match.'))
        else
          _ResultGrid(
            count: sorted.length,
            textLines: 2 + (_mineSort.byPrice ? 1 : 0),
            place: _ownedGrid,
            tile: (context, i) {
              final c = sorted[i];
              // The page steps through these results (user, 0.21.0).
              void open() => openCardPage(
                context,
                c,
                fromFind: true,
                // One tile stands for the card's rows in every collection.
                anyRow: _collection == null,
                addTo: widget.collectionId,
                onAdded: widget.onAdded,
                browse: sorted,
                onShown: (i) => _ownedGrid.reveal(_ownedScroll, i),
              );
              return _ResultTile(
                onTap: open,
                picture: CardTile(card: c, cacheWidth: 260, onTap: open),
                quantity: totals[c.ref.key],
                ref: c.ref,
                price: _mineSort.byPrice ? (eur: price(c), loading: false) : null,
              );
            },
          ),
        const SliverToBoxAdapter(child: _KeyboardRoom()),
      ],
    ),
    );
  }

  /// "Binder ▾": which collection My cards searches; its menu counts the
  /// cards found in each.
  Widget _collectionPicker(List<OwnedCard> everywhere) {
    final collections = ref.watch(collectionsProvider).value ?? const <Collection>[];
    int found(int? id) => {
      for (final c in everywhere)
        if (id == null || c.collectionId == id) c.ref.key,
    }.length;
    final picked = collections.where((c) => c.id == _collection).firstOrNull;
    final scheme = Theme.of(context).colorScheme;
    // The sort menu's own entries, with the count at the far right.
    PopupMenuEntry<_Pick> entry(int? id, String name) => CheckedPopupMenuItem(
      key: ValueKey('pick-collection-${id ?? 'all'}'),
      value: (id: id),
      checked: id == _collection,
      child: Row(
        children: [
          Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 12),
          Text('${found(id)}', style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      // The same standard menu as the sort's (user, 0.36.0; was a dimmed one
      // that opened only once the keyboard had gone).
      child: PopupMenuButton<_Pick>(
        key: _collectionKey,
        tooltip: 'Collection',
        initialValue: (id: _collection),
        onOpened: _dropKeyboard,
        // Wider than a menu's usual 280 at most: that cut collection names
        // the old menu showed whole.
        constraints: BoxConstraints(minWidth: 112, maxWidth: MediaQuery.sizeOf(context).width - 32),
        onSelected: (p) => setState(() => _collection = p.id),
        itemBuilder: (_) => [
          // All first, then by name (user, 0.20.0).
          entry(null, 'All collections'),
          for (final c in sortedByName(collections, (c) => c.name)) entry(c.id, c.name),
        ],
        child: InputChip(
          key: const ValueKey('collection-picker'),
          onPressed: () => _collectionKey.currentState?.showButtonMenu(),
          avatar: Icon(Icons.folder_outlined, size: 18, color: scheme.onSurfaceVariant),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(picked?.name ?? 'All collections', overflow: TextOverflow.ellipsis)),
              const Icon(Icons.arrow_drop_down, size: 20),
            ],
          ),
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }

  Widget _catalogTab(BuildContext context) {
    final note = 'TCGdex · ${_language == CardLanguage.ja ? 'Japanese' : 'English'}';
    final found = _found;
    if (_error case final e?) return _FromTop(ErrorView(error: e, onRetry: _search));
    if (found == null) {
      return _FromTop(
        _searching
            ? const _Loading()
            : const EmptyView(icon: Icons.manage_search, message: 'Type a little more to search TCGdex.'),
      );
    }
    final loading = _priceProgress != null;
    final byPrice = _allSort.byPrice && !_tooManyToPrice;
    // While prices arrive the cards keep their place, then sort once. Never
    // a price order over part of the prices (too many, or some failed to
    // load): best match until all are known (user, 0.16.0). Cards TCGdex
    // has no price for are known, and go last.
    final partial = found.any((b) => !_prices.known.containsKey(b.ref.key));
    final sorted = _allSort.byPrice && (loading || !byPrice || partial)
        ? found
        : sortFound(found, _allSort, ref: (b) => b.ref, releaseRank: _releaseOf, price: (b) => _prices.known[b.ref.key]);
    final allOwned = ref.watch(allOwnedCardsProvider).value ?? const <OwnedCard>[];
    final owned = ownedTotals(allOwned);
    // An owned card opens as owned, with ⋮ Move or copy and Remove like My
    // cards (user, 0.18.7); its first row (OwnedRows' order) stands for it.
    final collections = ref.watch(collectionsProvider).value ?? const <Collection>[];
    OwnedCard? ownedRow(String key) {
      final rows = [
        for (final o in allOwned)
          if (o.ref.key == key) o,
      ];
      return rows.isEmpty ? null : OwnedRows(rows, collections).rows.first;
    }

    return _pinned(
      _bar(SearchScreen.allCardsTab, note),
      CustomScrollView(
      controller: _catalogScroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (sorted.isEmpty)
          SliverToBoxAdapter(child: _Note('No cards found on TCGdex.'))
        else
          _ResultGrid(
            count: sorted.length,
            textLines: 2 + (byPrice ? 1 : 0),
            place: _catalogGrid,
            tile: (context, i) {
              final c = sorted[i].ref;
              return _ResultTile(
                // The page steps through these results, owned ones as owned
                // (user, 0.21.0).
                onTap: () => openFoundPages(
                  context,
                  [
                    for (final b in sorted)
                      if (ownedRow(b.ref.key) case final row?) PagerCard.owned(row) else PagerCard.catalog(b.ref),
                  ],
                  i,
                  addTo: widget.collectionId,
                  onAdded: widget.onAdded,
                  onShown: (i) => _catalogGrid.reveal(_catalogScroll, i),
                ),
                // TCGdex's small thumbnail when it lists one; else the
                // image store looks for a picture (user, 0.8.3).
                picture: CardImage(card: c, stored: c.thumbUrl == null, cacheWidth: 260),
                quantity: owned[c.key],
                ref: c,
                price: byPrice
                    ? (eur: _prices.known[c.key], loading: loading && !_prices.known.containsKey(c.key))
                    : null,
              );
            },
          ),
        const SliverToBoxAdapter(child: _KeyboardRoom()),
      ],
    ),
    );
  }
}

/// As a menu opens: focus would come back to the search box as it closes, and
/// the keyboard with it, over the cards just sorted or picked.
void _dropKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

/// A collection picked in My cards' menu, null for all: wrapped, as a menu
/// takes a bare null for "closed without picking".
typedef _Pick = ({int? id});

/// As tall as the open keyboard, at the end of what scrolls under it: the
/// last cards can be scrolled clear of it.
class _KeyboardRoom extends StatelessWidget {
  const _KeyboardRoom();

  @override
  Widget build(BuildContext context) => SizedBox(height: MediaQuery.viewInsetsOf(context).bottom);
}

/// [child] a fixed way below the tabs instead of centred: in view with the
/// keyboard up, and in the same place without it.
class _FromTop extends StatelessWidget {
  const _FromTop(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(top: 24),
    child: Column(children: [child, const _KeyboardRoom()]),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// "My cards 3". Shrinks to fit rather than overflow: with no cap on the
/// results the count can have five digits (0.16.0, "All cards 501" was
/// 1.5 px too wide on a 411 dp phone).
class _TabLabel extends StatelessWidget {
  const _TabLabel(this.title, this.count);

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title),
        if (count != null) ...[const SizedBox(width: 6), Text('$count', key: ValueKey('count-$title'))],
      ],
    ),
  );
}

/// What the results are, and the sort menu.
class _ResultsBar extends StatelessWidget {
  const _ResultsBar({required this.note, this.lead, required this.sort, required this.onSort});

  final String note;

  /// In place of [note] (My cards: the collection picker).
  final Widget? lead;
  final SearchSort sort;
  final ValueChanged<SearchSort> onSort;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: lead ?? Text(note, style: Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
          ),
          PopupMenuButton<SearchSort>(
            tooltip: 'Sort',
            initialValue: sort,
            onOpened: _dropKeyboard,
            onSelected: onSort,
            itemBuilder: (context) => [
              for (final s in sortedByName(SearchSort.values, (s) => s.label))
                CheckedPopupMenuItem(value: s, checked: s == sort, child: Text(s.label)),
            ],
            child: _sortLabel(context, scheme),
          ),
        ],
      ),
    );
  }

  Widget _sortLabel(BuildContext context, ColorScheme scheme) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text(sort.label, style: Theme.of(context).textTheme.labelLarge!.copyWith(color: scheme.primary)),
                ],
              ),
            );
}

/// The results grid of both tabs: tiles as wide as they fit at most 130 px,
/// as tall as the picture plus [textLines] lines of text at the phone's text
/// size.
/// Where a [_ResultGrid] was last laid out in its scroll view, to show
/// result i there ([reveal]).
class _GridPlace {
  double top = 0, rowExtent = 0;
  int columns = 1;

  void reveal(ScrollController scroll, int i) {
    if (rowExtent <= 0) return;
    revealInScroll(
      scroll,
      start: top + (i ~/ columns) * (rowExtent + _ResultGrid.gap),
      extent: rowExtent,
    );
  }
}

class _ResultGrid extends StatelessWidget {
  const _ResultGrid({required this.count, required this.textLines, required this.tile, required this.place});

  final int count;
  final int textLines;
  final IndexedWidgetBuilder tile;
  final _GridPlace place;

  static const maxWidth = 130.0, gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall!;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.4);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.crossAxisExtent / (maxWidth + gap)).ceil().clamp(1, 99);
          final width = (constraints.crossAxisExtent - gap * (columns - 1)) / columns;
          final extent = width / cardAspectRatio + 4 + textLines * (line + 2);
          place
            ..top = constraints.precedingScrollExtent
            ..columns = columns
            ..rowExtent = extent;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: gap,
              crossAxisSpacing: gap,
              mainAxisExtent: extent,
            ),
            itemCount: count,
            itemBuilder: tile,
          );
        },
      ),
    );
  }
}

/// One result in either tab: picture, copies owned, name and card id, the
/// collection (My cards) and the price (when sorting by price).
class _ResultTile extends ConsumerWidget {
  const _ResultTile({
    required this.picture,
    required this.ref,
    required this.onTap,
    this.quantity,
    this.price,
  });

  final Widget picture;

  /// The whole tile opens the card, not only the picture.
  final VoidCallback onTap;
  final CardRef ref;
  final int? quantity;

  /// EUR; [loading]: not known yet.
  final ({double? eur, bool loading})? price;

  @override
  Widget build(BuildContext context, WidgetRef wref) {
    final text = Theme.of(context).textTheme;
    final p = price;
    return InkWell(
      onTap: onTap,
      child: Column(
        children: [
          Stack(
            children: [
              picture,
              if (quantity case final n?) Positioned(right: 2, top: 2, child: QuantityBadge(n)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${ref.name}\n${ref.cardId}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: text.bodySmall,
          ),
          if (p != null)
            Text(
              wref.watch(moneyProvider).short(p.eur) ?? (p.loading ? '…' : 'No price'),
              style: text.labelMedium!.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Typed text long enough to search TCGdex while typing: 2 characters,
/// or 1 Japanese one (a single kana or kanji can be a whole name).
bool worthSearching(String q) => q.length >= 2 || (q.isNotEmpty && q.codeUnitAt(0) > 0x2E7F);

/// Japanese cards for text with kana or kanji in it, English otherwise:
/// TCGdex names Japanese cards in Japanese.
CardLanguage searchLanguage(String q) => q.runes.any((r) => r > 0x2E7F) ? CardLanguage.ja : CardLanguage.en;

/// The owned cards matching [query]: those in [first] (the collection the
/// search was opened from) before the others, each part by name. This is
/// "Best match" on the My cards tab.
List<OwnedCard> ownedSearchResults(List<OwnedCard> cards, String query, int? first) {
  final found = [...filterOwned(cards, query)]
    ..sort((a, b) {
      final here = (a.collectionId == first ? 0 : 1) - (b.collectionId == first ? 0 : 1);
      if (here != 0) return here;
      final name = a.ref.name.toLowerCase().compareTo(b.ref.name.toLowerCase());
      return name != 0 ? name : a.numberLabel.compareTo(b.numberLabel);
    });
  return found;
}

/// Copies owned per card print (`CardRef.key`), over every variant and
/// collection: the badge on a TCGdex result.
Map<String, int> ownedTotals(List<OwnedCard> cards) {
  final totals = <String, int>{};
  for (final c in cards) {
    totals[c.ref.key] = (totals[c.ref.key] ?? 0) + c.quantity;
  }
  return totals;
}
