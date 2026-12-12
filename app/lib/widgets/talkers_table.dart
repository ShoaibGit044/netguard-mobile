import 'dart:math';

import 'package:flutter/material.dart';

import '../models/traffic_history.dart';
import '../services/app_services.dart';
import '../theme.dart';
import '../utils/colors.dart';
import '../utils/device_types.dart';
import '../utils/formatters.dart';
import 'device_sheet.dart';

// Top talkers: every device with its data (bytes) and packet counts, split
// into Total, In (received) and Out (sent). "Total" columns show the running
// totals since the backend started, "Now" shows only the latest interval.
// Tap a column title to sort, or use the sort box.
class TalkersTable extends StatefulWidget {
  const TalkersTable({super.key});

  @override
  State<TalkersTable> createState() => _TalkersTableState();
}

class _TalkersTableState extends State<TalkersTable> {
  // Column widths for a phone. On a wider window every column is stretched by
  // the same factor, so the table fills the page instead of sitting in the middle.
  static const double baseDeviceWidth = 230;
  static const double baseDataWidth = 96;
  static const double basePacketWidth = 84;
  static const double baseTableWidth =
      baseDeviceWidth + 3 * baseDataWidth + 3 * basePacketWidth;
  double stretch = 1;
  double get deviceWidth => baseDeviceWidth * stretch;
  double get dataWidth => baseDataWidth * stretch;
  double get packetWidth => basePacketWidth * stretch;
  static const double rowHeight = 48;

  bool now = false;
  TalkerSort sort = TalkerSort.dataTotal;
  bool ascending = false;
  String role = 'all';
  final TextEditingController search = TextEditingController();
  final ScrollController horizontal = ScrollController();

  @override
  void dispose() {
    search.dispose();
    horizontal.dispose();
    super.dispose();
  }

  static const Map<TalkerSort, String> sortLabels = {
    TalkerSort.dataTotal: 'Data - total',
    TalkerSort.dataIn: 'Data - in',
    TalkerSort.dataOut: 'Data - out',
    TalkerSort.packetsTotal: 'Packets - total',
    TalkerSort.packetsIn: 'Packets - in',
    TalkerSort.packetsOut: 'Packets - out',
    TalkerSort.device: 'Device (IP)',
    TalkerSort.role: 'Role',
  };

