import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Native launchers use the third line for Payjoin. Flutter resolves nodes.
/// The running engine caches backends, so a change takes effect on restart.
class NodePreferences {
  const NodePreferences(this.bitcoin, this.liquid, this.relays);
  final String bitcoin, liquid, relays;

  // Blank developer fields inherit startup defaults. Only genuine process
  // environment overrides should outrank the developer editor in the engine.
  Map<String, String> resolve(Map<String, String> overrides) => {
    ...overrides,
    if ((overrides['bitcoin'] ?? '').isEmpty) 'bitcoin': bitcoin,
    if ((overrides['liquid'] ?? '').isEmpty) 'liquid': liquid,
  };

  static Future<File> _file() async {
    final root = Platform.isAndroid
        ? (await getApplicationSupportDirectory()).path
        : Platform.environment[Platform.isWindows ? 'APPDATA' : 'HOME'];
    if (root == null || root.isEmpty) {
      throw StateError('No application directory');
    }
    return File('$root/.templar-wallet/endpoints');
  }

  static Future<NodePreferences> load({File? location}) async {
    final file = location ?? await _file();
    if (!await file.exists()) return const NodePreferences('', '', '');
    final lines = await file.readAsLines();
    if (lines.length != 3) {
      throw const FormatException('Invalid endpoint settings');
    }
    return NodePreferences(
      lines[0],
      lines[1].isEmpty ? '' : 'ssl://${lines[1]}',
      lines[2],
    );
  }

  static bool valid(String value, {bool node = false}) {
    if (value.isEmpty) return true;
    final u = Uri.tryParse(value);
    return !RegExp(r'[\s,\\]').hasMatch(value) &&
        u != null &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        !u.hasQuery &&
        !u.hasFragment &&
        (node
            ? u.scheme == 'ssl' &&
                  RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(u.host) &&
                  u.hasPort &&
                  u.port > 0 &&
                  u.port <= 65535 &&
                  u.path.isEmpty
            : u.scheme == 'https');
  }

  Future<void> save({File? location}) async {
    if (!valid(bitcoin, node: true) || !valid(liquid, node: true)) {
      throw const FormatException('Use ssl://host:port for Electrum');
    }
    final urls = relays
        .split(RegExp(r'[,\s]+'))
        .where((s) => s.isNotEmpty)
        .toSet();
    if (!urls.every((s) => valid(s))) {
      throw const FormatException('Use HTTPS URLs for Payjoin relays');
    }
    final file = location ?? await _file();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      '$bitcoin\n${liquid.replaceFirst("ssl://", "")}\n${urls.join(",")}\n',
      flush: true,
    );
    await tmp.rename(file.path);
  }
}
