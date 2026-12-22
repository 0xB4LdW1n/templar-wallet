import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../bridge/ffi_wallet_bridge.dart';
import 'tor_transport.dart';

enum TorPhase { direct, draining, connecting, connected, disconnecting, failed }

class TorSession extends ChangeNotifier {
  TorSession._();
  static final instance = TorSession._();
  static const _pref = 'tor_on_startup';
  TorPhase _phase = TorPhase.direct;
  TorPhase get phase => _phase;
  bool get connected => _phase == TorPhase.connected;
  bool get busy =>
      _phase == TorPhase.connecting ||
      _phase == TorPhase.draining ||
      _phase == TorPhase.disconnecting;
  String get label => switch (_phase) {
    TorPhase.connected => 'Tor connected',
    TorPhase.direct => 'Tor disconnected',
    TorPhase.failed => 'Tor unavailable',
    TorPhase.disconnecting => 'Disconnecting Tor',
    TorPhase.draining => 'Finishing network requests',
    TorPhase.connecting => 'Connecting to Tor',
  };
  int _progress = 0;
  int get progress => _progress;
  bool _onStartup = false;
  bool get onStartup => _onStartup;
  List<String> _peers = const [];
  List<String> get peers => _peers;
  WalletTransport? _transport;
  Process? _helper;
  final _startup = Completer<void>();

  Future<void> setStartup(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_pref, value)) {
      throw StateError('Could not save Tor preference');
    }
    _onStartup = value;
    notifyListeners();
  }

  Future<void> initialize() async {
    _suspend();
    _onStartup =
        (await SharedPreferences.getInstance()).getBool(_pref) ?? false;
    unawaited(switchTo(_onStartup));
    await _startup.future;
  }

  void _suspend() {
    WalletTransport.direct = false;
    _transport?.retire();
    _transport = WalletTransport()..stopped = true;
    HttpOverrides.global = _transport;
  }

  void _activate(WalletTransport next, TorPhase phase) {
    _transport?.retire();
    HttpOverrides.global = _transport = next;
    WalletTransport.direct = phase == TorPhase.direct;
    _phase = phase;
    stderr.writeln(
      phase == TorPhase.connected
          ? 'Templar: Tor route ready'
          : 'Templar: direct route ready',
    );
    if (!_startup.isCompleted) _startup.complete();
    notifyListeners();
  }

  Future<void> _stop() async {
    final child = _helper;
    _helper = null;
    _peers = const [];
    if (child == null) return;
    try {
      await child.stdin.close();
      await child.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      child.kill();
    }
  }

  bool _cancelled = false;
  void cancel() {
    if (_phase != TorPhase.connecting) return;
    _cancelled = true;
    _helper?.kill();
  }

  Future<void> switchTo(bool tor) async {
    if (busy || (tor && connected)) return;
    _phase = tor ? TorPhase.draining : TorPhase.disconnecting;
    _progress = 0;
    _suspend();
    notifyListeners();
    try {
      await FfiWalletBridge.setRoute(0);
      await _stop();
      if (!tor) {
        await FfiWalletBridge.setRoute(1);
        _activate(WalletTransport(), TorPhase.direct);
        return;
      }
      _cancelled = false;
      _phase = TorPhase.connecting;
      notifyListeners();
      final rng = Random.secure();
      final token = List.generate(
        32,
        (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final path = File(
        Platform.resolvedExecutable,
      ).parent.parent.uri.resolve('Helpers/tor_check').toFilePath();
      final child = await Process.start(path, ['--session']);
      _helper = child;
      if (_cancelled) {
        throw StateError('Cancelled');
      }
      unawaited(child.stderr.drain<void>());
      child.stdin.add(ascii.encode(token));
      await child.stdin.flush();
      final ready = Completer<int>();
      int? port;
      final timer = Timer(const Duration(seconds: 135), () {
        if (!ready.isCompleted) {
          ready.completeError(TimeoutException('Tor bootstrap'));
        }
      });
      var endedDuringSwitch = false;
      void ended() {
        endedDuringSwitch = true;
        if (child != _helper) return;
        if (!ready.isCompleted) {
          ready.completeError(StateError('Tor unavailable'));
        } else if (!busy) {
          _suspend();
          _phase = TorPhase.failed;
          _peers = const [];
          notifyListeners();
          // A lost helper leaves Rust pinned to the dead Tor port. Only
          // an explicit user choice can return to direct connections.
        }
      }

      child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (child != _helper) return;
              if (line.startsWith('PEERS ')) {
                _peers = List.unmodifiable(
                  line.substring(6).split(',').where((p) => p.isNotEmpty),
                );
                notifyListeners();
              } else if (line.startsWith('PORT ')) {
                port = int.tryParse(line.substring(5));
              } else {
                final n = int.tryParse(line);
                if (n == null || n < 0 || n > 100) {
                  child.kill();
                  return;
                }
                _progress = n;
                notifyListeners();
                if (n == 100 && !ready.isCompleted) {
                  final p = port;
                  if (p == null || p < 1 || p > 65535) {
                    child.kill();
                    return;
                  }
                  ready.complete(p);
                }
              }
            },
            onDone: ended,
            onError: (Object _) {
              child.kill();
              ended();
            },
          );
      final endpoint = await ready.future.whenComplete(timer.cancel);
      await FfiWalletBridge.setRoute(2, port: endpoint, token: token);
      if (_cancelled || _helper != child || endedDuringSwitch) {
        throw StateError('Tor closed');
      }
      _activate(TorTransport(endpoint, token), TorPhase.connected);
    } catch (_) {
      await _stop();
      _phase = TorPhase.failed;
      notifyListeners();
    }
  }
}
