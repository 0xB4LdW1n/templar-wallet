// Run with dart tool/check_tor.dart /path/to/tor_check.
// The only public request checks the exit flag; never log the IP.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:templar_wallet/services/tor_transport.dart';

Future<void> main(List<String> args) async {
  final rng = Random.secure();
  final key = List.generate(
    32,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final child = await Process.start(args.single, ['--wallet']);
  child.stderr.drain<void>();
  child.stdin.add(ascii.encode(key));
  final target = Uri.https('check.torproject.org', '/api/ip');
  try {
    int? port;
    await for (final line
        in child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .timeout(const Duration(seconds: 135))) {
      if (line.startsWith('PORT ')) port = int.parse(line.substring(5));
      if (line == '100') break;
    }
    if (port == null) throw StateError('Tor not ready');
    Future<void> check(String token, Uri uri, {required bool expectTor}) async {
      HttpOverrides.global = TorTransport(port!, token);
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 30);
      try {
        final request = await client.getUrl(uri);
        final response = await request.close();
        if (!expectTor) throw StateError('Unexpected successful request');
        final data = jsonDecode(await utf8.decoder.bind(response).join());
        if (data['IsTor'] != true) throw StateError('Tor exit not detected');
      } on IOException {
        if (expectTor) rethrow;
      } finally {
        client.close(force: true);
      }
    }

    await check('0' * 64, target, expectTor: false);
    await check(key, Uri.http('example.org', '/'), expectTor: false);
    await check(key, target, expectTor: true);
    await child.stdin.close();
    await child.exitCode;
    await check(key, target, expectTor: false);
    stdout.writeln(
      'Tor exit confirmed. Wrong token, HTTP and stopped service blocked.',
    );
  } finally {
    child.kill();
  }
}