  void sortBy(TalkerSort column) {
    setState(() {
      if (sort == column) {
        ascending = !ascending;
      } else {
        sort = column;
        // names read best A-Z, numbers read best biggest first
        ascending = column == TalkerSort.device || column == TalkerSort.role;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable:
          Listenable.merge([AppServices.traffic, AppServices.deviceTypeStore]),
      builder: (context, _) {
        List<TalkerRow> rows = AppServices.traffic.history.talkerRows(
          now: now,
          sort: sort,
          ascending: ascending,
          role: role,
          query: search.text,
        );
        return LayoutBuilder(builder: (context, box) {
          // 24 = the card's margin on both sides
          stretch = max(1.0, (box.maxWidth - 24) / baseTableWidth);
          double tableWidth = deviceWidth + 3 * dataWidth + 3 * packetWidth;

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: false, label: Text('Total')),
                            ButtonSegment(value: true, label: Text('Now')),
                          ],
                          selected: {now},
                          onSelectionChanged: (value) =>
                              setState(() => now = value.first),
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            for (String name in const [
                              'all',
                              'gateway',
                              'local',
                              'remote'
                            ])
                              ChoiceChip(
                                label: Text(name == 'all'
                                    ? 'All'
                                    : '${name[0].toUpperCase()}${name.substring(1)}'),
                                selected: role == name,
                                onSelected: (_) => setState(() => role = name),
                              ),
                          ],
                        ),
                        SizedBox(
                          width: 170,
                          child: TextField(
                            controller: search,
                            decoration: const InputDecoration(
                              labelText: 'Search IP or name',
                              isDense: true,
                              prefixIcon: Icon(Icons.search, size: 18),
                            ),
                            style: const TextStyle(fontSize: 13),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 150,
                              child: DropdownButtonFormField<TalkerSort>(
                                value: sort,
                                isDense: true,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                    labelText: 'Sort by', isDense: true),
                                items: [
                                  for (MapEntry<TalkerSort, String> entry
                                      in sortLabels.entries)
                                    DropdownMenuItem(
                                        value: entry.key,
                                        child: Text(entry.value,
                                            style:
                                                const TextStyle(fontSize: 13))),
                                ],
                                onChanged: (value) {
                                  if (value == null || value == sort) return;
                                  sortBy(value);
                                },
                              ),
                            ),
                            IconButton(
                              tooltip: ascending ? 'Ascending' : 'Descending',
                              icon: Icon(ascending
                                  ? Icons.arrow_upward
                                  : Icons.arrow_downward),
                              onPressed: () =>
                                  setState(() => ascending = !ascending),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: Scrollbar(
                      controller: horizontal,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: horizontal,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: tableWidth,
                          child: Column(
                            children: [
                              _groupHeader(),
                              _columnHeader(),
                              Expanded(
                                child: rows.isEmpty
                                    ? Center(
                                        child: Text('No devices to show yet.',
                                            style: TextStyle(
                                                color: context.muted)),
                                      )
                                    : ListView.builder(
                                        itemCount: rows.length,
                                        itemExtent: rowHeight,
                                        itemBuilder: (context, index) =>
                                            _row(rows[index], index),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        });
      },
    );
  }

  Widget _groupHeader() {
    Widget group(String title, double width, IconData icon) {
      return Container(
        width: width,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(color: context.colors.primary, width: 2)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: context.colors.primary),
            const SizedBox(width: 4),
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          ],
        ),
      );
    }

    return Container(
      color: context.tableHeader,
      child: Row(
        children: [
          SizedBox(width: deviceWidth, height: 28),
          group(now ? 'Data (now)' : 'Data (total)', 3 * dataWidth,
              Icons.data_usage),
          group(now ? 'Packets (now)' : 'Packets (total)', 3 * packetWidth,
              Icons.swap_vert),
        ],
      ),
    );
  }

  Widget _columnHeader() {
    Widget cell(String label, double width, TalkerSort column,
        {IconData? icon, bool left = false}) {
      bool active = sort == column;
      return InkWell(
        onTap: () => sortBy(column),
        child: Container(
          width: width,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: left ? Alignment.centerLeft : Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) Icon(icon, size: 12, color: context.muted),
              Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? context.colors.primary : context.soft)),
              if (active)
                Icon(ascending ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                    size: 18, color: context.colors.primary),
            ],
          ),
        ),
      );
    }

    return Container(
      color: context.tableHeader,
      child: Row(
        children: [
          cell('Device', deviceWidth, TalkerSort.device, left: true),
          cell('Total', dataWidth, TalkerSort.dataTotal),
          cell('In', dataWidth, TalkerSort.dataIn, icon: Icons.south),
          cell('Out', dataWidth, TalkerSort.dataOut, icon: Icons.north),
          cell('Total', packetWidth, TalkerSort.packetsTotal),
          cell('In', packetWidth, TalkerSort.packetsIn, icon: Icons.south),
          cell('Out', packetWidth, TalkerSort.packetsOut, icon: Icons.north),
        ],
      ),
    );
  }

  Widget _row(TalkerRow r, int index) {
    String type = AppServices.deviceTypeStore.typeFor(r.ip, r.deviceType);
    DeviceTypeInfo info = deviceTypeInfo(type);
    String subtitle = r.name.isEmpty ? info.label : '${info.label} - ${r.name}';

    Widget number(String text, double width, {bool bold = false}) {
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(text,
              textAlign: TextAlign.right,
              style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'monospace',
                  fontWeight: bold ? FontWeight.w600 : null)),
        ),
      );
    }

    return InkWell(
      onTap: () => showDeviceSheet(context, r.ip),
      child: Container(
        color: index.isOdd
            ? Theme.of(context).colorScheme.onSurface.withOpacity(0.03)
            : null,
        child: Row(
          children: [
            SizedBox(
              width: deviceWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: colorForRole(r.role),
                      child: Icon(info.icon, size: 16, color: Colors.black87),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(shorten(r.ip, 24),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, fontFamily: 'monospace')),
                          Text('$subtitle - ${r.role}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10, color: context.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            number(formatBytes(r.bytesTotal), dataWidth, bold: true),
            number(formatBytes(r.bytesIn), dataWidth),
            number(formatBytes(r.bytesOut), dataWidth),
            number('${r.packetsTotal}', packetWidth, bold: true),
            number('${r.packetsIn}', packetWidth),
            number('${r.packetsOut}', packetWidth),
          ],
        ),
      ),
    );
  }
}
