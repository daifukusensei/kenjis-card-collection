import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tour/tour.dart';

/// A short notice, with an Undo when [onUndo] is set.
class AppMessage {
  const AppMessage(this.text, {this.onUndo});

  final String text;

  /// May run after the widget that removed the item is gone, so it must not
  /// use that widget's ref.
  final Future<void> Function()? onUndo;
}

/// The messages to show, first one on screen.
final messagesProvider = NotifierProvider<Messages, List<AppMessage>>(Messages.new);

/// Queue of messages. Each removal keeps its own Undo, in the order of the
/// removals (user); plain notices never wait behind them and replace each other.
class Messages extends Notifier<List<AppMessage>> {
  @override
  List<AppMessage> build() => const [];

  /// A plain notice: shown at once, or right after the Undo on screen.
  void show(String text) {
    final undos = [
      for (final m in state)
        if (m.onUndo != null) m,
    ];
    final first = state.isNotEmpty && state.first.onUndo != null ? 1 : 0;
    state = [...undos.take(first), AppMessage(text), ...undos.skip(first)];
  }

  /// "Removed [name]" with an Undo button. Takes the place of a notice on
  /// screen, waits for earlier removals.
  void showRemoved(String name, {required Future<void> Function() onUndo}) =>
      showUndo('Removed $name', onUndo: onUndo);

  /// [text] with an Undo button, queued like [showRemoved] (a move or copy).
  void showUndo(String text, {required Future<void> Function() onUndo}) {
    final noticeShowing = state.isNotEmpty && state.first.onUndo == null;
    state = [...state.skip(noticeShowing ? 1 : 0), AppMessage(text, onUndo: onUndo)];
  }

  /// False when it was gone already.
  bool dismiss(AppMessage message) {
    if (!state.contains(message)) return false;
    state = [
      for (final m in state)
        if (!identical(m, message)) m,
    ];
    return true;
  }

  Future<void> undo(AppMessage message) async {
    // A second tap must not restore twice: that would add the copies again.
    if (!dismiss(message)) return;
    try {
      await message.onUndo!();
    } catch (e) {
      // For example a card whose collection was removed after it.
      show('Could not undo: $e');
    }
  }
}

/// Counts the open menus and dialogs. The app bar's menus open right where
/// messages sit, so messages step aside for them; must be one of the
/// Navigator's observers.
class PopupWatcher extends NavigatorObserver {
  final open = ValueNotifier<int>(0);

  void _count(Route<dynamic>? route, int by) {
    if (route is PopupRoute) open.value += by;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, 1);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, -1);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, -1);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _count(oldRoute, -1);
    _count(newRoute, 1);
  }
}

final popupWatcherProvider = Provider<PopupWatcher>((_) => PopupWatcher());

/// Draws the current message over the whole app, just below the title bar:
/// the same place on every screen, clear of the controls at the bottom (user's
/// pick of three placements). A SnackBar can only sit at the bottom.
class MessageHost extends ConsumerWidget {
  const MessageHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = ref.watch(messagesProvider).firstOrNull;
    final toolbar = Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight;
    return Stack(
      // The app keeps the tight size it has without this Stack.
      children: [
        Positioned.fill(child: child),
        if (message != null)
          ValueListenableBuilder(
            valueListenable: ref.watch(popupWatcherProvider).open,
            // Back with its full time once the menu or dialog closes.
            builder: (_, popups, bar) => popups > 0 ? const SizedBox.shrink() : bar!,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                MediaQuery.paddingOf(context).top + toolbar,
                12,
                0,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1, // else it would lie over the whole screen
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: TourTarget(TourSpot.message, child: _MessageBar(key: ObjectKey(message), message: message)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MessageBar extends ConsumerStatefulWidget {
  const _MessageBar({super.key, required this.message});

  final AppMessage message;

  @override
  ConsumerState<_MessageBar> createState() => _MessageBarState();
}

class _MessageBarState extends ConsumerState<_MessageBar> {
  /// Counts from when the message appears, not while it waits.
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(messageDuration, _dismiss);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _dismiss() => ref.read(messagesProvider.notifier).dismiss(widget.message);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = widget.message;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, -12 * (1 - t)), child: child),
      ),
      child: Dismissible(
        key: ObjectKey(message),
        direction: DismissDirection.up,
        onDismissed: (_) => _dismiss(),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Material(
            color: scheme.inverseSurface,
            elevation: 6,
            // The outline keeps it visible on the black card view in light mode.
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Text(
                        message.text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium!.copyWith(color: scheme.onInverseSurface),
                      ),
                    ),
                  ),
                  if (message.onUndo != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: TextButton(
                        style: TextButton.styleFrom(foregroundColor: scheme.inversePrimary),
                        onPressed: () => ref.read(messagesProvider.notifier).undo(message),
                        child: const Text('Undo'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How long each message stays on screen (user, 0.7.1: it goes away by itself).
const messageDuration = Duration(seconds: 4);
