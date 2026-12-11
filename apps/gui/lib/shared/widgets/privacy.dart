// Privacy mask — one switch that blanks every coin amount and fiat value on
// screen, for using the wallet in public.
//
// It is a *display* mask and nothing more: the amounts are still loaded, still
// used for fee maths, still exported. Anything that hides real numbers has to
// be obviously reversible, so the control is a single eye that shows its state
// (open = visible, struck-through = hidden) and lives next to the balance it
// covers rather than buried in Settings.
//
// It covers HOLDINGS — what you own: the net-worth hero, asset cards, coin
// amounts, activity rows. It deliberately does NOT cover the amount you are
// composing or about to sign (send wizard, swap legs, PSBT/PSET review). Those
// numbers are the thing being authorised; a wallet that lets you sign "••••••"
// has traded a shoulder-surfing risk for a spend-the-wrong-amount one.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_spacing.dart';

/// The stand-in for a masked number. Bullets, not a fixed-width blur: it reads
/// as "withheld" at a glance and never suggests a real digit count.
const String kMaskedAmount = '••••';

/// True when the privacy mask is on. Subscribes the caller to changes.
bool balancesHidden(BuildContext context) =>
    context.select<AppState, bool>((s) => s.balancesHidden);

/// [text] as it should be rendered right now — the value, or bullets while the
/// mask is on. Use for every amount, balance and fiat figure.
String maskAmount(BuildContext context, String text) =>
    balancesHidden(context) ? kMaskedAmount : text;

/// Nullable variant: a null value stays null (nothing to draw either way).
String? maskAmountOrNull(BuildContext context, String? text) =>
    text == null ? null : maskAmount(context, text);

/// A masked amount as a widget.
///
/// Prefer this over `Text(maskAmount(context, …))`: the lookup happens in this
/// widget's own `build`, so it is safe inside `AnimatedBuilder`/`LayoutBuilder`
/// callbacks, where calling `context.select` against the enclosing element
/// throws ("Tried to use `context.select` outside of the `build` method").
///
/// At rest it is exactly a [Text] of the value or the bullets — nothing
/// more, so a long list of amounts costs what it always did, and a finder
/// or a screen reader reads one string. Only when the eye is toggled while
/// it is on screen do the characters roll: the figure slides out of its
/// line as the bullets slide in (and back the other way), one character
/// after another from the left, clipped to the line. The layout is the new
/// string's from the first frame — a width is never animated — and the
/// roll paints over it. Reduced motion snaps, as before.
class Amount extends StatefulWidget {
  const Amount(
    this.text, {
    super.key,
    this.style,
    this.overflow,
    this.maxLines,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final TextOverflow? overflow;
  final int? maxLines;
  final TextAlign? textAlign;

  /// One roll, the whole line: the bullets (or the figure) enter.
  static const Duration roll = AppMotion.emphasized;

  @override
  State<Amount> createState() => _AmountState();
}

class _AmountState extends State<Amount> with SingleTickerProviderStateMixin {
  /// Whether the last build showed the mask; null before the first.
  bool? _hidden;

  /// While rolling: the string leaving the line, and which way it goes.
  String? _from;
  bool _hiding = true;

  /// Made on the first toggle seen, never for an amount that only rests.
  AnimationController? _roll;

  AnimationController get _controller =>
      _roll ??= AnimationController(vsync: this, duration: Amount.roll)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _from = null);
          }
        });

  @override
  void dispose() {
    _roll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = balancesHidden(context);
    final shown = hidden ? kMaskedAmount : widget.text;
    final was = _hidden;
    _hidden = hidden;
    if (was != null && was != hidden) {
      // The eye was toggled with this amount on screen.
      if (AppMotion.reduced(context) || !TickerMode.valuesOf(context).enabled) {
        _roll?.stop();
        _from = null;
      } else {
        _from = was ? kMaskedAmount : widget.text;
        _hiding = hidden;
        _controller.forward(from: 0);
      }
    }
    final text = Text(
      shown,
      style: widget.style,
      overflow: widget.overflow,
      maxLines: widget.maxLines,
      textAlign: widget.textAlign,
    );
    final from = _from;
    if (from == null || from == shown) return text;
    return _rollOver(context, text, from: from, to: shown);
  }

  /// [text] laid out as it will rest, with the roll painted in its place.
  Widget _rollOver(
    BuildContext context,
    Text text, {
    required String from,
    required String to,
  }) {
    // The same resolution Text makes, so the end frame is the rest frame.
    final base = DefaultTextStyle.of(context);
    var style = widget.style == null || widget.style!.inherit
        ? base.style.merge(widget.style)
        : widget.style!;
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final overflow = widget.overflow ?? style.overflow ?? base.overflow;
    return _RollBox(
      from: from,
      to: to,
      hiding: _hiding,
      progress: _controller,
      style: style,
      textAlign: widget.textAlign ?? base.textAlign ?? TextAlign.start,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: widget.maxLines ?? base.maxLines,
      ellipsis: overflow == TextOverflow.ellipsis,
      textWidthBasis: base.textWidthBasis,
      textHeightBehavior:
          base.textHeightBehavior ?? DefaultTextHeightBehavior.maybeOf(context),
      locale: Localizations.maybeLocaleOf(context),
      child: text,
    );
  }
}

