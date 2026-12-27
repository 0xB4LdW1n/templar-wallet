import 'dart:convert';
import 'dart:io';

// Both capabilities are linked into wallet-ffi, including Android builds.
const torAvailable = true;
const filtersAvailable = true;

/// Each network generation owns its own HTTP pools. Retire even idle direct
/// sockets and in-flight redirects before allowing Tor to become visible.
class WalletTransport extends HttpOverrides {
  final _clients = <WeakReference<HttpClient>>[];
  bool stopped = false;
  static int generation = 0;
  static bool direct = true;
  static bool suspended = false;

  void retire() {
    stopped = true;
    for (final ref in _clients) {
      ref.target?.close(force: true);
    }
    _clients.clear();
    generation++;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    if (stopped) {
      throw const SocketException('Network suspended');
    }
    final client = super.createHttpClient(context);
    _clients.removeWhere((ref) => ref.target == null);
    _clients.add(WeakReference(client));
    return client;
  }
}

/// One upstream for all dart:io clients, including package:http redirects.
/// The only socket dialled here is numeric loopback. Dart handles the HTTPS
/// CONNECT tunnel and validates the certificate against the original host.
class TorTransport extends WalletTransport {
  TorTransport(this.port, this._token);
  final int port;
  final String _token;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      if (stopped || uri.scheme != 'https') {
        throw const HttpException('Tor requires HTTPS');
      }
      return 'PROXY 127.0.0.1:$port';
    };
    client.connectionFactory = (uri, host, proxyPort) async {
      if (stopped ||
          uri.scheme != 'https' ||
          host != '127.0.0.1' ||
          proxyPort != port) {
        throw const SocketException('Tor required');
      }
      final task = await Socket.startConnect(
        InternetAddress.loopbackIPv4,
        port,
      );
      return ConnectionTask.fromSocket(
        task.socket.then((s) {
          if (stopped) {
            s.destroy();
            throw const SocketException('Tor stopped');
          }
          s.add(ascii.encode('T$_token'));
          return s;
        }),
        task.cancel,
      );
    };
    return client;
  }
}
