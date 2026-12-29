part of 'utxo_screen.dart';

/// Keep address colour independent of group order and confirmation state.
class _Swatch {
  const _Swatch(this.fill, this.accent, this.edge, this.wash, this.back);
  final Color fill, accent, edge, wash, back;
  static _Swatch resolve(AppScheme s, String? address) {
    final color = address == null ? s.hueSlate : addressHueOf(s, address);
    return _Swatch(
      color,
      tagInk(s, color),
      Color.alphaBlend(color.withValues(alpha: .56), s.panel),
      color.withValues(alpha: .13),
      s.wash(color),
    );
  }
}

TextStyle _type(
  double size,
  Color color, {
  int weight = 400,
  double tracking = 0,
  double height = 1.4,
  bool mono = false,
}) => TextStyle(
  fontFamily: mono ? 'Menlo' : '.AppleSystemUIFont',
  fontFamilyFallback: mono
      ? const ['monospace']
      : const ['Segoe UI', 'Roboto', 'sans-serif'],
  fontSize: size,
  fontWeight: FontWeight.values[weight ~/ 100 - 1],
  letterSpacing: tracking,
  height: height,
  color: color,
  fontFeatures: const [FontFeature.tabularFigures()],
);
Color _ink(AppScheme s) => s.isDark ? const Color(0xfff2f3f6) : s.ink;
Color _sub(AppScheme s) => s.isDark ? const Color(0xffa0a5b1) : s.inkSecondary;
Color _ground(AppScheme s) => s.isDark ? const Color(0xff101114) : s.canvas;
Widget _line(String text, TextStyle style) =>
    Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
Widget _fit(Widget child, {Alignment alignment = Alignment.centerLeft}) =>
    FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);

/// Native vector copies of the paths in the Pile design.
const _paths = <String, String>{
  'swap': '<path d="M4 8h15l-4-4M20 16H5l4 4"/>',
  'list': '<path d="M8 6h13M8 12h13M8 18h13M3 6h.5M3 12h.5M3 18h.5"/>',
  'left': '<path d="M15 5l-7 7 7 7"/>',
  'address':
      '<rect x="3" y="3" width="6" height="6" rx="1"/><rect x="15" y="3" width="6" height="6" rx="1"/><rect x="3" y="15" width="6" height="6" rx="1"/><path d="M12 3v3m0 4v2h4m-13 0h4m5 4v5m4-6v2h5v-4m-5 8h1m4 0h.1"/>',
  'note':
      '<rect x="2" y="5" width="20" height="14" rx="2.5"/><circle cx="12" cy="12" r="3.1"/><path d="M5 9h.2M19 15h.2"/>',
  'pile': '<path d="m12 3 10 5-10 5L2 8zM2 12l10 5 10-5M2 16l10 5 10-5"/>',
  'edit':
      '<path d="M14 5l5 5M3 21l5-1L21 7a2 2 0 0 0 0-3l-1-1a2 2 0 0 0-3 0L4 16z"/>',
  'copy':
      '<rect x="8" y="8" width="13" height="13" rx="2.5"/><path d="M15 5a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2"/>',
  'more':
      '<g fill="currentColor" stroke="none"><circle cx="5" cy="12" r="1.7"/><circle cx="12" cy="12" r="1.7"/><circle cx="19" cy="12" r="1.7"/></g>',
  'down': '<path d="m6 9 6 6 6-6"/>',
  'minus': '<path d="M5 12h14"/>',
  'tick': '<path d="m5 12 4 4 10-10"/>',
  'close': '<path d="M6 6l12 12M6 18 18 6"/>',
  'info': '<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-9v.5"/>',
  'time': '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  'cross':
      '<path stroke="none" fill="currentColor" d="M4.6 1h14.8Q14.5 6 14 10q4-.5 9-5.4v14.8Q18 14.5 14 14q.5 4 5.4 9H4.6Q9.5 18 10 14q-4 .5-9 5.4V4.6Q6 9.5 10 10q-.5-4-5.4-9Z"/>',
};
Widget _glyph(String name, double size, Color color) => SvgPicture.string(
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${_paths[name]}</svg>',
  width: size,
  height: size,
  excludeFromSemantics: true,
  colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
);

