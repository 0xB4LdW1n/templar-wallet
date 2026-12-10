import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The Payjoin mark (rust-payjoin's `static/monad.svg`, unmodified; MIT).
/// In its own pink unless [color] tints it — Activity's flag wears the
/// wallet's accent, the QR's centre the mark's own colour.
class PayjoinMark extends StatelessWidget {
  const PayjoinMark({super.key, required this.size, this.color});

  static const String asset = 'assets/images/payjoin.svg';

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    asset,
    width: size,
    height: size,
    colorFilter: color == null
        ? null
        : ColorFilter.mode(color!, BlendMode.srcIn),
    excludeFromSemantics: true,
  );
}
