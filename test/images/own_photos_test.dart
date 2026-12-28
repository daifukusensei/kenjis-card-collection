import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/data/backup.dart';
import 'package:kenjis_card_collection/images/own_photos.dart';

void main() {
  late Directory dir;
  late OwnPhotoStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('own');
    store = OwnPhotoStore(Directory('${dir.path}/own_photos'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Uint8List bytes(int n) => Uint8List.fromList([0xFF, 0xD8, n]);

  test('photos come back by card key, newest first, at a new path each time', () async {
    expect(await store.load(owned: {}), isEmpty, reason: 'no folder yet');
    const odd = 'en:swsh4.5sv-SV@1/ é';
    final first = await store.save('ja:SV-P-001', bytes(1));
    final second = await store.save('ja:SV-P-001', bytes(2));
    await store.save(odd, bytes(3));
    expect(first.path, isNot(second.path), reason: 'pictures are cached by path');

    final photos = await store.load(owned: {'ja:SV-P-001', odd});
    expect(photos.keys, {'ja:SV-P-001', odd});
    expect(photos['ja:SV-P-001']!.readAsBytesSync(), bytes(2));
    expect(photos[odd]!.readAsBytesSync(), bytes(3));
    expect(first.existsSync(), isFalse, reason: 'replaced');
  });

  test('start: photos of cards no longer owned and unfinished files go', () async {
    await store.save('ja:a-1', bytes(1));
    await store.save('ja:b-2', bytes(2));
    File('${store.directory.path}/x.jpg.part').writeAsBytesSync([1]);
    expect((await store.load(owned: {'ja:b-2'})).keys, ['ja:b-2']);
    expect(store.directory.listSync(), hasLength(1));
  });

  test('backup: photos round trip; damaged, foreign and missing ones are skipped', () {
    final photos = {'ja:a-1': bytes(1), 'en:b-2': bytes(2)};
    final saved = <String, Object?>{...encodePhotos(photos), 'ja:bad-1': '%%%', 'ja:png-1': 'iVBORw0K', 'ja:n-1': 3};
    expect(decodePhotos(saved, {'ja:a-1', 'en:b-2', 'ja:bad-1', 'ja:png-1', 'ja:n-1'}), photos);
    expect(decodePhotos(saved, {'en:b-2'}).keys, ['en:b-2']);
    expect(decodePhotos(null, {'ja:a-1'}), isEmpty, reason: 'files from before 0.10.0');
  });
}
