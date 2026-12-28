import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';

/// Remembers cards TCGdex had no image for, so they are not looked up again on
/// every launch.
abstract interface class ImageMissLog {
  Future<DateTime?> lastMiss(String cardKey);
  Future<void> recordMiss(String cardKey);
}

/// A finished lookup. [none]: every source answered and has no picture, so the
/// user's own photo can stand in. Neither: it could not be checked.
typedef Picture = ({File? file, bool none});

/// Full-size card images kept on the phone (works offline once
/// fetched). Sources in order: the TCGdex image saved with the card, what
/// TCGdex has now. TCGdex only. Null means no image; views draw a placeholder.
class ImageStore {
  ImageStore({
    required this.directory,
    required this._client,
    required this._catalog,
    required this._misses,
    this._now = DateTime.now,
  });

  final Directory directory;
  final http.Client _client;
  final CardCatalog _catalog;
  final ImageMissLog _misses;
  final DateTime Function() _now;

  /// After this long, a card with no image is looked up again.
  static const retryAfter = Duration(days: 7);

  final _inFlight = <String, Future<Picture>>{};

  /// How many views are waiting for or showing each card's picture.
  final _views = <String, int>{};

  /// Cards whose last lookup said nothing (offline, a server error).
  final _unchecked = <String>{};

  /// Cards found this session to have no picture.
  final _without = <String>{};

  /// The last lookup of [ref] found that TCGdex has no picture of it.
  bool without(CardRef ref) => _without.contains(ref.key);

  /// By card: whether its last lookup reached TCGdex. Absent when the phone
  /// answered by itself.
  final _reached = <String, bool>{};

  /// The last lookup of [ref] could not say whether TCGdex has a picture, so
  /// a new view of it draws that at once instead of a blank (0.37.1).
  bool unchecked(CardRef ref) => _unchecked.contains(ref.key);

  /// Whether the last lookup of [ref] reached TCGdex; null: it wasn't asked.
  bool? reached(CardRef ref) => _reached[ref.key];

  /// Lets lookups through again at once, not [_LookupQueue.pause] after the
  /// last failure: for an automatic try, or once TCGdex answers again.
  void askAgain() => _catalogLookups.resume();

  late final _catalogLookups = _LookupQueue(_now, _viewsOf);

  int _viewsOf(String key) => _views[key] ?? 0;

  File _fileFor(CardRef ref) {
    final safe = ref.key.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return File(p.join(directory.path, '$safe.img'));
  }

  /// The local file if it was already fetched; never touches the network.
  File? cached(CardRef ref) {
    final f = _fileFor(ref);
    return f.existsSync() ? f : null;
  }

  /// The picture of [ref], fetching it once if needed. Call
  /// [release] when the view goes away: lookups nobody waits for are dropped,
  /// so scrolling far or typing on leaves no queue behind. A card in two views
  /// (opened from a list) is looked up before the others.
  Future<Picture> picture(CardRef ref) {
    _views[ref.key] = _viewsOf(ref.key) + 1;
    final hit = cached(ref);
    if (hit != null) return Future.value((file: hit, none: false));
    return _inFlight.putIfAbsent(ref.key, () async {
      try {
        final picture = await _fetch(ref);
        final unknown = picture.file == null && !picture.none;
        unknown ? _unchecked.add(ref.key) : _unchecked.remove(ref.key);
        picture.none ? _without.add(ref.key) : _without.remove(ref.key);
        return picture;
      } finally {
        // Runs after the first await in _fetch, so the entry exists by now.
        _inFlight.remove(ref.key);
      }
    });
  }

  /// Ends one [picture] call's interest in the picture.
  void release(CardRef ref) {
    final left = _viewsOf(ref.key) - 1;
    left > 0 ? _views[ref.key] = left : _views.remove(ref.key);
  }

  static const Picture _none = (file: null, none: true);
  static const Picture _unknown = (file: null, none: false);

  Future<Picture> _fetch(CardRef ref) async {
    final last = await _misses.lastMiss(ref.key);
    if (last != null && _now().difference(last) < retryAfter) {
      _reached.remove(ref.key);
      return _none;
    }

    // Offline, timeout or a server error: says nothing about the card, so no
    // miss is recorded and it is tried again next time.
    var failed = false;
    var dropped = false;
    Future<File?> attempt(Future<String?> Function() findUrl) async {
      try {
        final url = await findUrl();
        final file = url == null ? null : await _download(ref, url);
        if (url != null) _reached[ref.key] = true;
        return file;
      } on _NoLongerWanted {
        failed = dropped = true;
        return null;
      } catch (e) {
        dev.log('image lookup failed: ${ref.key}: $e', name: 'CardTracker');
        failed = true;
        // An answer with an error status is still an answer.
        _reached[ref.key] = '$e'.contains(RegExp(r'HTTP \d'));
        return null;
      }
    }

    var file = await attempt(() async => ref.highUrl);
    if (failed) return _unknown;
    file ??= await attempt(() async {
      final base = await _catalogLookups.run(ref.key, () => _catalog.findImageBase(ref));
      _reached[ref.key] = true;
      return base == null || base == ref.imageBase ? null : '$base/high.webp';
    });
    if (dropped) return _unknown;
    if (file == null && !failed) await _misses.recordMiss(ref.key);
    return (file: file, none: file == null && !failed);
  }

  /// Null when there is no such image (404); throws on any other failure.
  Future<File?> _download(CardRef ref, String url) async {
    final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
      throw http.ClientException('HTTP ${res.statusCode}', Uri.parse(url));
    }
    await directory.create(recursive: true);
    final target = _fileFor(ref);
    final tmp = File('${target.path}.part');
    await tmp.writeAsBytes(res.bodyBytes, flush: true);
    return tmp.rename(target.path);
  }
}

/// The views that asked for the picture are gone.
class _NoLongerWanted implements Exception {}

/// Runs lookups at one source one at a time (politeness), the card
/// with the most views first, then in the order asked. After a failure the
/// waiting ones fail at once for [pause]: offline, a page of cards would
/// otherwise each wait for its own timeouts, and a broken site would be asked
/// again for every card.
class _LookupQueue {
  _LookupQueue(this._now, this._viewsOf);

  static const pause = Duration(minutes: 1);

  final DateTime Function() _now;
  final int Function(String key) _viewsOf;
  final _waiting = <(String, Future<void> Function())>[];
  bool _running = false;
  DateTime? _failedAt;

  void resume() => _failedAt = null;

  Future<T> run<T>(String key, Future<T> Function() lookup) {
    final result = Completer<T>();
    _waiting.add((
      key,
      () async {
        try {
          result.complete(await _guarded(key, lookup));
        } catch (e, st) {
          result.completeError(e, st);
        }
      },
    ));
    if (!_running) unawaited(_drain());
    return result.future;
  }

  Future<void> _drain() async {
    _running = true;
    while (_waiting.isNotEmpty) {
      var next = 0;
      for (var i = 1; i < _waiting.length; i++) {
        if (_viewsOf(_waiting[i].$1) > _viewsOf(_waiting[next].$1)) next = i;
      }
      await _waiting.removeAt(next).$2();
    }
    _running = false;
  }

  Future<T> _guarded<T>(String key, Future<T> Function() lookup) async {
    if (_viewsOf(key) == 0) throw _NoLongerWanted();
    final failedAt = _failedAt;
    if (failedAt != null && _now().difference(failedAt) < pause) {
      throw StateError('source failed less than a minute ago');
    }
    try {
      final r = await lookup();
      _failedAt = null;
      return r;
    } catch (_) {
      _failedAt = _now();
      rethrow;
    }
  }
}
