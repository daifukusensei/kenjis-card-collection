import 'package:material_ui/material_ui.dart';

/// One line of the card header: [text] cut with … when it doesn't
/// fit, [keep] after it never cut (the card number: user, 2026-12-19). A cut
/// line ends in a ⌄ and a tap calls [onExpand], which shows the whole text
/// in place ([showHeaderFacts]); a line that fits is plain text.
class CutLine extends StatelessWidget {
  const CutLine({super.key, required this.text, this.keep = '', this.style, required this.onExpand});

  final String text;
  final String keep;
  final TextStyle? style;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(this.style);
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final painter = TextPainter(
          text: TextSpan(text: '$text$keep', style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout(maxWidth: box.maxWidth);
        final cut = painter.didExceedMaxLines;
        painter.dispose();
        if (!cut) return Text('$text$keep', style: style, maxLines: 1, softWrap: false);
        final icon = (style.fontSize ?? 14) * 0.9;
        return Semantics(
          button: true,
          label: 'Show all: $text$keep',
          excludeSemantics: true,
          child: InkWell(
            onTap: onExpand,
            child: Row(
              children: [
                Flexible(child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false)),
                if (keep.isNotEmpty) Text(keep, style: style, maxLines: 1, softWrap: false),
                Icon(Icons.expand_more, size: icon, color: Theme.of(context).colorScheme.primary),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The header's lines in full, over the page where they were: the
/// page dims as behind a popup (conventions: black 54 %), and a tap
/// anywhere, a drag or Back closes it. [anchor] is the column of lines, so
/// the full text starts where the cut text was.
Future<void> showHeaderFacts(BuildContext context, {required GlobalKey anchor, required List<(String, TextStyle?)> lines}) {
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Future.value();
  final origin = box.localToGlobal(Offset.zero);
  const pad = 8.0;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (context, _, _) {
      final screen = MediaQuery.sizeOf(context);
      final left = (origin.dx - pad).clamp(pad, screen.width);
      final width = (box.size.width + 2 * pad).clamp(0.0, screen.width - left - pad);
      final scheme = Theme.of(context).colorScheme;
      void close() => Navigator.of(context).pop();
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('header-facts-dim'),
              behavior: HitTestBehavior.opaque,
              onTap: close,
              onVerticalDragStart: (_) => close(),
              onHorizontalDragStart: (_) => close(),
            ),
          ),
          Positioned(
            left: left,
            top: origin.dy - pad,
            width: width,
            child: GestureDetector(
              onTap: close,
              child: Material(
                key: const ValueKey('header-facts'),
                color: scheme.surfaceContainerHigh,
                elevation: 3,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(pad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [for (final (text, style) in lines) Text(text, style: style)],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
