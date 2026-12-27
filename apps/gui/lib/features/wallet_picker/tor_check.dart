import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../services/tor_session.dart';
import 'package:provider/provider.dart';
import '../../app/app_state.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../shared/widgets/list_rows.dart';
import '../settings/settings_kit.dart';
export '../../services/tor_transport.dart' show filtersAvailable, torAvailable;
export '../../services/tor_session.dart' show TorSession, TorPhase;

/// Unmodified SVGs from https://styleguide.torproject.org/brand-assets/.
/// The full-colour logo needs a light background in both themes.
class TorLogo extends StatelessWidget {
  const TorLogo({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: SvgPicture.asset(
        'assets/images/tor-logo.svg',
        width: 96,
        height: 58,
        semanticsLabel: 'Tor',
      ),
    ),
  );
}

Widget torGlyph(double size, Color ink) => SvgPicture.asset(
  'assets/images/tor.svg',
  width: size,
  height: size,
  colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
  excludeFromSemantics: true,
);

Color torInk(BuildContext context, bool connected) {
  final s = AppScheme.of(context);
  return connected
      ? (s.isDark ? const Color(0xffbf96fa) : const Color(0xff7c3ca6))
      : s.inkSecondary;
}

Future<void> _confirmDirect(BuildContext context) async {
  final session = TorSession.instance;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Use a direct connection?'),
      content: const Text(
        'Wallet services will see your IP address. This choice applies to this session.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Use direct connection'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted && !session.connected) {
    await session.select(false);
  }
}

Future<void> toggleTor(BuildContext context) async {
  final session = TorSession.instance;
  if (session.busy) return;
  if (session.connected) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect Tor?'),
        content: const SizedBox(
          width: 330,
          child: Text(
            'Wallet services will see your direct IP address. Your startup preference will stay the same.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (ok != true || !session.connected) return;
  }
  await session.select(!session.connected);
}

class TorSettings extends StatelessWidget {
  const TorSettings({super.key});
  @override
  Widget build(BuildContext context) {
    final session = TorSession.instance;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => SettingsGroup(
        label: 'Tor',
        note: session.connected
            ? 'These are the relays your device is directly connected to. External links and local regtest are unavailable while Tor is active.'
            : 'Turning on Tor routes wallet traffic through Tor. If the connection fails, network access stays blocked.',
        children: [
          ListRow(
            glyph: (size, _) =>
                torGlyph(size, torInk(context, session.connected)),
            title: 'Use Tor',
            subtitle: session.label,
            trailing: ListSwitch(
              value: session.connected,
              onChanged: (_) => toggleTor(context),
              semanticLabel: 'Use Tor',
            ),
          ),
          ListRow(
            icon: Icons.power_settings_new_outlined,
            title: 'Always connect on startup',
            subtitle: 'Connect before the wallet makes any requests',
            trailing: ListSwitch(
              value: context.watch<AppState>().startTor,
              onChanged: context.read<AppState>().setStartTor,
              semanticLabel: 'Always connect on startup',
            ),
          ),
          if (session.connected)
            SettingsRow(
              icon: Icons.hub_outlined,
              title: 'Connected peers · ${session.peers.length}',
              subtitle: session.peers.isEmpty
                  ? 'Waiting for relay information…'
                  : session.peers.join('\n'),
              mono: true,
              wrap: true,
            ),
        ],
      ),
    );
  }
}

class TorGate extends StatelessWidget {
  const TorGate({super.key, this.wallet});
  final Widget? wallet;
  @override
  Widget build(BuildContext context) {
    final session = TorSession.instance;
    return ListenableBuilder(
      listenable: session,
      child: wallet,
      builder: (context, child) {
        final show =
            child == null || session.busy || session.phase == TorPhase.failed;
        return Stack(
          textDirection: TextDirection.ltr,
          fit: StackFit.expand,
          children: [
            if (child != null)
              ExcludeFocus(
                excluding: show,
                child: Offstage(offstage: show, child: child),
              ),
            if (show)
              MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.dark(),
                home: TorProgressView(
                  phase: session.phase,
                  progress: session.progress,
                ),
              ),
          ],
        );
      },
    );
  }
}

