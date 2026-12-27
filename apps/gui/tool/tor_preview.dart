// Standalone prototype. Never imported by the wallet.
import 'dart:async';
import 'dart:ffi' as ffi;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:templar_wallet/features/wallet_picker/tor_check.dart';
import 'package:templar_wallet/theme/app_scheme.dart';
import 'package:templar_wallet/theme/app_theme.dart';
import 'package:templar_wallet/theme/app_typography.dart';

const torViolet = Color(0xffbf96fa);

Widget onion(double size) => torGlyph(size, torViolet);

// The caller owns the connection state. A tap never sets it to ready.
class TorButton extends StatefulWidget {
  const TorButton({super.key, required this.active, required this.onTap});
  final bool active;
  final VoidCallback onTap;

  @override
  State<TorButton> createState() => _TorButtonState();
}

class _TorButtonState extends State<TorButton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate();
  }

  @override
  void didUpdateWidget(TorButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _animate();
  }

  void _animate() {
    if (widget.active && !MediaQuery.disableAnimationsOf(context)) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 1;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: widget.active ? 'Disconnect Tor' : 'Connect to Tor',
    onPressed: widget.onTap,
    icon: widget.active
        ? FadeTransition(
            opacity: _pulse
                .drive(CurveTween(curve: Curves.easeInOut))
                .drive(Tween(begin: 0.62, end: 1.0)),
            child: onion(22),
          )
        : ColorFiltered(
            colorFilter: ColorFilter.mode(
              AppScheme.of(context).inkSecondary,
              BlendMode.srcIn,
            ),
            child: onion(22),
          ),
  );
}

Widget startup(AppScheme s, int progress, {bool demo = false}) => ColoredBox(
  color: s.chrome,
  child: Center(
    child: SizedBox(
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const TorLogo(),
          const SizedBox(height: 26),
          Text('Connecting to Tor', style: AppTypography.pageTitle),
          const SizedBox(height: 12),
          Text(
            demo
                ? 'Testing the connection without opening a wallet.'
                : 'Your wallet stays locked until Tor is ready.',
            style: AppTypography.body.copyWith(color: s.inkSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),
          LinearProgressIndicator(
            value: progress / 100,
            minHeight: 5,
            color: torViolet,
            backgroundColor: s.panelInset,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                'Connecting to the Tor network',
                style: AppTypography.caption.copyWith(color: s.inkSecondary),
              ),
              const Spacer(),
              Text(
                '$progress%',
                style: AppTypography.mono.copyWith(color: torViolet),
              ),
            ],
          ),
        ],
      ),
    ),
  ),
);

/// Runs only with the separately built network example. There is no
/// wallet engine in this preview and no persistent privacy preference.
class TorConnectionDemo extends StatefulWidget {
  const TorConnectionDemo({super.key, required this.command});
  final int Function(int) command;

  @override
  State<TorConnectionDemo> createState() => _TorConnectionDemoState();
}

class _TorConnectionDemoState extends State<TorConnectionDemo> {
  Timer? _timer;
  int _status = -1;

  void _update(int command) {
    final status = widget.command(command);
    if (_status != status) setState(() => _status = status);
    if (status < 0) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _update(0),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.command(2);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final active = _status >= 0;
    final connected = _status == 100;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Templar · Tor preview'),
        actions: [
          TorButton(active: active, onTap: () => _update(active ? 2 : 1)),
          const SizedBox(width: 16),
        ],
      ),
      body: active && !connected
          ? startup(s, _status, demo: true)
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    connected
                        ? 'Tor connected'
                        : _status == -2
                        ? 'Connection failed'
                        : 'Tor is off',
                    style: AppTypography.pageTitle,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Network test only. No wallet is open.',
                    style: AppTypography.body.copyWith(color: s.inkSecondary),
                  ),
                ],
              ),
            ),
    );
  }
}

const previewLibrary = String.fromEnvironment('TOR_PREVIEW_LIB');

int Function(int) loadPreview() {
  if (previewLibrary.isEmpty) {
    throw StateError('Build the tor_preview example and set TOR_PREVIEW_LIB.');
  }
  return ffi.DynamicLibrary.open(
    previewLibrary,
  ).lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
    'templar_preview_tor',
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: TorConnectionDemo(command: loadPreview()),
    ),
  );
}
