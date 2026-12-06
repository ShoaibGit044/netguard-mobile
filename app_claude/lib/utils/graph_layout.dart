import 'dart:math';

import '../models/traffic_history.dart';

// A plain x/y position (no Flutter needed, so this can be tested alone).
class LayoutPoint {
  final double x;
  final double y;

  const LayoutPoint(this.x, this.y);
}

// Places the topology nodes on rings:
//   gateway in the middle, local devices on the inner ring,
//   remote servers on the outer ring.
// Returns ip -> position inside a box of [width] x [height].
Map<String, LayoutPoint> layoutTopology(Topology topology, double width, double height) {
  double centerX = width / 2;
  double centerY = height / 2;
  double half = min(width, height) / 2;
  Map<String, LayoutPoint> positions = {};

  List<TopologyNode> locals = [];
  List<TopologyNode> remotes = [];
  for (TopologyNode node in topology.nodes) {
    if (node.role == 'gateway') {
      positions[node.ip] = LayoutPoint(centerX, centerY);
    } else if (node.role == 'local') {
      locals.add(node);
    } else {
      remotes.add(node);
    }
  }

  void placeRing(List<TopologyNode> ring, double radius, double startAngle) {
    for (int i = 0; i < ring.length; i++) {
      double angle = startAngle + 2 * pi * i / ring.length;
      positions[ring[i].ip] = LayoutPoint(
        centerX + radius * cos(angle),
        centerY + radius * sin(angle),
      );
    }
  }

  placeRing(locals, half * 0.45, -pi / 2);
  placeRing(remotes, half * 0.82, -pi / 2 + pi / max(remotes.length, 1));
  return positions;
}
