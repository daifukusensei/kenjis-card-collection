import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'catalog/card_catalog.dart';
import 'catalog/catalog_models.dart';
import 'catalog/tcgdex_catalog.dart';
import 'data/collection_repository.dart';
import 'data/models.dart';
import 'images/image_store.dart';
import 'images/own_photos.dart';
import 'images/photo_crop.dart';
import 'scan/ocr_service.dart';
import 'scan/scan_service.dart';

/// Opened in `main` (needs the database), overridden there and in tests.
final collectionRepositoryProvider = Provider<CollectionRepository>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Needs the app's documents directory: overridden in `main` and tests.
final imageStoreProvider = Provider<ImageStore>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Needs the app's documents directory: overridden in `main` and tests.
final ownPhotoStoreProvider = Provider<OwnPhotoStore>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Loaded in `main` before the first frame.
final initialOwnPhotosProvider = Provider<Map<String, File>>((ref) => const {});

/// The user's own photos by `CardRef.key`. Every [CardImage] watches
/// its card here, so a new or removed photo shows everywhere at once.
final ownPhotosProvider = NotifierProvider<OwnPhotos, Map<String, File>>(OwnPhotos.new);

class OwnPhotos extends Notifier<Map<String, File>> {
  @override
  Map<String, File> build() => ref.watch(initialOwnPhotosProvider);

  Future<void> save(String key, Uint8List jpeg) async {
    final file = await ref.read(ownPhotoStoreProvider).save(key, jpeg);
    final old = state[key];
    state = {...state, key: file};
    await old?.delete();
  }

  Future<void> remove(String key) async {
    final old = state[key];
    state = {...state}..remove(key);
    await old?.delete();
  }
}

/// [cropCardPhoto]; tests replace it, because it needs real time and an isolate.
final photoCropperProvider = Provider<Future<Uint8List> Function(String path, List<Offset> corners)>(
  (ref) => cropCardPhoto,
);

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final catalogProvider = Provider<CardCatalog>(
  (ref) => TcgdexCatalog(ref.watch(httpClientProvider)),
);

/// TCGdex's last answer for each card seen since the app started: a card page
/// keeps showing it when asking again fails (user, 0.48.1).
final seenCardsProvider = Provider<Map<({String cardId, CardLanguage language}), CatalogCard>>((_) => {});

/// One card from TCGdex for the back of a cover flow card whose details the
/// phone doesn't have yet. The answer is kept while the app runs and
/// its details saved (schema v8); a failure is asked again next time.
final catalogCardProvider = FutureProvider.autoDispose.family<CatalogCard, ({String cardId, CardLanguage language})>(
  (ref, id) async {
    final card = await ref.watch(catalogProvider).card(id.cardId, id.language);
    ref.keepAlive();
    ref.read(seenCardsProvider)[id] = card;
    await ref.read(collectionRepositoryProvider).prices.saveDetails(card);
    return card;
  },
  // No automatic retries (Riverpod 3 retries failures by default): the card
  // page shows "need a connection" at once and has Try again (0.18.1).
  retry: (_, _) => null,
);

final collectionsProvider = FutureProvider<List<Collection>>(
  (ref) => ref.watch(collectionRepositoryProvider).collections(),
);

final collectionCardsProvider = FutureProvider.family<List<OwnedCard>, int>(
  (ref, collectionId) =>
      ref.watch(collectionRepositoryProvider).cards(collectionId),
);

/// The user's note on a card, by [CardRef.key].
final cardNoteProvider = FutureProvider.family<String?, String>(
  (ref, key) => ref.watch(collectionRepositoryProvider).note(key),
);

/// Notes written on cards nobody owns yet, by [CardRef.key]: saved once the card
/// is added, dropped when the page they were written on closes (user, 0.48.0).
/// The scan result, a card page and its pager keep it alive.
final noteDraftsProvider = NotifierProvider.autoDispose<NoteDrafts, Map<String, String>>(NoteDrafts.new);

class NoteDrafts extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  /// An empty [note] removes it.
  void set(String key, String note) {
    final text = note.trim();
    state = {
      for (final e in state.entries)
        if (e.key != key) e.key: e.value,
      if (text.isNotEmpty) key: text,
    };
  }
}

/// A set's series and release date: the phone's copy, else TCGdex's answer,
/// kept from then on. Null when it can't be had now; asked again the next
/// time a page needs it.
final setInfoProvider = FutureProvider.autoDispose.family<SetInfo?, ({String setId, CardLanguage language})>((ref, id) async {
  final repo = ref.watch(collectionRepositoryProvider);
  final kept = await repo.setInfo(id.setId, id.language);
  if (kept != null) return kept;
  try {
    final info = await ref.read(catalogProvider).setInfo(id.setId, id.language);
    // A new set without its date yet is asked again.
    if (info.released != null) await repo.saveSetInfo(id.setId, id.language, info);
    return info;
  } on CatalogException {
    return null;
  }
}, retry: (_, _) => null);

/// Every owned card in every collection, for "search my cards".
final allOwnedCardsProvider = FutureProvider<List<OwnedCard>>(
  (ref) => ref.watch(collectionRepositoryProvider).allCards(),
);

/// Call after any write so lists and counts refresh.
void invalidateCollections(WidgetRef ref, [int? collectionId]) {
  ref.invalidate(collectionsProvider);
  ref.invalidate(allOwnedCardsProvider);
  if (collectionId != null) {
    ref.invalidate(collectionCardsProvider(collectionId));
  }
}

/// ML Kit OCR, created on first scan and closed with the scope.
final ocrServiceProvider = Provider<OcrService>((ref) {
  final ocr = MlKitOcrService();
  // Nothing is left to tell when closing fails.
  ref.onDispose(() => ocr.dispose().ignore());
  return ocr;
});

final scanServiceProvider = Provider<ScanService>(
  (ref) => ScanService(ref.watch(ocrServiceProvider), ref.watch(catalogProvider)),
);
