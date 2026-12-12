import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/ids.dart';
import 'package:netguard/models/snapshot.dart';
import 'package:netguard/services/connection_service.dart';
import 'package:netguard/services/traffic_controller.dart';

import '../widget/helpers.dart';

// Intrusion detection: how the app reads the backend's IDS fields.
Map<String, Object?> alertJson(int id, {String severity = 'high', String rule = 'port_scan',
    double ts = 1000, String? src = '192.168.1.66', bool? simulated = true}) {
  return {
    'id': id, 'ts': ts, 'layer': 'rules', 'severity': severity, 'rule': rule,
    'description': 'test', 'src': src, 'dst': '192.168.1.29', 'sport': null, 'dport': null,
    'proto': 'TCP', 'simulated': simulated,
  };
}

Map<String, Object?> snapshotJson({Map<String, Object?>? ids}) {
  return {
    'type': 'snapshot', 'version': 1, 'timestamp': 1000.0, 'interval_sec': 1.0, 'total_kbps': 10.0,
    'packets_per_sec': 5.0, 'by_protocol': {}, 'gateway': null, 'endpoints': [], 'links': [],
    'packets': [
      {'no': 1, 'src': '192.168.1.66', 'dst': '192.168.1.29', 'proto': 'TCP', 'length': 60, 'alert_ids': [7]},
      {'no': 2, 'src': '192.168.1.29', 'dst': '8.8.8.8', 'proto': 'DNS', 'length': 70},
    ],
    if (ids != null) 'ids': ids,
  };
}

void main() {
  test('a snapshot without ids (older backend) still parses', () {
    Snapshot snap = Snapshot.fromJson(snapshotJson());
    expect(snap.ids, isNull);
    expect(snap.packets[1].alertIds, isEmpty);
    // the 30 recorded snapshots from the old backend have no ids either
    expect(loadSnapshots().every((s) => s.ids == null), isTrue);
  });

  test('a snapshot with ids gives the state, new alerts and packet links', () {
    Snapshot snap = Snapshot.fromJson(snapshotJson(ids: {
      'enabled': true,
      'layers': {'rules': 'active', 'signature': 'limited', 'anomaly': 'active'},
      'status': 'warming_up', 'warmup_progress': 34, 'warmup_target': 60,
      'anomaly_score': null, 'is_anomaly': false, 'top_reason': null,
      'new_alerts': [alertJson(7)], 'alert_count': 3, 'high_alert_count': 1,
    }));
    IdsState ids = snap.ids!;
    expect(ids.learning, isTrue);
    expect((ids.warmupProgress, ids.warmupTarget, ids.anomalyScore), (34, 60, null));
    expect(ids.layers['signature'], 'limited');
    expect((ids.alertCount, ids.highAlertCount), (3, 1));
    expect(ids.newAlerts.single.ruleName, 'Port scan');
    expect(snap.packets.first.alertIds, [7]);
  });

  test('bad or missing alert fields get safe values', () {
    IdsAlert alert = IdsAlert.fromJson({'id': 'x', 'severity': 'nuclear', 'rule': 'my_yara_rule'});
    expect(alert.id, 0);
    expect(alert.severity, 'info');
    expect(alert.ruleName, 'my yara rule');
    expect(alert.simulated, isFalse); // missing never means simulated
    expect(alert.route, '');
    expect(IdsAlert.fromJson(alertJson(1, simulated: null)).simulated, isFalse);
    expect(IdsAlert.fromJson({...alertJson(1), 'dport': 8000}).route, '192.168.1.66 -> 192.168.1.29:8000');
  });

  test('hello reads ids_capabilities; an old hello has none', () {
    ConnectionService connection = ConnectionService();
    connection.handleMessageForTest(jsonEncode({'type': 'hello', 'version': 1, 'source': 'scapy'}));
    expect(connection.idsCapabilities, isNull);
    connection.handleMessageForTest(jsonEncode({
      'type': 'hello', 'version': 1, 'source': 'procnet',
      'ids_capabilities': {
        'enabled': true,
        'rules': {'engine': 'builtin', 'status': 'limited', 'reason': 'procnet sees connections'},
        'signature': {'engine': 'yara-x', 'status': 'limited', 'reason': 'no payloads'},
        'anomaly': {'engine': 'zscore', 'status': 'active', 'reason': 'pyod not installed'},
      },
    }));
    IdsCapabilities caps = connection.idsCapabilities!;
    expect(caps.enabled, isTrue);
    expect(caps.rules.status, 'limited');
    expect(caps.signature.engineLabel, 'yara-x');
    expect(caps.rules.engineLabel, 'built-in');
  });

  test('alerts message and notes reach their streams', () async {
    ConnectionService connection = ConnectionService();
    List<List<IdsAlert>> lists = [];
    List<String> notes = [];
    connection.alertLists.listen(lists.add);
    connection.idsNotes.listen(notes.add);
    connection.handleMessageForTest(jsonEncode({'type': 'alerts', 'alerts': [alertJson(1), alertJson(2)]}));
    connection.handleMessageForTest(jsonEncode({'type': 'attack_sent', 'kind': 'portscan', 'packets': 30}));
    connection.handleMessageForTest(
        jsonEncode({'type': 'error', 'message': 'simulate_attack works only in simulation mode (fake traffic)'}));
    await Future<void>.delayed(Duration.zero);
    expect(lists.single.map((a) => a.id), [1, 2]);
    expect(notes[0], contains('Simulated'));
    expect(notes[1], contains('only in simulation mode'));
  });

  test('the controller keeps alerts newest first, once each, and at most 200', () {
    TrafficController traffic = TrafficController();
    traffic.addAlerts([IdsAlert.fromJson(alertJson(1)), IdsAlert.fromJson(alertJson(2))]);
    traffic.addAlerts([IdsAlert.fromJson(alertJson(2)), IdsAlert.fromJson(alertJson(3))]);
    expect(traffic.alerts.map((a) => a.id), [3, 2, 1]);
    traffic.addAlerts([for (int i = 4; i < 260; i++) IdsAlert.fromJson(alertJson(i))]);
    expect(traffic.alerts.length, TrafficController.maxAlerts);
    expect(traffic.alerts.first.id, 259);
    // get_alerts (oldest first) replaces the list, e.g. after the backend restarted
    traffic.replaceAlerts([IdsAlert.fromJson(alertJson(1)), IdsAlert.fromJson(alertJson(2))]);
    expect(traffic.alerts.map((a) => a.id), [2, 1]);
  });

  test('red ring: sources of high alerts in the last 2 minutes only', () {
    List<IdsAlert> alerts = [
      IdsAlert.fromJson(alertJson(1, ts: 1000, src: '192.168.1.66')),
      IdsAlert.fromJson(alertJson(2, ts: 850, src: '192.168.1.70')), // too old
      IdsAlert.fromJson(alertJson(3, ts: 990, src: '192.168.1.71', severity: 'medium')), // not high
      IdsAlert.fromJson(alertJson(4, ts: 995, src: null, rule: 'traffic_anomaly')), // no address
    ];
    expect(highAlertIps(alerts, 1000), {'192.168.1.66'});
  });
}
