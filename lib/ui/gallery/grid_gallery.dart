import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import 'card_tile.dart';
import 'minimize.dart';
import '../widgets/bottom_bar.dart';
import '../widgets/screen_bar.dart';

/// Flat grid, each card once with all its variants, as many cards across as
/// stay recognisable. Pinch to change the number of columns.
class GridGallery extends StatefulWidget {
  const GridGallery({super.key, required this.cards, this.selection, this.shown = const {CardDetail.variant, CardDetail.price}, this.size = GridSize.medium, this.pinched, this.onSize});

  final List<OwnedCard> cards;

  /// Touch and hold picks cards; none in search results.
  final CardSelection? selection;

  /// The cards' badges.
  final Set<CardDetail> shown;
  final GridSize size;

  /// Cards across after a pinch to none of the sizes; until a size is picked.
  final ValueNotifier<int?>? pinched;

  /// A pinch ended on one of the sizes.
  final ValueChanged<GridSize>? onSize;

  static const minColumns = 2;
  static const maxColumns = 8;

  @override
  State<GridGallery> createState() => _GridGalleryState();
}

/// Where the tiles of a [width] wide grid go, [columns] across.
class _GridGeometry {
  _GridGeometry(this.width, this.columns);

  final double width;
  final int columns;

  static const gap = 6.0;

  late final tile = (width - gap * (columns + 1)) / columns;
  late final row = tile * 88 / 63 + gap;

  Rect rect(int i, double scrolled) =>
      Rect.fromLTWH(gap + (i % columns) * (tile + gap), gap + (i ~/ columns) * row - scrolled, tile, row - gap);

  double height(int count) => gap + (count / columns).ceil() * row;
}

/// Tiles on their way to another number across: where each was on the screen
/// ([from], for those in view then; [before] places the others) and how far
/// the new grid is scrolled.
typedef _Glide = ({_GridGeometry before, double wasScrolled, Map<int, Rect> from, double scrolled});

