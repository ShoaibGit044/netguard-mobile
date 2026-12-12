import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/traffic_history.dart';
import '../services/app_services.dart';
import '../utils/colors.dart';
import '../utils/device_types.dart';
import '../utils/formatters.dart';
import '../utils/graph_layout.dart';
import 'device_sheet.dart';

// The type to draw for a node: the user's choice, or the backend's guess.
String resolvedType(TopologyNode node) =>
    AppServices.deviceTypeStore.typeFor(node.ip, node.deviceType);

// Network map: the router in the middle, local devices around it, remote
// servers on the outer ring. Every node is an icon for its device type
// (router, phone, computer, server ...) with the type written under the IP.
// The size of a node follows its device type (see nodeRadius): the router is
// the biggest, then servers and computers, then phones, small IoT boards last.
// Lines get thicker with more traffic; active nodes get a bright ring.
// The map is fixed (no zoom): it is sized to fit the page. Tap a node for details.
class TopologyMap extends StatefulWidget {
  final TrafficHistory history;
  final double mapHeight; // the page gives the room it has
  final Set<String> alertIps; // devices with a high IDS alert in the last 2 minutes: red ring

  const TopologyMap({super.key, required this.history, this.mapHeight = 320, this.alertIps = const {}});

  @override
  State<TopologyMap> createState() => _TopologyMapState();
}

class _TopologyMapState extends State<TopologyMap> {
  String? selectedIp;

  // The node closest to the tap (on it, or up to 12 pixels around it), or null.
  void selectNodeAt(Offset tap, Topology topology, Map<String, String> types, double width, double height) {
    Map<String, LayoutPoint> positions = layoutTopology(topology, width, height);
    String? best;
    double bestDistance = double.infinity;
    for (TopologyNode node in topology.nodes) {
      LayoutPoint? p = positions[node.ip];
      if (p == null) continue;
      double distance = (Offset(p.x, p.y) - tap).distance;
      double reach = nodeRadius(types[node.ip] ?? node.deviceType, node.role) + 12;
      if (distance <= reach && distance < bestDistance) {
        bestDistance = distance;
        best = node.ip;
      }
    }
    setState(() => selectedIp = best);
  }

