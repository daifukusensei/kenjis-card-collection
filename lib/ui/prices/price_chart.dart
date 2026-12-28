import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A small line chart of dated amounts (already in the display currency),
/// drawn with a painter: no chart dependency for one line.
class PriceChart extends StatelessWidget {
  const PriceChart({super.key, required this.points, required this.format, this.height = 180});

  /// Oldest first.
  final List<({DateTime day, double value})> points;
  final String Function(double) format;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    if (points.length < 2) {
      return const ChartMessage('The chart fills in as prices are saved, once a day.');
    }
    final values = points.map((p) => p.value);
    final lo = values.reduce(math.min), hi = values.reduce(math.max);
    final label = text.labelSmall!.copyWith(color: scheme.onSurfaceVariant);
    String date(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return Semantics(
      label: 'Chart from ${format(points.first.value)} to ${format(points.last.value)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(format(hi), style: label),
          SizedBox(
            height: height,
            child: CustomPaint(
              painter: _LinePainter(points, line: scheme.primary, fill: scheme.primary.withValues(alpha: 0.12), grid: scheme.outlineVariant),
            ),
          ),
          Row(
            children: [
              Text(format(lo), style: label),
              const Spacer(),
              Text('${date(points.first.day)} – ${date(points.last.day)}', style: label),
            ],
          ),
        ],
      ),
    );
  }
}

/// What a chart says when it has nothing to draw. Centred and of one height
/// on both Price tabs, so their texts line up and nothing below moves on a
/// tab switch (user, 0.19.1: one was centred, the other not; 0.19.3: centre both).
class ChartMessage extends StatelessWidget {
  const ChartMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, {required this.line, required this.fill, required this.grid});

  final List<({DateTime day, double value})> points;
  final Color line, fill, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final t0 = points.first.day.millisecondsSinceEpoch.toDouble();
    final t1 = points.last.day.millisecondsSinceEpoch.toDouble();
    var lo = points.map((p) => p.value).reduce(math.min);
    var hi = points.map((p) => p.value).reduce(math.max);
    if (hi - lo < 1e-9) {
      lo -= 1;
      hi += 1;
    }
    Offset at(({DateTime day, double value}) p) => Offset(
      t1 == t0 ? 0 : (p.day.millisecondsSinceEpoch - t0) / (t1 - t0) * size.width,
      size.height - (p.value - lo) / (hi - lo) * size.height,
    );
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    canvas.drawLine(Offset.zero, Offset(size.width, 0), gridPaint);
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), gridPaint);

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    final area = Path.from(path)
      ..lineTo(at(points.last).dx, size.height)
      ..lineTo(at(points.first).dx, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = fill);
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(at(points.last), 3.5, Paint()..color = line);
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.points != points || old.line != line;
}

/// Cardmarket's averages side by side, oldest first, the last (the price now)
/// in [highlight]: the same chart for every card, owned or not, since TCGdex
/// sends these with each card. Bars start at zero, so a small
/// change looks small. Every slot is always there: an unknown value is an
/// empty slot with "–", and bars grow to new values, so nothing jumps in when
/// TCGdex answers after the stored prices (user, 0.17.2). Nothing when fewer
/// than two values are known.
class PriceBars extends StatelessWidget {
  const PriceBars({super.key, required this.bars, required this.highlight, this.height = 88});

  final List<({String label, double? value, String text})> bars;
  final Color highlight;
  final double height;

  @override
  Widget build(BuildContext context) {
    final known = [for (final b in bars) ?b.value];
    if (known.length < 2) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hi = known.reduce(math.max);
    return Semantics(
      label: [for (final b in bars) if (b.value != null) '${b.label} ${b.text}'].join(', '),
      excludeSemantics: true,
      child: SizedBox(
        // Room for the tallest bar and its label, whatever the values.
        height: height + 9 + 2 * MediaQuery.textScalerOf(context).scale(text.labelMedium!.fontSize! * 1.6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, b) in bars.indexed) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        b.value == null ? '–' : b.text,
                        style: text.labelMedium!.copyWith(
                          fontWeight: i == bars.length - 1 ? FontWeight.w700 : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                      height: b.value == null ? 0 : math.max(2, height * b.value! / hi),
                      decoration: BoxDecoration(
                        color: i == bars.length - 1 ? highlight : scheme.secondaryContainer,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                      ),
                    ),
                    Divider(height: 1, thickness: 1, color: scheme.outlineVariant),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(b.label, style: text.labelSmall!.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
