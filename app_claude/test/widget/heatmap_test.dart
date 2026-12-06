import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/traffic_history.dart';
import 'package:netguard/widgets/heatmap.dart';

import 'helpers.dart';

void main() {
  testWidgets('draws the adjacency matrix and switches its size', (tester) async {
    TrafficHistory history = filledHistory();
    await tester.pumpWidget(themed(SingleChildScrollView(child: Heatmap(history: history))));
    expect(find.text('Traffic Network Adjacency Matrix'), findsOneWidget);
    expect(find.text('V6'), findsWidgets); // default size 6

    await tester.tap(find.descendant(of: find.byType(SegmentedButton<int>), matching: find.text('4')));
    await tester.pumpAndSettle();
    expect(find.text('V4'), findsWidgets);
    expect(find.text('V6'), findsNothing);
  });

  testWidgets('waits politely when there is no traffic', (tester) async {
    await tester.pumpWidget(themed(SingleChildScrollView(child: Heatmap(history: TrafficHistory()))));
    expect(find.textContaining('Waiting for traffic'), findsOneWidget);
  });
}
