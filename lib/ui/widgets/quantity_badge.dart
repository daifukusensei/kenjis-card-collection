import 'package:material_ui/material_ui.dart';

/// The "×n" pill on a card picture: copies owned.
class QuantityBadge extends StatelessWidget {
  const QuantityBadge(this.quantity, {super.key});

  final int quantity;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text('×$quantity', style: TextStyle(color: scheme.onPrimary, fontSize: 12)),
      ),
    );
  }
}
