import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';
import '../data/models.dart';
import '../images/photo_crop.dart';
import '../prices/price_providers.dart';
import '../providers.dart';
import '../scan/card_matcher.dart';
import '../scan/scan_service.dart';
import 'card_route.dart';
import 'card_detail_screen.dart';
import 'catalog_offline.dart';
import 'gallery/card_viewer.dart';
import 'photo_adjust_screen.dart';
import 'prices/price_pull.dart';
import 'scan_photo_screen.dart';
import 'search_screen.dart';
import 'tour/tour.dart';
import 'widgets/add_card.dart';
import 'widgets/card_image.dart';
import 'widgets/error_view.dart';
import 'widgets/match_strip.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/messages.dart';
import 'widgets/owned_rows.dart';

/// Confirm step after a scan (laid out as the card pages since):
/// one page per match, best first, swiped or stepped with ‹ ›; each
/// shows the card page's header, variants and price. With several matches a
/// strip of their pictures above the bar ([MatchStrip]) shows them all
/// at a glance; a tap goes to one. What a page shows is the card page's (user,
/// 0.48.0): Notes, the owned variant picked at first, pull to update, "Offline".
/// The bar holds
/// Scan again and Add (asks how many and where for the match shown, the
/// confirm step of the hard rule). Pops with the "Added …" message, or
/// nothing for Scan again and back.
///
/// A match that no source has a picture of shows its placeholder and a link
/// saying the scanned photo will be used; the photo's page has
/// Retake and Adjust. A match with a picture never mentions the photo (user).
class ScanResultScreen extends ConsumerStatefulWidget {
  const ScanResultScreen({super.key, required this.outcome, this.collectionId, this.photo, this.onRetake});

  final ScanOutcome outcome;

  /// The collection scanned from; null from Home.
  final int? collectionId;

  /// The scanned photo; null: never offered.
  final CardPhoto? photo;

  /// Takes another photo of the card; null when the user backs out.
  final Future<CardPhoto?> Function()? onRetake;

  @override
  ConsumerState<ScanResultScreen> createState() => _ScanResultScreenState();
}

class _ScanResultScreenState extends ConsumerState<ScanResultScreen> {
  /// The scan, replaced by "Look up again" after a failed connection.
  late ScanOutcome _outcome = widget.outcome;
  bool _lookingUp = false;

  /// The match shown, one page each.
  int _index = 0;
  late PageController _pages = PageController();

  /// The variant picked on each match's page, by card key.
  final _variants = <String, CardVariant>{};

  /// Matches (by card key) that no source has a picture of.
  final _noPicture = <String>{};

  /// Matches asked again by pulling down, by card key.
  final _pulled = <String, CatalogCard>{};

  CatalogCard _cardOf(ScanMatch match) => _pulled[match.card.ref.key] ?? match.card;

  late CardPhoto? _photo = widget.photo;

