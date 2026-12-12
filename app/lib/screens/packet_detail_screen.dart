import 'package:flutter/material.dart';

import '../models/packet_row.dart';
import '../services/app_services.dart';
import '../widgets/packet_details.dart';

// Full-screen packet details. Used on phones: tapping a row in the live table
// opens this screen (on wide screens the details sit under the table instead).
class PacketDetailScreen extends StatelessWidget {
  final int no;
  final PacketRow? packet; // handed over by the table; looked up by number if missing

  const PacketDetailScreen({super.key, required this.no, this.packet});

  @override
  Widget build(BuildContext context) {
    PacketRow? row = packet ?? AppServices.traffic.history.findPacket(no);

    return Scaffold(
      appBar: AppBar(title: Text(no == 0 ? 'Packet details' : 'Packet #$no')),
      body: row == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'This packet is no longer in the list.\nGo back and pick another one.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : PacketDetails(row: row),
    );
  }
}
