import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../settings/app_settings.dart';

/// How far the first-run tour is.
enum TourPhase {
  /// Part 1: a collection, then a card in it.
  add,

  /// Part 2, after "Show me": Display options…
  look,

  /// …then selecting a card, and what can be done with it.
  select,

  /// "You're all set".
  end,
}

/// What the tour remembers. Which step shows follows from this and from the
/// page that is open ([TourSpot]s on it), so Back or a restart of the app
/// never leaves it on a step that isn't there.
class Tour {
  const Tour({this.phase = TourPhase.add, this.repeat = false, this.looked = false, this.added = false, this.sheet = false});

  final TourPhase phase;

  /// From Settings with collections already there: part 1 starts at "Open".
  final bool repeat;

  /// The picture was seen full screen, or Add was tapped without.
  final bool looked;

  /// A card was added during the tour.
  final bool added;

  /// A view was picked in Display options: its tip has done its job.
  final bool sheet;

  Tour copyWith({TourPhase? phase, bool? looked, bool? added, bool? sheet}) => Tour(
    phase: phase ?? this.phase,
    repeat: repeat,
    looked: looked ?? this.looked,
    added: added ?? this.added,
    sheet: sheet ?? this.sheet,
  );

  static const _done = 'done';

  static String encode(Tour? t) => t == null
      ? _done
      : [t.phase.name, if (t.repeat) 'repeat', if (t.looked) 'looked', if (t.added) 'added', if (t.sheet) 'sheet'].join(',');

  /// The tour at launch: where it was left; never taken, it starts only on a
  /// phone without collections (user).
  static Tour? atLaunch(String? saved, {required bool noCollections}) {
    if (saved == null) return noCollections ? const Tour() : null;
    final parts = saved.split(',');
    final phase = TourPhase.values.where((p) => p.name == parts.first).firstOrNull;
    if (phase == null) return null;
    return Tour(
      phase: phase,
      repeat: parts.contains('repeat'),
      looked: parts.contains('looked'),
      added: parts.contains('added'),
      sheet: parts.contains('sheet'),
    );
  }
}

/// Set in `main` before the first frame; null: no tour.
final initialTourProvider = Provider<Tour?>((_) => null);

/// The running tour; null when there is none.
final tourProvider = NotifierProvider<TourNotifier, Tour?>(TourNotifier.new);

class TourNotifier extends Notifier<Tour?> {
  @override
  Tour? build() {
    final initial = ref.watch(initialTourProvider);
    // Kept from the start: with its first collection made, a phone no longer
    // looks like one that needs the tour.
    if (initial != null) _save(initial);
    return initial;
  }

  /// Counts the taps the tour ignored: the tip answers with a pulse.
  final ignored = ValueNotifier<int>(0);

  void _set(Tour? next) {
    if (Tour.encode(next) == Tour.encode(state)) return;
    state = next;
    _save(next);
  }

  // Not worth an error: at worst the tour starts over next time.
  void _save(Tour? tour) => ref.read(settingsRepositoryProvider).saveTour(Tour.encode(tour)).ignore();

  void start({required bool repeat}) => _set(Tour(repeat: repeat));

  /// Skip, or Done.
  void finish() => _set(null);

  void goTo(TourPhase phase) => _set(state?.copyWith(phase: phase, sheet: false));

  void looked() => _set(state?.copyWith(looked: true));

  void viewPicked() => _set(state?.copyWith(sheet: true));

  /// A card was added, or that was undone.
  void added(bool added) => _set(state?.copyWith(added: added));
}

/// What the tour points at, or looks for to know which page is open.
enum TourSpot {
  newCollection,
  collectionRow,
  find,
  scan,
  emptyCollection,
  displayOptions,
  displaySheet,
  views,
  card,
  remove,
  moveOrCopy,
  shutter,
  scanFrame,
  findField,
  findHint,
  searchByName,
  picture,
  matchStrip,
  add,
  fullScreen,
  addDialog,

  /// "Added …" with its Undo: always tappable.
  message,
}

/// Marks [child] as [spot] for the tour; draws nothing. Null: not now.
class TourTarget extends StatefulWidget {
  const TourTarget(this.spot, {super.key, this.when, required this.child});

  final TourSpot? spot;

  /// Asked each time the tour looks; false: as if it weren't there.
  final bool Function()? when;
  final Widget child;

  @override
  State<TourTarget> createState() => TourTargetState();
}

class TourTargetState extends State<TourTarget> {
  /// Every one on screen or built beside it.
  static final all = <TourTargetState>{};

  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void activate() {
    super.activate();
    all.add(this);
  }

  @override
  void initState() {
    super.initState();
    all.add(this);
  }

  @override
  void deactivate() {
    all.remove(this);
    super.deactivate();
  }

  TourSpot? get spot => widget.spot;

  /// On the page (or dialog) on top, and laid out for real: not a page's
  /// first, unseen frame, nor a copy flying between two pages (outside any
  /// page, as only the messages are).
  bool get here {
    if (spot == null) return false;
    final route = _route;
    final onTop = route == null ? spot == TourSpot.message : route.isCurrent && !route.offstage;
    return onTop && (widget.when?.call() ?? true);
  }

  /// Its page has stopped moving.
  bool get settled =>
      (_route?.animation?.isCompleted ?? true) && (_route?.secondaryAnimation?.isDismissed ?? true);

  /// Where it is on the screen; null before it is laid out.
  Rect? get rect {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ignores taps on [child] while a tour runs: it leads away from it, on a
/// page the tour otherwise leaves free.
class TourBlock extends ConsumerWidget {
  const TourBlock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(tourProvider.select((t) => t != null));
    return Listener(
      onPointerDown: on ? (_) => ref.read(tourProvider.notifier).ignored.value++ : null,
      child: AbsorbPointer(absorbing: on, child: child),
    );
  }
}
