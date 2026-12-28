import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../images/photo_crop.dart';
import '../../images/save_picture.dart';
import '../../providers.dart';
import '../../settings/app_settings.dart';
import '../last_picks.dart';
import '../widgets/card_image.dart';
import '../widgets/dialogs.dart';
import '../widgets/messages.dart';
import '../widgets/move_copy_dialog.dart';
import '../widgets/placeholder_picture.dart';
import '../widgets/remove_dialog.dart';
import '../scan_screen.dart';

/// Removes [card] and offers Undo in a message for a few seconds,
/// unless that is off in Settings. Asks
/// first when "Confirm before removing" is on in Settings (off by default).
/// The Undo works after the calling widget is gone (the card's
/// row or the viewer page disappears with the card), so it keeps the
/// provider container, not the widget's ref.
Future<void> removeWithUndo(BuildContext context, WidgetRef ref, OwnedCard card) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messages = container.read(messagesProvider.notifier);
  // Names the collection (user, 0.18.1: "this collection" was unclear from Find).
  final where = (await container.read(collectionsProvider.future))
      .where((c) => c.id == card.collectionId)
      .firstOrNull
      ?.name;
  final from = where ?? 'this collection';
  if (container.read(settingsProvider).confirmRemove) {
    final copies = card.quantity > 1 ? ' (×${card.quantity})' : '';
    final question = 'Remove ${card.ref.name}$copies from $from?';
    if (!context.mounted || !await confirmRemoval(context, question)) return;
  }
  void refresh() {
    container.invalidate(collectionsProvider);
    container.invalidate(allOwnedCardsProvider);
    container.invalidate(collectionCardsProvider(card.collectionId));
    container.invalidate(cardNoteProvider);
  }

  final notes = await container.read(collectionRepositoryProvider).removeCard(card.id);
  refresh();
  if (!container.read(settingsProvider).offerUndo) return;
  messages.showRemoved(
    where == null ? card.ref.name : '${card.ref.name} from $where',
    onUndo: () async {
      await container.read(collectionRepositoryProvider).restoreCard(card, notes: notes);
      refresh();
    },
  );
}

/// Takes the user's own photo of [card]: the camera finds the
/// card's corners, the user reviews them, the crop becomes its picture. Any
/// card, owned or not (user, 0.19.7): photos belong to the print.
Future<void> takeOwnPhoto(BuildContext context, CardRef card) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final photos = container.read(ownPhotosProvider.notifier);
  final messages = container.read(messagesProvider.notifier);
  final crop = container.read(photoCropperProvider);
  final photo = await Navigator.of(context).push<CardPhoto>(
    MaterialPageRoute(builder: (_) => const ScanScreen.photo(review: true)),
  );
  if (photo == null) return;
  try {
    await photos.save(card.key, await crop(photo.path, photo.corners!));
  } catch (e) {
    messages.show('Could not use the photo: $e');
  }
}

/// Saves the picture [card] shows (the user's own photo, else TCGdex's
/// full-size picture, else the placeholder as drawn, with [face]) to the
/// phone's gallery (user, 0.20.0). Says where, or why not, in a
/// message.
/// A second tap while the first still saves does nothing (user, 0.37.4: it
/// saved twice).
Future<void> savePictureToDevice(BuildContext context, CardRef card, CardFace face) async {
  if (!_saving.add(card.key)) return;
  try {
    await _savePicture(context, card, face);
  } finally {
    _saving.remove(card.key);
  }
}

final _saving = <String>{};

Future<void> _savePicture(BuildContext context, CardRef card, CardFace face) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messages = container.read(messagesProvider.notifier);
  final saver = container.read(pictureSaverProvider);
  try {
    var file = container.read(ownPhotosProvider)[card.key];
    if (file == null) {
      final store = container.read(imageStoreProvider);
      file = store.cached(card) ??
          (await store.picture(card).whenComplete(() => store.release(card))).file;
    }
    final Uint8List bytes;
    if (file != null) {
      bytes = await file.readAsBytes();
    } else {
      if (!context.mounted) return;
      bytes = await placeholderPng(context, card, face);
    }
    await saver.save(bytes, pictureFileName(card));
    messages.show('Saved to Pictures › ${saver.album}');
  } catch (e) {
    messages.show('Could not save the picture: $e');
  }
}

