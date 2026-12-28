import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../prices/price_providers.dart';
import '../providers.dart';
import '../settings/app_settings.dart';
import 'card_route.dart';
import 'catalog_offline.dart';
import 'collection_screen.dart';
import 'prices/price_pull.dart';
import 'prices/price_widgets.dart';
import 'scan_screen.dart';
import 'search_screen.dart';
import 'tour/tour.dart';
import 'widgets/error_view.dart';
import 'widgets/dialogs.dart';
import 'widgets/messages.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/screen_bar.dart';
import 'widgets/settings_button.dart';
import 'widgets/target_field.dart';

/// Home's pulled price update, over every collection: the one being
/// updated, the cards done in those before it, the cards in all (each print
/// once per collection, as a refresh asks). Null when none runs.
typedef HomeUpdate = ({int? current, int doneBefore, int total});

final homeUpdateProvider = NotifierProvider<HomeUpdateNotifier, HomeUpdate?>(HomeUpdateNotifier.new);

class HomeUpdateNotifier extends Notifier<HomeUpdate?> {
  @override
  HomeUpdate? build() => null;

  void set(HomeUpdate? update) => state = update;
}

/// What Home's pull left unasked when TCGdex was unreachable (user, 0.26.7:
/// shown red on Home's line as a collection's, no snack bar): the
/// collection it stopped at, and each one after it with its cards and its
/// refresh state then, and the update's whole count (its resume goes on
/// counting it, user 0.26.9). Null once every collection answered.
typedef HomeMissed = ({int stoppedAt, Map<int, (int, RefreshState)> unasked, int total});

final homeMissedProvider = NotifierProvider<HomeMissedNotifier, HomeMissed?>(HomeMissedNotifier.new);

class HomeMissedNotifier extends Notifier<HomeMissed?> {
  @override
  HomeMissed? build() => null;

  void set(HomeMissed? missed) => state = missed;
}

/// Cards Home's last pull didn't update, counted live: the collection it
/// stopped at asks its cards again on the offline ticks, and a collection
/// updated since (opened, or its own pull) counts what that left.
int _homeNotUpdated(WidgetRef ref) {
  final missed = ref.watch(homeMissedProvider);
  if (missed == null) return 0;
  final stopped = ref.watch(priceRefreshProvider(missed.stoppedAt));
  var n = stopped.result?.failed ?? 0;
  for (final MapEntry(key: id, value: (cards, then)) in missed.unasked.entries) {
    final now = ref.watch(priceRefreshProvider(id));
    n += identical(now, then) || now.running ? cards : now.result?.failed ?? 0;
  }
  return n;
}

/// Cards done of all in Home's update, the running collection's included.
(int, int)? _homeCount(WidgetRef ref) {
  final update = ref.watch(homeUpdateProvider);
  if (update == null) return null;
  final current = update.current;
  final running = current == null ? null : ref.watch(priceRefreshProvider(current));
  return (update.doneBefore + (running?.done ?? 0), update.total);
}

/// "Collections" over a grey line like a collection's title line: the
/// value and copies of every collection, "$23.45 · 256 cards", and while a
/// pull runs " · Updating 5/15" (user, 0.26.6); after one that couldn't
/// reach TCGdex, a red "☁ 11 not updated" as a collection's (0.26.7).
class _HomeTitle extends ConsumerWidget {
  const _HomeTitle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final values = ref.watch(allValuesProvider).value;
    final money = ref.watch(moneyProvider);
    final count = _homeCount(ref);
    final failed = count == null ? _homeNotUpdated(ref) : 0;
    final copies = values?.values.fold(0, (n, v) => n + v.priced + v.unpriced) ?? 0;
    final parts = [
      if (copies > 0) ...[
        money.format(values!.values.fold<double>(0, (sum, v) => sum + v.eur))!,
        '$copies ${copies == 1 ? 'card' : 'cards'}',
      ],
      if (count case (final done, final total)) total == 0 ? 'Updating…' : 'Updating $done/$total',
    ];
    if (parts.isEmpty && failed == 0) return const Text('Collections');
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Collections'),
        ValueLine(
          key: const ValueKey('home-line'),
          lead: parts.join(' · '),
          red: failed == 0 ? null : '$failed not updated',
          style: style,
          redStyle: style.copyWith(color: scheme.error),
        ),
      ],
    );
  }
}

/// The collection just made on Home, until its list has shown where it is.
final newCollectionProvider = NotifierProvider<NewCollectionNotifier, int?>(NewCollectionNotifier.new);

class NewCollectionNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? id) => state = id;
}

/// List of collections: create, rename, remove, open.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collections = ref.watch(collectionsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const _HomeTitle(),
        actions: const [SettingsButton()],
      ),
      // Every action but Settings on the bottom bar: Find and
      // Scan, then New collection, filled (user, 0.26.12).
      body: ScreenBar(
        row: BottomBar.actions(key: const ValueKey('home'), [
          (
            icon: Icons.search,
            label: 'Find',
            tip: 'Find & add cards',
            onTap: () => Navigator.of(context).push(CardRoute<void>(builder: (_) => const SearchScreen())),
            primary: false,
            key: null,
          ),
          (
            icon: Icons.document_scanner_outlined,
            label: 'Scan',
            tip: 'Scan with camera',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanScreen())),
            primary: false,
            key: null,
          ),
          (icon: Icons.add, label: 'New collection', tip: 'New collection', onTap: () => _create(context, ref), primary: true, key: null),
        ], spots: const {'New collection': TourSpot.newCollection}),
        body: collections.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(error: e, onRetry: () => ref.invalidate(collectionsProvider)),
        data: (list) => list.isEmpty
            ? const EmptyView(
                icon: Icons.collections_bookmark_outlined,
                message: 'No collections yet',
                hint: 'Tap New collection to create one.',
              )
            : _CollectionList(list),
        ),
      ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = await askText(
      context,
      title: 'New collection',
      action: 'Create',
      problem: (text) => _taken(ref, text),
    );
    if (name == null) return;
    final id = await ref.read(collectionRepositoryProvider).createCollection(
      name,
      view: ref.read(settingsProvider).defaultView,
    );
    ref.read(newCollectionProvider.notifier).set(id);
    invalidateCollections(ref);
  }
}

/// Why [text] can't name a collection: another ([except] aside) has that name.
String? _taken(WidgetRef ref, String text, {int? except}) {
  final others = (ref.read(collectionsProvider).value ?? const <Collection>[]).where((c) => c.id != except);
  final name = takenName(text, others);
  return name == null ? null : takenMessage(name);
}

/// Collections in the user's order; drag one by its handle, or touch and
/// hold it, to move it (handle: user, 0.18.10).
class _CollectionList extends ConsumerStatefulWidget {
  const _CollectionList(this.collections);

  final List<Collection> collections;

  @override
  ConsumerState<_CollectionList> createState() => _CollectionListState();
}

class _CollectionListState extends ConsumerState<_CollectionList> with SingleTickerProviderStateMixin {
  /// Shown order: moved at once on drop, so the row doesn't jump back while
  /// the new order is saved and reloaded.
  late List<Collection> _order = widget.collections;

  @override
  void didUpdateWidget(_CollectionList old) {
    super.didUpdateWidget(old);
    _order = widget.collections;
    _showNew();
  }

  final _scroll = ScrollController();

