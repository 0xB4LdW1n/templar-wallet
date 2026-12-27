import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../bridge/wallet_bridge.dart';
import '../features/utxos/models/utxo.dart';
import '../shared/models/cosigner_label.dart';
import 'address_label_store.dart';
import 'cosigner_label_store.dart';
import 'utxo_label_store.dart';
import 'wallet_customization_store.dart';

typedef _Json = Map<String, dynamic>;

/// Rebuild ownership from the local wallet. File contents never determine
/// which wallet, addresses or outpoints can be modified.
class WalletMetadata {
  WalletMetadata._(
    this.bridge,
    this.id,
    this.identity,
    this.name,
    this.signers,
  );
  final WalletBridge bridge;
  final String id, identity, name;
  final Set<String> signers;
  final addresses = <String>{};
  final coins = <String, Map<String, Utxo>>{};

  static Future<WalletMetadata> read(WalletBridge bridge, String id) async {
    final info = await bridge.getWalletInfo(id);
    final summary = await bridge.getWalletSummary(id);
    final descriptor = info.receiveDescriptor.split('#').first;
    final liquid = info.liquidDescriptor?.split('#').first;
    if (descriptor.isEmpty && (liquid ?? '').isEmpty && info.xpub.isEmpty) {
      throw const FormatException('Wallet identity unavailable');
    }
    final key = jsonEncode([
      info.network,
      info.liquidNetwork,
      descriptor.isEmpty ? info.xpub : descriptor,
      liquid,
    ]);
    final result = WalletMetadata._(
      bridge,
      id,
      sha256.convert(utf8.encode(key)).toString(),
      info.name,
      {
        for (var i = 0; i < info.cosignerKeys.length; i++)
          cosignerId(info.cosignerKeys, i),
      },
    );
    for (final ticker in ['BTC', 'LBTC']) {
      if (!summary.assets.any((a) => a.ticker == ticker)) continue;
      final chain = ticker == 'BTC' ? 'BTC' : 'Liquid';
      final utxos = await bridge.listUtxos(id, chain);
      result.coins[chain] = {for (final u in utxos) u.outpoint: u};
      result.addresses.addAll(utxos.map((u) => u.address).whereType<String>());
      for (final a in [
        await bridge.generateReceiveAddress(id, ticker),
        ...await bridge.listPreviousAddresses(id, ticker),
      ]) {
        result.addresses.add(a.address);
        if (a.unconfidentialAddress case final address?) {
          result.addresses.add(address);
        }
      }
    }
    result.addresses.remove('');
    await AddressLabelStore.instance.load();
    return result;
  }

  Future<String> export() async {
    final custom = await WalletCustomizationStore.instance.load(id);
    final labels = await UtxoLabelStore.instance.getAllLabels();
    final marks = AddressLabelStore.instance;
    final cosigners = await CosignerLabelStore.instance.load(id);
    return jsonEncode({
      'format': 'templar-metadata-v1',
      'wallet': identity,
      'name': custom.nameOverride ?? name,
      'accent': custom.accentColor,
      'signers': {
        for (final k in signers)
          if (cosigners[k] != null) k: cosigners[k]!.toJson(),
      },
      'addresses': {
        for (final a in addresses)
          if (marks.labelFor(a) != null || marks.pickedHueFor(a) != null)
            a: {'label': marks.labelFor(a) ?? '', 'hue': marks.pickedHueFor(a)},
      },
      'coins': {
        for (final chain in coins.entries)
          chain.key: {
            for (final u in chain.value.values)
              if (labels.containsKey(u.outpoint) || u.isFrozen)
                u.outpoint: {'label': labels[u.outpoint], 'frozen': u.isFrozen},
          },
      },
    });
  }

  /// Validate the complete file before the first write. Never thaw a coin
  /// from an older snapshot, or restore a transient transaction reservation.
  Future<int> restore(String raw) async {
    final data = jsonDecode(raw) as _Json;
    if (data['format'] != 'templar-metadata-v1' || data['wallet'] != identity) {
      throw const FormatException('Wrong wallet, network or file version');
    }
    final title = data['name'] as String;
    final accent = data['accent'] as int?;
    final people = (data['signers'] as _Json).map(
      (k, v) => MapEntry(k, CosignerLabel.fromJson(k, v as _Json)),
    );
    final marks = (data['addresses'] as _Json).map(
      (k, v) => MapEntry(k, (v['label'] as String, v['hue'] as int?)),
    );
    final outputs = (data['coins'] as _Json).map(
      (k, v) => MapEntry(
        k,
        (v as _Json).map(
          (p, m) => MapEntry(p, (m['label'] as String?, m['frozen'] as bool)),
        ),
      ),
    );
    if (title.trim().isEmpty ||
        title.length > 256 ||
        (accent != null && (accent < 0 || accent > 0xffffffff)) ||
        !signers.containsAll(people.keys) ||
        people.values.any((p) => (p.name?.length ?? 0) > 256) ||
        marks.values.any(
          (m) =>
              m.$1.length > AddressLabelStore.maxLength ||
              (m.$2 != null &&
                  (m.$2! < 0 || m.$2! >= AddressLabelStore.hueCount)),
        ) ||
        outputs.values.any(
          (rows) => rows.values.any((m) => (m.$1?.length ?? 0) > 1024),
        )) {
      throw const FormatException('Invalid metadata');
    }
    // An older export may reference spent coins or a receive address that
    // this installation has not derived yet. Only merge local matches.
    final before =
        marks.length +
        outputs.values.fold<int>(0, (n, rows) => n + rows.length);
    marks.removeWhere((address, _) => !addresses.contains(address));
    for (final chain in outputs.entries) {
      chain.value.removeWhere(
        (point, _) => coins[chain.key]?.containsKey(point) != true,
      );
    }
    final skipped =
        before -
        marks.length -
        outputs.values.fold<int>(0, (n, rows) => n + rows.length);
    if (title != name) await bridge.renameWallet(id, title);
    for (final chain in outputs.entries) {
      final freeze = [
        for (final e in chain.value.entries)
          if (e.value.$2 && !coins[chain.key]![e.key]!.isFrozen) e.key,
      ];
      if (freeze.isNotEmpty) {
        await bridge.setUtxosFrozen(
          walletId: id,
          chain: chain.key,
          outpoints: freeze,
          frozen: true,
        );
      }
    }
    await UtxoLabelStore.instance.merge({
      for (final rows in outputs.values)
        for (final e in rows.entries) e.key: ?e.value.$1,
    });
    await AddressLabelStore.instance.merge(marks);
    final cs = CosignerLabelStore.instance;
    await cs.save(id, {...await cs.load(id), ...people});
    final ws = WalletCustomizationStore.instance;
    await ws.save(
      (await ws.load(id)).copyWith(nameOverride: title, accentColor: accent),
    );
    return skipped;
  }
}
