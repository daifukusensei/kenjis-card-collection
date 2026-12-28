import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../data/collection_repository.dart';
import '../data/display.dart';
import '../data/models.dart';
import '../prices/price_providers.dart';
import '../prices/price_service.dart';
import '../providers.dart';
import 'card_route.dart';
import 'gallery/binder_gallery.dart';
import 'gallery/card_actions.dart';
import 'gallery/card_tile.dart';
import 'gallery/cover_flow_gallery.dart';
import 'gallery/grid_gallery.dart';
import 'gallery/display_sheet.dart';
import 'gallery/list_gallery.dart';
import 'gallery/single_gallery.dart';
import 'last_picks.dart';
import 'prices/price_pull.dart';
import 'prices/price_widgets.dart';
import 'scan_screen.dart';
import 'search_screen.dart';
import 'tour/tour.dart';
import 'widgets/card_image.dart';
import 'widgets/error_view.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/pull_area.dart';
import 'widgets/screen_bar.dart';

/// Opens a collection. What it draws from the phone is read first (a few ms),
/// as for a card page: the page slides in as a snapshot of its first frame,
/// and the cards popped in after it (user, 0.37.12).
Future<void> openCollection(BuildContext context, int id) async {
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    await Future.wait([
      container.read(collectionsProvider.future),
      container.read(collectionPricesProvider(id).future), // Its cards too.
      container.read(rateHistoryProvider.future),
    ]).timeout(const Duration(milliseconds: 400));
  } on Object {
    // Slow or failed: open anyway; the page fills in when they arrive.
  }
  // Not twice for two quick taps.
  if (!context.mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
  await Navigator.of(context).push(CardRoute<void>(builder: (_) => CollectionScreen(collectionId: id)));
}

/// One collection in the view and order it remembers, with its value. Prices
/// older than a day refresh when it opens or its cards change.
class CollectionScreen extends ConsumerStatefulWidget {
  const CollectionScreen({super.key, required this.collectionId});

  final int collectionId;

  static const viewIcons = {
    GalleryView.grid: Icons.grid_view,
    GalleryView.list: Icons.view_list,
    GalleryView.binder: Icons.menu_book,
    GalleryView.single: Icons.crop_portrait,
    GalleryView.coverFlow: Icons.view_carousel,
  };

  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  int get collectionId => widget.collectionId;

  /// Owned row ids picked by touch and hold.
  Set<int> _selected = {};

  void _toggle(OwnedCard card) => setState(
    () => _selected = _selected.contains(card.id)
        ? (_selected.toSet()..remove(card.id))
        : {..._selected, card.id},
  );

  void _clearSelection() => setState(() => _selected = {});

  @override
  void initState() {
    super.initState();
    _picks = ref.read(lastPicksProvider);
    // Opening the collection and every change to its cards: refresh what is
    // stale (new cards have no price yet) and store today's value.
    ref.listenManual(collectionCardsProvider(collectionId), (prev, next) {
      if (next.hasValue && !next.isLoading) {
        Future.microtask(() => ref.read(priceRefreshProvider(collectionId).notifier).refresh());
      }
    }, fireImmediately: true);
    // The tour selected a card only to show what can be done with it.
    ref.listenManual(tourProvider, (was, now) {
      if (was?.phase == TourPhase.select && now?.phase != TourPhase.select) _clearSelection();
    });
  }

  /// Grid's cards across after a pinch to none of its sizes.
  final _pinched = ValueNotifier<int?>(null);

  late final LastPicks _picks;

