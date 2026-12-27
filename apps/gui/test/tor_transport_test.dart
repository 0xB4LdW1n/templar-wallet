import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:templar_wallet/services/tor_transport.dart';
import 'package:templar_wallet/services/wallet_links.dart';

void main() {
  test(
    'HTTPS goes to authenticated loopback with an unresolved hostname',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final token = 'a' * 64;
      final route = TorTransport(server.port, token);
      addTearDown(route.retire);
      final client = route.createHttpClient(null);
      final received = server.first.then((socket) async {
        var s = '';
        await for (final bytes in socket) {
          s += ascii.decode(bytes);
          if (s.contains('\r\n\r\n')) {
            socket.destroy();
            break;
          }
        }
        return s;
      });
      await expectLater(
        client
            .getUrl(Uri.parse('https://wallet.invalid/private'))
            .then((req) => req.close()),
        throwsA(anything),
      );
      final header = await received.timeout(const Duration(seconds: 3));
      expect(
        header,
        startsWith('T${token}CONNECT wallet.invalid:443 HTTP/1.1'),
      );
      expect(header, isNot(contains('private')));
    },
  );
  test('no plaintext, external browser or reuse after retirement', () async {
    final route = TorTransport(1, 'b' * 64);
    final client = route.createHttpClient(null);
    await expectLater(
      Future.sync(() => client.getUrl(Uri.parse('http://wallet.invalid'))),
      throwsA(isA<HttpException>()),
    );
    route.retire();
    expect(() => route.createHttpClient(null), throwsA(isA<SocketException>()));
    WalletTransport.direct = false;
    addTearDown(() {
      WalletTransport.direct = true;
    });
    expect(
      await launchUrl(
        Uri.parse('https://wallet.invalid'),
        mode: LaunchMode.externalApplication,
      ),
      isFalse,
    );
  });
}
