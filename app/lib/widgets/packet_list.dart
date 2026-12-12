import 'package:flutter/material.dart';

import '../models/packet_row.dart';
import '../theme.dart';
import '../utils/colors.dart';

// The packet table. It scrolls sideways (all the columns) and up and down (all the rows).
// A row is tinted by protocol, like Wireshark's colouring rules.
class PacketList extends StatefulWidget {
  static const List<double> widths = [64, 108, 150, 150, 84, 74, 340];
  static const List<String> titles = ['No.', 'Time', 'Source', 'Destination', 'Protocol', 'Length', 'Info'];
  static const double rowHeight = 30;

  final List<PacketRow> rows;
  final PacketRow? selected;
  final ValueChanged<PacketRow> onTap;

  const PacketList({super.key, required this.rows, required this.selected, required this.onTap});

  @override
  State<PacketList> createState() => _PacketListState();
}

class _PacketListState extends State<PacketList> {
  final ScrollController horizontal = ScrollController();

  @override
  void dispose() {
    horizontal.dispose();
    super.dispose();
  }

  List<PacketRow> get rows => widget.rows;

  double get totalWidth {
    double sum = 0;
    for (double w in PacketList.widths) {
      sum += w;
    }
    return sum;
  }

  bool isSelected(PacketRow row) {
    PacketRow? current = widget.selected;
    if (current == null) return false;
    if (row.no != 0 || current.no != 0) return row.no == current.no;
    return identical(row, current);
  }

  Widget cell(int column, String text, {Color? color, FontWeight? weight}) {
    return SizedBox(
      width: PacketList.widths[column],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontFamily: 'monospace', color: color, fontWeight: weight),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      double width = box.maxWidth > totalWidth ? box.maxWidth : totalWidth;
      return Scrollbar(
        controller: horizontal,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              children: [
                Container(
                  height: 32,
                  color: context.tableHeader,
                  child: Row(
                    children: [
                      for (int i = 0; i < PacketList.titles.length; i++)
                        cell(i, PacketList.titles[i], weight: FontWeight.bold, color: context.soft),
                    ],
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              'No packets to show.\n(Check the filter and the Capture button. '
                              'The non-root /proc/net mode only counts traffic.)',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: context.muted),
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: rows.length,
                          itemExtent: PacketList.rowHeight,
                          itemBuilder: (context, index) {
                            PacketRow row = rows[index];
                            bool chosen = isSelected(row);
                            Color tint = colorForProtocol(row.proto);
                            return InkWell(
                              onTap: () => widget.onTap(row),
                              child: Container(
                                color: chosen ? context.colors.primary.withOpacity(0.35) : tint.withOpacity(0.10),
                                child: Row(
                                  children: [
                                    cell(0, row.no == 0 ? '-' : '${row.no}'),
                                    cell(1, row.time),
                                    cell(2, row.src),
                                    cell(3, row.dst),
                                    cell(4, row.proto, color: tint, weight: FontWeight.w600),
                                    cell(5, '${row.length}'),
                                    cell(6, row.info.isEmpty ? '-' : row.info),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
