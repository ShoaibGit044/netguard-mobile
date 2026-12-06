import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/packet_row.dart';
import '../utils/colors.dart';
import '../utils/packet_text.dart';

// Everything known about one packet, in layers like Wireshark's middle and
// bottom panes: Frame, Ethernet, IP, TCP/UDP/ICMP, then the hex dump.
class PacketDetails extends StatelessWidget {
  final PacketRow row;

  const PacketDetails({super.key, required this.row});

  Widget line(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(label, style: TextStyle(fontSize: 12, color: context.muted)),
          ),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
          ),
        ],
      ),
    );
  }

  Widget section(BuildContext context, String title, List<Widget> children, {bool open = true}) {
    return Card(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: open,
          dense: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          children: children,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String transport = transportOf(row);
    List<int> bytes = row.bytes;
    bool hasEthernet = row.srcMac.isNotEmpty || row.dstMac.isNotEmpty;
    Color color = colorForProtocol(row.proto);

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        // summary line
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: color),
                      ),
                      child: Text(row.proto, style: TextStyle(fontSize: 12, color: color)),
                    ),
                    const SizedBox(width: 10),
                    Text(row.no == 0 ? 'Packet' : 'Packet #${row.no}',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text('${row.length} bytes', style: TextStyle(fontSize: 12, color: context.soft)),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(
                  '${row.src}${row.sport == null ? '' : ':${row.sport}'}  →  '
                  '${row.dst}${row.dport == null ? '' : ':${row.dport}'}',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
                if (row.info.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(row.info, style: TextStyle(fontSize: 12, color: context.muted)),
                ],
              ],
            ),
          ),
        ),
        section(context, 'Frame', [
          line(context, 'Packet number', row.no == 0 ? '-' : '${row.no}'),
          line(context, 'Arrival time', orDash(row.time)),
          line(context, 'Length', '${row.length} bytes (${row.length * 8} bits) on the wire'),
          line(context, 'Bytes shown', bytes.isEmpty ? 'none' : '${bytes.length} of ${row.length}'),
          line(context, 'Protocol', row.proto),
        ]),
        if (hasEthernet)
          section(context, 'Ethernet II', [
            line(context, 'Source', orDash(row.srcMac)),
            line(context, 'Destination', orDash(row.dstMac)),
            line(context, 'Type', row.ipVersion == 6 ? 'IPv6 (0x86dd)' : 'IPv4 (0x0800)'),
          ]),
        section(context, 'Internet Protocol Version ${row.ipVersion ?? 4}', [
          line(context, 'Source', row.src),
          line(context, 'Destination', row.dst),
          line(context, 'Time to live', row.ttl == null ? '-' : '${row.ttl}'),
          line(context, 'Transport', transport),
        ]),
        if (transport == 'TCP')
          section(context, 'Transmission Control Protocol', [
            line(context, 'Source port', PacketRow.port(row.sport)),
            line(context, 'Destination port', PacketRow.port(row.dport)),
            line(context, 'Flags', '${orDash(row.flags)}  (${describeTcpFlags(row.flags)})'),
            line(context, 'Sequence number', row.seq == null ? '-' : '${row.seq}'),
            line(context, 'Acknowledgment', row.ack == null ? '-' : '${row.ack}'),
            line(context, 'Window size', row.window == null ? '-' : '${row.window}'),
          ])
        else if (transport == 'UDP')
          section(context, 'User Datagram Protocol', [
            line(context, 'Source port', PacketRow.port(row.sport)),
            line(context, 'Destination port', PacketRow.port(row.dport)),
          ])
        else if (transport == 'ICMP')
          section(context, 'Internet Control Message Protocol', [
            line(context, 'Info', orDash(row.info)),
          ]),
        section(
          context,
          'Hex dump',
          [
            if (bytes.isEmpty)
              Text('No raw bytes for this packet (this capture source does not provide them).',
                  style: TextStyle(fontSize: 12, color: context.muted))
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  hexDump(bytes),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.4),
                ),
              ),
          ],
          open: bytes.isNotEmpty,
        ),
      ],
    );
  }
}