class TorProgressView extends StatelessWidget {
  const TorProgressView({
    super.key,
    required this.phase,
    required this.progress,
  });
  final TorPhase phase;
  final int progress;
  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final failed = phase == TorPhase.failed;
    final connecting = phase == TorPhase.connecting;
    final session = TorSession.instance;
    final title = switch (phase) {
      TorPhase.direct || TorPhase.connected => 'Opening wallet',
      TorPhase.disconnecting => 'Disconnecting Tor',
      TorPhase.failed => 'Tor unavailable',
      TorPhase.connecting => 'Connecting to Tor',
    };
    return Scaffold(
      backgroundColor: s.canvas,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: SizedBox(
            width: 332,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (failed)
                  Icon(Icons.link_off_rounded, size: 40, color: s.inkSecondary)
                else
                  const RelayAnimation(),
                const SizedBox(height: 18),
                Text(
                  title,
                  style: AppTypography.galleryTitle.copyWith(color: s.ink),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                if (connecting) ...[
                  Text(
                    '$progress%',
                    style: AppTypography.mono.copyWith(
                      color: torInk(context, true),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Direct connections are blocked.',
                    style: AppTypography.body.copyWith(color: s.inkSecondary),
                  ),
                  const SizedBox(height: 20),
                  TextButton(
                    onPressed: () => _confirmDirect(context),
                    child: const Text('Cancel'),
                  ),
                ],
                if (failed) ...[
                  Text(
                    'Network access is blocked. Retry Tor or explicitly switch to a direct connection.',
                    textAlign: TextAlign.center,
                    style: AppTypography.body.copyWith(color: s.inkSecondary),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => session.select(true),
                    child: const Text('Retry Tor'),
                  ),
                  TextButton(
                    onPressed: () => _confirmDirect(context),
                    child: const Text('Use direct connection'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RelayAnimation extends StatefulWidget {
  const RelayAnimation({super.key});
  @override
  State<RelayAnimation> createState() => _RelayAnimationState();
}

class _RelayAnimationState extends State<RelayAnimation>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
      _motion.value = 0.5;
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(208, 80),
    painter: _RelayPainter(
      _motion,
      torInk(context, true),
      AppScheme.of(context).canvas,
    ),
  );
}

/// Three relays wake up in sequence as the little messenger hops between them.
class _RelayPainter extends CustomPainter {
  _RelayPainter(this.motion, this.violet, this.background)
    : super(repaint: motion);
  final Animation<double> motion;
  final Color violet, background;
  @override
  void paint(Canvas canvas, Size size) {
    final t = motion.value;
    final x = 1 - math.cos(2 * math.pi * t);
    final brush = Paint()
      ..color = violet.withValues(alpha: .25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    const base = 54.0;
    final path = Path()
      ..moveTo(30, base)
      ..quadraticBezierTo(67, -4, 104, base)
      ..quadraticBezierTo(141, -4, 178, base);
    canvas.drawPath(path, brush);
    brush.style = PaintingStyle.fill;
    for (int i = 0; i < 3; i++) {
      final a = math.max(0.0, 1 - (x - i).abs() * 2);
      final p = Offset(30 + i * 74, base);
      canvas.drawCircle(
        p,
        10 + a * 10,
        brush..color = violet.withValues(alpha: .08 + .13 * a),
      );
      canvas.drawCircle(
        p,
        4 + a * 2,
        brush..color = violet.withValues(alpha: .45 + .55 * a),
      );
    }
    final u = x % 1;
    final center = Offset(30 + 74 * x, base - 116 * u * (1 - u));
    canvas.drawCircle(center, 12, brush..color = violet);
    for (final dx in [-3.6, 3.6]) {
      canvas.drawCircle(
        center + Offset(dx, -1.8),
        1.25,
        brush..color = background,
      );
    }
    canvas.drawArc(
      Rect.fromCenter(center: center + const Offset(0, 1), width: 8, height: 7),
      .45,
      math.pi - .9,
      false,
      brush
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RelayPainter old) =>
      old.violet != violet ||
      old.background != background ||
      old.motion != motion;
}