class _GridGalleryState extends State<GridGallery> with SingleTickerProviderStateMixin {
  late final _glideTime = AnimationController(vsync: this, duration: MinimizeGlide.duration)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(() => _glide = null);
    });
  _Glide? _glide;

  /// Every tile keeps its picture as it moves between the grid and a glide.
  final _keys = <int, GlobalKey>{};

  /// The last layout, for [_change].
  Size _box = Size.zero;

  Rect _at(int i, _Glide glide, _GridGeometry to) => Rect.lerp(
    glide.from[i] ?? glide.before.rect(i, glide.wasScrolled),
    to.rect(i, glide.scrolled),
    MinimizeGlide.curve.transform(_glideTime.value),
  )!;

  /// After [set], tiles glide from where they are to the new number across,
  /// the top row's first card staying at the top (user, 0.39.2: they snapped).
  /// To be called while building or in a setState.
  void _change(VoidCallback set) {
    int across() => _columns ?? widget.size.columns(_box.width);
    final was = _GridGeometry(_box.width, _laidColumns);
    set();
    final to = _GridGeometry(_box.width, across());
    if (_box.isEmpty || to.columns == was.columns || !(_scroll.hasClients || _glide != null)) return;
    final old = _glide;
    final scrolled = old?.scrolled ?? _scroll.offset;
    final view = Offset.zero & _box;
    final from = {
      for (var i = 0; i < _cards.length; i++)
        if (old == null ? was.rect(i, scrolled) : _at(i, old, was) case final r when r.overlaps(view)) i: r,
    };
    // Scrolled past its padding, the top row's place in the new grid.
    final past = math.max(0.0, scrolled) / was.row;
    final first = past.floor() * was.columns;
    final end = math.max(0.0, to.height(_cards.length) + BottomBar.space - _box.height);
    final target = past == 0 ? 0.0 : ((first ~/ to.columns + past - past.floor()) * to.row).clamp(0.0, end);
    _glide = (before: was, wasScrolled: scrolled, from: from, scrolled: target);
    // The grid comes back after the glide, scrolled to there.
    final gone = _scroll;
    _scroll = ScrollController(initialScrollOffset: target);
    WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
    _laidColumns = to.columns;
    _glideTime.forward(from: 0);
  }

  late int? _columns = widget.pinched?.value;
  int _columnsAtPinchStart = 0;

  @override
  void initState() {
    super.initState();
    widget.pinched?.addListener(_repinched);
  }

  void _repinched() {
    if (_columns != widget.pinched!.value) setState(() => _change(() => _columns = widget.pinched!.value));
  }

  void _pinchEnd(double width) {
    final columns = _columns;
    if (columns == null) return;
    final size = GridSize.values.where((s) => s.columns(width) == columns).firstOrNull;
    if (size != null && size != widget.size && widget.onSize != null) {
      // [_columns] stays until the new size is saved and comes back.
      widget.onSize!(size);
    } else {
      widget.pinched?.value = size == widget.size ? null : columns;
      if (size == widget.size) setState(() => _columns = null);
    }
  }

  var _scroll = ScrollController();

  late List<CardGroup> _cards = groupByCard(widget.cards);

  @override
  void didUpdateWidget(GridGallery old) {
    super.didUpdateWidget(old);
    _cards = groupByCard(widget.cards);
    if (old.size == widget.size) return;
    // [_laidColumns] says what it was: [widget] is the new size already.
    _change(() => _columns = null);
    // The sheet may be listening: not while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.pinched?.value = null;
    });
  }

  /// The last layout's columns and row height (tile and gap), for [_show].
  int _laidColumns = 1;
  double _rowExtent = 0;

  @override
  void dispose() {
    widget.pinched?.removeListener(_repinched);
    _glideTime.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls to card [i], swiped to on its card page (user, 0.20.3).
  void _show(int i) {
    if (_rowExtent <= 0) return;
    revealInScroll(
      _scroll,
      start: 6 + (i ~/ _laidColumns) * _rowExtent,
      extent: _rowExtent - 6,
      covered: BottomBar.space,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final columns = _columns ?? widget.size.columns(box.maxWidth);
        const gap = _GridGeometry.gap;
        final grid = _GridGeometry(box.maxWidth, columns);
        // Turned mid-glide: straight to the new layout.
        if (_box != box.biggest) _glide = null;
        final glide = _glide;
        _box = box.biggest;
        _laidColumns = columns;
        _rowExtent = grid.row;
        Widget tile(int i, double width) => KeyedSubtree(
          key: _keys[i] ??= GlobalKey(),
          child: galleryTile(
            context,
            cards: _cards,
            i: i,
            cacheWidth: decodeWidth(context, width),
            selection: widget.selection,
            onShown: _show,
            shown: widget.shown,
          ),
        );
        return GestureDetector(
          onScaleStart: (_) => _columnsAtPinchStart = columns,
          onScaleUpdate: (d) {
            if (d.pointerCount < 2) return;
            final next = (_columnsAtPinchStart / d.scale).round().clamp(
              GridGallery.minColumns,
              math.max<int>(GridGallery.maxColumns, _columnsAtPinchStart),
            );
            if (next != columns) setState(() => _change(() => _columns = next));
          },
          onScaleEnd: (_) => _pinchEnd(box.maxWidth),
          child: glide != null
              ? _gliding(glide, grid, tile)
              : ScreenBar.endSpace(builder: (context, space) => GridView.builder(
                  controller: _scroll,
                  physics: ScreenBar.physics,
                  // The last row scrolls above the floating bar, or to the
                  // bottom while the bar is hidden.
                  padding: EdgeInsets.fromLTRB(gap, gap, gap, gap + space),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    childAspectRatio: 63 / 88,
                  ),
                  itemCount: _cards.length,
                  itemBuilder: (context, i) => tile(i, grid.tile),
                )),
        );
      },
    );
  }

  /// Every tile in view before or after, each on its way.
  Widget _gliding(_Glide glide, _GridGeometry to, Widget Function(int i, double width) tile) {
    final view = Offset.zero & _box;
    final tiles = {
      for (var i = 0; i < _cards.length; i++)
        if (to.rect(i, glide.scrolled).overlaps(view))
          i: tile(i, to.tile)
        else if (glide.from.containsKey(i))
          // Leaving: not decoded anew.
          i: tile(i, glide.before.tile),
    };
    return AnimatedBuilder(
      animation: _glideTime,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          for (final MapEntry(key: i, value: tile) in tiles.entries)
            Positioned.fromRect(rect: _at(i, glide, to), child: tile),
        ],
      ),
    );
  }
}
