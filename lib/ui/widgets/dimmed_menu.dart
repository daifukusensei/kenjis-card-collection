import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// A [MenuAnchor] whose page dims behind the open menu, as behind a dialog
/// (user, 0.19.6): black 54 %, a tap on it closes the menu and goes no
/// further, and so does Back (0.19.10). When the page closes some other way,
/// menu and dim go at once (0.19.7).
/// For popups of details; a list of choices is a plain [PopupMenuButton]
/// (0.36.0). [builder] gets the controller and the function that opens it.
class DimmedMenuAnchor extends StatefulWidget {
  const DimmedMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.builder,
    this.dimKey,
    this.alignmentOffset = const Offset(0, 4),
  });

  final List<Widget> menuChildren;
  final Widget Function(BuildContext context, MenuController menu, VoidCallback open) builder;

  /// Key of the dim, for tests.
  final Key? dimKey;
  final Offset alignmentOffset;

  @override
  State<DimmedMenuAnchor> createState() => _DimmedMenuAnchorState();
}

class _DimmedMenuAnchorState extends State<DimmedMenuAnchor> with SingleTickerProviderStateMixin {
  final _menu = MenuController();
  final _dim = OverlayPortalController();

  /// Given to the anchor so opening the menu leaves focus where it is:
  /// without one, MenuAnchor moves focus into the menu. It can't take focus
  /// itself either.
  final _button = FocusNode(canRequestFocus: false, skipTraversal: true);

  /// The dim's fade, as quick as a dialog's barrier.
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 150));

  /// The page's route animation: when the page starts closing, the menu and
  /// dim go at once (user, 0.19.6: they stayed until the page had gone).
  Animation<double>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route != _route) {
      _route?.removeStatusListener(_routeChanged);
      _route = route?..addStatusListener(_routeChanged);
    }
  }

  void _routeChanged(AnimationStatus status) {
    if (status != AnimationStatus.reverse) return;
    _menu.close();
    _fade.value = 0;
    if (_dim.isShowing) _dim.hide();
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_routeChanged);
    _button.dispose();
    _fade.dispose();
    super.dispose();
  }

  /// The dim is up (menu open): Back closes the menu
  /// and stays on the page, as on a dialog (user, 0.19.10).
  bool _up = false;

  void _setUp(bool up) {
    if (_up == up || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _setUp(up));
      return;
    }
    setState(() => _up = up);
  }

  void _open() {
    _setUp(true);
    // Shown first, so the menu (shown next) lies above it.
    _dim.show();
    _fade.forward();
    _menu.open();
  }

  void _closed() {
    _setUp(false);
    _fade.reverse().whenComplete(() {
      if (mounted && _fade.isDismissed && !_menu.isOpen) _dim.hide();
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_up,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _menu.close();
    },
    child: _anchor(),
  );

  Widget _anchor() => OverlayPortal(
    controller: _dim,
    overlayChildBuilder: (context) => Positioned.fill(
      child: FadeTransition(
        opacity: _fade,
        child: GestureDetector(
          key: widget.dimKey,
          behavior: HitTestBehavior.opaque,
          onTap: _menu.close,
          child: const ColoredBox(color: Colors.black54),
        ),
      ),
    ),
    child: MenuAnchor(
      controller: _menu,
      childFocusNode: _button,
      onClose: _closed,
      alignmentOffset: widget.alignmentOffset,
      menuChildren: widget.menuChildren,
      builder: (context, menu, _) => widget.builder(context, menu, _open),
    ),
  );
}
