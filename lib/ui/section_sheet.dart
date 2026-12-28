import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/app_settings.dart';
import 'card_detail_screen.dart';
import 'tour/tour.dart';

/// Which sections every card page (and the scan result) shows, and in what
/// order. Not dimmed, as Display options: the page above
/// it shows each change.
Future<void> showSectionSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  barrierColor: Colors.transparent,
  constraints: BoxConstraints(
    maxWidth: 640,
    // Some of the page stays in sight, and room to tap it away.
    maxHeight: MediaQuery.sizeOf(context).height * 0.7,
  ),
  builder: (_) => const _SectionSheet(),
);

/// At the end of the sections (user's pick P3: the title bar keeps ‹ › where
/// they were). Says how many are hidden, so it is clear where they went.
class EditSectionsButton extends ConsumerWidget {
  const EditSectionsButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(settingsProvider.select((s) => s.hiddenSections));
    final hidden = CardSection.values.where((s) => names.contains(s.name)).length;
    return Center(
      child: TourBlock(child: TextButton.icon(
        key: const ValueKey('edit-sections'),
        onPressed: () => showSectionSheet(context),
        icon: const Icon(Icons.tune),
        label: Text(hidden == 0 ? 'Edit sections' : 'Edit sections ($hidden hidden)'),
      )),
    );
  }
}

class _SectionSheet extends ConsumerWidget {
  const _SectionSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final sections = CardSection.ordered(settings);
    // From the settings as they are now: a second tap before the next frame
    // would otherwise start from the old ones and lose the first.
    void update(AppSettings Function(AppSettings now) change) =>
        ref.read(settingsProvider.notifier).update(change(ref.read(settingsProvider)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('Sections', style: Theme.of(context).textTheme.titleSmall),
        ),
        Flexible(
          child: ReorderableListView(
            shrinkWrap: true,
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(bottom: 8),
            onReorderItem: (from, to) {
              final next = [...sections];
              next.insert(to, next.removeAt(from));
              update((now) => now.copyWith(sectionOrder: [for (final s in next) s.name]));
            },
            children: [
              for (final (i, s) in sections.indexed)
                _SectionRow(
                  key: ValueKey('section-row-${s.name}'),
                  section: s,
                  index: i,
                  shown: !settings.hiddenSections.contains(s.name),
                  onShown: (on) => update(
                    (now) => now.copyWith(
                      hiddenSections: {
                        for (final h in now.hiddenSections)
                          if (h != s.name) h,
                        if (!on) s.name,
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// ⋮⋮ drags it, as Home's collections; a tap anywhere else shows or hides it.
class _SectionRow extends StatelessWidget {
  const _SectionRow({super.key, required this.section, required this.index, required this.shown, required this.onShown});

  final CardSection section;
  final int index;
  final bool shown;
  final ValueChanged<bool> onShown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    return InkWell(
      // The switch says it all to a screen reader.
      excludeFromSemantics: true,
      onTap: () => onShown(!shown),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                label: 'Move ${section.title}',
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                  child: Icon(Icons.drag_indicator, key: ValueKey('drag-${section.name}'), color: muted),
                ),
              ),
            ),
            Icon(section.icon, size: 22, color: shown ? scheme.primary : muted),
            const SizedBox(width: 12),
            Expanded(
              child: ExcludeSemantics(
                child: Text(
                  section.title,
                  style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: shown ? null : muted),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 16),
              child: MergeSemantics(
                child: Semantics(
                  label: section.title,
                  child: Switch(key: ValueKey('show-${section.name}'), value: shown, onChanged: onShown),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
