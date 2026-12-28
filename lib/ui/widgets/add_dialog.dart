import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../data/name_order.dart';
import '../../providers.dart';
import '../../settings/app_settings.dart';
import '../last_picks.dart';
import '../tour/tour.dart';
import 'add_card.dart';
import 'dialogs.dart';
import 'messages.dart';
import 'owned_rows.dart';
import 'target_field.dart';

/// What the user chose in [askAdd].
class AddChoice {
  const AddChoice({required this.variant, required this.quantity, required this.to});

  final CardVariant variant;
  final int quantity;
  final Target to;
}

/// The card page's ⋮ "Add…" (user, 0.18.5: in place of the bottom bar's
/// stepper and "Add to collection…"), laid out like Move or copy:
/// **Variant** ([variants], [variant] picked; only when there are two or
/// more; on the scan result too, user 0.43.1), **How many**, **To** (every collection, each saying how many of the
/// card it has; at first the last Add's ([LastPicks]), else [to], the
/// collection the user came from (user, 0.38.0), else "Pick a collection"; last "New collection…") and the count before → after. This dialog is the confirm step
/// (a card is never added without it). Under the title, [setName] · [number] (number never
/// cut), so it is always clear which card is added.
Future<AddChoice?> askAdd(
  BuildContext context, {
  required CardRef card,
  required List<CardVariant> variants,
  required CardVariant variant,
  String? setName,
  String? number,
  int? to,
}) => showDialog<AddChoice>(
  context: context,
  builder: (_) => AddDialog(card: card, variants: variants, variant: variant, setName: setName, number: number, to: to),
);

class AddDialog extends ConsumerStatefulWidget {
  const AddDialog({
    super.key,
    required this.card,
    required this.variants,
    required this.variant,
    this.setName,
    this.number,
    this.to,
  });

  final CardRef card;
  final List<CardVariant> variants;
  final CardVariant variant;
  final String? setName;
  final String? number;
  final int? to;

  @override
  ConsumerState<AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends ConsumerState<AddDialog> {
  TextStyle? _which(BuildContext context) => Theme.of(context).textTheme.bodyMedium!.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );

  late CardVariant _variant = widget.variant;
  int _quantity = 1;
  late Target? _to = switch (_first) {
    final id? => Target(id),
    null => null,
  };

  int? get _first {
    final last = ref.read(lastPicksProvider).addTo;
    return ref.read(tourProvider) == null ? last ?? widget.to : widget.to ?? last;
  }

