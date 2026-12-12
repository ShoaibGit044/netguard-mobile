import 'packet_row.dart';

// How far back the time filter looks.
enum TimeRange { all, last10s, last30s, last1m, last5m, custom }

// The Wireshark-style filter of the live packet table.
//   src / dst : exact IP ("192.168.0.104"), prefix ("192.168.0." or "192.168.0.*")
//               or an IPv4 network ("192.168.0.0/24"). Empty = any.
//   proto     : TCP, UDP, DNS, HTTP, HTTPS, ICMP or OTHER. Empty = any.
//   time      : last N seconds (by the backend clock) or a clock range From - To.
// The IP and protocol parts can also be sent to the backend, so the capture
// itself only keeps matching packets. The time part only hides rows.
class PacketFilter {
  final String src;
  final String dst;
  final String proto;
  final TimeRange timeRange;
  final String from; // "HH:MM" or "HH:MM:SS", used when timeRange is custom
  final String to;

  const PacketFilter({
    this.src = '',
    this.dst = '',
    this.proto = '',
    this.timeRange = TimeRange.all,
    this.from = '',
    this.to = '',
  });

  static const PacketFilter empty = PacketFilter();

  bool get hasAddressOrProtocol => src.isNotEmpty || dst.isNotEmpty || proto.isNotEmpty;

  bool get isActive => hasAddressOrProtocol || timeRange != TimeRange.all;

  static int? secondsOf(TimeRange range) {
    switch (range) {
      case TimeRange.last10s:
        return 10;
      case TimeRange.last30s:
        return 30;
      case TimeRange.last1m:
        return 60;
      case TimeRange.last5m:
        return 300;
      default:
        return null;
    }
  }

  // [nowTs] is the newest backend timestamp (seconds since 1970).
  bool matches(PacketRow row, {double nowTs = 0}) {
    if (proto.isNotEmpty && row.proto != proto) return false;
    if (!ipMatches(src, row.src)) return false;
    if (!ipMatches(dst, row.dst)) return false;

    int? seconds = secondsOf(timeRange);
    if (seconds != null && nowTs > 0 && row.ts > 0 && row.ts < nowTs - seconds) return false;

    if (timeRange == TimeRange.custom) {
      String? low = _clock(from, '000');
      String? high = _clock(to, '999');
      if (low != null && row.time.compareTo(low) < 0) return false;
      if (high != null && row.time.compareTo(high) > 0) return false;
    }
    return true;
  }

  // "9:5" -> null (not valid), "09:05" -> "09:05:00.000", "09:05:07" -> "09:05:07.000"
  static String? _clock(String text, String millis) {
    List<String> parts = text.trim().split(':');
    if (text.trim().isEmpty || parts.length < 2 || parts.length > 3) return null;
    List<String> padded = [];
    for (String part in parts) {
      int? value = int.tryParse(part);
      if (value == null || value < 0 || value > 59) return null;
      padded.add(value.toString().padLeft(2, '0'));
    }
    if (padded.length == 2) padded.add(millis == '999' ? '59' : '00');
    return '${padded.join(':')}.$millis';
  }

  // Same rules as the backend (capture_filter.py).
  static bool ipMatches(String rule, String ip) {
    String r = rule.trim();
    if (r.isEmpty) return true;
    if (r.contains('/')) return _inNetwork(r, ip);
    if (r.endsWith('*')) return ip.startsWith(r.substring(0, r.length - 1));
    if (r.endsWith('.')) return ip.startsWith(r);
    return ip == r;
  }

  static int? _ipv4(String text) {
    List<String> parts = text.split('.');
    if (parts.length != 4) return null;
    int value = 0;
    for (String part in parts) {
      int? n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return null;
      value = value * 256 + n;
    }
    return value;
  }

  static bool _inNetwork(String cidr, String ip) {
    List<String> halves = cidr.split('/');
    if (halves.length != 2) return false;
    int? network = _ipv4(halves[0]);
    int? bits = int.tryParse(halves[1]);
    int? address = _ipv4(ip);
    if (network == null || bits == null || address == null || bits < 0 || bits > 32) return false;
    int size = 1; // addresses in the network (multiplied, because << is only 32 bit on the web)
    for (int i = 0; i < 32 - bits; i++) {
      size *= 2;
    }
    int start = (network ~/ size) * size;
    return address >= start && address < start + size;
  }

  // Returns a short message when [text] cannot be an IP address or prefix, else null.
  static String? checkAddress(String text) {
    String t = text.trim();
    if (t.isEmpty) return null;
    if (t.length > 64 || !RegExp(r'^[0-9a-fA-F:.*/]+$').hasMatch(t)) {
      return '"$t" is not an IP address, prefix or network.';
    }
    if (t.contains('/') && !_validCidr(t)) return '"$t" is not a valid network (example 192.168.0.0/24).';
    return null;
  }

  static bool _validCidr(String cidr) {
    List<String> halves = cidr.split('/');
    if (halves.length != 2) return false;
    int? bits = int.tryParse(halves[1]);
    if (bits == null) return false;
    if (halves[0].contains(':')) return bits >= 0 && bits <= 128; // IPv6: backend checks the rest
    return _ipv4(halves[0]) != null && bits >= 0 && bits <= 32;
  }

  PacketFilter copyWith({
    String? src,
    String? dst,
    String? proto,
    TimeRange? timeRange,
    String? from,
    String? to,
  }) {
    return PacketFilter(
      src: src ?? this.src,
      dst: dst ?? this.dst,
      proto: proto ?? this.proto,
      timeRange: timeRange ?? this.timeRange,
      from: from ?? this.from,
      to: to ?? this.to,
    );
  }
}