  /// A new collection's highlight, 0 → 1 over its whole run. A fade, not
  /// movement: it runs with Android's animations off too, as it is the
  /// only sign then.
  late final _highlight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
    animationBehavior: AnimationBehavior.preserve,
  );
  static final _highlightOpacity = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 200),
    TweenSequenceItem(tween: ConstantTween(1), weight: 900),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 600),
  ]);

  /// The collection highlighted.
  int? _new;

  @override
  void initState() {
    super.initState();
    _showNew(); // the first collection of all: the list comes with it
  }

  @override
  void dispose() {
    _highlight.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Glides to a collection just made, which goes last, then highlights its
  /// row for a moment (user, 0.44.0).
  Future<void> _showNew() async {
    final id = ref.read(newCollectionProvider);
    if (id == null || !_order.any((c) => c.id == id)) return;
    // Laid out first, and providers can't change during a build.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || ref.read(newCollectionProvider) != id) return;
    ref.read(newCollectionProvider.notifier).set(null);
    // Again when the end moved meanwhile: the keyboard closing, or rows not
    // built yet that are taller than guessed. A finger on the list wins.
    for (var i = 0; i < 3; i++) {
      final p = _scroll.position;
      if (p.extentAfter < 1 || (i > 0 && p.isScrollingNotifier.value)) break;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(p.maxScrollExtent);
        await WidgetsBinding.instance.endOfFrame;
      } else {
        await _scroll.animateTo(
          p.maxScrollExtent,
          duration: const Duration(milliseconds: 500),
          curve: Easing.emphasizedDecelerate,
        );
      }
      if (!mounted) return;
    }
    setState(() => _new = id);
    _highlight.forward(from: 0);
  }

  Future<void> _move(int from, int to) async {
    if (to == from) return;
    final next = [..._order];
    next.insert(to, next.removeAt(from));
    setState(() => _order = next);
    await ref.read(collectionRepositoryProvider).reorderCollections([for (final c in next) c.id]);
    invalidateCollections(ref);
  }

  @override
  Widget build(BuildContext context) {
    // On Android the default drag start is a long press anywhere on the row.
    // The last row ends just above the bottom bar.
    // Pull down from the top updates every collection's prices (user,
    // 0.26.0), counted over all their cards, dimmed as in a collection.
    final (done, total) = _homeCount(ref) ?? (0, 0);
    ref.listen(catalogOfflineProvider, (was, now) {
      if (was != null && now == null) _resume();
    });
    // The stopped collection's quiet retry got an answer: take over at once.
    if (ref.watch(homeMissedProvider) case final missed?) {
      ref.listen(priceRefreshProvider(missed.stoppedAt), (was, now) {
        if (now.running && !(was?.running ?? false)) _resume();
      });
    }
    return UpdatePull(
      onRefresh: _refreshPrices,
      onStop: _stopPrices,
      done: done,
      total: total,
      child: ScreenBar.endSpace(builder: (context, space) => ReorderableListView(
        padding: EdgeInsets.only(bottom: space),
        physics: ScreenBar.physics,
        scrollController: _scroll,
        onReorderItem: _move,
        children: [
          for (final (i, c) in _order.indexed) _CollectionTile(
              c,
              index: i,
              key: ValueKey(c.id),
              highlight: c.id == _new ? _highlight.drive(_highlightOpacity) : kAlwaysDismissedAnimation,
            ),
        ],
      )),
    );
  }

  bool _stopped = false;

  /// One collection after the other: a card kept in two is asked for twice
  /// at most, and TCGdex gets no more requests at once than one refresh
  /// sends. Empty collections have no value to update.
  /// A pull: every collection that has cards.
  Future<void> _refreshPrices() async {
    final cards = await ref.read(collectionRepositoryProvider).allCards();
    final prints = <int, Set<String>>{};
    for (final c in cards) {
      (prints[c.collectionId] ??= {}).add(c.ref.key);
    }
    final steps = [
      for (final c in _order)
        if (prints[c.id]?.length case final n? when n > 0) (id: c.id, count: n, leftOnly: false),
    ];
    _stopped = false;
    await _run(steps, before: 0, total: steps.fold(0, (n, s) => n + s.count));
  }

  /// TCGdex answers again after Home's update stopped at it (the stopped
  /// collection's retry on the offline ticks got its first card, or another
  /// page got an answer): Home takes over and goes on counting where it
  /// stopped, "Updating 91/271" on its line, no dim, asking only the cards
  /// still missing: that collection's left ones (waiting for its running
  /// retry rather than asking twice), then the collections never asked
  /// (user, 0.26.9: it started over from 0 and asked again what the retry
  /// had just updated, after the red count had dropped meanwhile).
  void _resume() {
    final missed = ref.read(homeMissedProvider);
    if (missed == null || ref.read(homeUpdateProvider) != null) return;
    final left = ref.read(priceRefreshProvider(missed.stoppedAt).notifier).leftCount;
    final steps = [
      if (left > 0) (id: missed.stoppedAt, count: left, leftOnly: true),
      for (final MapEntry(key: id, value: (count, then)) in missed.unasked.entries)
        if (identical(ref.read(priceRefreshProvider(id)), then) || (ref.read(priceRefreshProvider(id)).result?.failed ?? 0) > 0)
          (id: id, count: count, leftOnly: false),
    ];
    final missing = steps.fold(0, (n, s) => n + s.count);
    _stopped = false;
    _run(steps, before: missed.total - missing, total: missed.total);
  }

  /// One collection after the other, counted on Home's line from [before]
  /// of [total]. Unreachable: stops there, as a collection does, rather
  /// than count on through every other one (user, 0.26.4); Home's line then
  /// says in red how many cards that left (0.26.7: was a snack bar).
  Future<void> _run(List<({int id, int count, bool leftOnly})> steps, {required int before, required int total}) async {
    final update = ref.read(homeUpdateProvider.notifier);
    ref.read(homeMissedProvider.notifier).set(null);
    update.set((current: null, doneBefore: before, total: total));
    try {
      for (final (i, step) in steps.indexed) {
        if (!mounted || _stopped) return;
        final refresh = ref.read(priceRefreshProvider(step.id).notifier);
        // A retry counts on from its collection's cards already done: those
        // are in [before] already.
        update.set((current: step.id, doneBefore: before - (step.leftOnly ? refresh.retryBase : 0), total: total));
        await (step.leftOnly ? refresh.retryLeft() : refresh.refresh(force: true));
        if (!mounted || _stopped) return;
        if (ref.read(priceRefreshProvider(step.id)).result?.offline ?? false) {
          ref.read(homeMissedProvider.notifier).set((
            stoppedAt: step.id,
            unasked: {
              for (final s in steps.skip(i + 1)) s.id: (s.count, ref.read(priceRefreshProvider(s.id))),
            },
            total: total,
          ));
          return;
        }
        before += step.count;
      }
    } finally {
      update.set(null);
    }
  }

  void _stopPrices() {
    _stopped = true;
    if (ref.read(homeUpdateProvider)?.current case final id?) ref.read(priceRefreshProvider(id).notifier).stop();
    ref.read(homeUpdateProvider.notifier).set(null);
  }
}

