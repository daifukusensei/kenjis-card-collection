# Kenji's Card Collection

An Android app for managing a Pokémon TCG collection. **Forever free, with no ads and no account required.** So-named as it's originally created for my friend to manage his card collection.

## Features
- Add cards to collections via camera scan or manual text search
- Create multiple collections, with quantities per variant and price history
- Browse collections in cover flow, grid, list, binder and single card views
- Get Cardmarket prices per card in your currency, and see each collection's total value
- Backup collections to file

<p>
  <img src="screenshots/cover-flow.png" alt="Cover flow view" width="24%">
  <img src="screenshots/find.png" alt="Finding a card by name" width="24%">
  <img src="screenshots/binder.png" alt="Binder view, Japanese cards" width="24%">
  <img src="screenshots/card-page.png" alt="Card page with prices" width="24%">
</p>

*Card artwork and names are blurred in these screenshots, not in the app
(see [why](#trademarks)).*

Card data and pictures come from [TCGdex](https://tcgdex.dev). It has no picture
of many Japanese cards: those show a placeholder, or your own photo.

## Build and install
No APK is offered. You need [Flutter](https://docs.flutter.dev/get-started/install)
3.50.2, JDK 17, the Android SDK, and a phone with Android 7 or newer.
```
git clone https://github.com/daifukusensei/kenjis-card-collection.git
cd kenjis-card-collection
flutter pub get
flutter build apk --release --split-per-abi
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```
The APK is signed with your computer's debug key, so build updates on the same
computer. From another one, back up in Settings, uninstall, install and restore.

Checks: `flutter analyze` and `flutter test`.

## What leaves the phone
There is no server and no tracking by this app. Your collection and photos stay on the phone.
- Card searches, pictures and prices are requested from TCGdex, with exchange
  rates downloaded from the European Central Bank.
- Google's ML Kit reads the card text on the phone when scanning, but
  [sends Google usage and device data](https://developers.google.com/ml-kit/android-data-disclosure).
- If Android's backup is on, your collection and your own photos of cards (and not
  those from TCGdex) are saved to your own Google account.

## License
The code is under the [MIT license](LICENSE). ML Kit is free to use but not open
source.

### Trademarks
This is an independent fan project. It is not affiliated with, endorsed by or
sponsored by Nintendo, The Pokémon Company, Creatures Inc. or GAME FREAK inc.
Pokémon and all card names, artwork and data belong to their respective owners
and are not covered by the MIT license. The app uses them only to identify the
cards a collector owns.

Artwork and card names are blurred above because screenshots are promotional
material. The app shows them normally: a collection tracker has to show your cards.

Rights holders: please open an [issue](../../issues).
