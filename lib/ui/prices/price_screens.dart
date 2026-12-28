import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../prices/price_models.dart';
import '../../prices/price_providers.dart';
import '../../prices/price_service.dart';
import '../../providers.dart';
import '../card_detail_screen.dart';
import '../widgets/card_image.dart';
import 'price_chart.dart';

const _sourceNote =
    'Cardmarket trend prices (EUR) from TCGdex, converted with the European '
    'Central Bank rate of each day. Updated when you open a collection, '
    'at most once a day; pull down or tap refresh to update now.';

/// A collection's value over time and its most valuable cards.
class CollectionValueScreen extends ConsumerWidget {
  const CollectionValueScreen({super.key, required this.collectionId});

  final int collectionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(collectionsProvider).value?.where((c) => c.id == collectionId).firstOrNull?.name;
    final cards = ref.watch(collectionCardsProvider(collectionId)).value ?? const [];
    final prices = ref.watch(collectionPricesProvider(collectionId)).value ?? const {};
    final history = ref.watch(valueHistoryProvider(collectionId)).value ?? const [];
    final money = ref.watch(moneyProvider);
    final text = Theme.of(context).textTheme;
    final summary = valueOf(cards, prices);

    // Today's point is the live value (quantities may have changed since the
    // last snapshot).
    final today = DateTime.parse(dayKey(DateTime.now()));
    final points = [
      for (final p in history)
        if (p.day != today) (day: p.day, value: money.convert(p.eur, on: p.day)),
      (day: today, value: money.convert(summary.eur)),
    ];
    final top = [
      for (final c in cards)
        if (priceOf(c, prices) != null) (card: c, total: priceOf(c, prices)! * c.quantity),
    ]..sort((a, b) => b.total.compareTo(a.total));

    return Scaffold(
      appBar: AppBar(title: Text(name == null ? 'Value' : '$name value')),
      body: RefreshIndicator(
        onRefresh: () => ref.read(priceRefreshProvider(collectionId).notifier).refresh(force: true),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(money.format(summary.eur)!, style: text.headlineMedium),
            Text(
              '${summary.priced} card${summary.priced == 1 ? '' : 's'} priced'
              '${summary.unpriced == 0 ? '' : ', ${summary.unpriced} without price'}',
            ),
            const SizedBox(height: 16),
            PriceChart(points: points, format: money.formatConverted),
            const SizedBox(height: 24),
            if (top.isNotEmpty) Text('Most valuable', style: text.titleMedium),
            for (final t in top.take(10))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: SizedBox(width: 40, child: CardImage(card: t.card.ref, face: CardFace.ofOwned(t.card), cacheWidth: 120)),
                title: Text(t.card.ref.name),
                subtitle: Text(
                  '${t.card.setName} · ${t.card.numberLabel} · ${t.card.variant.label}'
                  '${t.card.quantity > 1 ? ' · ×${t.card.quantity}' : ''}',
                ),
                trailing: Text(money.format(t.total)!),
                onTap: () => openCardPage(context, t.card),
              ),
            const SizedBox(height: 16),
            Text(_sourceNote, style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
