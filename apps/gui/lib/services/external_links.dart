import 'package:url_launcher/url_launcher.dart' as launcher;
import 'tor_transport.dart';

export 'package:url_launcher/url_launcher.dart' show LaunchMode;

// Never pass wallet URLs to an external application while Tor is selected.
Future<bool> canLaunchUrl(Uri uri) async =>
    WalletTransport.direct && await launcher.canLaunchUrl(uri);
Future<bool> launchUrl(Uri uri, {required launcher.LaunchMode mode}) async =>
    WalletTransport.direct && await launcher.launchUrl(uri, mode: mode);
