import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import 'add_dialog.dart';

/// The confirm step (never skipped) of the scan result: the
/// Add dialog of the card page ([askAdd]): variant (the page's picked at
/// first), how many and where (user, 0.43.1: the same everywhere).

/// "Quantity  − n +".
class QuantityRow extends StatelessWidget {
  const QuantityRow({super.key, required this.label, required this.quantity, required this.onChanged, this.max});

  final String label;
  final int quantity;
  final ValueChanged<int> onChanged;
  final int? max;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        // Wraps rather than overflows with a large text size.
        Expanded(child: Text(label, style: text.titleSmall)),
        IconButton(
          tooltip: 'One less',
          onPressed: quantity > 1 ? () => onChanged(quantity - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        Text('$quantity', style: text.titleMedium),
        IconButton(
          tooltip: 'One more',
          onPressed: max == null || quantity < max! ? () => onChanged(quantity + 1) : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}

/// The add button of the scan result: "Add" (no "…", user 0.23.1) asks which variant, how
/// many and where ([askAdd], [variant] and [to] picked at first), then
/// [addCardWithUndo], which shows the message. Calls [onAdded] once the card
/// is saved.
class AddButton extends ConsumerStatefulWidget {
  const AddButton({
    super.key,
    required this.card,
    required this.variant,
    required this.onAdded,
    this.variants,
    this.label = 'Add',
    this.beforeAdd,
    this.to,
  });

  final CatalogCard card;
  final CardVariant variant;

  /// The page's, when it knows more than [card]'s: an owned one TCGdex
  /// doesn't list.
  final List<CardVariant>? variants;
  final void Function(int quantity, Collection collection) onAdded;
  final String label;

  /// The collection scanned from; null from Home.
  final int? to;

  /// Awaited before asking: the scan result lets a sliding page land, so
  /// the card asked about is the one that landed ([card] as rebuilt by
  /// then).
  final Future<void> Function()? beforeAdd;

  @override
  ConsumerState<AddButton> createState() => _AddButtonState();
}

class _AddButtonState extends ConsumerState<AddButton> {
  bool _saving = false;

  Future<void> _add() async {
    await widget.beforeAdd?.call();
    if (!mounted) return;
    final choice = await askAdd(
      context,
      card: widget.card.ref,
      variants: widget.variants ?? widget.card.variants,
      variant: widget.variant,
      setName: widget.card.setName,
      number: widget.card.numberLabel,
      to: widget.to,
    );
    if (choice == null || !mounted) return;
    setState(() => _saving = true);
    try {
      // Confirm, message and Undo as everywhere (user, 0.18.8).
      final target = await addCardWithUndo(
        context,
        card: widget.card,
        variant: choice.variant,
        quantity: choice.quantity,
        to: choice.to,
      );
      if (target != null) widget.onAdded(choice.quantity, target);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Wraps onto two lines rather than being cut off (user, 0.14.0 on a
    // portrait phone).
    // Always filled, in a collection too (user, 0.17.4: the same everywhere).
    return FilledButton.icon(
      onPressed: _saving ? null : _add,
      icon: const Icon(Icons.library_add),
      label: Text(widget.label, textAlign: TextAlign.center),
    );
  }
}

/// "Added Pikachu ×2", plus " to Trades" with [to] (the collection picked).
String addedMessage(int quantity, String name, {Collection? to}) =>
    'Added $name ×$quantity${to == null ? '' : ' to ${to.name}'}';