  @override
  Widget build(BuildContext context) {
    final where = OwnedRows.watch(ref, widget.card.key);
    // Alphabetical, like every dropdown (user, 0.20.0).
    final variants = sortedByName(
      widget.variants.contains(_variant) ? widget.variants : [_variant, ...widget.variants],
      (v) => v.label,
    );
    final all = ref.watch(collectionsProvider).value;
    final collections = sortedByName(all ?? const <Collection>[], (c) => c.name);
    final to = _to?.newName != null || collections.any((c) => c.id == _to?.id) ? _to : null;
    // The tour goes on in the collection it came from: a card put elsewhere
    // would leave that one empty, and the tour asking for a card again (user).
    final fixed = to != null && ref.watch(tourProvider) != null;

    return TourTarget(TourSpot.addDialog, child: AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Add ${widget.card.name}'),
          if (widget.number != null)
            Row(
              key: const ValueKey('add-which'),
              children: [
                if (widget.setName != null)
                  Flexible(
                    child: Text(
                      '${widget.setName} · ',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _which(context),
                    ),
                  ),
                Text(widget.number!, style: _which(context)),
              ],
            ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (variants.length > 1)
                LabeledDropdown<CardVariant>(
                  key: const ValueKey('add-variant'),
                  label: 'Variant',
                  value: _variant,
                  // Names only (user, 0.18.6: no counts here).
                  items: [for (final v in variants) DropdownMenuItem(value: v, child: Text(v.label))],
                  onChanged: (v) => setState(() => _variant = v),
                ),
              QuantityRow(label: 'How many', quantity: _quantity, onChanged: (q) => setState(() => _quantity = q)),
              TargetField(
                key: const ValueKey('add-to'),
                entries: [for (final c in collections) dropdownEntry(context, c.id, c.name, where.holds(c.id))],
                collections: all,
                value: to?.id,
                onChanged: fixed ? null : (t) => setState(() => _to = t),
              ),
              if (to != null)
                AfterBox(
                  title: variants.length > 1 ? 'After (${_variant.label})' : 'After',
                  rows: [
                    (
                      to.nameIn(where),
                      to.countIn(where, _variant),
                      to.countIn(where, _variant) + _quantity,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: to == null
              ? null
              : () => Navigator.pop(context, AddChoice(variant: _variant, quantity: _quantity, to: to)),
          child: const Text('Add'),
        ),
      ],
    ));
  }
}

/// Asks with [askAdd], then adds as [addCardWithUndo]. True when added.
/// [card] is what TCGdex (or the phone) knows of the card.
Future<bool> addWithMessage(
  BuildContext context, {
  required CatalogCard card,
  required List<CardVariant> variants,
  required CardVariant variant,
  int? to,
}) async {
  final choice = await askAdd(
    context,
    card: card.ref,
    variants: variants,
    variant: variant,
    setName: card.setName,
    number: card.numberLabel,
    to: to,
  );
  if (choice == null || !context.mounted) return false;
  return await addCardWithUndo(context, card: card, variant: choice.variant, quantity: choice.quantity, to: choice.to) !=
      null;
}

/// Adds [quantity] × [card] to [to] (a new collection is made first) after the Add dialog: asks
/// once more with "Confirm before adding or moving", then says "Added Pikachu ×2 to
/// Trades", with Undo unless "Offer Undo" is off (user,
/// 0.18.8). A note written before the card was owned ([noteDraftsProvider]) is
/// saved with it; Undo hands it back to the page. Returns the collection, or null when cancelled or failed.
Future<Collection?> addCardWithUndo(
  BuildContext context, {
  required CatalogCard card,
  required CardVariant variant,
  required int quantity,
  required Target to,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings = container.read(settingsProvider);
  final messages = container.read(messagesProvider.notifier);
  Future<Collection?> collection(int? id) async =>
      (await container.read(collectionsProvider.future)).where((c) => c.id == id).firstOrNull;
  if (settings.confirmAddMove) {
    final where = to.newName != null
        ? 'the new collection ${to.newName}'
        : (await collection(to.id))?.name ?? 'the collection';
    final question = 'Add ${card.ref.name} (${variant.label}) ×$quantity to $where?';
    if (!context.mounted || !await confirmAction(context, question, 'Add')) return null;
  }
  final repo = container.read(collectionRepositoryProvider);
  late final int id;
  final DateTime? lastAdded;
  void refresh() {
    container.invalidate(collectionsProvider);
    container.invalidate(allOwnedCardsProvider);
    container.invalidate(collectionCardsProvider(id));
    container.invalidate(cardNoteProvider(card.ref.key));
  }

  try {
    id = await to.resolve(container);
    lastAdded = await repo.addCard(id, card, variant, quantity: quantity);
    container.read(lastPicksProvider).addTo = id;
    container.read(tourProvider.notifier).added(true);
  } catch (e) {
    messages.show('Could not add: $e');
    return null;
  }
  final key = card.ref.key;
  if (container.read(noteDraftsProvider)[key] case final draft?) {
    try {
      if (await repo.note(key) == null) await repo.saveNote(key, draft);
    } catch (e) {
      messages.show('Card added, but not its note: $e');
    }
    refresh();
    // The page shows the draft until it has the saved one: no flicker.
    await container.read(cardNoteProvider(key).future);
    container.read(noteDraftsProvider.notifier).set(key, '');
  } else {
    refresh();
  }
  final target = await collection(id);
  final text = addedMessage(quantity, card.ref.name, to: target);
  if (settings.offerUndo) {
    messages.showUndo(
      text,
      onUndo: () async {
        final notes = await repo.takeBack(id, card.ref, variant, quantity, lastAdded: lastAdded);
        if (notes[key] case final note?) container.read(noteDraftsProvider.notifier).set(key, note);
        container.read(tourProvider.notifier).added(false);
        refresh();
      },
    );
  } else {
    messages.show(text);
  }
  return target;
}
