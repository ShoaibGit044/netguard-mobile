import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/ids.dart';
import 'package:netguard/widgets/ids_widgets.dart';

import 'helpers.dart';

IdsAlert alert(int id, String severity, {bool simulated = false, String rule = 'port_scan'}) {
  return IdsAlert(
    id: id, ts: 1790000000 + id.toDouble(), layer: 'rules', severity: severity, rule: rule,
    description: 'Test alert $id', src: '192.168.1.66', dst: '192.168.1.29', proto: 'TCP',
    simulated: simulated,
  );
}

const IdsCapabilities caps = IdsCapabilities(
  enabled: true,
  rules: IdsLayerCapability(engine: 'builtin', status: 'active'),
  signature: IdsLayerCapability(engine: 'yara-x', status: 'active'),
  anomaly: IdsLayerCapability(engine: 'zscore', status: 'active', reason: 'pyod not installed'),
);

void main() {
  testWidgets('Alerts page lists alerts, tags simulated ones and filters by severity', (tester) async {
    await tester.pumpWidget(themed(AlertsView(
      alerts: [alert(3, 'high', simulated: true), alert(2, 'medium', rule: 'host_sweep'), alert(1, 'info', rule: 'new_device')],
      capabilities: caps,
      connected: true,
    )));
    expect(find.text('Port scan'), findsOneWidget);
    expect(find.text('Host sweep'), findsOneWidget);
    expect(find.text('New device'), findsOneWidget);
    expect(find.text('Simulated'), findsOneWidget); // only the simulated one
    expect(find.text('192.168.1.66 -> 192.168.1.29'), findsNWidgets(3));

    await tester.tap(find.text('High (1)'));
    await tester.pump();
    expect(find.text('Port scan'), findsOneWidget);
    expect(find.text('Host sweep'), findsNothing);

    await tester.tap(find.text('Low (0)'));
    await tester.pump();
    expect(find.text('No alerts with this severity.'), findsOneWidget);
  });

  testWidgets('tapping an alert shows its details', (tester) async {
    await tester.pumpWidget(themed(AlertsView(alerts: [alert(5, 'high', simulated: true)], capabilities: caps, connected: true)));
    await tester.tap(find.text('Port scan'));
    await tester.pumpAndSettle();
    expect(find.text('Test alert 5'), findsOneWidget);
    expect(find.text('Layer'), findsOneWidget);
    expect(find.text('port_scan'), findsOneWidget); // the rule id row
    expect(find.textContaining('fake traffic (test mode)'), findsOneWidget);
  });

  testWidgets('empty Alerts page explains what is watched', (tester) async {
    await tester.pumpWidget(themed(const AlertsView(alerts: [], capabilities: caps, connected: true)));
    expect(find.text('No alerts so far'), findsOneWidget);
    expect(find.text('Header rules: active (built-in)'), findsOneWidget);
    expect(find.text('Payload signatures: active (yara-x)'), findsOneWidget);
    expect(find.text('Anomaly score: active (zscore)'), findsOneWidget);

    await tester.pumpWidget(themed(const AlertsView(alerts: [], capabilities: null, connected: true)));
    expect(find.textContaining('has no intrusion detection'), findsOneWidget);
    await tester.pumpWidget(themed(const AlertsView(alerts: [], capabilities: null, connected: false)));
    expect(find.textContaining('Not connected'), findsOneWidget);
  });

  testWidgets('Home IDS card while learning', (tester) async {
    await tester.pumpWidget(themed(const IdsCard(
      state: IdsState(enabled: true, status: 'warming_up', warmupProgress: 34, warmupTarget: 60, alertCount: 2),
      capabilities: caps,
    )));
    expect(find.text('Learning normal traffic: 34 of 60 intervals'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // alerts
    expect(find.text('-'), findsOneWidget); // no score yet
    expect(find.textContaining('Anomaly score: active'), findsOneWidget);
  });

  testWidgets('Home IDS card when active and unusual', (tester) async {
    await tester.pumpWidget(themed(const IdsCard(
      state: IdsState(enabled: true, status: 'active', warmupProgress: 60, warmupTarget: 60,
          anomalyScore: 1.0, isAnomaly: true, topReason: 'packets/s 40x normal', alertCount: 5, highAlertCount: 2),
      capabilities: caps,
    )));
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('1.00'), findsOneWidget);
    expect(find.text('Unusual traffic: packets/s 40x normal'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('Home IDS card for --ids off and for an old backend', (tester) async {
    await tester.pumpWidget(themed(const IdsCard(state: IdsState(enabled: false), capabilities: null)));
    expect(find.textContaining('--ids off'), findsOneWidget);
    await tester.pumpWidget(themed(const IdsCard(state: null, capabilities: null)));
    expect(find.textContaining('has no intrusion detection'), findsOneWidget);
  });

  testWidgets('a limited layer shows its reason', (tester) async {
    await tester.pumpWidget(themed(const IdsCard(
      state: IdsState(enabled: true, status: 'active'),
      capabilities: IdsCapabilities(
        enabled: true,
        rules: IdsLayerCapability(engine: 'builtin', status: 'limited', reason: 'procnet sees connections, not packets'),
        signature: IdsLayerCapability(engine: 'builtin', status: 'limited', reason: 'procnet has no packet payloads'),
        anomaly: IdsLayerCapability(engine: 'zscore', status: 'active'),
      ),
    )));
    expect(find.text('Header rules: limited (built-in)'), findsOneWidget);
    expect(find.text('procnet sees connections, not packets'), findsOneWidget);
  });
}