/// Lays its child (the amount as it will rest) out and hands it hit tests
/// and semantics, but paints the roll instead of it.
class _RollBox extends SingleChildRenderObjectWidget {
  const _RollBox({
    required this.from,
    required this.to,
    required this.hiding,
    required this.progress,
    required this.style,
    required this.textAlign,
    required this.textDirection,
    required this.textScaler,
    required this.maxLines,
    required this.ellipsis,
    required this.textWidthBasis,
    required this.textHeightBehavior,
    required this.locale,
    required super.child,
  });

  final String from;
  final String to;
  final bool hiding;
  final Animation<double> progress;
  final TextStyle style;
  final TextAlign textAlign;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int? maxLines;
  final bool ellipsis;
  final TextWidthBasis textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Locale? locale;

  @override
  _RenderRoll createRenderObject(BuildContext context) =>
      _RenderRoll(progress)..configure(this);

  @override
  void updateRenderObject(BuildContext context, _RenderRoll render) => render
    ..progress = progress
    ..configure(this);
}

class _RenderRoll extends RenderProxyBox {
  _RenderRoll(this._progress);

  Animation<double> _progress;
  set progress(Animation<double> value) {
    if (identical(value, _progress)) return;
    if (attached) _progress.removeListener(markNeedsPaint);
    _progress = value;
    if (attached) _progress.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  _RollBox? _config;
  TextPainter? _fromPainter;
  TextPainter? _toPainter;
  BoxConstraints? _laidFor;

  void configure(_RollBox config) {
    final old = _config;
    _config = config;
    if (old == null ||
        old.from != config.from ||
        old.to != config.to ||
        old.style != config.style ||
        old.textAlign != config.textAlign ||
        old.textDirection != config.textDirection ||
        old.textScaler != config.textScaler ||
        old.maxLines != config.maxLines ||
        old.ellipsis != config.ellipsis ||
        old.textWidthBasis != config.textWidthBasis ||
        old.textHeightBehavior != config.textHeightBehavior ||
        old.locale != config.locale) {
      _dropPainters();
    }
    markNeedsPaint();
  }

  void _dropPainters() {
    _fromPainter?.dispose();
    _toPainter?.dispose();
    _fromPainter = null;
    _toPainter = null;
    _laidFor = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _progress.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _dropPainters();
    super.dispose();
  }

  /// Laid out as the child's paragraph is: the same constraints, so the
  /// string arriving lands exactly where the resting text will stand.
  TextPainter _painter(String text) {
    final c = _config!;
    return TextPainter(
      text: TextSpan(text: text, style: c.style, locale: c.locale),
      textAlign: c.textAlign,
      textDirection: c.textDirection,
      textScaler: c.textScaler,
      maxLines: c.maxLines,
      ellipsis: c.ellipsis ? '\u2026' : null,
      locale: c.locale,
      textWidthBasis: c.textWidthBasis,
      textHeightBehavior: c.textHeightBehavior,
    )..layout(minWidth: constraints.minWidth, maxWidth: constraints.maxWidth);
  }

  /// Where the start of [p] sits in this box: a narrower or wider string
  /// keeps the edge the text is aligned to.
  double _dx(TextPainter p) {
    final spare = size.width - p.width;
    if (spare == 0) return 0;
    final rtl = _config!.textDirection == TextDirection.rtl;
    return switch (_config!.textAlign) {
      TextAlign.center => spare / 2,
      TextAlign.right => spare,
      TextAlign.end => rtl ? 0 : spare,
      TextAlign.start => rtl ? spare : 0,
      TextAlign.left || TextAlign.justify => 0,
    };
  }

  /// The vertical bands, one a character, the left edge of each to the
  /// left edge of the next — no gap, no overlap. A text cut by an ellipsis
  /// or on several lines rolls as one band.
  static List<(double, double)> _bands(TextPainter p, String text) {
    const far = 1e5;
    if (p.didExceedMaxLines || p.computeLineMetrics().length > 1) {
      return const [(-far, far)];
    }
    final lefts = <double>[];
    for (var i = 0; i < text.length; i++) {
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + 1),
      );
      if (boxes.isNotEmpty) lefts.add(boxes.first.left);
    }
    if (lefts.length < 2 || lefts.length > 40) return const [(-far, far)];
    lefts.sort();
    return [
      for (var i = 0; i < lefts.length; i++)
        (i == 0 ? -far : lefts[i], i == lefts.length - 1 ? far : lefts[i + 1]),
    ];
  }

  /// How far into the roll the share of the line starting at [left] is:
  /// the wave crosses the line from the left over the first [_spread] of
  /// the time, and each character takes the rest.
  static const double _spread = 0.4;

  double _local(double t, double x, double from, double to) {
    final at = to <= from ? 0.0 : ((x - from) / (to - from)).clamp(0.0, 1.0);
    final start = _spread * at;
    final local = ((t - start) / (1 - _spread)).clamp(0.0, 1.0);
    return AppMotion.settle.transform(local);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = _config;
    if (c == null || child == null) return;
    if (_laidFor != constraints) {
      _fromPainter?.dispose();
      _toPainter?.dispose();
      _fromPainter = _painter(c.from);
      _toPainter = _painter(c.to);
      _laidFor = constraints;
    }
    final from = _fromPainter!;
    final to = _toPainter!;
    final h = size.height;
    final t = _progress.value;
    // Hiding, the figure leaves upward and the bullets come up from
    // under the line; showing, the other way.
    final out = c.hiding ? -h : h;
    final canvas = context.canvas;
    // The wave crosses everything painted, the wider string included.
    final fromDx = _dx(from);
    final toDx = _dx(to);
    final first = math.min(0.0, math.min(fromDx, toDx));
    final last = math.max(
      size.width,
      math.max(fromDx + from.width, toDx + to.width),
    );

    void roll(TextPainter p, String text, double Function(double k) dy) {
      final dx = _dx(p);
      for (final (left, right) in _bands(p, text)) {
        final k = _local(t, math.max(left + dx, first), first, last);
        canvas
          ..save()
          ..clipRect(
            Rect.fromLTRB(
              offset.dx + dx + left,
              offset.dy,
              offset.dx + dx + right,
              offset.dy + h,
            ),
          );
        p.paint(canvas, offset + Offset(dx, dy(k)));
        canvas.restore();
      }
    }

    roll(from, c.from, (k) => out * k);
    roll(to, c.to, (k) => -out * (1 - k));
  }
}

/// The eye. Open when amounts are visible, struck through when they are
/// hidden — the icon always shows the *current* state, not the action, so the
/// screen can be read at a glance. A plain icon button in the secondary ink;
/// hidden is a state, not an alarm, so it never takes a colour of its own.
///
/// On a phone the hit area is a 48 dp square around a 22 px glyph; on desktop
/// a 28 px square around the 18 px chrome icon.
class PrivacyToggle extends StatelessWidget {
  const PrivacyToggle({super.key, this.color});

  /// Overrides the resolved ink colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final hidden = balancesHidden(context);
    final phone = AppLayout.isPhone(context);
    final side = phone
        ? AppLayout.minTouchTarget
        : AppSpacing.controlHeightSmall;

    return IconButton(
      tooltip: hidden ? 'Show amounts' : 'Hide amounts',
      onPressed: () => context.read<AppState>().toggleBalancesHidden(),
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: side, height: side),
      iconSize: phone ? 22 : AppSpacing.icon,
      color: color,
      icon: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        switchInCurve: AppMotion.settle,
        transitionBuilder: (child, anim) =>
            FadeTransition(opacity: anim, child: child),
        child: Icon(
          hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          key: ValueKey(hidden),
        ),
      ),
    );
  }
}