  @override
  Widget build(BuildContext context) {
    Topology topology = widget.history.topology();
    TopologyNode? selected;
    Map<String, String> types = {};
    for (TopologyNode node in topology.nodes) {
      types[node.ip] = resolvedType(node);
      if (node.ip == selectedIp) selected = node;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Topology map', style: TextStyle(fontWeight: FontWeight.bold)),
                Text('Bigger icon = bigger device. Tap a device for details',
                    style: TextStyle(fontSize: 11, color: context.muted)),
                const SizedBox(height: 8),
                if (topology.nodes.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: Text('Waiting for data...')),
                  )
                else
                  SizedBox(
                    height: widget.mapHeight,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        double width = box.maxWidth;
                        double height = box.maxHeight;
                        return ClipRect(
                          child: GestureDetector(
                            onTapUp: (details) =>
                                selectNodeAt(details.localPosition, topology, types, width, height),
                            child: CustomPaint(
                              size: Size(width, height),
                              painter: _TopologyPainter(topology, types, width, height, selectedIp,
                                  ink: context.colors.onSurface,
                                  line: context.gridLine.withOpacity(0.35),
                                  alertIps: widget.alertIps,
                                  alertColor: context.bad),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                if (selected != null) _SelectedInfo(node: selected, type: types[selected.ip] ?? 'device'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    _LegendDot(color: colorForRole('gateway'), label: 'Gateway'),
                    _LegendDot(color: colorForRole('local'), label: 'Local device'),
                    _LegendDot(color: colorForRole('remote'), label: 'Remote server'),
                    if (widget.alertIps.isNotEmpty)
                      _LegendDot(
                          color: context.bad,
                          icon: Icons.circle_outlined,
                          label: 'Red ring = high alert in the last 2 minutes'),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _DeviceList(
          nodes: topology.nodes,
          types: types,
          selectedIp: selectedIp,
          alertIps: widget.alertIps,
          onTap: (ip) => setState(() => selectedIp = ip),
        ),
      ],
    );
  }
}

// What we know about the tapped device, and a menu to correct its type.
class _SelectedInfo extends StatelessWidget {
  final TopologyNode node;
  final String type;

  const _SelectedInfo({required this.node, required this.type});

  @override
  Widget build(BuildContext context) {
    DeviceTypeInfo info = deviceTypeInfo(type);
    bool custom = AppServices.deviceTypeStore.hasOverride(node.ip);
    List<String> lines = [
      '${node.ip}  -  ${info.label}${custom ? " (set by you)" : ""}',
      '${node.role}  -  ${node.active ? "active now" : "idle"}  -  ${formatBytes(node.totalBytes)} total',
      if (node.name.isNotEmpty) node.name,
      if (node.mac != null) 'MAC ${node.mac}',
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: colorForRole(node.role),
            child: Icon(info.icon, size: 18, color: Colors.black87),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < lines.length; i++)
                  Text(lines[i],
                      style: TextStyle(fontSize: i == 0 ? 12 : 11, color: i == 0 ? null : context.soft)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Device details',
            icon: const Icon(Icons.info_outline, size: 20),
            onPressed: () => showDeviceSheet(context, node.ip),
          ),
          PopupMenuButton<String>(
            tooltip: 'Change device type',
            icon: const Icon(Icons.edit_outlined, size: 20),
            onSelected: (choice) =>
                AppServices.deviceTypeStore.setType(node.ip, choice == 'auto' ? null : choice),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'auto', child: Text('Automatic (backend guess)')),
              for (MapEntry<String, DeviceTypeInfo> entry in deviceTypes.entries)
                PopupMenuItem(
                  value: entry.key,
                  child: Row(
                    children: [
                      Icon(entry.value.icon, size: 18),
                      const SizedBox(width: 10),
                      Text(entry.value.label),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// "Connected devices": the same nodes as a list, with the type of each one.
class _DeviceList extends StatelessWidget {
  final List<TopologyNode> nodes;
  final Map<String, String> types;
  final String? selectedIp;
  final Set<String> alertIps;
  final ValueChanged<String> onTap;

  const _DeviceList({
    required this.nodes,
    required this.types,
    required this.selectedIp,
    required this.alertIps,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (nodes.isEmpty) return const SizedBox.shrink();
    List<TopologyNode> sorted = [...nodes]
      ..sort((a, b) {
        int byRole = _roleOrder(a.role).compareTo(_roleOrder(b.role));
        return byRole != 0 ? byRole : b.totalBytes.compareTo(a.totalBytes);
      });

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Text('Connected devices (${nodes.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (TopologyNode node in sorted) _tile(context, node),
          ],
        ),
      ),
    );
  }

  int _roleOrder(String role) => role == 'gateway' ? 0 : (role == 'local' ? 1 : 2);

  Widget _tile(BuildContext context, TopologyNode node) {
    DeviceTypeInfo info = deviceTypeInfo(types[node.ip] ?? node.deviceType);
    String detail = node.name.isEmpty ? info.label : '${info.label} - ${node.name}';
    return ListTile(
      dense: true,
      selected: node.ip == selectedIp,
      selectedTileColor: context.colors.primary.withOpacity(0.08),
      onTap: () => onTap(node.ip),
      leading: CircleAvatar(
        radius: 15,
        backgroundColor: colorForRole(node.role),
        child: Icon(info.icon, size: 17, color: Colors.black87),
      ),
      title: Text(node.ip, style: const TextStyle(fontSize: 13, fontFamily: 'monospace')),
      subtitle: Text(
          '$detail - ${node.role}${node.active ? " - active" : ""}'
          '${alertIps.contains(node.ip) ? " - high alert" : ""}',
          style: TextStyle(fontSize: 11, color: alertIps.contains(node.ip) ? context.bad : null)),
      trailing: Text(formatBytes(node.totalBytes), style: TextStyle(fontSize: 11, color: context.soft)),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final IconData icon;

  const _LegendDot({required this.color, required this.label, this.icon = Icons.circle});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 10, color: color),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}

class _TopologyPainter extends CustomPainter {
  final Topology topology;
  final Map<String, String> types; // ip -> device type to draw
  final double width;
  final double height;
  final String? selectedIp;
  final Color ink; // text and rings: dark on a light theme, light on a dark one
  final Color line; // links between nodes
  final Set<String> alertIps;
  final Color alertColor;

  _TopologyPainter(this.topology, this.types, this.width, this.height, this.selectedIp,
      {required this.ink, required this.line, this.alertIps = const {}, this.alertColor = Colors.red});

  // Draws an icon font glyph centred on [center].
  void paintIcon(Canvas canvas, IconData icon, Offset center, double size, Color color) {
    TextPainter painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: size,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, center - Offset(painter.width / 2, painter.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    Map<String, LayoutPoint> positions = layoutTopology(topology, width, height);

    // 1. lines (thicker = more traffic)
    int maxWeight = 1;
    for (TopologyEdge edge in topology.edges) {
      if (edge.weight > maxWeight) maxWeight = edge.weight;
    }
    for (TopologyEdge edge in topology.edges) {
      LayoutPoint? a = positions[edge.a];
      LayoutPoint? b = positions[edge.b];
      if (a == null || b == null) continue;
      Paint linePaint = Paint()
        ..color = line
        ..strokeWidth = 1 + 4 * edge.weight / maxWeight;
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), linePaint);
    }

    // 2. nodes: a coloured disc with the device icon, then IP and type underneath
    for (TopologyNode node in topology.nodes) {
      LayoutPoint? p = positions[node.ip];
      if (p == null) continue;
      Offset center = Offset(p.x, p.y);
      String type = types[node.ip] ?? node.deviceType;
      double radius = nodeRadius(type, node.role);
      DeviceTypeInfo info = deviceTypeInfo(type);

      canvas.drawCircle(center, radius, Paint()..color = colorForRole(node.role));
      paintIcon(canvas, info.icon, center, radius * 1.25, Colors.black87);
      if (node.active) {
        canvas.drawCircle(
          center,
          radius + 3,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      if (alertIps.contains(node.ip)) {
        canvas.drawCircle(
          center,
          radius + 5,
          Paint()
            ..color = alertColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      }
      if (node.ip == selectedIp) {
        canvas.drawCircle(
          center,
          radius + 7,
          Paint()
            ..color = const Color(0xFFFFEB3B)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }

      TextPainter label = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: shorten(node.ip, 16),
              style: TextStyle(fontSize: 9, color: ink),
            ),
            TextSpan(
              text: '\n${info.label}',
              style: TextStyle(fontSize: 8, color: colorForRole(node.role)),
            ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();
      double maxLeft = width - label.width;
      double left = maxLeft <= 0 ? 0 : (center.dx - label.width / 2).clamp(0.0, maxLeft).toDouble();
      double top = center.dy + radius + 4;
      if (top + label.height > height) top = center.dy - radius - label.height - 4;
      label.paint(canvas, Offset(left, top));
    }
  }

  @override
  bool shouldRepaint(covariant _TopologyPainter oldDelegate) => true;
}
