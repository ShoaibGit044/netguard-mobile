// Version 2.3: suggested backends. Which addresses fit which setup, the same-network
// check, old records, and the access switches sent by the backend.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/app_settings.dart';
import 'package:netguard/models/backend_record.dart';
import 'package:netguard/services/backend_directory.dart';
import 'package:netguard/services/connection_service.dart';

final DateTime now = DateTime(2026, 12, 14, 12, 0, 0);

BackendRecord laptop({
  String id = 'b1',
  bool local = true,
  bool tunnel = true,
  String? url = 'https://blue-cat.trycloudflare.com',
  DateTime? lastSeen,
  List<LanHost> hosts = const [LanHost('10.120.11.90', 16), LanHost('192.168.56.1', 24)],
}) {
  return BackendRecord(
    id: id,
    name: 'ZIA-LAPTOP',
    port: 8765,
    localEnabled: local,
    lanHosts: local ? hosts : const [],
    tunnelEnabled: tunnel,
    tunnelUrl: tunnel ? url : null,
    lastSeen: lastSeen ?? now.subtract(const Duration(seconds: 20)),
  );
}

List<BackendSuggestion> plan(RunSetup setup, List<BackendRecord> records, List<String>? myIps) =>
    planSuggestions(setup: setup, records: records, myIps: myIps, base: AppSettings.defaults, now: now);

