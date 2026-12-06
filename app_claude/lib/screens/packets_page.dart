import 'package:flutter/material.dart';

import '../theme.dart';
import 'package:go_router/go_router.dart';

import '../models/packet_row.dart';
import '../services/app_services.dart';
import '../services/traffic_controller.dart';
import '../widgets/packet_details.dart';
import '../widgets/packet_filter_bar.dart';
import '../widgets/packet_list.dart';

// Live packets, Wireshark style: filter, capture on/off, the packet table and,
// on a wide screen, the details of the selected packet underneath.
// On a phone a tap opens the details as a new screen instead.
class PacketsPage extends StatelessWidget {
  static const double wideScreen = 720;

  const PacketsPage({super.key});

  void openPacket(BuildContext context, PacketRow row, bool wide) {
    if (wide) {
      AppServices.traffic.selectPacket(row);
    } else {
      context.push('/packet/${row.no}', extra: row);
    }
  }

  void toggleCapture(BuildContext context) {
    TrafficController traffic = AppServices.traffic;
    bool sent = traffic.setCaptureEnabled(!traffic.capture.enabled);
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not connected to the backend, so capture cannot be switched.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) {
        TrafficController traffic = AppServices.traffic;
        List<PacketRow> rows = traffic.filteredPackets;
        bool capturing = traffic.capture.enabled;

        return LayoutBuilder(builder: (context, box) {
          bool wide = box.maxWidth >= wideScreen;
          PacketRow? selected = traffic.selectedPacket;
          double detailsHeight = (box.maxHeight * 0.42).clamp(180.0, 420.0).toDouble();

          return Column(
            children: [
              // The top part can scroll, so an opened filter never overflows a small screen.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Row(
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              // theme colours: green "good" while capturing, a neutral surface when off
                              backgroundColor: capturing ? context.good : context.colors.surfaceContainerHighest,
                              foregroundColor: capturing
                                  ? (context.isDark ? Colors.black87 : Colors.white)
                                  : context.colors.onSurface,
                            ),
                            onPressed: () => toggleCapture(context),
                            icon: Icon(capturing ? Icons.stop_circle_outlined : Icons.play_circle_outline, size: 20),
                            label: Text(capturing ? 'Capture: ON' : 'Capture: OFF'),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${rows.length} shown of ${traffic.history.packetFeed.length}',
                              textAlign: TextAlign.end,
                              style: TextStyle(fontSize: 12, color: context.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!capturing)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Capture is OFF - nothing is being counted. Press the button to start.',
                              style: TextStyle(color: context.warn, fontSize: 12)),
                        ),
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: PacketFilterBar(),
                    ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: PacketList(
                      rows: rows,
                      selected: selected,
                      onTap: (row) => openPacket(context, row, wide),
                    ),
                  ),
                ),
              ),
              if (wide && selected != null)
                SizedBox(
                  height: detailsHeight,
                  child: PacketDetails(row: selected),
                )
              else if (wide)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('Click a packet to see its details here.',
                      style: TextStyle(fontSize: 12, color: context.muted)),
                )
              else
                const SizedBox(height: 8),
            ],
          );
        });
      },
    );
  }
}
