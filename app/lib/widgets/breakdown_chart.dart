import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/app_settings.dart';
import '../models/traffic_history.dart';
import '../utils/colors.dart';

// Traffic breakdown. Two switches:
//   * Protocol/Application  <->  Device
//   * pie chart  <->  stacked bar chart (chosen in Settings)
class BreakdownChart extends StatefulWidget {
  final TrafficHistory history;
  final ChartType chartType;
  final double chartHeight; // the page passes the room it has

  const BreakdownChart({super.key, required this.history, required this.chartType, this.chartHeight = 170});

  @override
  State<BreakdownChart> createState() => _BreakdownChartState();
}

class _BreakdownChartState extends State<BreakdownChart> {
  bool byDevice = false;

  Color colorOf(String name, int index) {
    if (name == 'Others') return const Color(0xFF607D8B);
    return byDevice ? colorForDevice(index) : colorForProtocol(name);
  }

  Widget buildPie() {
    List<BreakdownItem> items =
        byDevice ? widget.history.deviceBreakdown() : widget.history.protocolBreakdown();
    int total = items.fold(0, (sum, item) => sum + item.value);
    if (total == 0) return const Center(child: Text('Waiting for data...'));

    return PieChart(
      PieChartData(
        sectionsSpace: 2,
        // the ring grows with the chart (52 + 36 = 88 px fits the 170 px phone size)
        centerSpaceRadius: widget.chartHeight * 0.21,
        sections: [
          for (int i = 0; i < items.length; i++)
            PieChartSectionData(
              value: items[i].value.toDouble(),
              color: colorOf(items[i].label, i),
              radius: widget.chartHeight * 0.3,
              title: items[i].value * 100 / total >= 6
                  ? '${(items[i].value * 100 / total).toStringAsFixed(0)}%'
                  : '',
              titleStyle: const TextStyle(fontSize: 11, color: Colors.black),
            ),
        ],
      ),
      duration: Duration.zero,
    );
  }

  Widget buildStackedBar(StackedBreakdown data) {
    double maxTotal = 1;
    List<BarChartGroupData> groups = [];
    for (int c = 0; c < data.columns.length; c++) {
      double bottom = 0;
      List<BarChartRodStackItem> stack = [];
      for (int s = 0; s < data.series.length; s++) {
        double top = bottom + data.columns[c][s];
        if (top > bottom) {
          stack.add(BarChartRodStackItem(bottom, top, colorOf(data.series[s], s)));
        }
        bottom = top;
      }
      if (bottom > maxTotal) maxTotal = bottom;
      groups.add(BarChartGroupData(
        x: c,
        barRods: [
          BarChartRodData(
            toY: bottom,
            width: 10,
            rodStackItems: stack,
            borderRadius: BorderRadius.circular(2),
            color: Colors.transparent,
          ),
        ],
      ));
    }
    if (maxTotal <= 1 && data.columns.every((c) => c.every((v) => v == 0))) {
      return const Center(child: Text('Waiting for data...'));
    }

    return BarChart(
      BarChartData(
        maxY: maxTotal * 1.1,
        barGroups: groups,
        gridData: const FlGridData(show: true, drawVerticalLine: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(enabled: false),
        titlesData: const FlTitlesData(
          topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 44)),
        ),
      ),
      duration: Duration.zero,
    );
  }

  @override
  Widget build(BuildContext context) {
    bool pie = widget.chartType == ChartType.pie;
    StackedBreakdown stacked = widget.history.stackedBreakdown(byDevice: byDevice);

    List<String> legendNames;
    if (pie) {
      List<BreakdownItem> items =
          byDevice ? widget.history.deviceBreakdown() : widget.history.protocolBreakdown();
      legendNames = [for (BreakdownItem item in items) item.label];
    } else {
      legendNames = stacked.series;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Traffic breakdown', style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Protocol')),
                    ButtonSegment(value: true, label: Text('Device')),
                  ],
                  selected: {byDevice},
                  onSelectionChanged: (selection) => setState(() => byDevice = selection.first),
                ),
              ],
            ),
            Text(
              'by ${widget.history.unitLabel}, ${pie ? "whole window" : "last 12 intervals"}',
              style: TextStyle(fontSize: 11, color: context.muted),
            ),
            const SizedBox(height: 12),
            SizedBox(height: widget.chartHeight, child: pie ? buildPie() : buildStackedBar(stacked)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (int i = 0; i < legendNames.length; i++)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 10, color: colorOf(legendNames[i], i)),
                      const SizedBox(width: 4),
                      Text(legendNames[i], style: const TextStyle(fontSize: 11)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
