import '../utils/json_read.dart';

// One device or server seen in the traffic.
// role is "gateway", "local" or "remote".
// "in" = received by this device, "out" = sent by this device.
class Endpoint {
  final String ip;
  final String role;
  final int bytes; // bytes in the latest interval (in + out)
  final int packets; // packets in the latest interval
  final int bytesIn;
  final int bytesOut;
  final int packetsIn;
  final int packetsOut;
  final int totalBytes; // running totals since the backend started
  final int totalPackets;
  final int totalBytesIn;
  final int totalBytesOut;
  final int totalPacketsIn;
  final int totalPacketsOut;
  final String? mac; // known for devices on the same network only
  final String deviceType; // the backend's guess, see utils/device_types.dart
  final String name; // extra label such as "Google DNS" (may be empty)

  const Endpoint({
    required this.ip,
    required this.role,
    required this.bytes,
    required this.packets,
    required this.totalBytes,
    required this.totalPackets,
    this.bytesIn = 0,
    this.bytesOut = 0,
    this.packetsIn = 0,
    this.packetsOut = 0,
    this.totalBytesIn = 0,
    this.totalBytesOut = 0,
    this.totalPacketsIn = 0,
    this.totalPacketsOut = 0,
    this.mac,
    this.deviceType = 'device',
    this.name = '',
  });

  // A missing or wrong field becomes a safe default instead of crashing.
  factory Endpoint.fromJson(Map<String, dynamic> json) {
    String role = readString(json['role'], 'remote');
    String? mac = json['mac'] == null ? null : readString(json['mac']);
    return Endpoint(
      ip: readString(json['ip']),
      role: role,
      bytes: readInt(json['bytes']),
      packets: readInt(json['packets']),
      bytesIn: readInt(json['bytes_in']),
      bytesOut: readInt(json['bytes_out']),
      packetsIn: readInt(json['packets_in']),
      packetsOut: readInt(json['packets_out']),
      totalBytes: readInt(json['total_bytes']),
      totalPackets: readInt(json['total_packets']),
      totalBytesIn: readInt(json['total_bytes_in']),
      totalBytesOut: readInt(json['total_bytes_out']),
      totalPacketsIn: readInt(json['total_packets_in']),
      totalPacketsOut: readInt(json['total_packets_out']),
      mac: (mac == null || mac.isEmpty) ? null : mac,
      deviceType: readString(json['device_type'], defaultDeviceType(role)),
      name: readString(json['name']),
    );
  }

  // Used when an older backend does not send device_type.
  static String defaultDeviceType(String role) {
    if (role == 'gateway') return 'router';
    if (role == 'remote') return 'server';
    return 'device';
  }
}

// Traffic between two endpoints in one interval (used by the topology map
// and the adjacency matrix).
class Link {
  final String src;
  final String dst;
  final int bytes;

  const Link({required this.src, required this.dst, required this.bytes});

  factory Link.fromJson(Map<String, dynamic> json) {
    return Link(
      src: readString(json['src']),
      dst: readString(json['dst']),
      bytes: readInt(json['bytes']),
    );
  }
}
