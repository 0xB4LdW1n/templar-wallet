import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../bridge/ffi_wallet_bridge.dart';
import 'tor_transport.dart';

enum TorPhase { direct, connecting, connected, disconnecting, failed }

class TorSession extends ChangeNotifier {
  TorSession._();
  static final instance = TorSession._();
  final firstConnection = Completer<void>();
  WalletTransport _transport = WalletTransport();
  bool busy = false, failed = false, active = false;
  int progress = 0;
  int _attempt = 0;
  Future<void> _pending = Future.value();
  Timer? _monitor;

  // Separate isolates can reach native code out of order. Serialize mode
  // changes, including a direct selection during bootstrap.
  Future<Map<String, dynamic>> _change(Map<String, dynamic> request) {
    final next = _pending.then((_) => FfiWalletBridge.network(request));
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  void _watch(int attempt) {
    _monitor = Timer(const Duration(seconds: 5), () async {
      try {
        final status = await FfiWalletBridge.network({'mode': 'status'});
        if (attempt != _attempt) return;
        if (status['mode'] != 'tor' || status['progress'] != 100) {
          throw StateError('Tor unavailable');
        }
        _updatePeers(status);
        _watch(attempt);
      } catch (_) {
        if (attempt != _attempt) return;
        suspend();
        failed = true;
        notifyListeners();
      }
    });
  }

  bool get usable => !busy && !failed && (active || WalletTransport.direct);
  bool _targetTor = false;
  bool get connected => active;
  List<String> peers = const [];
  TorPhase get phase => failed
      ? TorPhase.failed
      : busy
      ? (_targetTor ? TorPhase.connecting : TorPhase.disconnecting)
      : (active ? TorPhase.connected : TorPhase.direct);
  String get label => switch (phase) {
    TorPhase.connected => 'Tor connected',
    TorPhase.direct => 'Tor disconnected',
    TorPhase.failed => 'Tor unavailable',
    TorPhase.disconnecting => 'Disconnecting Tor',
    TorPhase.connecting => 'Connecting to Tor',
  };

  void _updatePeers(Map<String, dynamic> result) {
    final next = (result['peers'] as List?)?.cast<String>() ?? const <String>[];
    if (!listEquals(next, peers)) {
      peers = List.unmodifiable(next);
      notifyListeners();
    }
  }

  void suspend() {
    _monitor?.cancel();
    WalletTransport.suspended = true;
    WalletTransport.direct = false;
    _transport.retire();
    HttpOverrides.global = _transport;
    active = false;
    peers = const [];
  }

  Future<void> select(bool tor) async {
    final attempt = ++_attempt;
    suspend();
    _targetTor = tor;
    busy = true;
    progress = 0;
    failed = false;
    notifyListeners();
    try {
      if (tor) {
        final root = await getApplicationSupportDirectory();
        if (attempt != _attempt) return;
        final rng = Random.secure();
        final token = List.generate(
          32,
          (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        var result = await _change({
          'mode': 'tor',
          'root': '${root.path}/templar-arti',
          'token': token,
        });
        while (attempt == _attempt) {
          if (result['mode'] != 'tor') throw StateError('Tor required');
          progress = result['progress'] as int;
          if (progress == 100) break;
          notifyListeners();
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (attempt != _attempt) return;
          result = await FfiWalletBridge.network({'mode': 'status'});
        }
        if (attempt != _attempt) return;
        _transport = TorTransport(result['port'] as int, token);
        _updatePeers(result);
        active = true;
        _watch(attempt);
      } else {
        final result = await _change({'mode': 'direct'});
        if (attempt != _attempt) return;
        if (result['mode'] != 'direct') throw StateError('Network unavailable');
        _transport = WalletTransport();
        WalletTransport.direct = true;
      }
      HttpOverrides.global = _transport;
      WalletTransport.suspended = false;
      if (!firstConnection.isCompleted) firstConnection.complete();
    } catch (_) {
      if (attempt != _attempt) return;
      failed = true;
    }
    busy = false;
    notifyListeners();
  }
}
