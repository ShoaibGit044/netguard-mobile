import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/packet_filter.dart';
import '../services/app_services.dart';

const List<String> filterProtocols = ['TCP', 'UDP', 'DNS', 'HTTP', 'HTTPS', 'ICMP', 'OTHER'];

String _timeLabel(TimeRange range) {
  switch (range) {
    case TimeRange.all:
      return 'All time';
    case TimeRange.last10s:
      return 'Last 10 s';
    case TimeRange.last30s:
      return 'Last 30 s';
    case TimeRange.last1m:
      return 'Last 1 min';
    case TimeRange.last5m:
      return 'Last 5 min';
    case TimeRange.custom:
      return 'Custom range';
  }
}

// A short sentence about the active filter, shown while the bar is folded.
String describeFilter(PacketFilter f) {
  if (!f.isActive) return 'No filter - showing every packet';
  List<String> parts = [];
  if (f.src.isNotEmpty) parts.add('src ${f.src}');
  if (f.dst.isNotEmpty) parts.add('dst ${f.dst}');
  if (f.proto.isNotEmpty) parts.add(f.proto);
  if (f.timeRange == TimeRange.custom) {
    parts.add('${f.from.isEmpty ? "start" : f.from} - ${f.to.isEmpty ? "now" : f.to}');
  } else if (f.timeRange != TimeRange.all) {
    parts.add(_timeLabel(f.timeRange));
  }
  return parts.join('  |  ');
}

// The Wireshark-style filter: source IP, destination IP, protocol and time.
// "Apply" filters the table, and (when the switch is on) also tells the backend
// to capture only the matching traffic.
class PacketFilterBar extends StatefulWidget {
  const PacketFilterBar({super.key});

  @override
  State<PacketFilterBar> createState() => _PacketFilterBarState();
}

class _PacketFilterBarState extends State<PacketFilterBar> {
  late final TextEditingController srcController;
  late final TextEditingController dstController;
  late final TextEditingController fromController;
  late final TextEditingController toController;
  late String proto;
  late TimeRange timeRange;
  late bool toCapture;
  String? error;

  @override
  void initState() {
    super.initState();
    PacketFilter f = AppServices.traffic.packetFilter;
    srcController = TextEditingController(text: f.src);
    dstController = TextEditingController(text: f.dst);
    fromController = TextEditingController(text: f.from);
    toController = TextEditingController(text: f.to);
    proto = f.proto;
    timeRange = f.timeRange;
    toCapture = AppServices.traffic.applyToCapture;
  }

  @override
  void dispose() {
    srcController.dispose();
    dstController.dispose();
    fromController.dispose();
    toController.dispose();
    super.dispose();
  }

  void apply() {
    String? problem =
        PacketFilter.checkAddress(srcController.text) ?? PacketFilter.checkAddress(dstController.text);
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    PacketFilter filter = PacketFilter(
      src: srcController.text.trim(),
      dst: dstController.text.trim(),
      proto: proto,
      timeRange: timeRange,
      from: fromController.text.trim(),
      to: toController.text.trim(),
    );
    String? message = AppServices.traffic.applyPacketFilter(filter, toCapture: toCapture);
    setState(() => error = null);
    String text = message ??
        (toCapture && filter.hasAddressOrProtocol
            ? 'Filter applied. The backend now captures only matching packets.'
            : 'Filter applied to the table.');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void clear() {
    srcController.clear();
    dstController.clear();
    fromController.clear();
    toController.clear();
    AppServices.traffic.clearPacketFilter();
    setState(() {
      proto = '';
      timeRange = TimeRange.all;
      error = null;
    });
  }

  Widget field(String label, TextEditingController controller, String hint, {double width = 170}) {
    return SizedBox(
      width: width,
      child: TextField(
        controller: controller,
        decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
        style: const TextStyle(fontSize: 13),
        onSubmitted: (_) => apply(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    PacketFilter active = AppServices.traffic.packetFilter;
    bool capturing = AppServices.traffic.capture.filterActive;

    return Card(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: Icon(Icons.filter_alt_outlined,
              color: active.isActive ? context.warn : context.soft),
          title: const Text('Filter', style: TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(
            describeFilter(active) + (capturing ? '   (capture is filtered)' : ''),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                field('Source IP', srcController, '192.168.0.104'),
                field('Destination IP', dstController, '8.8.8.8'),
                SizedBox(
                  width: 130,
                  child: DropdownButtonFormField<String>(
                    value: proto,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Protocol', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Any')),
                      for (String name in filterProtocols)
                        DropdownMenuItem(value: name, child: Text(name)),
                    ],
                    onChanged: (value) => setState(() => proto = value ?? ''),
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<TimeRange>(
                    value: timeRange,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Time', isDense: true),
                    items: [
                      for (TimeRange range in TimeRange.values)
                        DropdownMenuItem(value: range, child: Text(_timeLabel(range))),
                    ],
                    onChanged: (value) => setState(() => timeRange = value ?? TimeRange.all),
                  ),
                ),
                if (timeRange == TimeRange.custom) ...[
                  field('From (HH:MM:SS)', fromController, '10:30:00', width: 140),
                  field('To (HH:MM:SS)', toController, '10:35:00', width: 140),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'IP boxes accept one address, a start like 192.168.0. (or 192.168.0.*) or a network like 192.168.0.0/24.',
              style: TextStyle(fontSize: 11, color: context.muted),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Also filter the capture', style: TextStyle(fontSize: 13)),
              subtitle: const Text(
                'The backend then counts and sends only matching packets (time only hides rows). '
                'Charts restart from empty.',
                style: TextStyle(fontSize: 11),
              ),
              value: toCapture,
              onChanged: (value) => setState(() => toCapture = value),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(error!, style: TextStyle(color: context.bad, fontSize: 12)),
              ),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: apply,
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Apply'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: clear,
                  icon: const Icon(Icons.clear, size: 18),
                  label: const Text('Clear'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
