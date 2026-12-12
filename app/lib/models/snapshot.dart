import '../utils/json_read.dart';
import 'endpoint.dart';
import 'ids.dart';
import 'packet_row.dart';

// Packets and bytes for one protocol in one interval.
class ProtocolStat {
  final int packets;
  final int bytes;

  const ProtocolStat({required this.packets, required this.bytes});
}

// One message of type "snapshot" from the backend (see docs/api_contract.md).
class Snapshot {
  final double timestamp;
  final double intervalSec;
  final double totalKbps;
  final double packetsPerSec;
  final Map<String, ProtocolStat> byProtocol;
  final String? gateway;
  final List<Endpoint> endpoints;
  final List<Link> links;
  final List<PacketRow> packets;
  final IdsState? ids; // intrusion detection; null from an older backend
  final Map<String, dynamic> raw; // the message exactly as received (for logging)

  const Snapshot({
    required this.timestamp,
    required this.intervalSec,
    required this.totalKbps,
    required this.packetsPerSec,
    required this.byProtocol,
    required this.gateway,
    required this.endpoints,
    required this.links,
    required this.packets,
    this.ids,
    required this.raw,
  });

  // Reads the JSON map. Wrong or missing fields are replaced by safe defaults,
  // so one bad message can never crash the app.
  factory Snapshot.fromJson(Map<String, dynamic> json) {
    Map<String, ProtocolStat> protocols = {};
    Object? protocolData = json['by_protocol'];
    if (protocolData is Map) {
      protocolData.forEach((key, value) {
        if (value is Map) {
          protocols[key.toString()] = ProtocolStat(
            packets: readInt(value['packets']),
            bytes: readInt(value['bytes']),
          );
        }
      });
    }

    return Snapshot(
      timestamp: readDouble(json['timestamp']),
      intervalSec: readDouble(json['interval_sec'], 1),
      totalKbps: readDouble(json['total_kbps']),
      packetsPerSec: readDouble(json['packets_per_sec']),
      byProtocol: protocols,
      gateway: json['gateway']?.toString(),
      endpoints: _readList(json['endpoints'], Endpoint.fromJson),
      links: _readList(json['links'], Link.fromJson),
      packets: _readList(json['packets'], PacketRow.fromJson),
      ids: IdsState.fromJson(json['ids']),
      raw: json,
    );
  }

  // Total bytes over all protocols in this interval.
  int get totalBytes {
    int sum = 0;
    for (ProtocolStat stat in byProtocol.values) {
      sum += stat.bytes;
    }
    return sum;
  }
}

List<T> _readList<T>(Object? data, T Function(Map<String, dynamic>) convert) {
  List<T> result = [];
  if (data is List) {
    for (Object? item in data) {
      if (item is Map<String, dynamic>) result.add(convert(item));
    }
  }
  return result;
}