void main() {
  group('same network', () {
    test('sameSubnet compares only the network part', () {
      expect(sameSubnet('10.120.11.90', '10.120.200.7', 16), isTrue);
      expect(sameSubnet('10.120.11.90', '10.121.11.90', 16), isFalse);
      expect(sameSubnet('192.168.0.5', '192.168.0.200', 24), isTrue);
      expect(sameSubnet('192.168.0.5', '192.168.1.5', 24), isFalse);
      expect(sameSubnet('1.2.3.4', 'not an ip', 24), isFalse);
      expect(parseIpv4('256.1.1.1'), isNull);
    });

    test('unknown own addresses (web) leave it to /health', () {
      expect(onSameNetwork(const LanHost('10.120.11.90', 16), null), isNull);
      expect(onSameNetwork(const LanHost('10.120.11.90', 16), ['10.120.40.3']), isTrue);
      expect(onSameNetwork(const LanHost('10.120.11.90', 16), ['192.168.43.7']), isFalse);
    });
  });

  group('records', () {
    test('fromMap reads the Firestore fields and skips bad hosts', () {
      BackendRecord r = BackendRecord.fromMap('b1', {
        'name': 'LAPTOP',
        'port': 8765,
        'source': 'simulate',
        'localEnabled': true,
        'lanHosts': [
          {'ip': '10.120.11.90', 'prefix': 16},
          {'ip': 'nonsense', 'prefix': 16},
          {'ip': '10.0.0.1', 'prefix': 40},
        ],
        'tunnelEnabled': true,
        'tunnelUrl': 'https://blue-cat.trycloudflare.com',
      });
      expect(r.simulated, isTrue);
      expect(r.lanHosts.map((h) => '$h'), ['10.120.11.90/16']);
      expect(r.tunnelHost, 'blue-cat.trycloudflare.com');
    });

    test('a record past expireAt is expired (cleaned up by the app)', () {
      BackendRecord r = BackendRecord(id: 'x', name: 'L', port: 8765, expireAt: now.subtract(const Duration(seconds: 1)));
      expect(r.isExpired(now), isTrue);
      expect(laptop().isExpired(now), isFalse); // no expireAt known
    });

    test('a record older than 90 s is not suggested', () {
      expect(laptop(lastSeen: now.subtract(const Duration(seconds: 89))).isFresh(now), isTrue);
      expect(laptop(lastSeen: now.subtract(const Duration(seconds: 91))).isFresh(now), isFalse);
      expect(plan(RunSetup.laptopWifi, [laptop(lastSeen: now.subtract(const Duration(minutes: 5)))], null),
          isEmpty);
    });
  });

  group('plan', () {
    test('Wi-Fi setup on the same network: local address first, then the tunnel', () {
      List<BackendSuggestion> list = plan(RunSetup.laptopWifi, [laptop()], ['10.120.40.3']);
      expect(list, hasLength(1));
      List<BackendRoute> routes = list.single.routes;
      expect(routes.map((r) => r.kind), [RouteKind.local, RouteKind.tunnel]);
      expect(routes.first.address, '10.120.11.90:8765');
      expect(routes.first.settings.webSocketUri('T').toString(), startsWith('ws://10.120.11.90:8765/ws'));
      expect(routes.last.settings.webSocketUri('T').toString(), startsWith('wss://blue-cat.trycloudflare.com/ws'));
      // the VirtualBox address is on another network: not suggested, but explained
      expect(list.single.notes.single, contains('192.168.56.1'));
    });

    test('Wi-Fi setup on another network: only the tunnel', () {
      List<BackendSuggestion> list = plan(RunSetup.laptopWifi, [laptop()], ['172.20.10.4']);
      expect(list.single.routes.map((r) => r.kind), [RouteKind.tunnel]);
      expect(list.single.notes, hasLength(2));
    });

    test('the tunnel is suggested while it runs, never when it is off or still starting', () {
      expect(plan(RunSetup.laptopWifi, [laptop(tunnel: false)], ['10.120.1.1']).single.routes.map((r) => r.kind),
          [RouteKind.local]);
      BackendSuggestion starting = plan(RunSetup.laptopWifi, [laptop(url: null)], ['10.120.1.1']).single;
      expect(starting.routes.map((r) => r.kind), [RouteKind.local]);
      expect(starting.notes.last, contains('starting'));
    });

    test('local network switched off: no local address', () {
      BackendSuggestion s = plan(RunSetup.laptopWifi, [laptop(local: false)], ['10.120.1.1']).single;
      expect(s.routes.map((r) => r.kind), [RouteKind.tunnel]);
      expect(s.notes.first, contains('switched off'));
    });

    test('browser setup: this computer first, then tunnels; no local addresses', () {
      List<BackendSuggestion> list = plan(RunSetup.laptopBrowser, [laptop()], null);
      expect(list.first.id, '');
      expect(list.first.routes.single.settings.webSocketUri('T').host, '127.0.0.1');
      expect(list.last.routes.map((r) => r.kind), [RouteKind.tunnel]);
    });

    test('rooted phone: nothing to suggest', () {
      expect(plan(RunSetup.rootedPhone, [laptop()], ['10.120.1.1']), isEmpty);
    });

    test('127.0.0.1 that names its record is merged into that card, first', () {
      List<BackendSuggestion> list = plan(RunSetup.laptopBrowser, [laptop()], null);
      List<BackendSuggestion> merged = mergeThisComputer(list, 'b1');
      expect(merged, hasLength(1));
      expect(merged.single.routes.map((r) => r.kind), [RouteKind.thisComputer, RouteKind.tunnel]);
      expect(mergeThisComputer(list, 'unknown'), hasLength(2));
    });

    test('best is the first route that answered', () {
      BackendSuggestion s = plan(RunSetup.laptopWifi, [laptop()], ['10.120.1.1']).single;
      expect(s.best, isNull);
      expect(s.stillChecking, isTrue);
      BackendSuggestion checked = s.copyWith(routes: [
        s.routes[0].withResult(RouteStatus.failed, 'No answer'),
        s.routes[1].withResult(RouteStatus.ok, null),
      ]);
      expect(checked.best!.kind, RouteKind.tunnel);
      expect(checked.stillChecking, isFalse);
    });
  });

  group('access switches from the backend', () {
    test('hello and access messages update the switches', () {
      ConnectionService connection = ConnectionService();
      List<BackendAccess?> seen = [];
      connection.accessStates.listen(seen.add);
      connection.handleMessageForTest(jsonEncode({
        'type': 'hello',
        'version': 1,
        'source': 'scapy',
        'access': {
          'backend_id': 'b1',
          'owner': 'me@example.com',
          'local_available': true,
          'local_enabled': true,
          'lan_hosts': [
            {'ip': '10.120.11.90', 'prefix': 16}
          ],
          'tunnel_available': true,
          'tunnel_enabled': true,
          'tunnel_url': 'https://blue-cat.trycloudflare.com',
          'registered': true,
        },
      }));
      expect(connection.access!.tunnelUrl, 'https://blue-cat.trycloudflare.com');
      expect(connection.access!.lanHosts.single.ip, '10.120.11.90');
      connection.handleMessageForTest(jsonEncode({
        'type': 'access',
        'backend_id': 'b1',
        'local_available': true,
        'local_enabled': false,
        'lan_hosts': [],
        'tunnel_available': true,
        'tunnel_enabled': false,
        'tunnel_url': null,
        'tunnel_error': 'cloudflared stopped (exit code 1)',
      }));
      expect(connection.access!.localEnabled, isFalse);
      expect(connection.access!.tunnelError, contains('cloudflared'));
      // an older backend has no access part
      connection.handleMessageForTest(jsonEncode({'type': 'hello', 'version': 1, 'source': 'scapy'}));
      expect(connection.access, isNull);
      expect(connection.setAccess(tunnel: true), isFalse); // not connected: nothing is sent
    });
  });
}
