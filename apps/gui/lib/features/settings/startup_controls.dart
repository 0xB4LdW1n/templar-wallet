import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../app/app_state.dart';
import '../../services/startup.dart';
import '../../shared/widgets/list_rows.dart';
import '../../theme/app_scheme.dart';
import 'settings_kit.dart';
import 'tor_controls.dart';
import '../../services/tor_session.dart';

class TorStartupRow extends StatelessWidget {
  const TorStartupRow({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Column(
      children: [
        ListenableBuilder(
          listenable: TorSession.instance,
          builder: (_, _) => ListRow(
            icon: Icons.security,
            title: 'Tor',
            subtitle: TorSession.instance.label,
            chevron: true,
            onTap: () => showTorControls(context),
          ),
        ),
        ListRow(
          icon: Icons.shield_outlined,
          title: 'Start Tor on launch',
          subtitle: 'Connect before any wallet requests',
          trailing: ListSwitch(
            value: app.startTor,
            onChanged: app.setStartTor,
            semanticLabel: 'Start Tor on launch',
          ),
        ),
      ],
    );
  }
}

class ConnectionEditor extends StatefulWidget {
  const ConnectionEditor({super.key, this.explorers = false});
  final bool explorers;
  @override
  State<ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends State<ConnectionEditor> {
  final fields = List.generate(5, (_) => TextEditingController());
  String? error;
  bool ready = false;
  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    fields[3].text = app.btcExplorerUrl;
    fields[4].text = app.liquidExplorerUrl;
    load();
  }

  Future<void> load() async {
    try {
      final config = await NodePreferences.load();
      if (!mounted) return;
      fields[0].text = config.bitcoin;
      fields[1].text = config.liquid;
      fields[2].text = config.relays.replaceAll(',', '\n');
      setState(() => ready = true);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not read network preferences');
    }
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    final app = context.read<AppState>();
    final values = fields.map((f) => f.text.trim()).toList();
    setState(() => ready = false);
    try {
      if (widget.explorers &&
          values.skip(3).any((v) => v.isEmpty || !NodePreferences.valid(v))) {
        throw const FormatException('Use HTTPS URLs for both explorers');
      }
      await NodePreferences(values[0], values[1], values[2]).save();
      if (widget.explorers) {
        await app.setBtcExplorerUrl(values[3]);
        await app.setLiquidExplorerUrl(values[4]);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          ready = true;
          error = e is FormatException
              ? e.message
              : 'Could not save preferences';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Connection settings'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Restart Templar after changing nodes or relays. Leave overrides blank to use defaults. Environment variables take priority.',
          ),
          for (final (i, label) in [
            'Bitcoin Testnet4 Electrum',
            'Liquid testnet Electrum',
            'Payjoin relays · one per line',
            if (widget.explorers) ...['Bitcoin explorer', 'Liquid explorer'],
          ].indexed)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: TextField(
                controller: fields[i],
                enabled: ready,
                autocorrect: false,
                enableSuggestions: false,
                maxLines: i == 2 ? 3 : 1,
                decoration: InputDecoration(
                  labelText: label,
                  hintText: i < 2 ? 'ssl://host:port' : 'https://…',
                ),
              ),
            ),
          if (error != null)
            Text(error!, style: TextStyle(color: AppScheme.of(context).danger)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: ready ? save : null, child: const Text('Save')),
    ],
  );
}

class StartupControls extends StatelessWidget {
  const StartupControls({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return SettingsGroup(
      label: 'On startup',
      note:
          'Starting Tor alone does not route wallet traffic through it. Configure routing separately.',
      children: [
        ListRow(
          icon: Icons.sync,
          title: 'Auto-sync on startup',
          trailing: ListSwitch(
            value: app.autoSync,
            onChanged: app.setAutoSync,
            semanticLabel: 'Auto-sync on startup',
          ),
        ),
        const TorStartupRow(),
        ListRow(
          icon: Icons.tune,
          title: 'Connection settings',
          subtitle: 'Nodes, explorers and Payjoin relays',
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => ChangeNotifierProvider.value(
              value: app,
              child: const ConnectionEditor(explorers: true),
            ),
          ),
        ),
      ],
    );
  }
}
