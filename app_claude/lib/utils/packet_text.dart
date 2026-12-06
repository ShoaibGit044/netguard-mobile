import 'dart:math';

import '../models/packet_row.dart';

// Text helpers for the packet-details screen (plain Dart, so they can be tested alone).

// 16 bytes per line: offset, hex bytes, printable characters (like Wireshark's bottom pane).
String hexDump(List<int> bytes) {
  StringBuffer out = StringBuffer();
  for (int offset = 0; offset < bytes.length; offset += 16) {
    List<int> chunk = bytes.sublist(offset, min(offset + 16, bytes.length));
    String hex = chunk.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
    String ascii = String.fromCharCodes(chunk.map((b) => (b >= 32 && b < 127) ? b : 46));
    out.writeln('${offset.toRadixString(16).padLeft(4, '0')}  ${hex.padRight(47)}  $ascii');
  }
  return out.toString().trimRight();
}

// "PA" -> "PSH, ACK"
String describeTcpFlags(String flags) {
  const Map<String, String> names = {
    'F': 'FIN', 'S': 'SYN', 'R': 'RST', 'P': 'PSH', 'A': 'ACK', 'U': 'URG', 'E': 'ECE', 'C': 'CWR',
  };
  List<String> found = [];
  for (String letter in flags.split('')) {
    String? name = names[letter];
    if (name != null) found.add(name);
  }
  return found.isEmpty ? '-' : found.join(', ');
}

// TCP, UDP, ICMP or Other: worked out from the fields the backend sent.
String transportOf(PacketRow row) {
  if (row.flags.isNotEmpty || row.seq != null) return 'TCP';
  if (row.proto == 'ICMP') return 'ICMP';
  if (row.sport != null || row.dport != null) return 'UDP';
  return 'Other';
}

// "aa:bb:cc:dd:ee:ff" style text is kept as sent; empty becomes "-".
String orDash(String text) => text.isEmpty ? '-' : text;
