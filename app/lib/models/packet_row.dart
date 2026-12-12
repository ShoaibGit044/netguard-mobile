import '../utils/json_read.dart';

// One captured packet: a line of the live table, and everything the
// packet-details screen shows. Fields a backend does not send stay empty/null.
class PacketRow {
  final int no; // running packet number (0 = unknown)
  final double ts; // seconds since 1970 on the backend (0 = unknown)
  final String time; // HH:MM:SS.mmm
  final String src;
  final String dst;
  final String proto;
  final int length;
  final int? sport;
  final int? dport;
  final int? ttl;
  final String flags; // TCP flags such as "PA"
  final String info; // one-line summary
  final int? ipVersion;
  final int? seq;
  final int? ack;
  final int? window;
  final String srcMac;
  final String dstMac;
  final String hex; // first bytes of the frame, as hex text
  final List<int> alertIds; // IDS alerts this packet caused (empty when clean)

  const PacketRow({
    this.no = 0,
    this.ts = 0,
    required this.time,
    required this.src,
    required this.dst,
    required this.proto,
    required this.length,
    this.sport,
    this.dport,
    this.ttl,
    this.flags = '',
    this.info = '',
    this.ipVersion,
    this.seq,
    this.ack,
    this.window,
    this.srcMac = '',
    this.dstMac = '',
    this.hex = '',
    this.alertIds = const [],
  });

  factory PacketRow.fromJson(Map<String, dynamic> json) {
    return PacketRow(
      no: readInt(json['no']),
      ts: readDouble(json['ts']),
      time: readString(json['time']),
      src: readString(json['src']),
      dst: readString(json['dst']),
      proto: readString(json['proto'], 'OTHER'),
      length: readInt(json['length']),
      sport: _optionalInt(json['sport']),
      dport: _optionalInt(json['dport']),
      ttl: _optionalInt(json['ttl']),
      flags: readString(json['flags']),
      info: readString(json['info']),
      ipVersion: _optionalInt(json['version']),
      seq: _optionalInt(json['seq']),
      ack: _optionalInt(json['ack']),
      window: _optionalInt(json['window']),
      srcMac: readString(json['src_mac']),
      dstMac: readString(json['dst_mac']),
      hex: readString(json['hex']).replaceAll(RegExp(r'[^0-9a-fA-F]'), ''),
      alertIds: [
        if (json['alert_ids'] is List)
          for (Object? id in json['alert_ids'] as List)
            if (id is num) id.toInt(),
      ],
    );
  }

  // The bytes of the hex text (an odd last digit is dropped).
  List<int> get bytes {
    List<int> result = [];
    for (int i = 0; i + 1 < hex.length; i += 2) {
      result.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return result;
  }

  // "443" -> "443", null -> "-"
  static String port(int? value) => value == null ? '-' : '$value';
}

int? _optionalInt(Object? value) {
  if (value == null) return null;
  return readInt(value);
}