Widget _mark(_Swatch sw, {double size = 42, bool filled = false}) => Container(
  width: size,
  height: size,
  alignment: Alignment.center,
  decoration: BoxDecoration(
    color: filled ? sw.fill : sw.wash,
    borderRadius: BorderRadius.circular(size * .265),
    border: Border.all(color: filled ? Colors.transparent : sw.edge),
  ),
  child: _glyph(
    'address',
    size * .545,
    filled
        ? (sw.fill.computeLuminance() < .3
              ? Colors.white
              : const Color(0xff14151b))
        : sw.accent,
  ),
);

Widget _heading(AppScheme s, String icon, String title, int count) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    _glyph(icon, 20, s.isDark ? const Color(0xffb4b8c2) : s.inkSecondary),
    const SizedBox(width: 10),
    Text(title, style: _type(16, _ink(s), weight: 600, tracking: -.2)),
    const SizedBox(width: 10),
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: s.isDark ? const Color(0xff292c33) : s.panelInset,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$count',
        style: _type(
          13,
          s.isDark ? const Color(0xffc8ccd5) : s.inkSecondary,
          weight: 500,
        ),
      ),
    ),
  ],
);

class _Check extends StatelessWidget {
  const _Check(this.value, {this.phone = false});
  final bool? value;
  final bool phone;
  @override
  Widget build(BuildContext context) {
    final dark = AppScheme.of(context).isDark;
    final on = value != false;
    final ink = dark ? const Color(0xfff2f4f6) : const Color(0xff252830);
    return Container(
      width: phone ? 21 : 19,
      height: phone ? 21 : 19,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(phone ? 7 : 6),
        color: on
            ? ink
            : dark
            ? const Color(0x55101217)
            : Colors.transparent,
        border: Border.all(
          color: on
              ? ink
              : phone
              ? const Color(0xff676b77)
              : const Color(0xff919aa6),
          width: 1.4,
        ),
      ),
      child: on
          ? _glyph(
              value == null ? 'minus' : 'tick',
              16,
              dark ? const Color(0xff15151b) : Colors.white,
            )
          : null,
    );
  }
}

/// One scalable engraving shared by every note. SVG viewBox 0 0 260 132,
/// aligned xMaxYMid, including the 18 cubic curves and the 36 rotated ovals.
class NoteWatermark extends StatelessWidget {
  const NoteWatermark({super.key, required this.color});
  final Color color;
  static final _svg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 260 132">'
      '<g fill="none" stroke="currentColor" stroke-width=".58" opacity=".49">'
      '${List.generate(18, (k) => '<path d="M0 ${26 + k * 4.6} C75 ${136 - k * 4.9} 82 ${-12 + k * 7} 140 ${51 + k * 1.9}"/>').join()}'
      '</g><g transform="translate(179 66)" stroke="currentColor" fill="none"><g opacity=".68" stroke-width=".67">'
      '${List.generate(36, (k) => '<ellipse rx="52" ry="36" transform="rotate(${k * 5})"/>').join()}'
      '<circle r="55"/><circle r="33"/></g><g transform="translate(-22 -22) scale(1.8333)">${_paths['cross']}</g></g></svg>';
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SvgPicture.string(
      _svg,
      alignment: Alignment.centerRight,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    ),
  );
}

