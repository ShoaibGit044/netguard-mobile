// The text inside the QR code the backend shows at /pair (setup 2), for example
//   netguard://pair?v=1&h=192.168.0.104&p=8765&n=SHOAIB-PC&alt=192.168.137.1
// h = main address, p = port, n = laptop name, alt = other addresses to try.
class PairingCode {
  static const int supportedVersion = 1;

  final String host;
  final int port;
  final String name;
  final List<String> altHosts;

  const PairingCode({
    required this.host,
    required this.port,
    required this.name,
    this.altHosts = const [],
  });

  // Every address, the main one first.
  List<String> get allHosts => [host, ...altHosts];

  // Returns null for anything that is not a valid NetGuard pairing code.
  static PairingCode? parse(String text) {
    Uri uri;
    try {
      uri = Uri.parse(text.trim());
    } on FormatException {
      return null;
    }
    if (uri.scheme != 'netguard' || uri.host != 'pair') return null;
    Map<String, String> q = uri.queryParameters;
    if (int.tryParse(q['v'] ?? '') != supportedVersion) return null;

    String host = (q['h'] ?? '').trim();
    int? port = int.tryParse(q['p'] ?? '');
    if (validateHost(host) != null || port == null || validatePort('$port') != null) return null;

    List<String> alt = [
      for (String part in (q['alt'] ?? '').split(','))
        if (part.trim().isNotEmpty && validateHost(part.trim()) == null && part.trim() != host) part.trim(),
    ];
    return PairingCode(host: host, port: port, name: (q['n'] ?? '').trim(), altHosts: alt);
  }
}

// Form checks for the manual address form. They return an error message, or
// null when the value is fine (the shape TextFormField.validator wants).

final RegExp _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
final RegExp _hostName = RegExp(r'^(?=.{1,253}$)([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$');

String? validateHost(String? value) {
  String text = (value ?? '').trim();
  if (text.isEmpty) return 'Enter the laptop address, e.g. 192.168.0.104';
  if (text.contains('://') || text.contains('/') || text.contains(' ')) {
    return 'Only the address, without http:// or a path';
  }
  Match? m = _ipv4.firstMatch(text);
  if (m != null) {
    for (int i = 1; i <= 4; i++) {
      if (int.parse(m.group(i)!) > 255) return 'Each part of an IP address is 0 to 255';
    }
    return null;
  }
  if (RegExp(r'^[\d.]+$').hasMatch(text)) return 'An IP address has four parts, e.g. 192.168.0.104';
  if (!_hostName.hasMatch(text)) return 'Not a valid address';
  return null;
}

// True for an address on the network (an IP address or localhost). Those are always plain
// ws://; only a tunnel name such as blue-cat.trycloudflare.com can use wss://.
bool isNetworkAddress(String host) {
  String text = host.trim().toLowerCase();
  return text == 'localhost' || _ipv4.hasMatch(text);
}

// Empty is allowed when [allowEmpty] (a secure tunnel address has no port).
String? validatePort(String? value, {bool allowEmpty = false}) {
  String text = (value ?? '').trim();
  if (text.isEmpty) return allowEmpty ? null : 'Enter the port (normally 8765)';
  int? port = int.tryParse(text);
  if (port == null || port < 1 || port > 65535) return 'A port is a number from 1 to 65535';
  return null;
}
