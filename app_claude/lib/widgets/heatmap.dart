import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/traffic_history.dart';
import '../utils/formatters.dart';

// The heatmap is an adjacency matrix: rows = From, columns = To, and each cell
// is the traffic from that row's device to that column's device.
class Heatmap extends StatefulWidget {
  final TrafficHistory history;

  const Heatmap({super.key, required this.history});

  @override
  State<Heatmap> createState() => _HeatmapState();
}

class _HeatmapState extends State<Heatmap> {
  int matrixSize = 6;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('Adjacency heatmap', style: TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                Text('Devices ', style: TextStyle(fontSize: 11, color: context.muted)),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 4, label: Text('4')),
                    ButtonSegment(value: 6, label: Text('6')),
                    ButtonSegment(value: 8, label: Text('8')),
                  ],
                  selected: {matrixSize},
                  onSelectionChanged: (value) => setState(() => matrixSize = value.first),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _MatrixView(matrix: widget.history.trafficMatrix(size: matrixSize)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Matrix view
// ---------------------------------------------------------------------------

// Yellow - green - blue scale (light = little traffic, dark blue = a lot).
const List<Color> _scale = [
  Color(0xFFFFFFD9),
  Color(0xFFEDF8B1),
  Color(0xFFC7E9B4),
  Color(0xFF7FCDBB),
  Color(0xFF41B6C4),
  Color(0xFF1D91C0),
  Color(0xFF225EA8),
  Color(0xFF253494),
  Color(0xFF081D58),
];

// 0.0 .. 1.0 -> a colour on the scale.
Color _scaleColor(double t) {
  if (t <= 0) return _scale.first;
  if (t >= 1) return _scale.last;
  double position = t * (_scale.length - 1);
  int low = position.floor();
  return Color.lerp(_scale[low], _scale[low + 1], position - low)!;
}

// Short numbers so they fit inside a small cell.
String _cellText(double value) {
  if (value >= 1000) return value.toStringAsFixed(0);
  if (value >= 100) return value.toStringAsFixed(0);
  if (value >= 10) return value.toStringAsFixed(1);
  return value.toStringAsFixed(2);
}

class _MatrixView extends StatelessWidget {
  final TrafficMatrix matrix;

  const _MatrixView({required this.matrix});

  @override
  Widget build(BuildContext context) {
    int count = matrix.labels.length;
    if (count < 2 || matrix.maxValue <= 0) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: Text('Waiting for traffic between devices...')),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Center(
          child: Text('Traffic Network Adjacency Matrix',
              style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 2),
        Center(
          child: Text(
            'Traffic from row to column in ${matrix.unit}, last '
            '${TrafficHistory.matrixIntervals} intervals. Darker = more.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: context.muted),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, constraints) {
          const double fromWidth = 18;
          const double labelWidth = 26;
          const double barWidth = 12;
          const double barTextWidth = 34;
          double free = constraints.maxWidth - fromWidth - labelWidth - barWidth - barTextWidth - 12;
          // cells grow on wide screens, but stay square and readable
          double cell = (free / count).clamp(20.0, 64.0).toDouble();
          double gridHeight = cell * count;

          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // "From" written sideways, next to the rows
              SizedBox(
                width: fromWidth,
                height: gridHeight,
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Center(
                    child: Text('From', style: TextStyle(fontSize: 11, color: context.soft)),
                  ),
                ),
              ),
              // row labels + cells + column labels + "To"
              Column(
                children: [
                  for (int r = 0; r < count; r++)
                    Row(
                      children: [
                        SizedBox(
                          width: labelWidth,
                          child: Text('V${r + 1}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                        ),
                        for (int c = 0; c < count; c++)
                          _cell(matrix.cells[r][c], matrix.maxValue, cell),
                      ],
                    ),
                  Row(
                    children: [
                      const SizedBox(width: labelWidth),
                      for (int c = 0; c < count; c++)
                        SizedBox(
                          width: cell,
                          child: Text('V${c + 1}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.only(left: labelWidth),
                    child: SizedBox(
                      width: cell * count,
                      child: Text('To',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: context.soft)),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              // colour bar with 0 .. max
              _colourBar(context, gridHeight, barWidth, barTextWidth, matrix.maxValue),
            ],
          );
        }),
        const SizedBox(height: 10),
        // which V number is which device
        Wrap(
          spacing: 12,
          runSpacing: 2,
          children: [
            for (int i = 0; i < count; i++)
              Text('V${i + 1} = ${shorten(matrix.labels[i], 21)}',
                  style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: context.soft)),
          ],
        ),
      ],
    );
  }

  Widget _cell(double value, double maxValue, double size) {
    double t = maxValue > 0 ? value / maxValue : 0;
    bool dark = t > 0.5; // white text on dark cells, black text on light cells
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _scaleColor(t),
        border: Border.all(color: const Color(0x22000000), width: 0.5),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Text(
            _cellText(value),
            style: TextStyle(fontSize: 10, color: dark ? Colors.white : Colors.black87),
          ),
        ),
      ),
    );
  }

  Widget _colourBar(BuildContext context, double height, double width, double textWidth, double maxValue) {
    return SizedBox(
      height: height,
      child: Row(
        children: [
          Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _scale.reversed.toList(), // dark (max) on top, light (0) at the bottom
              ),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: textWidth,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_cellText(maxValue), style: TextStyle(fontSize: 10, color: context.soft)),
                Text(_cellText(maxValue / 2), style: TextStyle(fontSize: 10, color: context.soft)),
                Text('0', style: TextStyle(fontSize: 10, color: context.soft)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