class _CollectionTile extends ConsumerWidget {
  const _CollectionTile(this.collection, {required this.index, required this.highlight, super.key});

  final Collection collection;
  final int index;

  /// How strongly the row is highlighted, 0 to 1.
  final Animation<double> highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = collection;
    final value = ref.watch(allValuesProvider).value?[c.id];
    final valueText = value == null || value.priced == 0
        ? ''
        : ' · ${ref.watch(moneyProvider).format(value.eur)}';
    final color = Theme.of(context).colorScheme.secondaryContainer;
    return AnimatedBuilder(
      animation: highlight,
      builder: (context, _) => TourTarget(TourSpot.collectionRow, child: ListTile(
      tileColor: highlight.value == 0 ? null : color.withValues(alpha: highlight.value),
      leading: ReorderableDragStartListener(
        index: index,
        child: Semantics(
          label: 'Move ${c.name}',
          child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator)),
        ),
      ),
      title: Text(c.name),
      subtitle: Text('${collectionStats(c)}$valueText'),
      onTap: () => openCollection(context, c.id),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => v == 'rename' ? _rename(context, ref) : _remove(context, ref),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'rename', child: Text('Rename')),
          PopupMenuItem(value: 'remove', child: Text('Remove')),
        ],
      ),
      )),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await askText(
      context,
      title: 'Rename collection',
      action: 'Rename',
      initial: collection.name,
      problem: (text) => _taken(ref, text, except: collection.id),
    );
    if (name == null) return;
    await ref.read(collectionRepositoryProvider).renameCollection(collection.id, name);
    invalidateCollections(ref, collection.id);
  }

  /// Like removing a card (`removeWithUndo`): asks only when the setting is
  /// on, offers Undo unless that is off. The tile is gone by then, hence the container.
  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final c = collection;
    final container = ProviderScope.containerOf(context, listen: false);
    final messages = ref.read(messagesProvider.notifier);
    if (container.read(settingsProvider).confirmRemove) {
      if (!await confirmRemoval(context, 'Remove ${c.name}?')) return;
    }
    void refresh() {
      container.invalidate(collectionsProvider);
      container.invalidate(allOwnedCardsProvider);
      container.invalidate(collectionCardsProvider(c.id));
      container.invalidate(valueHistoryProvider(c.id));
      container.invalidate(cardNoteProvider);
    }

    final repo = container.read(collectionRepositoryProvider);
    final removed = await repo.deleteCollection(c.id);
    refresh();
    if (removed == null || !container.read(settingsProvider).offerUndo) return;
    messages.showRemoved(
      c.name,
      onUndo: () async {
        await repo.restoreCollection(removed);
        refresh();
      },
    );
  }
}

/// "12 cards · 10 different · EN 8 · JA 4", leaving out what adds nothing.
String collectionStats(Collection c) {
  if (c.totalCards == 0) return 'Empty';
  final parts = [
    '${c.totalCards} card${c.totalCards == 1 ? '' : 's'}',
    if (c.distinctCards != c.totalCards) '${c.distinctCards} different',
    if (c.englishCards > 0 && c.japaneseCards > 0) ...['EN ${c.englishCards}', 'JA ${c.japaneseCards}'],
  ];
  return parts.join(' · ');
}
