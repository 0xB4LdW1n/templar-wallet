import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../app/app_state.dart';
import '../../bridge/bridge_provider.dart';
import '../../services/file_export.dart';
import '../../services/wallet_customization_store.dart';
import '../../services/wallet_metadata.dart';
import '../../shared/widgets/list_rows.dart';
import 'settings_kit.dart';

class MetadataGroup extends StatefulWidget {
  const MetadataGroup({super.key, required this.walletId});
  final String walletId;
  @override
  State<MetadataGroup> createState() => _MetadataGroupState();
}

class _MetadataGroupState extends State<MetadataGroup> {
  bool busy = false;
  Future<void> transfer(bool importing) async {
    if (busy) return;
    setState(() => busy = true);
    final id = widget.walletId;
    void message(String text) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    }

    try {
      final snapshot = await WalletMetadata.read(walletBridge, id);
      if (!mounted || id != widget.walletId) return;
      if (!importing) {
        final bytes = utf8.encode(await snapshot.export());
        if (!mounted) return;
        final path = await FileExport.saveOrShare(
          context,
          suggestedName: 'templar-metadata.json',
          bytes: bytes,
          mimeType: 'application/json',
        );
        if (path != null) message('Wallet metadata exported');
        return;
      }
      final file = await FileExport.pickFile(
        label: 'Templar metadata',
        extensions: ['json'],
        uniformTypeIdentifiers: ['public.json'],
      );
      if (file == null) return;
      if (await file.length() > 8 * 1024 * 1024) {
        throw const FormatException('Metadata file exceeds 8 MB');
      }
      final raw = await file.readAsString();
      if (!mounted || id != widget.walletId) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Import wallet metadata?'),
          content: const Text(
            'Use only a trusted export. Matching names, colours and labels will be replaced. Imported freezes apply to your coins. Existing freezes stay in place.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Import'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted || id != widget.walletId) return;
      final skipped = await snapshot.restore(raw);
      final custom = await WalletCustomizationStore.instance.load(id);
      if (!mounted) return;
      final app = context.read<AppState>();
      if (app.activeWalletId == id) {
        app.applyWalletAppearance(custom.nameOverride!, custom.accentColor);
        app.bumpSync();
      }
      message(
        skipped == 0
            ? 'Metadata imported'
            : 'Metadata imported. $skipped unmatched addresses or coins skipped. Sync and retry if needed.',
      );
    } on FormatException catch (e) {
      message(e.source == null ? e.message : 'Invalid JSON file');
    } catch (_) {
      message('Could not complete the transfer. Check the file and wallet.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsGroup(
    label: 'Wallet metadata',
    note:
        'Plaintext JSON contains private labels, addresses and coin references. Keep it safe. Restore and sync your wallet separately before importing.',
    children: [
      ListRow(
        icon: Icons.file_upload_outlined,
        title: 'Export metadata',
        subtitle: 'Names, colours, address labels, coin labels and freezes',
        onTap: busy ? null : () => transfer(false),
      ),
      ListRow(
        icon: Icons.file_download_outlined,
        title: 'Import metadata',
        onTap: busy ? null : () => transfer(true),
      ),
      if (busy) const LinearProgressIndicator(),
    ],
  );
}