  @override
  void initState() {
    super.initState();
    ref.listenManual(noteDraftsProvider, (_, _) {});
    // Each automatic try while TCGdex is unreachable: is it back? Not at the
    // failure itself (0): with only the pictures' host down, each answer sent
    // the picture off to fail again, without a pause.
    ref.listenManual(catalogOfflineProvider, (_, next) {
      if (next != null && next > 0) _checkReach();
    });
    // A provider can't change while the page is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportReach();
    });
  }

  /// The lookup just asked TCGdex: tells every page whether it answered.
  void _reportReach() {
    if (_outcome.matches.isEmpty) return;
    final offline = ref.read(catalogOfflineProvider.notifier);
    _outcome.lookupError == null ? offline.answered() : offline.failed();
  }

  bool _checking = false;

  Future<void> _checkReach() async {
    if (_checking || _outcome.matches.isEmpty) return;
    _checking = true;
    final offline = ref.read(catalogOfflineProvider.notifier);
    final card = _outcome.matches[_index].card.ref;
    try {
      await ref.read(catalogProvider).card(card.cardId, card.language);
      offline.answered();
    } on CatalogNotFound {
      offline.answered();
    } on Object {
      offline.failed();
    } finally {
      _checking = false;
    }
  }

  /// Pulled down: asks TCGdex for this match again, as the card page does; an
  /// owned card's prices are kept.
  Future<void> _pullRefresh(CardRef card) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final offline = container.read(catalogOfflineProvider.notifier);
    final provider = catalogCardProvider((cardId: card.cardId, language: card.language));
    // Keeps the answer until it is read.
    final asking = container.listen(provider, (_, _) {});
    final CatalogCard fresh;
    try {
      container.invalidate(provider);
      fresh = await container.read(provider.future);
      offline.answered();
    } on CatalogNotFound {
      offline.answered();
      return;
    } on Object {
      offline.failed();
      return;
    } finally {
      asking.close();
    }
    if (mounted) setState(() => _pulled[card.key] = fresh);
    if ((await container.read(allOwnedCardsProvider.future)).any((c) => c.ref.key == card.key)) {
      await keepPulledCard(container, fresh);
    }
  }

  /// [_photo] cut out and straightened; started when it is first needed.
  Future<Uint8List>? _cropped;

  void _setPhoto(CardPhoto photo) {
    final corners = photo.corners;
    if (corners == null) return;
    setState(() {
      _photo = photo;
      _cropped = ref.read(photoCropperProvider)(photo.path, corners)..ignore();
    });
  }

  void _onNoPicture(String key) {
    final photo = _photo;
    setState(() => _noPicture.add(key));
    if (photo == null || _cropped != null) return;
    if (photo.corners == null) {
      // A gallery photo (or a card frame not found) has no corners yet:
      // start from the Adjust screen's centred frame, so the photo is used
      // and its page opens like any other (user, 0.22.0; the corners screen
      // still never opens unasked, 0.14.4).
      _startCorners(photo);
    } else {
      _setPhoto(photo);
    }
  }

  Future<void> _startCorners(CardPhoto photo) async {
    List<Offset> corners;
    try {
      final image = await loadPhoto(photo.path, maxSide: 600);
      corners = centredCorners(Size(image.width * 1.0, image.height * 1.0));
      image.dispose();
    } catch (_) {
      corners = const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
    }
    if (mounted && _cropped == null) _setPhoto(CardPhoto(photo.path, corners));
  }

  Future<void> _adjust() async {
    final photo = await Navigator.of(context)
        .push<CardPhoto>(MaterialPageRoute(builder: (_) => PhotoAdjustScreen(photo: _photo!)));
    if (!mounted) return;
    if (photo != null) _setPhoto(photo);
  }

  Future<void> _retake() async {
    final photo = await widget.onRetake!();
    if (photo != null && mounted) _setPhoto(photo);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  static const _step = Duration(milliseconds: 300);

  /// The page a tap in the strip is on its way to: the pages passed on the
  /// way don't light up.
  int? _target;

  Future<void> _show(int i) async {
    if (!_pages.hasClients || i == _index) return;
    final pages = _pages;
    _target = i;
    setState(() => _index = i);
    await pages.animateToPage(i, duration: _step, curve: Curves.easeOut);
    // Another tap took over, or the matches were looked up again.
    if (!mounted || _target != i || pages != _pages) return;
    _target = null;
    // A finger may have stopped the slide on another page.
    final at = pages.page?.round() ?? i;
    if (at != _index) setState(() => _index = at);
  }

  void _onPage(int i) {
    if (_target == null) setState(() => _index = i);
  }

  void _go(int by) {
    if (!_pages.hasClients) return;
    by < 0
        ? _pages.previousPage(duration: _step, curve: Curves.easeOut)
        : _pages.nextPage(duration: _step, curve: Curves.easeOut);
  }

  /// Waits while a page is still moving (dragged, or sliding into place), so
  /// Add acts on the match that lands, never a half-shown one; the buttons
  /// never grey out meanwhile (user, 2026-12-19).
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

  Future<void> _openPhoto(CatalogCard card) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ScanPhotoScreen(
        cardName: card.ref.name,
        photo: () => _cropped,
        onAdjust: _adjust,
        onRetake: widget.onRetake == null ? null : _retake,
      ),
    ),
  );

  /// Keeps the photo if it is the added card's picture, then closes.
  Future<void> _added(int quantity, String key, String name, Collection to) async {
    final cropped = _cropped;
    if (cropped != null && _noPicture.contains(key)) {
      final photos = ref.read(ownPhotosProvider.notifier);
      final messages = ref.read(messagesProvider.notifier);
      try {
        await photos.save(key, await cropped);
      } catch (e) {
        messages.show('Card added, but not its photo: $e');
      }
    }
    if (mounted) {
      // The message (with Undo) is already shown (0.18.8).
      Navigator.of(context).pop(true);
    }
  }

  void _searchInstead() {
    final clues = _outcome.clues;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context)!;
    navigator.push(
      CardRoute<void>(
        builder: (_) => SearchScreen(
          collectionId: widget.collectionId,
          initialQuery: clues.name,
          // Back returns here (user, 0.8.1), unless the card was added from
          // the search: then this question is settled, so back is the camera.
          onAdded: () {
            if (route.isActive) navigator.removeRoute(route);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = _outcome.matches;
    final error = _outcome.lookupError;
    final title = matches.isNotEmpty
        ? 'Is this your card?'
        : error == null
        ? 'No match'
        : describeError(error).offline
        ? 'No connection'
        : 'Lookup failed';
    // As the card pages: X, the question with "Scan result
    // n of m" under it, ‹ › greyed at the ends; one match: no count, no arrows.
    final many = matches.length > 1;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: matches.isNotEmpty ? const CloseButton() : null,
        title: many
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title),
                  Text(
                    'Scan result ${_index + 1} of ${matches.length}',
                    key: const ValueKey('page-position'),
                    style: Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              )
            : Text(title),
        actions: [
          if (many) ...[
            IconButton(
              tooltip: 'Previous result',
              icon: const Icon(Icons.chevron_left),
              onPressed: _index > 0 ? () => _go(-1) : null,
            ),
            IconButton(
              tooltip: 'Next result',
              icon: const Icon(Icons.chevron_right),
              onPressed: _index + 1 < matches.length ? () => _go(1) : null,
            ),
          ],
        ],
      ),
      body: matches.isNotEmpty
          ? _matchView(context, matches)
          : error == null
          ? _noMatch(context)
          : _lookupFailed(context, error),
    );
  }

  /// Nothing matched because the card database could not be asked: say so,
  /// and look the same photo up again (user, 0.15.0). The message is ErrorView
  /// as on Find (user, 0.15.1); its button is on the bar (user, 0.45.1).
  Widget _lookupFailed(BuildContext context, Object error) => _photoPage(
    message: ErrorView(error: error),
    action: FilledButton.icon(
      onPressed: _lookingUp ? null : _lookUpAgain,
      icon: _lookingUp
          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.refresh),
      label: const BarLabel('Look up again'),
    ),
  );

  Future<void> _lookUpAgain() async {
    setState(() => _lookingUp = true);
    final ScanOutcome again;
    try {
      again = await ref.read(scanServiceProvider).lookUpAgain(_outcome);
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
    if (!mounted) return;
    setState(() {
      _outcome = again;
      _lookingUp = false;
      _index = 0;
      _target = null;
      _variants.clear();
      _pulled.clear();
      _pages.dispose();
      _pages = PageController();
    });
    _reportReach();
  }

  Widget _noMatch(BuildContext context) => _photoPage(
    message: const Padding(
      padding: EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Text("Couldn't identify this card.", textAlign: TextAlign.center),
    ),
    action: TourTarget(
      TourSpot.searchByName,
      child: FilledButton.icon(
        onPressed: _searchInstead,
        icon: const Icon(Icons.search),
        label: const BarLabel('Search by name'),
      ),
    ),
  );

  /// No card to show: the photo as large as fits over [message], and on the
  /// bottom bar "Scan again", where the matches have it, and [action] (user,
  /// 0.45.1).
  Widget _photoPage({required Widget message, required Widget action}) => Stack(
    children: [
      Positioned.fill(
        bottom: BottomBar.height,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: Center(child: Image.file(File(_outcome.imagePath))),
                ),
              ),
              // Landscape at a large font: it scrolls, the photo stays.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * 0.7),
                child: SingleChildScrollView(child: message),
              ),
            ],
          ),
        ),
      ),
      BottomBar(
        children: [
          FilledButton.tonalIcon(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.document_scanner_outlined),
            label: const BarLabel('Scan again'),
          ),
          action,
        ],
      ),
    ],
  );

  Widget _matchView(BuildContext context, List<ScanMatch> matches) {
    final current = _cardOf(matches[_index.clamp(0, matches.length - 1)]);
    final (facts, variant) = _factsOf(ref, current);
    return Stack(
      children: [
        PageView.builder(
          controller: _pages,
          itemCount: matches.length,
          onPageChanged: _onPage,
          itemBuilder: (context, i) => _matchPage(_cardOf(matches[i])),
        ),
        if (matches.length > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: BottomBar.height,
            child: TourTarget(
              TourSpot.matchStrip,
              child: MatchStrip(cards: [for (final m in matches) m.card], index: _index, onTap: _show),
            ),
          ),
        BottomBar(
          children: [
            FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('Scan again'),
            ),
            TourTarget(TourSpot.add, child: AddButton(
              key: const ValueKey('scan-add'),
              card: current,
              variant: variant,
              variants: facts.variants,
              beforeAdd: _settle,
              to: widget.collectionId,
              onAdded: (q, to) {
                final card = matches[_index].card;
                _added(q, card.ref.key, card.ref.name, to);
              },
            )),
          ],
        ),
      ],
    );
  }

  /// The row an owned match stands for: the collection scanned from first.
  OwnedCard? _ownedRow(WidgetRef ref, CardRef card) {
    final rows = OwnedRows.watch(ref, card.key).rows;
    return rows.where((c) => c.collectionId == widget.collectionId).firstOrNull ?? rows.firstOrNull;
  }

  /// What the page shows of [card] and the variant picked on it, as the card
  /// page: at first the owned one (user, 0.48.0).
  (CardFacts, CardVariant) _factsOf(WidgetRef ref, CatalogCard card) {
    final owned = _ownedRow(ref, card.ref);
    final CardFacts facts;
    if (owned == null) {
      facts = CardFacts.ofCatalog(card);
    } else {
      final kept = ref.watch(storedCardProvider(card.ref.key)).value;
      facts = CardFacts.ofOwned(owned, catalog: card, stored: kept?.prices, details: kept?.details);
    }
    final picked = _variants[card.ref.key];
    return (facts, facts.variants.contains(picked) ? picked! : owned?.variant ?? facts.variants.first);
  }

  /// One match: the header as on every card page (placeholder when TCGdex
  /// has no picture), then the variants, price and details.
  Widget _matchPage(CatalogCard card) => Consumer(builder: (context, ref, _) => _matchBody(context, ref, card));

  Widget _matchBody(BuildContext context, WidgetRef ref, CatalogCard card) {
    final (facts, variant) = _factsOf(ref, card);
    final offline = ref.watch(catalogOfflineProvider) != null;
    final key = card.ref.key;
    final noPicture = _noPicture.contains(key);
    final ownPhoto = _photo != null && noPicture;
    final list = ListView(
      key: PageStorageKey(key),
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        BottomBar.space + (_outcome.matches.length > 1 ? MatchStrip.heightOf(context) : 0),
      ),
      children: [
        CardHeader(
          facts: facts,
          note: ownPhoto ? _photoLink(card) : null,
          picture: Semantics(
            button: !noPicture || ownPhoto,
            label: ownPhoto ? 'Your photo' : 'Show full screen',
            child: GestureDetector(
              // Your photo: its page (Retake, Adjust). A TCGdex picture: full
              // screen with zoom, as on Find's card page (user, 0.15.2).
              onTap: ownPhoto
                  ? () => _openPhoto(card)
                  : noPicture
                  ? null
                  : () => openCatalogCardViewer(context, card, owned: _ownedRow(ref, card.ref)?.variant),
              child: TourTarget(noPicture ? null : TourSpot.picture, child: Hero(
                tag: catalogHeroTag(card.ref),
                child: CardImage(
                  // Asked again for each match: the callback belongs to one card.
                  key: ValueKey(key),
                  card: card.ref,
                  face: CardFace.ofCatalog(card),
                  onNoPicture: () => _onNoPicture(key),
                ),
              )),
            ),
          ),
        ),
        ...cardSections(
          facts: facts,
          variant: variant,
          onVariant: (v) => setState(() => _variants[key] = v),
          onOffline: offline ? () => ref.read(messagesProvider.notifier).show(OfflineChip.message) : null,
        ),
      ],
    );
    return UpdatePull(onRefresh: () => _pullRefresh(card.ref), onStop: () {}, child: list);
  }

  /// In the header's free space, for a match TCGdex has no picture of: why
  /// the photo is used, and a link to it. Only the lead-in may be
  /// cut; the link never is.
  Widget _photoLink(CatalogCard card) {
    return PhotoLink(
      key: const ValueKey('photo-link'),
      link: 'your photo will be used instead',
      onTap: () => _openPhoto(card),
    );
  }
}

/// "No TCGdex picture: [link] ›": one tap target, teal link, up
/// to two lines. If that doesn't fit (a very large text size) the lead-in
/// goes and the link stays whole; the page it opens says it in full.
class PhotoLink extends StatelessWidget {
  const PhotoLink({super.key, required this.link, required this.onTap});

  static const lead = 'No TCGdex picture: ';

  final String link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall!;
    final linkStyle = style.copyWith(color: scheme.primary, fontWeight: FontWeight.w500);
    final linkText = '$link ›';
    return LayoutBuilder(
      builder: (context, box) {
        final full = TextSpan(children: [TextSpan(text: lead, style: style), TextSpan(text: linkText, style: linkStyle)]);
        final painter = TextPainter(
          text: full,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 2,
        )..layout(maxWidth: box.maxWidth);
        final fits = !painter.didExceedMaxLines;
        painter.dispose();
        return Semantics(
          link: true,
          label: '$lead$link',
          excludeSemantics: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: fits ? Text.rich(full, maxLines: 2) : Text(linkText, style: linkStyle, maxLines: 2),
            ),
          ),
        );
      },
    );
  }
}
