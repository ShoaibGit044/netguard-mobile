// Version 2.3: running backends saved under the user in Firestore, and the routes the
// app can try to reach them.
//
//   users/{uid}/backends/{backendId}   (written by the backend, see backend/presence.py)
//     name, port, source, localEnabled, lanHosts [{ip, prefix}], tunnelEnabled, tunnelUrl, lastSeen
//
// A record is only trusted while its lastSeen is fresh: the backend writes it every 30 s,
// so a record older than 90 s belongs to a backend that stopped or crashed.

import '../utils/json_read.dart';

class LanHost {
  final String ip;
  final int prefix; // subnet size, e.g. 16 for 255.255.0.0

  const LanHost(this.ip, this.prefix);

  static LanHost? fromJson(Object? value) {
    if (value is! Map) return null;
    String ip = readString(value['ip']);
    Object? prefix = value['prefix'];
    if (parseIpv4(ip) == null || prefix is! num || prefix < 0 || prefix > 32) return null;
    return LanHost(ip, prefix.toInt());
  }

  @override
  String toString() => '$ip/$prefix';
}

class BackendRecord {
  static const Duration freshFor = Duration(seconds: 90);

  final String id;
  final String name;
  final int port;
  final bool simulated;
  final bool localEnabled;
  final List<LanHost> lanHosts;
  final bool tunnelEnabled;
  final String? tunnelUrl; // https://random-words.trycloudflare.com, null while starting
  final DateTime? lastSeen;
  final DateTime? expireAt; // lastSeen + 10 minutes; after it the record belongs to a stopped backend

  const BackendRecord({
    required this.id,
    required this.name,
    required this.port,
    this.simulated = false,
    this.localEnabled = false,
    this.lanHosts = const [],
    this.tunnelEnabled = false,
    this.tunnelUrl,
    this.lastSeen,
    this.expireAt,
  });

  // [lastSeen] and [expireAt] come in already converted to a DateTime (Firestore Timestamp.toDate()).
  factory BackendRecord.fromMap(String id, Map<String, dynamic> data, {DateTime? lastSeen, DateTime? expireAt}) {
    Object? hosts = data['lanHosts'];
    Object? port = data['port'];
    String url = readString(data['tunnelUrl']);
    return BackendRecord(
      id: id,
      name: readString(data['name']).isEmpty ? 'Backend' : readString(data['name']),
      port: port is num ? port.toInt() : 8765,
      simulated: data['source'] == 'simulate',
      localEnabled: data['localEnabled'] == true,
      lanHosts: [
        if (hosts is List)
          for (Object? h in hosts)
            if (LanHost.fromJson(h) != null) LanHost.fromJson(h)!,
      ],
      tunnelEnabled: data['tunnelEnabled'] == true,
      tunnelUrl: url.startsWith('https://') ? url : null,
      lastSeen: lastSeen,
      expireAt: expireAt,
    );
  }

  // Left behind by a backend that crashed (no heartbeat for 10 minutes). The free Firebase plan has
  // no TTL policy, so the app deletes such records of its own user (the rules allow the owner to).
  bool isExpired(DateTime now) => expireAt != null && now.isAfter(expireAt!);

  // Still running? (no lastSeen yet = the write is on its way, so trust it)
  bool isFresh(DateTime now) => lastSeen == null || now.difference(lastSeen!) <= freshFor;

  // "blue-cat.trycloudflare.com" from the tunnel URL.
  String? get tunnelHost {
    String? url = tunnelUrl;
    if (url == null) return null;
    String host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? null : host;
  }
}

// ---- same network? -----------------------------------------------------------------

// 10.120.11.90 -> its 32-bit number, or null for anything that is not IPv4.
int? parseIpv4(String text) {
  List<String> parts = text.trim().split('.');
  if (parts.length != 4) return null;
  int value = 0;
  for (String part in parts) {
    int? n = int.tryParse(part);
    if (n == null || n < 0 || n > 255) return null;
    value = (value << 8) | n;
  }
  return value;
}

// True when [a] and [b] are in the same network of size [prefix]
// (10.120.11.90 and 10.120.200.7 with prefix 16 -> true).
bool sameSubnet(String a, String b, int prefix) {
  int? x = parseIpv4(a);
  int? y = parseIpv4(b);
  if (x == null || y == null || prefix < 0 || prefix > 32) return false;
  if (prefix == 0) return true;
  int mask = (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF;
  return (x & mask) == (y & mask);
}

// null = this device's addresses are unknown (the browser cannot read them), so only
// asking the backend (/health) can tell. Otherwise true when one of [myIps] is in
// the same network as [host].
bool? onSameNetwork(LanHost host, List<String>? myIps) {
  if (myIps == null) return null;
  for (String ip in myIps) {
    if (sameSubnet(ip, host.ip, host.prefix)) return true;
  }
  return false;
}

// ---- the backend's own switches (from the WebSocket hello / access messages) --------

class BackendAccess {
  final String backendId;
  final String owner;
  final bool localAvailable;
  final bool localEnabled;
  final List<LanHost> lanHosts;
  final bool tunnelAvailable;
  final bool tunnelEnabled;
  final String? tunnelUrl;
  final String? tunnelError;
  final bool registered;
  final String? cloudError;

  const BackendAccess({
    this.backendId = '',
    this.owner = '',
    this.localAvailable = false,
    this.localEnabled = false,
    this.lanHosts = const [],
    this.tunnelAvailable = false,
    this.tunnelEnabled = false,
    this.tunnelUrl,
    this.tunnelError,
    this.registered = false,
    this.cloudError,
  });

  // null for an older backend without the switches.
  static BackendAccess? fromJson(Object? value) {
    if (value is! Map) return null;
    Object? hosts = value['lan_hosts'];
    String url = readString(value['tunnel_url']);
    String tunnelError = readString(value['tunnel_error']);
    String cloudError = readString(value['cloud_error']);
    return BackendAccess(
      backendId: readString(value['backend_id']),
      owner: readString(value['owner']),
      localAvailable: value['local_available'] == true,
      localEnabled: value['local_enabled'] == true,
      lanHosts: [
        if (hosts is List)
          for (Object? h in hosts)
            if (LanHost.fromJson(h) != null) LanHost.fromJson(h)!,
      ],
      tunnelAvailable: value['tunnel_available'] == true,
      tunnelEnabled: value['tunnel_enabled'] == true,
      tunnelUrl: url.isEmpty ? null : url,
      tunnelError: tunnelError.isEmpty ? null : tunnelError,
      registered: value['registered'] == true,
      cloudError: cloudError.isEmpty ? null : cloudError,
    );
  }
}