/// Removes the user's own photo of [card], asking and offering Undo like
/// [removeWithUndo]: it can't be downloaded again. The card shows TCGdex's
/// picture again, or the placeholder (user, 0.20.0).
Future<void> removePhotoWithUndo(BuildContext context, CardRef card) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final photos = container.read(ownPhotosProvider.notifier);
  final file = container.read(ownPhotosProvider)[card.key];
  if (file == null) return;
  if (container.read(settingsProvider).confirmRemove &&
      !await confirmRemoval(context, 'Remove your image of ${card.name}?')) {
    return;
  }
  final bytes = await file.readAsBytes();
  await photos.remove(card.key);
  if (!container.read(settingsProvider).offerUndo) return;
  container.read(messagesProvider.notifier).showRemoved(
    'image of ${card.name}',
    onUndo: () => photos.save(card.key, bytes),
  );
}

/// Asks what goes where and whether it moves or is copied, then does it
/// with an Undo in the message. One card: From may be
/// another collection or variant of it than [cards]' row, How many is all
/// copies by default. Several variants of one card: how many of each. Several
/// cards take all their copies. True when done.
Future<bool> moveOrCopyWithUndo(BuildContext context, List<OwnedCard> cards) async {
  if (cards.isEmpty) return false;
  final container = ProviderScope.containerOf(context, listen: false);
  final choice = await askMoveOrCopy(context, cards: cards);
  if (choice == null) return false;
  final from = choice.from;
  final moved = from != null ? [from] : (choice.rows.isEmpty ? cards : choice.rows.keys.toList());
  final fromCollection = moved.first.collectionId;
  final repo = container.read(collectionRepositoryProvider);
  final messages = container.read(messagesProvider.notifier);
  final collections = await container.read(collectionsProvider.future);
  String nameOf(int id) => collections.where((c) => c.id == id).firstOrNull?.name ?? 'the other collection';
  // "Absol (2 variants)", with ×n when that says more.
  String several(int copies) =>
      '${cardsLabel(moved)}${choice.rows.isNotEmpty && copies > moved.length ? ' ×$copies' : ''}';
  if (container.read(settingsProvider).confirmAddMove) {
    // Asked once more after the dialog (user, 0.18.8).
    final what = switch (from) {
      null => several(choice.rows.values.fold(0, (n, q) => n + q)),
      final c => '${c.ref.name} (${c.variant.label}) ×${choice.quantity}',
    };
    final verb = choice.copy ? 'Copy' : 'Move';
    final where = switch (choice.to.newName) {
      null => nameOf(choice.to.id!),
      final name => 'the new collection $name',
    };
    final question = '$verb $what from ${nameOf(fromCollection)} to $where?';
    if (!context.mounted || !await confirmAction(context, question, verb)) return false;
  }
  final targetId = await choice.to.resolve(container);
  void refresh() {
    container.invalidate(collectionsProvider);
    container.invalidate(allOwnedCardsProvider);
    container.invalidate(collectionCardsProvider(fromCollection));
    container.invalidate(collectionCardsProvider(targetId));
  }

  final undo = await repo.transferCards(
    [for (final c in moved) (c.id, from == null ? choice.rows[c] : choice.quantity)],
    targetId,
    copy: choice.copy,
  );
  container.read(lastPicksProvider).moved(from: fromCollection, to: targetId, copy: choice.copy);
  refresh();
  final target = (await container.read(collectionsProvider.future))
      .where((c) => c.id == targetId)
      .firstOrNull;
  final verb = choice.copy ? 'Copied' : 'Moved';
  final what = switch (from) {
    null => several(undo.copies),
    final c when undo.copies > 1 => '${c.ref.name} ×${undo.copies}',
    final c => c.ref.name,
  };
  final text = '$verb $what to ${target?.name ?? 'the other collection'}';
  if (container.read(settingsProvider).offerUndo) {
    messages.showUndo(
      text,
      onUndo: () async {
        await repo.undoTransfer(undo);
        refresh();
      },
    );
  } else {
    messages.show(text);
  }
  return true;
}

