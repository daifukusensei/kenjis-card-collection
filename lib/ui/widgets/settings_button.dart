import 'package:material_ui/material_ui.dart';

import '../settings_screen.dart';

/// The gear at the end of Home's title bar: opens Settings. Home only (user,
/// 0.26.11, after a mock-up with it on every page: not standard Android).
class SettingsButton extends StatelessWidget {
  const SettingsButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Settings',
    icon: const Icon(Icons.settings_outlined),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    ),
  );
}
