import 'package:material_ui/material_ui.dart';

/// Height of one line of [style] at the phone's text size. Only the font size
/// is scaled: Android 14+ scales large values less (14 sp × 1.34, 116 sp × 1
/// at the same setting), so scaling a whole caption's height gave a third
/// too little room (user's phone, 0.28.0).
double lineHeight(BuildContext context, TextStyle style) =>
    MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.43);

/// One centred line of the text under a card in Single card and Cover flow.
/// Always [lineHeight] tall: Japanese glyphs come from a taller font and
/// moved the lines below them as cards were swiped (user, 0.28.0). Too long,
/// it shrinks to fit rather than wrap or lose its end.
class CaptionLine extends StatelessWidget {
  const CaptionLine(this.text, {super.key, required this.style, this.icon});

  final String text;
  final TextStyle style;

  /// After the text, in the same line.
  final Widget? icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: lineHeight(context, style),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: style,
            strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
          ),
          ?icon,
        ],
      ),
    ),
  );
}