  @override
  void dispose() {
    _picks.reset();
    _pinched.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final collection = ref
        .watch(collectionsProvider)
        .value
        ?.where((c) => c.id == collectionId)
        .firstOrNull;
    final cards = ref.watch(collectionCardsProvider(collectionId));
    final view = collection?.view ?? GalleryView.grid;
    final repo = ref.read(collectionRepositoryProvider);
    // Picked cards that are still here, in the order shown; every view
    // selects (single and cover flow since 0.16.0).
    final all = cards.value ?? const <OwnedCard>[];
    final picked = [
      for (final c in all)
        if (_selected.contains(c.id)) c,
    ];

    Future<void> save({GalleryView? view, CardSort? sort, BinderLayout? binder, Display? display}) async {
      await repo.updateGallerySettings(collectionId, view: view, sort: sort, binderLayout: binder, display: display);
      if (mounted) ref.invalidate(collectionsProvider);
    }

    // Pages end at the bottom bar: it hides no page numbers or
    // details (user, 0.6.1).
    // Selecting changes only the title bar: the same body keeps the list's
    // scroll position and the binder's page (user, 0.13.1 jumped to the top).
    return PopScope(
      canPop: picked.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSelection();
      },
      child: Scaffold(
        appBar: picked.isNotEmpty
            // Counts cards: every view shows one once.
            ? _selectionBar(context, groupByCard(picked).length)
            // The value moved up from its own bar, leaving the
            // cards that room.
            : AppBar(
                title: CollectionValueTitle(collectionId: collectionId, title: collection?.name ?? ''),
                // One button for the view and all about it.
                actions: [
                  if (collection != null)
                    TourTarget(
                      TourSpot.displayOptions,
                      child: IconButton(
                        tooltip: 'Display options',
                        icon: const Icon(Icons.tune),
                        onPressed: () async {
                          await showDisplaySheet(context, collectionId: collectionId, pinched: _pinched, save: save);
                          if (!mounted) return;
                          final tour = ref.read(tourProvider.notifier);
                          if (ref.read(tourProvider)?.phase == TourPhase.look) tour.goTo(TourPhase.select);
                        },
                      ),
                    ),
                  const SizedBox(width: 4),
                ],
              ),
        // Find and Scan on the bottom bar; selecting cross-fades
        // it to what acts on the picked cards.
        body: ScreenBar(
          row: picked.isNotEmpty ? _selectionRow(context, all, picked) : _addRow(context),
          body: _body(context, cards, collection, view, (s) => save(display: (collection?.display ?? const Display()).copyWith(gridSize: s))),
        ),
      ),
    );
  }

  /// The ways to add: Find (TCGdex too) and Scan, one tap each.
  Widget _addRow(BuildContext context) => BottomBar.actions(key: const ValueKey('collection'), [
    (
      icon: Icons.search,
      label: 'Find',
      tip: 'Find & add cards',
      onTap: () => Navigator.of(context).push(CardRoute<void>(builder: (_) => SearchScreen(collectionId: collectionId))),
      primary: false,
      key: null,
    ),
    (
      icon: Icons.document_scanner_outlined,
      label: 'Scan',
      tip: 'Scan with camera',
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ScanScreen(collectionId: collectionId))),
      primary: false,
      key: null,
    ),
  ], spots: const {'Find': TourSpot.find, 'Scan': TourSpot.scan});

  /// Selection mode's title bar: counts the picked cards and acts on them;
  /// Back or ✕ ends it.
  PreferredSizeWidget _selectionBar(BuildContext context, int picked) {
    return AppBar(
      leading: IconButton(
        tooltip: 'Done selecting',
        icon: const Icon(Icons.close),
        onPressed: _clearSelection,
      ),
      // The value stays while selecting (user); its actions are on the bar.
      title: CollectionValueTitle(collectionId: collectionId, title: '$picked selected'),
    );
  }

  /// The bar while selecting (user): Select all (Deselect all once every
  /// card is picked, which ends selecting), then the card page's Remove and
  /// Move or copy in its order, all labelled.
  Widget _selectionRow(BuildContext context, List<OwnedCard> all, List<OwnedCard> picked) {
    Future<void> run(Future<bool> Function(BuildContext, List<OwnedCard>) action) async {
      if (await action(context, picked) && mounted) _clearSelection();
    }

    final every = picked.length >= all.length;
    // Shares follow each button's natural width, so when three don't fit
    // their labels shrink alike; slimmer sides than the default 16/24.
    const slim = ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)));
    return BarRow(key: const ValueKey('selection'), flexes: const [23, 19, 25], buttons: [
      FilledButton.tonalIcon(
        style: slim,
        key: const ValueKey('select-all'),
        onPressed: every
            ? _clearSelection
            : () => setState(() => _selected = {for (final c in all) c.id}),
        // The label cross-fades when it turns.
        icon: AnimatedSwitcher(
          duration: ScreenBar.change,
          child: Icon(every ? Icons.deselect : Icons.select_all, key: ValueKey(every)),
        ),
        label: AnimatedSwitcher(
          duration: ScreenBar.change,
          child: BarLabel(every ? 'Deselect all' : 'Select all', key: ValueKey(every)),
        ),
      ),
      TourTarget(
        TourSpot.remove,
        child: FilledButton.tonalIcon(
          key: const ValueKey('select-remove'),
          style: slim,
          onPressed: () => run(removeManyWithUndo),
          icon: const Icon(Icons.delete_outline),
          label: const BarLabel('Remove'),
        ),
      ),
      TourTarget(
        TourSpot.moveOrCopy,
        child: FilledButton.tonalIcon(
          key: const ValueKey('select-move'),
          style: slim,
          onPressed: () => run(moveOrCopyWithUndo),
          icon: const Icon(Icons.drive_file_move_outlined),
          label: const BarLabel('Move or copy'),
        ),
      ),
    ]);
  }

  Widget _body(
    BuildContext context,
    AsyncValue<List<OwnedCard>> cards,
    Collection? collection,
    GalleryView view,
    ValueChanged<GridSize> onGridSize,
  ) {
    return _gallery(context, cards, collection, view, onGridSize);
  }

  Widget _gallery(
    BuildContext context,
    AsyncValue<List<OwnedCard>> cards,
    Collection? collection,
    GalleryView view,
    ValueChanged<GridSize> onGridSize,
  ) {
    final prices = ref.watch(collectionPricesProvider(collectionId)).value ?? const {};
    return cards.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          ErrorView(error: e, onRetry: () => ref.invalidate(collectionCardsProvider(collectionId))),
      data: (list) {
        if (list.isEmpty) {
          // The bar's own buttons, not a second pair here (user, 0.44.0).
          return const TourTarget(
            TourSpot.emptyCollection,
            child: EmptyView(
              icon: Icons.style_outlined,
              message: 'No cards yet',
              hint: 'Tap Find or Scan to add cards.',
            ),
          );
        }
        final sorted = sortCards(
          list,
          collection?.sort ?? CardSort.setNumber,
          priceOf: (c) => priceOf(c, prices),
        );
        final selection = CardSelection(ids: _selected, onToggle: _toggle);
        // Pull down to update every price, in every view (user, 0.26.0: no
        // refresh button). Grid and list only from their top; the paged
        // views don't scroll up and down, so they sit in a [PullArea], and a
        // landscape page's own column pulls from its top too.
        final display = collection?.display ?? const Display(), shown = display.shown(view);
        final paged = view != GalleryView.grid && view != GalleryView.list;
        final gallery = Padding(
          // Paged views keep the bottom bar's height free; grid and list
          // end at it (their end space).
          padding: EdgeInsets.only(
            bottom: switch (view) {
              GalleryView.grid || GalleryView.list || GalleryView.coverFlow => 0,
              _ => pagedBarSpace,
            },
          ),
          child: switch (view) {
            GalleryView.grid => GridGallery(
              cards: sorted,
              selection: selection,
              shown: shown,
              size: display.gridSize,
              pinched: _pinched,
              onSize: onGridSize,
            ),
            GalleryView.list => ListGallery(cards: sorted, selection: selection, shown: shown, size: display.listSize),
            GalleryView.binder => BinderGallery(
              cards: sorted,
              layout: collection?.binderLayout ?? BinderLayout.nine,
              selection: selection,
              shown: shown,
            ),
            GalleryView.single => SingleGallery(cards: sorted, selection: selection, shown: shown),
            // The iPod look: dark in a dark app, light in a light one (user,
            // 0.19.7).
            GalleryView.coverFlow => AppDarkTheme.wrap(
              context,
              CoverFlowGallery(
                cards: sorted,
                selection: selection,
                shown: shown,
                // Its cards, reflection and caption end above the bar.
                bottomSpace: BottomBar.space,
              ),
              always: false,
            ),
          },
        );
        return PricePull(
          collectionId: collectionId,
          notificationPredicate: paged ? (n) => n.metrics.axis == Axis.vertical : defaultScrollNotificationPredicate,
          // Each view appears whole, faded in once its first pictures are
          // drawn (user, 0.19.1); a new view or order starts over.
          child: RevealGroup(
            key: ValueKey((view, collection?.sort ?? CardSort.setNumber)),
            child: paged ? PullArea(child: gallery) : gallery,
          ),
        );
      },
    );
  }
}

/// What paged views keep free under them: the bottom bar's height (the
/// scroll views leave [BottomBar.space], 8 dp more, at their end).
const pagedBarSpace = BottomBar.height;
