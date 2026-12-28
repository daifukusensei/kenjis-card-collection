import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// The user's own photos of cards no source has a picture of: one
/// JPEG per card print, by `CardRef.key`. In their own folder, because they
/// can't be downloaded again.
class OwnPhotoStore {
  OwnPhotoStore(this.directory);

  final Directory directory;

  /// Every save gets a new file name: Flutter caches pictures by path and
  /// would go on showing the old photo.
  File _newFile(String key) => File(
    p.join(directory.path, '${Uri.encodeComponent(key)}@${DateTime.now().microsecondsSinceEpoch}.jpg'),
  );

  static final _name = RegExp(r'^(.+)@(\d+)\.jpg$');

  /// The photos on the phone, by card key. Deletes leftovers of an interrupted
  /// save and photos of cards not in [owned]. Those go only now, at the app's
  /// start: until then a removed card can come back with Undo.
  Future<Map<String, File>> load({required Set<String> owned}) async {
    if (!await directory.exists()) return {};
    final newest = <String, (int, File)>{};
    await for (final f in directory.list()) {
      if (f is! File) continue;
      final m = _name.firstMatch(p.basename(f.path));
      final key = m == null ? null : Uri.decodeComponent(m.group(1)!);
      if (key == null || !owned.contains(key)) {
        await f.delete();
        continue;
      }
      final time = int.parse(m!.group(2)!);
      final other = newest[key];
      if (other != null && other.$1 > time) {
        await f.delete();
      } else {
        await other?.$2.delete();
        newest[key] = (time, f);
      }
    }
    return {for (final e in newest.entries) e.key: e.value.$2};
  }

  Future<File> save(String key, Uint8List jpeg) async {
    await directory.create(recursive: true);
    final target = _newFile(key);
    final tmp = File('${target.path}.part');
    await tmp.writeAsBytes(jpeg, flush: true);
    return tmp.rename(target.path);
  }
}
