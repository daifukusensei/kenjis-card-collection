import 'dart:convert';

import 'models.dart';

/// What a view can show besides the cards' pictures.
enum CardDetail {
  name('Name'),
  set('Set and number'),
  rarity('Rarity'),
  variant('Variant and copies'),
  price('Price'),

  /// "1 of 16" with ‹ ›.
  page('Page number');

  const CardDetail(this.label);
  final String label;

  /// What [view] offers. List always has the name: without it a row says
  /// nothing.
  static Set<CardDetail> of(GalleryView view) => switch (view) {
    GalleryView.grid => const {variant, price},
    GalleryView.binder => const {variant, price, page},
    GalleryView.list => const {set, rarity, variant, price},
    GalleryView.single || GalleryView.coverFlow => const {name, set, rarity, variant, price, page},
  };
}

/// List's rows; [picture] is the picture's width.
enum ListSize {
  details('Details', 28),
  small('Small', 40),
  medium('Medium', 64),
  large('Large', 96),
  extraLarge('Extra large', 128);

  const ListSize(this.label, this.picture);
  final String label;
  final double picture;
}

/// Grid's cards: as many across as fit at [tile] wide, so a turned phone keeps
/// their size. 5, 4, 3 and 2 on a 411 dp phone.
enum GridSize {
  small('Small', 80, 10),
  medium('Medium', 100, 8),
  large('Large', 133, 8),
  extraLarge('Extra large', 200, 8);

  const GridSize(this.label, this.tile, this.most);
  final String label;
  final double tile;
  final int most;

  int columns(double width) => (width / tile).floor().clamp(2, most);
}

/// How one collection's views look: each view keeps its own choices (user).
/// Stored as JSON with only what was changed.
class Display {
  const Display({this.listSize = ListSize.medium, this.gridSize = GridSize.medium, this._shown = const {}});

  /// Nothing but the cards in every view: what Minimize was (until 0.38.1).
  static final minimized = Display(shown: {for (final v in GalleryView.values) v: const {}});

  final ListSize listSize;
  final GridSize gridSize;
  final Map<GalleryView, Set<CardDetail>> _shown;

  /// What [view] shows; everything until changed. Empty: only the cards.
  Set<CardDetail> shown(GalleryView view) => _shown[view] ?? CardDetail.of(view);

  Display copyWith({ListSize? listSize, GridSize? gridSize}) =>
      Display(listSize: listSize ?? this.listSize, gridSize: gridSize ?? this.gridSize, shown: _shown);

  Display withShown(GalleryView view, Set<CardDetail> details) =>
      Display(listSize: listSize, gridSize: gridSize, shown: {..._shown, view: details});

  Display toggle(GalleryView view, CardDetail detail) {
    final now = shown(view);
    return withShown(view, now.contains(detail) ? ({...now}..remove(detail)) : {...now, detail});
  }

  Map<String, Object?> toJson() => {
    'listSize': listSize.name,
    'gridSize': gridSize.name,
    'shown': {
      for (final MapEntry(key: view, value: details) in _shown.entries) view.name: [for (final d in details) d.name],
    },
  };

  String encode() => jsonEncode(toJson());

  /// Unknown names (a newer version's backup) are skipped, never an error.
  factory Display.fromJson(Object? json) {
    if (json is! Map) return const Display();
    final shown = json['shown'];
    return Display(
      listSize: ListSize.values.asNameMap()[json['listSize']] ?? ListSize.medium,
      gridSize: GridSize.values.asNameMap()[json['gridSize']] ?? GridSize.medium,
      shown: {
        if (shown is Map)
          for (final view in GalleryView.values)
            if (shown[view.name] case final List<Object?> names)
              view: {
                for (final d in CardDetail.of(view))
                  if (names.contains(d.name)) d,
              },
      },
    );
  }

  factory Display.decode(String? text) {
    if (text == null) return const Display();
    try {
      return Display.fromJson(jsonDecode(text));
    } on FormatException {
      return const Display();
    }
  }
}