/// Draw each branch in its own row so it follows the actual height of the
/// note, including accessibility scaling and variable-length labels.
class _Branch extends CustomPainter {
  const _Branch(this.edge, this.last);
  final Color edge;
  final bool last;
  @override
  void paint(Canvas canvas, Size size) {
    const x = 11.5;
    final y = (size.height / 2).floor() + .5;
    final paint = Paint()
      ..color = edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawPath(
      Path()
        ..moveTo(x, -8)
        ..lineTo(x, y - 8)
        ..quadraticBezierTo(x, y, x + 8, y)
        ..lineTo(34, y),
      paint,
    );
    if (!last) {
      canvas.drawLine(Offset(x, y - 8), Offset(x, size.height + 6), paint);
    }
  }

  @override
  bool shouldRepaint(_Branch old) => edge != old.edge || last != old.last;
}

String _sats(int value) {
  final digits = value.toString();
  final text = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) text.write(',');
    text.write(digits[i]);
  }
  return '$text sat';
}

class _Money extends StatelessWidget {
  const _Money(this.text, this.size, {this.unit = 13, this.tone});
  final String text;
  final double size, unit;
  final Color? tone;
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final value = maskAmount(context, text);
    final cut = value.lastIndexOf(' ');
    final style = _type(
      size,
      _ink(s),
      weight: 600,
      tracking: size > 19 ? -.65 : -.35,
      height: 1.18,
    );
    if (cut < 0 || value.endsWith(' sats')) return Text(value, style: style);
    return Text.rich(
      TextSpan(
        text: value.substring(0, cut),
        style: style,
        children: [
          TextSpan(
            text: value.substring(cut),
            style: _type(unit, tone ?? _sub(s), weight: 500),
          ),
        ],
      ),
      maxLines: 1,
      softWrap: false,
    );
  }
}

Widget _summaryButton(BuildContext context, VoidCallback? onTap) {
  final s = AppScheme.of(context);
  return FilledButton(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 45),
      padding: const EdgeInsets.symmetric(horizontal: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      foregroundColor: s.isDark ? const Color(0xff16171a) : Colors.white,
      backgroundColor: s.isDark ? const Color(0xfff4f4f7) : s.ink,
      disabledBackgroundColor: s.isDark ? const Color(0xff77787d) : s.edge,
      disabledForegroundColor: s.isDark
          ? const Color(0xff17181b)
          : s.inkSecondary,
      textStyle: _type(14, _ink(s), weight: 600),
    ),
    onPressed: onTap,
    child: const Text('Summary'),
  );
}

/// A quiet amber edge for pending coins. Do not animate the amount or label.
class _PendingPulse extends StatefulWidget {
  const _PendingPulse({
    required this.child,
    required this.note,
    required this.phone,
  });
  final Widget child;
  final bool note, phone;
  @override
  State<_PendingPulse> createState() => _PendingPulseState();
}

class _PendingPulseState extends State<_PendingPulse>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulse.stop();
      _pulse.value = .5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final amber = s.isDark ? const Color(0xffffbb54) : const Color(0xffbd7000);
    final radius = BorderRadius.circular(
      widget.note ? (widget.phone ? 14 : 12) : 0,
    );
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (_, child) {
                  final k = Curves.easeInOut.transform(_pulse.value);
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: amber.withValues(
                        alpha: (widget.note ? .01 : .035) + k * .055,
                      ),
                      borderRadius: radius,
                      border: widget.note
                          ? Border.all(
                              color: amber.withValues(alpha: .22 + k * .52),
                            )
                          : Border(
                              left: BorderSide(
                                width: 3,
                                color: amber.withValues(alpha: .38 + k * .5),
                              ),
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Widget _labelControl(
  Utxo u,
  VoidCallback edit,
  Color tone, {
  bool compact = false,
}) {
  final title = u.label == null ? 'Add label' : 'Edit label';
  return Tooltip(
    message: title,
    child: InkWell(
      onTap: edit,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        alignment: Alignment.center,
        height: compact ? 44 : 34,
        width: compact ? 40 : null,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: tone.withValues(alpha: .45)),
            color: tone.withValues(alpha: .11),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.sell_outlined, size: 16, color: tone),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(title, style: _type(12, tone, weight: 600)),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
