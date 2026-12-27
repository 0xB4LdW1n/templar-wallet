import 'package:flutter/material.dart';
import '../../services/tor_session.dart';

Future<void> showTorControls(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _Controls());

class TorGate extends StatelessWidget {
  const TorGate({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: const Scaffold(
      backgroundColor: Color(0xff101113),
      body: _Controls(startup: true),
    ),
  );
}

class _Controls extends StatelessWidget {
  const _Controls({this.startup = false});
  final bool startup;
  @override
  Widget build(BuildContext context) {
    final network = TorSession.instance;
    return ListenableBuilder(
      listenable: network,
      builder: (_, _) => AlertDialog(
        scrollable: true,
        icon: Icon(
          Icons.shield_outlined,
          color: network.active ? Colors.green : Colors.redAccent,
        ),
        title: Text('Tor · ${network.label}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (network.busy) ...[
              LinearProgressIndicator(
                value: network.progress == 0 ? null : network.progress / 100,
              ),
              const SizedBox(height: 16),
            ],
            Text(
              network.failed
                  ? 'Tor is unavailable. Wallet requests are blocked.'
                  : network.busy
                  ? 'Waiting for the built-in Tor client. No direct fallback.'
                  : 'Use the built-in Tor client for this session. External links and unsupported connections are blocked in Tor mode.',
            ),
          ],
        ),
        actions: [
          if (!startup)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          if (!network.busy && !network.active)
            FilledButton(
              onPressed: () => network.select(true),
              child: Text(network.failed ? 'Retry Tor' : 'Connect to Tor'),
            ),
          if (network.failed || network.busy || network.active)
            TextButton(
              onPressed: () async {
                final yes = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Use a direct connection?'),
                    content: const Text(
                      'Wallet services will see your IP address. This choice applies to this session.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Use direct connection'),
                      ),
                    ],
                  ),
                );
                if (yes == true && context.mounted) await network.select(false);
              },
              child: const Text('Use direct connection'),
            ),
        ],
      ),
    );
  }
}
