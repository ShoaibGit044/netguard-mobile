import 'package:flutter/material.dart';

import '../services/app_services.dart';
import '../widgets/breakdown_chart.dart';
import '../widgets/heatmap.dart';
import '../widgets/throughput_chart.dart';
import '../widgets/topology_map.dart';

// Each graph has its own page. They all redraw whenever new data arrives.
// The charts take the height the page has left (minus their card header), so
// they fill a tall laptop window instead of staying a thin strip.
double fillHeight(BoxConstraints box, {required double header, required double min, required double max}) {
  double room = box.maxHeight.isFinite ? box.maxHeight - 24 - header : min;
  return room.clamp(min, max).toDouble();
}

class ThroughputPage extends StatelessWidget {
  const ThroughputPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            ThroughputChart(
              history: AppServices.traffic.history,
              settings: AppServices.traffic.settings,
              chartHeight: fillHeight(box, header: 110, min: 160, max: 700),
            ),
          ],
        ),
      ),
    );
  }
}

class ProtocolsPage extends StatelessWidget {
  const ProtocolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            BreakdownChart(
              history: AppServices.traffic.history,
              chartType: AppServices.traffic.settings.chartType,
              chartHeight: fillHeight(box, header: 150, min: 170, max: 600),
            ),
          ],
        ),
      ),
    );
  }
}

class HeatmapPage extends StatelessWidget {
  const HeatmapPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(12),
        children: [Heatmap(history: AppServices.traffic.history)],
      ),
    );
  }
}

class TopologyPage extends StatelessWidget {
  const TopologyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([AppServices.traffic, AppServices.deviceTypeStore]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          // square on a phone; on a wide window as tall as the page allows
          double width = box.maxWidth - 48;
          double height = fillHeight(box, header: 120, min: 280, max: 900);
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              TopologyMap(
                history: AppServices.traffic.history,
                mapHeight: height < width ? height : width,
                alertIps: AppServices.traffic.recentHighAlertIps,
              ),
            ],
          );
        },
      ),
    );
  }
}
