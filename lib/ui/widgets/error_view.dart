import 'package:material_ui/material_ui.dart';

import '../../catalog/card_catalog.dart';

/// A plain-language message for [error], with the technical cause one tap
/// away (it is often the only log a remote user can send), except for no
/// connection, which needs no details.
/// [offline]: the card database could not be reached at all.
({String title, String detail, bool offline}) describeError(Object error) {
  final detail = '$error';
  if (error is CatalogException) {
    if (detail.contains('unreachable')) {
      return (title: "Can't reach the card database. Check the internet connection.", detail: detail, offline: true);
    }
    if (detail.contains('not found')) return (title: 'Card not found.', detail: detail, offline: false);
    if (RegExp(r'HTTP 5\d\d').hasMatch(detail)) {
      return (title: 'The card database is busy. Try again in a moment.', detail: detail, offline: false);
    }
  }
  return (title: 'Something went wrong.', detail: detail, offline: false);
}

/// One short line for [error], where there is no room for [ErrorView].
String shortError(Object error) {
  final d = describeError(error);
  if (d.offline) return 'Error. Check internet connection.';
  if (d.detail.contains(RegExp(r'HTTP 5\d\d'))) return 'Error. The card database is busy.';
  return 'Error.';
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final d = describeError(error);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 40, color: scheme.error),
            const SizedBox(height: 12),
            Text(d.title, textAlign: TextAlign.center),
            // No connection says all there is: Try again only (user, 0.21.6).
            if (d.offline)
              const SizedBox(height: 16)
            else
            TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Details'),
                  content: SelectableText(d.detail),
                  actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
                ),
              ),
              child: const Text('Details'),
            ),
            if (onRetry != null)
              FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

/// Icon and message for an empty list.
class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.icon, required this.message, this.hint});

  final IconData icon;
  final String message;

  /// Smaller text under [message], e.g. which button to use.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: scheme.primary),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            if (hint != null) ...[
              const SizedBox(height: 4),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
