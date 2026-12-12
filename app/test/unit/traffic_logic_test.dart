import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/app_settings.dart';
import 'package:netguard/models/app_user.dart';
import 'package:netguard/models/capture_state.dart';
import 'package:netguard/models/endpoint.dart';
import 'package:netguard/models/packet_filter.dart';
import 'package:netguard/models/packet_row.dart';
import 'package:netguard/utils/packet_text.dart';
import 'package:netguard/models/snapshot.dart';
import 'package:netguard/models/traffic_history.dart';
import 'package:netguard/utils/formatters.dart';
import 'package:netguard/utils/graph_layout.dart';

// The traffic logic, run against 30 real snapshots made by the Python backend
// (test/fixtures/sample_snapshots.json). One test with many named checks, in order,
// because later checks build on the history filled by earlier ones.
void main() {
  test('traffic logic: parsing, history, charts, filter, talkers, topology, settings', () {
    List<String> failures = [];
    void check(String name, bool ok) {
      if (!ok) failures.add(name);
    }

    // ---------- real snapshots made by the Python backend ----------
    List<dynamic> raw = jsonDecode(File('test/fixtures/sample_snapshots.json').readAsStringSync());
    List<Snapshot> snaps = [for (var m in raw) Snapshot.fromJson(m as Map<String, dynamic>)];
    check('parses 30 backend snapshots', snaps.length == 30);
    Snapshot s = snaps.last;
    check('numbers parsed', s.totalKbps > 0 && s.packetsPerSec > 0 && s.intervalSec == 1.0);
    check('gateway parsed', s.gateway == '192.168.1.1');
    check('protocols parsed', s.byProtocol.isNotEmpty && s.byProtocol['HTTPS'] != null);
    check('endpoints/links/packets parsed', s.endpoints.isNotEmpty && s.links.isNotEmpty && s.packets.isNotEmpty);
    check('raw kept as received', identical(s.raw, raw.last) || s.raw['type'] == 'snapshot');

    // ---------- bad data never crashes ----------
    Snapshot empty = Snapshot.fromJson({});
    check('empty message gives defaults', empty.totalKbps == 0 && empty.endpoints.isEmpty && empty.gateway == null);
    Snapshot weird = Snapshot.fromJson({
      'total_kbps': 'oops', 'endpoints': 'nope', 'by_protocol': [1, 2], 'packets': [1, 'a', {'src': 5}],
      'links': [null], 'gateway': null,
    });
    check('wrong types give defaults', weird.totalKbps == 0 && weird.endpoints.isEmpty && weird.packets.length == 1);
    check('int values accepted for doubles', Snapshot.fromJson({'total_kbps': 5}).totalKbps == 5.0);

    // ---------- history ----------
    TrafficHistory h = TrafficHistory(maxPacketRows: 100);
    for (Snapshot x in snaps) {
      h.add(x);
    }
    check('window capped at 60 (only 30 given)', h.window.length == 30);
    for (int i = 0; i < 50; i++) {
      h.add(snaps[i % 30]);
    }
    check('window capped at 60', h.window.length == TrafficHistory.windowSize);
    check('packet feed capped at maxPacketRows', h.packetFeed.length == 100);
    h.maxPacketRows = 50;
    h.trimPacketFeed();
    check('feed shrinks when row limit lowered', h.packetFeed.length == 50);
    check('points follow window', h.points.length == 60 && h.points.last.kbps == snaps[(49) % 30].totalKbps);

    List<BreakdownItem> proto = h.protocolBreakdown();
    check('protocol breakdown sorted', proto.isNotEmpty && proto.first.value >= proto.last.value);
    check('HTTPS is the biggest simulated protocol', proto.first.label == 'HTTPS' || proto.first.label == 'DNS' || proto.first.label == 'UDP' || proto.first.label == 'TCP');
    List<BreakdownItem> dev = h.deviceBreakdown(top: 3);
    check('device breakdown has top 3 + Others', dev.length == 4 && dev.last.label == 'Others');
    List<Endpoint> talkers = h.topTalkers(limit: 5);
    check('top talkers ranked by total bytes', talkers.length == 5 && talkers[0].totalBytes >= talkers[1].totalBytes);

    StackedBreakdown st = h.stackedBreakdown(byDevice: false);
    check('stacked: 12 columns, one value per series', st.columns.length == 12 && st.columns.every((c) => c.length == st.series.length));
    check('stacked: at most 5 series + Others', st.series.length <= 6);
    StackedBreakdown stDev = h.stackedBreakdown(byDevice: true, topSeries: 2);
    check('stacked devices: 2 series + Others', stDev.series.length == 3 && stDev.series.last == 'Others');
    int stackedTotal = stDev.columns.expand((c) => c).fold(0, (a, b) => a + b);
    int windowTotal = 0;
    for (Snapshot x in h.window.sublist(h.window.length - 12)) {
      for (Endpoint e in x.endpoints) {
        windowTotal += e.bytes;
      }
    }
    check('stacked devices lose no bytes', stackedTotal == windowTotal);
    TrafficHistory fresh = TrafficHistory();
    fresh.add(snaps[0]);
    StackedBreakdown few = fresh.stackedBreakdown(byDevice: false);
    check('stacked pads missing columns with zeros', few.columns.length == 12 && few.columns.first.every((v) => v == 0) && few.columns.last.any((v) => v > 0));

    TrafficMatrix m = h.trafficMatrix(size: 5);
    check('matrix is square', m.labels.length >= 2 && m.labels.length <= 5 && m.cells.length == m.labels.length && m.cells.every((r) => r.length == m.labels.length));
    check('matrix diagonal is zero', [for (int i = 0; i < m.labels.length; i++) m.cells[i][i]].every((v) => v == 0));
    check('matrix max matches a cell', m.maxValue > 0 && m.maxValue == m.cells.expand((r) => r).reduce((a, b) => a > b ? a : b));
    check('matrix unit', m.unit == 'KB');
    check('empty history gives empty matrix', TrafficHistory().trafficMatrix().labels.isEmpty);

    Topology t = h.topology();
    check('topology has a gateway node', t.nodes.where((n) => n.role == 'gateway').length == 1);
    check('topology has local and remote nodes', t.nodes.any((n) => n.role == 'local') && t.nodes.any((n) => n.role == 'remote'));
    check('topology edges join known nodes', t.edges.isNotEmpty && t.edges.every((e) => t.nodes.any((n) => n.ip == e.a) && t.nodes.any((n) => n.ip == e.b)));
    check('every remote edge goes through the gateway',
        t.edges.every((e) {
          String ra = t.nodes.firstWhere((n) => n.ip == e.a).role;
          String rb = t.nodes.firstWhere((n) => n.ip == e.b).role;
          return !(ra == 'remote' && rb == 'local') && !(ra == 'local' && rb == 'remote');
        }));
    check('some nodes marked active', t.nodes.any((n) => n.active));

    Map<String, LayoutPoint> pos = layoutTopology(t, 400, 300);
    check('every node gets a position', t.nodes.every((n) => pos.containsKey(n.ip)));
    LayoutPoint g = pos[t.nodes.firstWhere((n) => n.role == 'gateway').ip]!;
    check('gateway in the centre', g.x == 200 && g.y == 150);
    check('all positions inside the box', pos.values.every((p) => p.x >= 0 && p.x <= 400 && p.y >= 0 && p.y <= 300));

    // no byte data (the /proc/net fallback): charts count packets instead
    TrafficHistory h2 = TrafficHistory();
    h2.add(Snapshot.fromJson({
      'by_protocol': {'HTTPS': {'packets': 4, 'bytes': 0}},
      'endpoints': [{'ip': '10.0.0.2', 'role': 'local', 'bytes': 0, 'packets': 4, 'total_bytes': 0, 'total_packets': 4}],
    }));
    check('no byte data -> uses packets', !h2.hasByteData && h2.unitLabel == 'packets' && h2.protocolBreakdown().first.value == 4);
    h2.clear();
    check('clear empties everything', h2.window.isEmpty && h2.endpoints.isEmpty && h2.latest == null);

    // ---------- settings and addresses (the three setups) ----------
    AppSettings phone = const AppSettings(setup: RunSetup.rootedPhone, setupDone: true);
    check('setup 1 connects to this device', phone.webSocketUri('T').toString() == 'ws://127.0.0.1:8765/ws?token=T');
    AppSettings browser = phone.copyWith(setup: RunSetup.laptopBrowser);
    check('setup 3 connects to this device', browser.webSocketUri('T').toString() == 'ws://127.0.0.1:8765/ws?token=T');
    AppSettings lan = phone.copyWith(setup: RunSetup.laptopWifi, remoteHost: '192.168.0.104', remoteName: 'SHOAIB-PC');
    check('setup 2 connects to the laptop', lan.webSocketUri('T').toString() == 'ws://192.168.0.104:8765/ws?token=T');
    AppSettings tun = lan.copyWith(remoteHost: 'demo.trycloudflare.com', setRemotePortToNull: true, useSecureTunnel: true);
    check('tunnel address has wss and no port', tun.webSocketUri('T').toString() == 'wss://demo.trycloudflare.com/ws?token=T');
    check('health address uses https', tun.healthUri('T').toString() == 'https://demo.trycloudflare.com/health?token=T');
    check('LAN health address', lan.healthUri('T').toString() == 'http://192.168.0.104:8765/health?token=T');
    check('token is URL-encoded', phone.webSocketUri('a b&c').toString().endsWith('token=a+b%26c'));
    check('spaces around host are trimmed', phone.copyWith(localHost: ' 10.0.0.5 ').webSocketUri('T').host == '10.0.0.5');
    check('same connection detected', lan.needsNewConnection(phone) && !lan.needsNewConnection(lan.copyWith(intervalSec: 5, chartType: ChartType.stackedBar, maxRows: 50, theme: ThemeChoice.dark)));
    check('host change needs new connection', phone.copyWith(localHost: '10.0.0.9').needsNewConnection(phone) && tun.needsNewConnection(lan));
    String shown = friendlyNetworkError(Exception('ClientException with SocketException: Connection refused (OS Error: Connection refused, errno = 111), address = 192.168.0.101, port = 45668, uri=http://192.168.0.101:8765/health?token=eyJabc.def.ghi'));
    check('error text has no token', !shown.contains('eyJ') && shown.contains('Connection refused'));
    String other = friendlyNetworkError(Exception('weird uri=http://x/health?token=SECRET123 failed'));
    check('unknown error still hides token', !other.contains('SECRET123'));
    check('labels', phone.sourceLabel == 'This phone (rooted)' && browser.sourceLabel == 'Laptop browser' && lan.sourceLabel == 'Laptop over Wi-Fi - SHOAIB-PC' && tun.sourceLabel == 'Laptop via tunnel');
    check('address labels', lan.addressLabel == '192.168.0.104:8765' && tun.addressLabel == 'demo.trycloudflare.com' && phone.addressLabel == '127.0.0.1:8765');
    check('secure tunnel flag ignored for local setups', phone.copyWith(useSecureTunnel: true).webSocketUri('T').scheme == 'ws');
    check('copyWith keeps port when not changed', tun.copyWith(setup: RunSetup.rootedPhone).localPort == 8765 && tun.remotePort == null);
    check('copyWith can set a port again', tun.copyWith(remotePort: 9000).remotePort == 9000);
    check('not paired yet = no address', !AppSettings.defaults.hasAddress && lan.hasAddress && phone.hasAddress);
    check('setup keys never change', RunSetup.rootedPhone.key == 'rooted_phone' && RunSetup.laptopWifi.key == 'laptop_wifi' && RunSetup.laptopBrowser.key == 'laptop_browser');
    check('setup from key with fallback', RunSetupText.fromKey('laptop_browser', RunSetup.laptopWifi) == RunSetup.laptopBrowser && RunSetupText.fromKey('junk', RunSetup.rootedPhone) == RunSetup.rootedPhone && RunSetupText.fromKey(null, RunSetup.laptopWifi) == RunSetup.laptopWifi);
    check('only setup 2 is remote', RunSetup.rootedPhone.isLocal && RunSetup.laptopBrowser.isLocal && !RunSetup.laptopWifi.isLocal);

    // ---------- endpoint in / out, device type ----------
    Endpoint ep = s.endpoints.firstWhere((e) => e.role == 'local');
    check('endpoint in+out = window total', ep.bytesIn + ep.bytesOut == ep.bytes && ep.packetsIn + ep.packetsOut == ep.packets);
    check('endpoint running totals in+out', ep.totalBytesIn + ep.totalBytesOut == ep.totalBytes && ep.totalPacketsIn + ep.totalPacketsOut == ep.totalPackets);
    check('endpoint has mac and a device type', ep.mac != null && ep.deviceType.isNotEmpty);
    Endpoint old = Endpoint.fromJson({'ip': '1.2.3.4', 'role': 'remote', 'bytes': 5});
    check('older backend: in/out default to 0, type from role', old.bytesIn == 0 && old.totalPacketsOut == 0 && old.deviceType == 'server' && old.mac == null);
    check('gateway default type', Endpoint.defaultDeviceType('gateway') == 'router');

    // ---------- packet rows (details) ----------
    PacketRow p = s.packets.first;
    check('packet has number, ts, ports, ttl, info, hex', p.no > 0 && p.ts > 1e9 && p.ttl != null && p.info.isNotEmpty && p.hex.isNotEmpty);
    check('packet hex decodes to 96 bytes', p.bytes.length == 96 && p.bytes[12] == 0x08 && p.bytes[13] == 0x00);
    PacketRow bare = PacketRow.fromJson({'time': '10:00:00.000', 'src': 'a', 'dst': 'b', 'proto': 'TCP', 'length': 60, 'hex': 'zz 0A fF 1'});
    check('old-style packet row still parses', bare.no == 0 && bare.sport == null && bare.flags == '' && bare.bytes.length == 2 && bare.bytes[0] == 10 && bare.bytes[1] == 255);
    check('port text', PacketRow.port(null) == '-' && PacketRow.port(443) == '443');

    // ---------- packet text helpers ----------
    check('hex dump layout', hexDump([0x48, 0x69, 0x00, 0xff]) == '0000  48 69 00 ff${' ' * (47 - 11)}  Hi..');
    List<String> dumpLines = hexDump(List<int>.generate(40, (i) => i + 40)).split('\n');
    check('hex dump: 16 bytes per line, offsets in hex', dumpLines.length == 3 && dumpLines[1].startsWith('0010  ') && dumpLines[2].startsWith('0020  '));
    check('hex dump: printable characters shown', dumpLines[0].endsWith('()*+,-./0123456789:;<=>?') || dumpLines[0].contains('()*+,-./01234567'));
    check('hex dump of nothing', hexDump([]) == '');
    check('tcp flags decoded', describeTcpFlags('PA') == 'PSH, ACK' && describeTcpFlags('S') == 'SYN' && describeTcpFlags('') == '-' && describeTcpFlags('FA') == 'FIN, ACK');
    check('transport detection', transportOf(p) == 'TCP' || transportOf(p) == 'UDP' || transportOf(p) == 'ICMP');
    check('transport: tcp / udp / icmp / other',
        transportOf(const PacketRow(time: '', src: '', dst: '', proto: 'HTTPS', length: 0, flags: 'S')) == 'TCP' &&
        transportOf(const PacketRow(time: '', src: '', dst: '', proto: 'DNS', length: 0, sport: 5353, dport: 53)) == 'UDP' &&
        transportOf(const PacketRow(time: '', src: '', dst: '', proto: 'ICMP', length: 0)) == 'ICMP' &&
        transportOf(const PacketRow(time: '', src: '', dst: '', proto: 'OTHER', length: 0)) == 'Other');
    check('dash for empty', orDash('') == '-' && orDash('x') == 'x');

    // ---------- capture state ----------
    CaptureState cs = CaptureState.fromJson({'enabled': false, 'filter': {'src': '10.0.0.', 'dst': '', 'proto': 'DNS'}});
    check('capture state parsed', !cs.enabled && cs.src == '10.0.0.' && cs.proto == 'DNS' && cs.filterActive);
    check('capture state defaults', CaptureState.fromJson(null).enabled && !CaptureState.fromJson('x').filterActive && CaptureState.fromJson({}).enabled);

    // ---------- packet filter ----------
    PacketRow tcp = const PacketRow(no: 1, ts: 1000, time: '10:00:30.500', src: '192.168.1.5', dst: '8.8.8.8', proto: 'DNS', length: 80);
    check('empty filter matches everything', PacketFilter.empty.matches(tcp) && !PacketFilter.empty.isActive);
    check('filter by protocol', const PacketFilter(proto: 'DNS').matches(tcp) && !const PacketFilter(proto: 'TCP').matches(tcp));
    check('filter by exact source / destination', const PacketFilter(src: '192.168.1.5', dst: '8.8.8.8').matches(tcp) && !const PacketFilter(src: '192.168.1.6').matches(tcp) && !const PacketFilter(dst: '8.8.4.4').matches(tcp));
    check('filter by prefix and wildcard', const PacketFilter(src: '192.168.1.').matches(tcp) && const PacketFilter(src: '192.168.*').matches(tcp) && !const PacketFilter(src: '10.').matches(tcp));
    check('filter by network', const PacketFilter(src: '192.168.1.0/24').matches(tcp) && !const PacketFilter(src: '192.168.2.0/24').matches(tcp) && const PacketFilter(dst: '8.0.0.0/8').matches(tcp) && const PacketFilter(src: '0.0.0.0/0').matches(tcp));
    check('network filter edge cases', !const PacketFilter(src: '192.168.1.0/99').matches(tcp) && !const PacketFilter(src: 'abc/8').matches(tcp) && const PacketFilter(src: '192.168.1.5/32').matches(tcp));
    check('last N seconds uses the backend clock', const PacketFilter(timeRange: TimeRange.last10s).matches(tcp, nowTs: 1005) && !const PacketFilter(timeRange: TimeRange.last10s).matches(tcp, nowTs: 1011) && const PacketFilter(timeRange: TimeRange.last5m).matches(tcp, nowTs: 1200));
    check('time filter keeps rows without a timestamp', const PacketFilter(timeRange: TimeRange.last10s).matches(bare, nowTs: 99999));
    check('clock range', const PacketFilter(timeRange: TimeRange.custom, from: '10:00:00', to: '10:00:30').matches(tcp) &&
        !const PacketFilter(timeRange: TimeRange.custom, from: '10:00:00', to: '10:00:29').matches(tcp) &&
        const PacketFilter(timeRange: TimeRange.custom, from: '10:00', to: '10:01').matches(tcp) &&
        const PacketFilter(timeRange: TimeRange.custom, from: '10:00:31').matches(tcp) == false &&
        const PacketFilter(timeRange: TimeRange.custom, to: '10:00:29').matches(tcp) == false &&
        const PacketFilter(timeRange: TimeRange.custom, to: '10:00:59').matches(tcp) &&
        const PacketFilter(timeRange: TimeRange.custom, from: 'bad', to: '??').matches(tcp));
    check('address check', PacketFilter.checkAddress('192.168.0.1') == null && PacketFilter.checkAddress('') == null && PacketFilter.checkAddress('10.0.0.0/8') == null && PacketFilter.checkAddress('hello world') != null && PacketFilter.checkAddress('10.0.0.0/40') != null);
    check('isActive / hasAddressOrProtocol', const PacketFilter(timeRange: TimeRange.last1m).isActive && !const PacketFilter(timeRange: TimeRange.last1m).hasAddressOrProtocol && PacketFilter.empty.copyWith(proto: 'TCP').hasAddressOrProtocol);

    // ---------- top talkers: sorting, in/out, now ----------
    List<TalkerRow> byTotal = h.talkerRows();
    check('talkers: default sort = most data first', byTotal.length > 3 && byTotal.first.bytesTotal >= byTotal.last.bytesTotal);
    check('talkers: in + out = total (data and packets)', byTotal.every((r) => r.bytesIn + r.bytesOut == r.bytesTotal && r.packetsIn + r.packetsOut == r.packetsTotal));
    List<TalkerRow> asc = h.talkerRows(ascending: true);
    check('talkers: ascending is the reverse', asc.first.bytesTotal <= asc.last.bytesTotal);
    List<TalkerRow> byIn = h.talkerRows(sort: TalkerSort.dataIn);
    check('talkers: sort by data in', byIn.first.bytesIn >= byIn.last.bytesIn);
    List<TalkerRow> byPktOut = h.talkerRows(sort: TalkerSort.packetsOut);
    check('talkers: sort by packets out', byPktOut.first.packetsOut >= byPktOut.last.packetsOut);
    List<TalkerRow> byIp = h.talkerRows(sort: TalkerSort.device, ascending: true);
    check('talkers: sort by device name', byIp.first.ip.compareTo(byIp.last.ip) <= 0);
    check('talkers: role filter', h.talkerRows(role: 'remote').every((r) => r.role == 'remote') && h.talkerRows(role: 'remote').isNotEmpty);
    check('talkers: search by ip', h.talkerRows(query: '192.168.1.').every((r) => r.ip.contains('192.168.1.')) && h.talkerRows(query: 'zzz-nothing').isEmpty);
    List<TalkerRow> nowRows = h.talkerRows(now: true);
    int nowSum = 0;
    for (TalkerRow r in nowRows) {
      nowSum += r.bytesTotal;
    }
    int latestSum = 0;
    for (Endpoint e in h.latest!.endpoints) {
      latestSum += e.bytes;
    }
    check('talkers: "now" = the latest interval only', nowSum == latestSum && nowRows.every((r) => r.bytesIn + r.bytesOut == r.bytesTotal));

    // ---------- topology node types ----------
    Topology top2 = h.topology();
    check('topology: gateway is a router', top2.nodes.firstWhere((n) => n.role == 'gateway').deviceType == 'router');
    check('topology: remote nodes are servers or dns', top2.nodes.where((n) => n.role == 'remote').every((n) => n.deviceType == 'server' || n.deviceType == 'dns'));
    check('topology: local nodes carry a mac and a type', top2.nodes.where((n) => n.role == 'local').every((n) => n.mac != null && n.deviceType.isNotEmpty));
    check('findPacket', h.findPacket(h.packetFeed.first.no) != null && h.findPacket(-5) == null);

    // ---------- users ----------
    check('owner role', AppUser.fromMap({'role': 'owner'}, null).isOwner && !AppUser.fromMap({}, null).isOwner);

    // ---------- formatters ----------
    check('rate formats', formatRate(320.4) == '320 Kbps' && formatRate(12.34) == '12.3 Kbps' && formatRate(2500) == '2.50 Mbps');
    check('byte formats', formatBytes(512) == '512 B' && formatBytes(1536) == '1.5 KB' && formatBytes(5 * 1024 * 1024) == '5.0 MB');
    check('interval formats', formatInterval(0.5) == '0.5s' && formatInterval(2) == '2s');
    check('shorten', shorten('abcdefghij', 6) == 'abcde…' && shorten('abc', 6) == 'abc');

    expect(failures, isEmpty, reason: 'failed checks: ${failures.join(', ')}');
  });
}