/// Remove for one card, on its page and for a collection's picked cards:
/// asks From and how many ([cards]' row picked, or several
/// variants of the card), then removes them with one Undo. Always the dialog,
/// a single copy too (user, 0.18.9). True when done.
Future<bool> removeSomeWithUndo(BuildContext context, List<OwnedCard> cards) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final choice = await askRemove(context, cards: cards);
  if (choice == null) return false;
  final rows = choice.keys.toList();
  final copies = choice.values.fold(0, (n, q) => n + q);
  final collectionId = rows.first.collectionId;
  final repo = container.read(collectionRepositoryProvider);
  final messages = container.read(messagesProvider.notifier);
  final where = (await container.read(collectionsProvider.future))
      .where((c) => c.id == collectionId)
      .firstOrNull
      ?.name;
  // "Absol (2 variants)", with ×n when that says more, as when moving.
  final what = '${cardsLabel(rows)}${copies > rows.length ? ' ×$copies' : ''}';
  if (container.read(settingsProvider).confirmRemove) {
    // Asked once more after the dialog, like adding and moving (user, 0.18.8).
    final asked = rows.length == 1 ? '${rows.first.ref.name} (${rows.first.variant.label}) ×$copies' : what;
    final question = 'Remove $asked from ${where ?? 'this collection'}?';
    if (!context.mounted || !await confirmRemoval(context, question)) return false;
  }
  void refresh() {
    container.invalidate(collectionsProvider);
    container.invalidate(allOwnedCardsProvider);
    container.invalidate(collectionCardsProvider(collectionId));
    container.invalidate(cardNoteProvider);
  }

  final notes = <String, String>{};
  for (final MapEntry(key: row, value: n) in choice.entries) {
    notes.addAll(await repo.setQuantity(row.id, row.quantity - n));
  }
  refresh();
  // Undo off: removals are final and say nothing (Settings).
  if (!container.read(settingsProvider).offerUndo) return true;
  messages.showRemoved(
    where == null ? what : '$what from $where',
    onUndo: () async {
      // restoreCard adds to the row while it exists, else puts it back whole.
      for (final MapEntry(key: row, value: n) in choice.entries) {
        await repo.restoreCard(
          OwnedCard(
            id: row.id,
            collectionId: row.collectionId,
            ref: row.ref,
            variant: row.variant,
            quantity: n,
            setName: row.setName,
            addedAt: row.addedAt,
            lastAddedAt: row.lastAddedAt,
            setOfficialCount: row.setOfficialCount,
            rarity: row.rarity,
          ),
          notes: notes,
        );
      }
      refresh();
    },
  );
  return true;
}

/// Removes a collection's picked [cards]: one card, in one or several
/// variants, asks which copies as its page does ([removeSomeWithUndo]).
/// Different cards go whole, with one Undo for all of them, asking
/// first like [removeWithUndo].
Future<bool> removeManyWithUndo(BuildContext context, List<OwnedCard> cards) async {
  if (cards.isEmpty) return false;
  if (groupByCard(cards).length == 1) return removeSomeWithUndo(context, cards);
  final container = ProviderScope.containerOf(context, listen: false);
  final copies = cards.fold(0, (n, c) => n + c.quantity);
  final what = cardsLabel(cards);
  final count = copies > cards.length ? ' (×$copies)' : '';
  if (container.read(settingsProvider).confirmRemove &&
      !await confirmRemoval(context, 'Remove $what$count from this collection?')) {
    return false;
  }
  final repo = container.read(collectionRepositoryProvider);
  void refresh() {
    container.invalidate(collectionsProvider);
    container.invalidate(allOwnedCardsProvider);
    container.invalidate(collectionCardsProvider(cards.first.collectionId));
    container.invalidate(cardNoteProvider);
  }

  final notes = <String, String>{};
  for (final c in cards) {
    notes.addAll(await repo.removeCard(c.id));
  }
  refresh();
  if (container.read(settingsProvider).offerUndo) {
    container.read(messagesProvider.notifier).showRemoved(
      what,
      onUndo: () async {
        for (final c in cards) {
          await repo.restoreCard(c, notes: notes);
        }
        refresh();
      },
    );
  }
  return true;
}
