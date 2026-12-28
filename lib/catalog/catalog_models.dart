/// Card data as the catalog (TCGdex) describes it. Pure Dart: no Flutter
/// imports, so parsing runs in host tests.
library;

import '../prices/price_models.dart';

/// Card print languages the app supports: English and Japanese.
enum CardLanguage {
  en('EN', 'English'),
  ja('JA', '日本語');

  const CardLanguage(this.code, this.label);

  /// Short label for chips.
  final String code;
  final String label;

  static CardLanguage fromName(String name) =>
      CardLanguage.values.firstWhere((l) => l.name == name);
}

/// Print variants. Ids are TCGdex's `variants` keys; they are stored as text
/// in the database, so new ones (e.g. Japanese Master Ball reverse holos) can
/// be added without a migration.
class CardVariant {
  const CardVariant(this.id, this.label);

  final String id;
  final String label;

  static const normal = CardVariant('normal', 'Normal');
  static const holo = CardVariant('holo', 'Holo');
  static const reverse = CardVariant('reverse', 'Reverse holo');
  static const firstEdition = CardVariant('firstEdition', '1st edition');
  static const wPromo = CardVariant('wPromo', 'W promo stamp');

  static const known = [normal, holo, reverse, firstEdition, wPromo];

  static CardVariant byId(String id) =>
      known.firstWhere((v) => v.id == id, orElse: () => CardVariant(id, id));

  @override
  bool operator ==(Object other) => other is CardVariant && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// What every view needs to identify and draw one card print, whether it comes
/// from a search result, the catalog, or the collection database.
class CardRef {
  const CardRef({
    required this.cardId,
    required this.language,
    required this.name,
    required this.localId,
    this.setId,
    this.imageBase,
  });

  /// TCGdex card id, e.g. `swsh3-136`, `SV4a-045`.
  final String cardId;
  final CardLanguage language;
  final String name;

  /// Collector number as printed (`136`, `045`, `TG01`).
  final String localId;
  final String? setId;

  /// TCGdex asset base URL without quality/extension; null when TCGdex has
  /// no image (most older Japanese prints).
  final String? imageBase;

  /// Unique across languages: the same id can exist in EN and JA.
  String get key => '${language.name}:$cardId';

  /// Set id from the card id when the API omitted it (`swsh3-136` → `swsh3`).
  String get effectiveSetId {
    if (setId != null) return setId!;
    final i = cardId.lastIndexOf('-');
    return i > 0 ? cardId.substring(0, i) : cardId;
  }

  String? get thumbUrl => imageBase == null ? null : '$imageBase/low.webp';
  String? get highUrl => imageBase == null ? null : '$imageBase/high.webp';
}

/// One search hit.
class CardBrief {
  const CardBrief(this.ref);

  final CardRef ref;

  factory CardBrief.fromTcgdex(Map<String, dynamic> j, CardLanguage lang) =>
      CardBrief(
        CardRef(
          cardId: j['id'] as String,
          language: lang,
          name: j['name'] as String,
          localId: j['localId'] as String,
          imageBase: j['image'] as String?,
        ),
      );
}

/// Full card from the catalog.
class CatalogCard {
  const CatalogCard({
    required this.ref,
    required this.setName,
    required this.variants,
    this.setOfficialCount,
    this.setTotalCount,
    this.rarity,
    this.illustrator,
    this.prices,
    this.text,
  });

  final CardRef ref;
  final String setName;

  /// Printed set size (the `198` in `025/198`); null for some promo sets.
  final int? setOfficialCount;

  /// With the secret rares numbered past it.
  final int? setTotalCount;
  final String? rarity;
  final String? illustrator;

  /// Variants this print exists in; never empty (falls back to normal).
  final List<CardVariant> variants;

  /// Cardmarket prices; null when TCGdex has none.
  final CardPrices? prices;

  /// What the card says (kind, HP, attacks…), for the card page; null in
  /// tests that build cards by hand.
  final CardText? text;

