import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/session.dart';
import 'package:netguard/models/snapshot.dart';
import 'package:netguard/models/traffic_history.dart';

List<Snapshot> loadSnapshots() {
  List<dynamic> raw = jsonDecode(File('test/fixtures/sample_snapshots.json').readAsStringSync());
  return [for (var m in raw) Snapshot.fromJson(m as Map<String, dynamic>)];
}

void main() {
  group('SessionRecorder', () {
    late List<Snapshot> snaps;
    late TrafficHistory history;
    late SessionRecorder recorder;
    DateTime start = DateTime(2026, 12, 6, 10, 0, 0);

    setUp(() {
      snaps = loadSnapshots();
      history = TrafficHistory();
      recorder = SessionRecorder();
      for (int i = 0; i < snaps.length; i++) {
        history.add(snaps[i]);
        recorder.add(snaps[i], start.add(Duration(seconds: i)));
      }
    });

    test('adds up data, packets and the peak speed', () {
      double bits = 0;
      double packets = 0;
      double peak = 0;
      for (Snapshot s in snaps) {
        bits += s.totalKbps * 1000 * s.intervalSec;
        packets += s.packetsPerSec * s.intervalSec;
        if (s.totalKbps > peak) peak = s.totalKbps;
      }
      Session session = recorder.toSession(name: ' Lab ', note: '', setup: 'laptop_wifi', history: history)!;
      expect(session.name, 'Lab');
      expect(session.totalBytes, (bits / 8).round());
      expect(session.totalPackets, packets.round());
      expect(session.peakKbps, closeTo(peak, 0.06));
      expect(session.duration, const Duration(seconds: 29));
      expect(session.avgKbps, closeTo(bits / 1000 / 29, 0.06));
      expect(session.deviceCount, history.endpoints.length);
    });

    test('keeps protocol totals and at most 5 top talkers, busiest first', () {
      Session session = recorder.toSession(name: 'x', note: '', setup: 'laptop_wifi', history: history)!;
      int byteSum = 0;
      for (Snapshot s in snaps) {
        s.byProtocol.forEach((_, stat) => byteSum += stat.bytes);
      }
      expect(session.protocolBytes.values.fold<int>(0, (a, b) => a + b), byteSum);
      expect(session.topTalkers.length, lessThanOrEqualTo(Session.maxTalkers));
      for (int i = 1; i < session.topTalkers.length; i++) {
        expect(session.topTalkers[i - 1].bytes, greaterThanOrEqualTo(session.topTalkers[i].bytes));
      }
    });

    test('nothing recorded gives no session; reset starts again', () {
      recorder.reset();
      expect(recorder.isEmpty, isTrue);
      expect(recorder.toSession(name: 'x', note: '', setup: 'laptop_wifi', history: history), isNull);
    });
  });

  group('Session map round trip', () {
    test('toMap and fromMap keep every field', () {
      Session s = Session(
        name: 'Uni Wi-Fi',
        note: 'after the lab',
        setup: 'laptop_browser',
        startedAt: DateTime(2026, 12, 6, 9),
        endedAt: DateTime(2026, 12, 6, 9, 30),
        totalBytes: 1000,
        totalPackets: 20,
        avgKbps: 1.5,
        peakKbps: 9.9,
        deviceCount: 3,
        protocolBytes: const {'HTTPS': 900, 'DNS': 100},
        topTalkers: const [SessionTalker(ip: '192.168.0.5', role: 'local', bytesIn: 600, bytesOut: 400, packets: 20)],
        location: SessionLocation.rounded(33.756789, 72.781234, 12.4),
      );
      Map<String, dynamic> m = s.toMap();
      expect(m['durationSec'], 1800);
      expect(m.containsKey('startedAt'), isFalse); // dates are added by the repository as Timestamps
      Session back = Session.fromMap('id1', m, startedAt: s.startedAt, endedAt: s.endedAt);
      expect(back.id, 'id1');
      expect(back.name, 'Uni Wi-Fi');
      expect(back.note, 'after the lab');
      expect(back.setup, 'laptop_browser');
      expect(back.totalBytes, 1000);
      expect(back.protocolBytes, {'HTTPS': 900, 'DNS': 100});
      expect(back.topTalkers.single.bytes, 1000);
      expect(back.location!.lat, 33.757);
      expect(back.location!.lng, 72.781);
      expect(back.location!.accuracyM, 12);
      expect(back.location!.label, '33.757, 72.781');
    });

    test('bad stored data never crashes', () {
      Session s = Session.fromMap('x', {'name': 5, 'protocols': 'no', 'topTalkers': [1, 'a'], 'location': {'lat': 'x'}},
          startedAt: DateTime(2026), endedAt: DateTime(2026));
      expect(s.name, 'Session');
      expect(s.protocolBytes, isEmpty);
      expect(s.topTalkers, isEmpty);
      expect(s.location, isNull);
      expect(SessionLocation.fromMap(null), isNull);
    });
  });

  group('name and note checks', () {
    test('name', () {
      expect(Session.validateName('Home'), isNull);
      expect(Session.validateName('  '), isNotNull);
      expect(Session.validateName(null), isNotNull);
      expect(Session.validateName('x' * 61), isNotNull);
      expect(Session.validateName('x' * 60), isNull);
    });
    test('note', () {
      expect(Session.validateNote(''), isNull);
      expect(Session.validateNote(null), isNull);
      expect(Session.validateNote('x' * 501), isNotNull);
    });
  });

  group('IDS counts in a session', () {
    Map<String, dynamic> snap(List<Map<String, Object?>>? newAlerts) => {
          'timestamp': 1000.0, 'interval_sec': 1.0, 'total_kbps': 8.0, 'packets_per_sec': 2.0,
          if (newAlerts != null)
            'ids': {'enabled': true, 'status': 'active', 'new_alerts': newAlerts, 'alert_count': 0},
        };
    Map<String, Object?> alert(int id, String severity) =>
        {'id': id, 'ts': 1000.0, 'layer': 'rules', 'severity': severity, 'rule': 'port_scan', 'simulated': true};

    Session save(SessionRecorder recorder) => recorder.toSession(
        name: 'Test', note: '', setup: 'laptop_wifi', history: TrafficHistory())!;

    test('counts all and high alerts of the session, and saves only the two numbers', () {
      SessionRecorder recorder = SessionRecorder();
      DateTime t = DateTime(2026, 12, 12, 10);
      recorder.add(Snapshot.fromJson(snap([alert(1, 'high'), alert(2, 'info')])), t);
      recorder.add(Snapshot.fromJson(snap([])), t.add(const Duration(seconds: 1)));
      recorder.add(Snapshot.fromJson(snap([alert(3, 'high')])), t.add(const Duration(seconds: 2)));
      Session session = save(recorder);
      expect((session.alertCount, session.highAlertCount), (3, 2));
      Map<String, dynamic> map = session.toMap();
      expect((map['alertCount'], map['highAlertCount']), (3, 2));
      expect(map.keys.where((k) => k.toLowerCase().contains('alert')), ['alertCount', 'highAlertCount']);
      recorder.reset();
      expect(recorder.alertCount, isNull);
    });

    test('a backend without IDS saves no alert fields (like before)', () {
      SessionRecorder recorder = SessionRecorder();
      recorder.add(Snapshot.fromJson(snap(null)), DateTime(2026, 12, 12, 10));
      Session session = save(recorder);
      expect(session.alertCount, isNull);
      expect(session.toMap().containsKey('alertCount'), isFalse);
      expect(session.toMap().containsKey('highAlertCount'), isFalse);
    });

    test('reading an old session without the fields', () {
      DateTime t = DateTime(2026, 12, 6);
      Session old = Session.fromMap('a', {'name': 'Old'}, startedAt: t, endedAt: t);
      expect(old.alertCount, isNull);
      Session saved = Session.fromMap('b', {'name': 'New', 'alertCount': 4, 'highAlertCount': 1},
          startedAt: t, endedAt: t);
      expect((saved.alertCount, saved.highAlertCount), (4, 1));
    });
  });
}
