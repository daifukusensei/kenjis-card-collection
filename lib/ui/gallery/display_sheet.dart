import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import '../../providers.dart';
import '../collection_screen.dart';
import '../tour/tour.dart';
import 'minimize.dart';

typedef SaveDisplay = Future<void> Function({GalleryView? view, CardSort? sort, BinderLayout? binder, Display? display});

/// How a collection is shown, all in one place: the view, then that
/// view's own choices. Not dimmed: the cards above it show each change.
/// [pinched]: Grid's cards across after a pinch to none of its sizes.
Future<void> showDisplaySheet(
  BuildContext context, {
  required int collectionId,
  required ValueNotifier<int?> pinched,
  required SaveDisplay save,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  barrierColor: Colors.transparent,
  constraints: BoxConstraints(
    maxWidth: 640,
    // Some of the cards stay in sight, and room to tap it away.
    maxHeight: MediaQuery.sizeOf(context).height * 0.7,
  ),
  builder: (_) => _DisplaySheet(collectionId: collectionId, pinched: pinched, save: save),
);

class _DisplaySheet extends ConsumerStatefulWidget {
  const _DisplaySheet({required this.collectionId, required this.pinched, required this.save});

  final int collectionId;
  final ValueNotifier<int?> pinched;
  final SaveDisplay save;

  @override
  ConsumerState<_DisplaySheet> createState() => _DisplaySheetState();
}

class _DisplaySheetState extends ConsumerState<_DisplaySheet> {
  /// Ahead of the saved one: a second tap before the first is saved would
  /// otherwise start from the old choices and lose the first.
  Display? _display;

  void _change(Display Function(Display now) change) {
    final now = _display ?? ref.read(collectionsProvider).value!.firstWhere((c) => c.id == widget.collectionId).display;
    final next = change(now);
    setState(() => _display = next);
    widget.save(display: next);
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(collectionsProvider).value?.where((c) => c.id == widget.collectionId).firstOrNull;
    if (c == null) return const SizedBox.shrink();
    final display = _display ?? c.display, view = c.view, shown = display.shown(view);
    final badges = view == GalleryView.grid || view == GalleryView.binder;
    final table = view == GalleryView.list && display.listSize == ListSize.details;
    return TourTarget(TourSpot.displaySheet, child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _section('View: ${view.label}', [
            SizedBox(
              width: double.infinity,
              child: TourTarget(TourSpot.views, child: SegmentedButton<GalleryView>(
                showSelectedIcon: false,
                segments: [
                  for (final v in GalleryView.values)
                    ButtonSegment(value: v, icon: Icon(CollectionScreen.viewIcons[v], semanticLabel: v.label), tooltip: v.label),
                ],
                selected: {view},
                onSelectionChanged: (s) {
                  ref.read(tourProvider.notifier).viewPicked();
                  widget.save(view: s.single);
                },
              )),
            ),
          ]),
          GlideSize(
            child: SwapFade(
              child: Column(
                key: ValueKey(view),
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (view == GalleryView.list)
                    _section('Size', [
                      for (final s in ListSize.values)
                        _choice(s.label, s == display.listSize, () => _change((now) => now.copyWith(listSize: s))),
                    ]),
                  if (view == GalleryView.grid)
                    ValueListenableBuilder(
                      valueListenable: widget.pinched,
                      builder: (_, pinched, _) => _section('Size', [
                        for (final s in GridSize.values)
                          _choice(s.label, pinched == null && s == display.gridSize, () {
                            // Back from a pinch to the saved size; Grid lets go of the
                            // pinch itself once a new one is saved.
                            if (s == display.gridSize) widget.pinched.value = null;
                            _change((now) => now.copyWith(gridSize: s));
                          }),
                      ]),
                    ),
                  if (view == GalleryView.binder)
                    _section('Cards per page', [
                      for (final b in BinderLayout.values)
                        _choice(
                          '${b.perPage} (${b.columns}×${b.rows})',
                          b == c.binderLayout,
                          () => widget.save(binder: b),
                        ),
                    ]),
                  _section('Show', [
                    for (final d in CardDetail.of(view))
                      // The table has no room for a rarity column.
                      if (!table || d != CardDetail.rarity)
                        FilterChip(
                          label: Text(switch (d) {
                            CardDetail.variant when badges || table => 'Copies',
                            CardDetail.set when table => 'Number',
                            _ => d.label,
                          }),
                          selected: shown.contains(d),
                          onSelected: (_) => _change((now) => now.toggle(view, d)),
                        ),
                  ]),
                ],
              ),
            ),
          ),
          // Not alphabetical (user, 0.20.0): Sort keeps its order.
          GlideSize(
            child: _section('Sort', [
              for (final s in CardSort.values) _choice(s.label, s == c.sort, () => widget.save(sort: s)),
            ]),
          ),
        ],
      ),
    ));
  }

  Widget _section(String title, List<Widget> choices) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        SizedBox(width: double.infinity, child: Wrap(spacing: 8, children: choices)),
      ],
    ),
  );

  Widget _choice(String label, bool on, VoidCallback pick) =>
      ChoiceChip(label: Text(label), selected: on, onSelected: (_) => pick());
}
