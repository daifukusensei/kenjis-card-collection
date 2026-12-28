import 'package:material_ui/material_ui.dart';

/// A thin full-width band for "TCGdex couldn't be reached", with Try again,
/// under Find's results bar when the price sort failed (red text: user,
/// 0.21.2). Set apart from the page by a subtle tone (user's pick A, 0.21.1).
/// The app also tries again by itself ([CatalogOffline]). Card pages say it
/// with Price's "Offline" chip instead (0.21.5).
class OfflineBand extends StatelessWidget {
  const OfflineBand({super.key, required this.text, required this.onRetry, this.error = false});

  final String text;
  final VoidCallback onRetry;

  /// Red text and cloud: something the user asked for failed.
  final bool error;

  /// Thin (user, 0.21.1: 40 was too tall).
  static const height = 28.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.labelMedium!;
    final line = StrutStyle(fontSize: small.fontSize, height: 1.3, forceStrutHeight: true);
    final ink = error ? scheme.error : scheme.onSurfaceVariant;
    return ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(Icons.cloud_off, size: 16, color: ink),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small.copyWith(color: ink),
                strutStyle: line,
              ),
            ),
            // The whole band height is the target; the text 20 from the edge.
            InkWell(
              key: const ValueKey('offline-try-again'),
              onTap: onRetry,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 20, 0),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    'Try again',
                    style: small.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
                    strutStyle: line,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
