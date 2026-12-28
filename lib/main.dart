import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'app.dart';
import 'catalog/tcgdex_catalog.dart';
import 'data/app_database.dart';
import 'data/collection_repository.dart';
import 'images/image_store.dart';
import 'images/own_photos.dart';
import 'providers.dart';
import 'settings/app_settings.dart';
import 'ui/tour/tour.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await openAppDatabase(
    databaseFactory,
    p.join(await getDatabasesPath(), 'cards.db'),
  );
  final repo = CollectionRepository(db);
  final settingsRepo = SettingsRepository(db);
  final settings = await settingsRepo.load();
  final tour = Tour.atLaunch(await settingsRepo.loadTour(), noCollections: (await repo.collections()).isEmpty);
  final docs = await getApplicationDocumentsDirectory();
  // Connections stay open between scans (15 s by default): opening one again
  // takes several round trips.
  final client = IOClient(HttpClient()..idleTimeout = const Duration(seconds: 60));
  final images = ImageStore(
    directory: Directory(p.join(docs.path, 'card_images')),
    client: client,
    catalog: TcgdexCatalog(client),
    misses: repo,
  );
  final photoStore = OwnPhotoStore(Directory(p.join(docs.path, 'own_photos')));
  final photos = await photoStore.load(owned: {for (final c in await repo.allCards()) c.ref.key});
  runApp(
    ProviderScope(
      overrides: [
        collectionRepositoryProvider.overrideWithValue(repo),
        imageStoreProvider.overrideWithValue(images),
        ownPhotoStoreProvider.overrideWithValue(photoStore),
        initialOwnPhotosProvider.overrideWithValue(photos),
        httpClientProvider.overrideWithValue(client),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        initialSettingsProvider.overrideWithValue(settings),
        initialTourProvider.overrideWithValue(tour),
      ],
      child: const CardTrackerApp(),
    ),
  );
}