  factory CatalogCard.fromTcgdex(Map<String, dynamic> j, CardLanguage lang) {
    final set = j['set'] as Map<String, dynamic>;
    final count = set['cardCount'] as Map<String, dynamic>?;
    final official = count?['official'] as int?;
    final flags = (j['variants'] as Map<String, dynamic>?) ?? const {};
    final variants = [
      for (final v in CardVariant.known)
        if (flags[v.id] == true) v,
    ];
    final rarity = j['rarity'] as String?;
    return CatalogCard(
      ref: CardRef(
        cardId: j['id'] as String,
        language: lang,
        name: j['name'] as String,
        localId: j['localId'] as String,
        setId: set['id'] as String,
        imageBase: j['image'] as String?,
      ),
      setName: set['name'] as String,
      setOfficialCount: (official == null || official == 0) ? null : official,
      setTotalCount: count?['total'] as int?,
      rarity: (rarity == null || rarity == 'None') ? null : rarity,
      illustrator: j['illustrator'] as String?,
      variants: variants.isEmpty ? const [CardVariant.normal] : variants,
      prices: CardPrices.fromTcgdex(j['pricing'] as Map<String, dynamic>?),
      text: CardText.fromTcgdex(j),
    );
  }

  /// `025/198`, or just the number when the set size is unknown.
  String get numberLabel => setOfficialCount == null
      ? ref.localId
      : '${ref.localId}/$setOfficialCount';
}

/// What TCGdex says of a set beyond its cards; any part can be missing.
class SetInfo {
  const SetInfo({this.series, this.released, this.totalCount});

  final String? series;
  final DateTime? released;

  /// With the secret rares numbered past the printed size.
  final int? totalCount;

  factory SetInfo.fromTcgdex(Map<String, dynamic> j) => SetInfo(
    series: (j['serie'] as Map<String, dynamic>?)?['name'] as String?,
    released: DateTime.tryParse(j['releaseDate'] as String? ?? ''),
    totalCount: (j['cardCount'] as Map<String, dynamic>?)?['total'] as int?,
  );
}

/// An ability or attack as printed. [cost] holds energy type names
/// (`Fire`, `Colorless`); [kind] is an ability's type (`Ability`,
/// `Poke-POWER`); [damage] is as printed (`30`, `50+`, `×20`).
class CardMove {
  const CardMove({required this.name, this.kind, this.cost = const [], this.damage, this.effect});

  final String name;
  final String? kind;
  final List<String> cost;
  final String? damage;
  final String? effect;

  Map<String, Object?> toJson() => {'name': name, 'kind': kind, 'cost': cost, 'damage': damage, 'effect': effect};

  static CardMove fromJson(Map<String, Object?> j) => CardMove(
    name: j['name'] as String,
    kind: j['kind'] as String?,
    cost: [for (final c in (j['cost'] as List?) ?? const []) c as String],
    damage: j['damage'] as String?,
    effect: j['effect'] as String?,
  );
}

/// The game text of a card from TCGdex: what kind of card it is and what it
/// does. Every field is optional: TCGdex leaves many out, older Japanese
/// prints most of all.
class CardText {
  const CardText({
    this.category,
    this.stage,
    this.hp,
    this.types = const [],
    this.evolvesFrom,
    this.trainerType,
    this.energyType,
    this.abilities = const [],
    this.attacks = const [],
    this.effect,
    this.regulationMark,
    this.weaknesses = const [],
    this.resistances = const [],
    this.retreat,
    this.flavour,
    this.dexIds = const [],
  });

  /// `Pokemon`, `Trainer` or `Energy` (TCGdex spells them in English).
  final String? category;
  final String? stage;
  final int? hp;
  final List<String> types;
  final String? evolvesFrom;
  final String? trainerType;
  final String? energyType;
  final List<CardMove> abilities;
  final List<CardMove> attacks;

  /// A Trainer's or Energy's rules text.
  final String? effect;
  final String? regulationMark;

  /// `Darkness ×2`.
  final List<String> weaknesses, resistances;
  final int? retreat;

  /// The Pokédex entry, in the card's language.
  final String? flavour;
  final List<int> dexIds;

  bool get isEmpty =>
      category == null && hp == null && abilities.isEmpty && attacks.isEmpty && effect == null;

