import 'package:material_ui/material_ui.dart';

// Match the RS palette. Keep adjacent session numbers visually distinct.
const _colors = [
  0xff639ad6,
  0xffe39960,
  0xff5db58c,
  0xffa885d3,
  0xffdc7886,
  0xff58b3c9,
  0xffd3ae59,
  0xffd581b0,
  0xff9bb965,
  0xff7e89cf,
  0xffc58c71,
  0xff56b3aa,
];

Color terminalOrbColor(String id) {
  final number = int.tryParse(id.replaceFirst('t', '')) ?? id.hashCode;
  final index = number > 0 ? number - 1 : 0;
  if (index < _colors.length) return Color(_colors[index]);
  // Continue around the hue wheel at the golden angle, matching RS.
  final i = index - _colors.length;
  return HSLColor.fromAHSL(
    1,
    (196 + i * 137.507764) % 360,
    .42 + .04 * (i % 3),
    .56 + .02 * (i % 5),
  ).toColor();
}

BoxShadow _shadow(Color color, double amount) => BoxShadow(
  color: Color.lerp(color, Colors.black, .5)!.withValues(alpha: .18 * amount),
  blurRadius: 2,
  offset: const Offset(0, 1),
);

BoxDecoration terminalOrbDecoration(Color color, {bool online = true}) =>
    BoxDecoration(
      shape: BoxShape.circle,
      color: online ? color : color.withValues(alpha: .18),
      border: Border.all(
        color: online ? Color.lerp(color, Colors.black, .08)! : color,
      ),
      boxShadow: online ? [_shadow(color, 1)] : null,
    );

BoxDecoration terminalPillDecoration(Color color, {required bool open}) =>
    BoxDecoration(
      color: color.withValues(alpha: open ? .12 : 0),
      borderRadius: BorderRadius.circular(13),
      border: Border.all(
        color: color.withValues(alpha: open ? .26 : 0),
        strokeAlign: BorderSide.strokeAlignInside,
      ),
      boxShadow: [_shadow(color, open ? .65 : 0)],
    );

class TerminalOrb extends StatelessWidget {
  const TerminalOrb(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: terminalOrbDecoration(terminalOrbColor(id)),
  );
}

/// Keep the terminal marker inline so long command headers can still wrap.
class TerminalOrbLabel extends StatelessWidget {
  const TerminalOrbLabel({
    super.key,
    required this.id,
    required this.label,
    required this.style,
    this.prefix,
  });

  final String id;
  final String label;
  final TextStyle style;
  final String? prefix;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        if (prefix != null) TextSpan(text: prefix),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: EdgeInsets.only(left: prefix == null ? 0 : 6, right: 6),
            child: TerminalOrb(id),
          ),
        ),
        TextSpan(text: label),
      ],
    ),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
}
