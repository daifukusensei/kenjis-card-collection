import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'widgets/card_image.dart';
import 'widgets/bottom_bar.dart';

/// The scan's own photo for a card TCGdex has no picture of:
/// the photo large, why it is used, and Retake / Adjust on the
/// same floating bar as the scan result, so the result page never grows
/// buttons (user, 2026-12-19).
class ScanPhotoScreen extends StatefulWidget {
  const ScanPhotoScreen({super.key, required this.cardName, required this.photo, required this.onAdjust, this.onRetake});

  final String cardName;

  /// The photo cut out and straightened; asked again after each change.
  final Future<Uint8List>? Function() photo;
  final Future<void> Function() onAdjust;

  /// Null when no camera retake is possible (a gallery photo).
  final Future<void> Function()? onRetake;

  @override
  State<ScanPhotoScreen> createState() => _ScanPhotoScreenState();
}

class _ScanPhotoScreenState extends State<ScanPhotoScreen> {
  Future<void> _run(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final photo = widget.photo();
    return Scaffold(
      appBar: AppBar(
        leading: const CloseButton(),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your photo'),
            Text(
              widget.cardName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, BottomBar.space),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: AspectRatio(
                    aspectRatio: cardAspectRatio,
                    child: FutureBuilder<Uint8List>(
                      future: photo,
                      builder: (context, snap) {
                        if (snap.hasError) return Center(child: Text('Could not use the photo: ${snap.error}'));
                        final bytes = snap.data;
                        if (bytes == null) return const Center(child: CircularProgressIndicator());
                        return ClipRRect(
                          clipper: const CardCornerClipper(),
                          child: Image.memory(bytes, fit: BoxFit.fill, gaplessPlayback: true),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'TCGdex has no picture of this card.\nThis photo will be used instead.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          BottomBar(
            children: [
              if (widget.onRetake != null)
                FilledButton.tonalIcon(
                  onPressed: () => _run(widget.onRetake!),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Retake'),
                ),
              FilledButton.tonalIcon(
                onPressed: () => _run(widget.onAdjust),
                icon: const Icon(Icons.crop),
                label: const Text('Adjust'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