  /// For the phone's copy (`card_details`, schema v8).
  Map<String, Object?> toJson() => {
    'category': category,
    'stage': stage,
    'hp': hp,
    'types': types,
    'evolvesFrom': evolvesFrom,
    'trainerType': trainerType,
    'energyType': energyType,
    'abilities': [for (final a in abilities) a.toJson()],
    'attacks': [for (final a in attacks) a.toJson()],
    'effect': effect,
    'regulationMark': regulationMark,
    'weaknesses': weaknesses,
    'resistances': resistances,
    'retreat': retreat,
    'flavour': flavour,
    'dexIds': dexIds,
  };

  static CardText fromJson(Map<String, Object?> j) {
    List<CardMove> moves(Object? v) => [
      for (final m in (v as List?) ?? const []) CardMove.fromJson((m as Map).cast<String, Object?>()),
    ];
    return CardText(
      category: j['category'] as String?,
      stage: j['stage'] as String?,
      hp: j['hp'] as int?,
      types: [for (final t in (j['types'] as List?) ?? const []) t as String],
      evolvesFrom: j['evolvesFrom'] as String?,
      trainerType: j['trainerType'] as String?,
      energyType: j['energyType'] as String?,
      abilities: moves(j['abilities']),
      attacks: moves(j['attacks']),
      effect: j['effect'] as String?,
      regulationMark: j['regulationMark'] as String?,
      weaknesses: [...?(j['weaknesses'] as List?)?.cast<String>()],
      resistances: [...?(j['resistances'] as List?)?.cast<String>()],
      retreat: j['retreat'] as int?,
      flavour: j['flavour'] as String?,
      dexIds: [...?(j['dexIds'] as List?)?.cast<int>()],
    );
  }

  /// Null when the card JSON says nothing about it.
  static CardText? fromTcgdex(Map<String, dynamic> j) {
    String? s(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    List<String> names(Object? v) => [
      if (v is List)
        for (final e in v) ?s(e),
    ];
    List<CardMove> moves(Object? v, {required bool ability}) => [
      if (v is List)
        for (final m in v)
          if (m is Map<String, dynamic> && s(m['name']) != null)
            CardMove(
              name: s(m['name'])!,
              kind: ability ? s(m['type']) : null,
              cost: ability ? const [] : names(m['cost']),
              damage: m['damage'] is num ? '${m['damage']}' : s(m['damage']),
              effect: s(m['effect']),
            ),
    ];
    List<String> against(Object? v) => [
      if (v is List)
        for (final e in v)
          if (e is Map && s(e['type']) != null)
            [s(e['type'])!, ?s(e['value'])?.replaceFirst('x', '×').replaceFirst('-', '−')].join(' '),
    ];
    final hp = j['hp'];
    final text = CardText(
      category: s(j['category']),
      stage: s(j['stage']),
      hp: hp is num ? hp.toInt() : int.tryParse('${hp ?? ''}'),
      types: names(j['types']),
      evolvesFrom: s(j['evolveFrom']),
      trainerType: s(j['trainerType']),
      energyType: s(j['energyType']),
      abilities: moves(j['abilities'], ability: true),
      attacks: moves(j['attacks'], ability: false),
      effect: s(j['effect']),
      regulationMark: s(j['regulationMark']),
      weaknesses: against(j['weaknesses']),
      resistances: against(j['resistances']),
      retreat: j['retreat'] is num ? (j['retreat'] as num).toInt() : null,
      flavour: s(j['description']),
      dexIds: [if (j['dexId'] case final List<dynamic> l) for (final d in l) if (d is num) d.toInt()],
    );
    return text.isEmpty ? null : text;
  }
}

/// What the phone keeps of a card besides prices (schema v8): enough for the
/// back of a cover flow card and the card page's About and Card text without
/// asking TCGdex (user, 0.17.3: in a large collection the back filled in late).
/// [variants] (schema v9): the card's variants on TCGdex; null when saved
/// before v9.
typedef CardDetails = ({String? illustrator, CardText? text, List<CardVariant>? variants});
