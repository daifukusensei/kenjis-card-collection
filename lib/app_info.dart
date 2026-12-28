import 'package:material_ui/material_ui.dart';

/// Shown in the app and in recents; the launcher label (android strings.xml)
/// is the same.
const appName = "Kenji's Card Collection";

/// Kept equal to pubspec.yaml's version by a test (no plugin needed).
const appVersion = '0.49.1';

/// "View licenses" has the packages' licenses and this app's own: Flutter bundles
/// the repo's LICENSE by itself, under the package name.
/// Same shape as the original Reimagine Cam About dialog (user request):
/// icon, name, a one-line tagline, then date and author.
void showAppAbout(BuildContext context) => showAboutDialog(
      context: context,
      applicationName: appName,
      applicationVersion: 'Version $appVersion',
      applicationIcon: Image.asset('assets/icon/app_icon.png', width: 70, height: 70),
      applicationLegalese: '12/2026, by daifuku',
      children: const [
        SizedBox(height: 16),
        Text("Built to track every card in Kenji's Pokémon collection. Unofficial fan project."),
        SizedBox(height: 12),
        Text(
          'Card data and images from TCGdex. Prices from Cardmarket via TCGdex. '
          'Exchange rates from the European Central Bank.',
          style: TextStyle(fontSize: 12),
        ),
        SizedBox(height: 12),
        Text(
          'Not affiliated with, endorsed by or sponsored by Nintendo, The Pokémon '
          'Company, Creatures Inc. or GAME FREAK inc. Card names and images belong '
          'to their respective owners.',
          style: TextStyle(fontSize: 12),
        ),
        SizedBox(height: 12),
        Text(
          'Open source: the code is under the MIT license, in View licenses.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
