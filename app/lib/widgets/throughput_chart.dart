import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../models/traffic_history.dart';
import '../theme.dart';
import '../utils/formatters.dart';

// Live line/area chart of the traffic over the last snapshots.
// A switch picks the unit: bandwidth (Kbps/Mbps) or packets per second.
// When the backend has no byte counts (non-root /proc/net) only packets/s is possible.
class ThroughputChart extends StatefulWidget {
  final TrafficHistory history;
  final AppSettings settings;
  final double chartHeight; // the page passes the room it has

  const ThroughputChart({super.key, required this.history, required this.settings, this.chartHeight = 160});

  @override
  State<ThroughputChart> createState() => _ThroughputChartState();
}

class _ThroughputChartState extends State<ThroughputChart> {
  bool showPackets = false;

  @override
  Widget build(BuildContext context) {
    TrafficHistory history = widget.history;
    List<ThroughputPoint> points = history.points;
    bool hasBytes = history.hasByteData;
    bool usePackets = showPackets || !hasBytes;

    List<FlSpot> spots = [];
    double maxValue = 1;
    for (int i = 0; i < points.length; i++) {
      double value = usePackets ? points[i].packetsPerSec : points[i].kbps;
      if (value > maxValue) maxValue = value;
      spots.add(FlSpot(i.toDouble(), value));
    }

    String unit = usePackets ? 'packets/s' : 'Kbps';
    double latest = spots.isEmpty ? 0 : spots.last.y;
    String latestText = usePackets ? '${latest.toStringAsFixed(0)} pkt/s' : formatRate(latest);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Throughput', style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                Text(latestText, style: TextStyle(color: context.colors.primary, fontSize: 18)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Last ${points.length} x ${formatInterval(widget.settings.intervalSec)} ($unit)',
                    style: TextStyle(fontSize: 11, color: context.muted),
                  ),
                ),
                if (hasBytes)
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(visualDensity: VisualDensity.compact),
                    segments: const [
                      ButtonSegment(value: false, label: Text('Kbps')),
                      ButtonSegment(value: true, label: Text('Pkt/s')),
                    ],
                    selected: {showPackets},
                    onSelectionChanged: (selection) =>
                        setState(() => showPackets = selection.first),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: widget.chartHeight,
              child: spots.length < 2
                  ? const Center(child: Text('Waiting for data...'))
                  : LineChart(
                      LineChartData(
                        minY: 0,
                        maxY: maxValue * 1.2,
                        minX: 0,
                        maxX: (spots.length - 1).toDouble(),
                        gridData: const FlGridData(show: true, drawVerticalLine: false),
                        borderData: FlBorderData(show: false),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 44,
                              // skip the label fl_chart adds at the very top (maxY): it is an
                              // odd number and overlaps the grid label just under it
                              getTitlesWidget: (value, meta) => value == meta.max
                                  ? const SizedBox.shrink()
                                  : SideTitleWidget(
                                      axisSide: meta.axisSide,
                                      child: Text(meta.formattedValue,
                                          style: TextStyle(fontSize: 11, color: context.muted)),
                                    ),
                            ),
                          ),
                        ),
                        lineTouchData: const LineTouchData(enabled: false),
                        lineBarsData: [
                          LineChartBarData(
                            spots: spots,
                            isCurved: true,
                            curveSmoothness: 0.2,
                            color: context.colors.primary,
                            barWidth: 2,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              color: context.colors.primary.withOpacity(0.15),
                            ),
                          ),
                        ],
                      ),
                      duration: Duration.zero,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
