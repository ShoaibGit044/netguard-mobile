import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/packet_row.dart';
import 'package:netguard/widgets/packet_details.dart';

import 'helpers.dart';

void main() {
  const PacketRow tcp = PacketRow(
    no: 42,
    time: '10:00:30.500',
    src: '192.168.0.104',
    dst: '142.250.1.1',
    proto: 'HTTPS',
    length: 74,
    sport: 50000,
    dport: 443,
    ttl: 64,
    flags: 'PA',
    seq: 1,
    ack: 2,
    window: 65535,
    info: '50000 → 443 [PA] Len=74',
    ipVersion: 4,
    srcMac: 'aa:bb:cc:00:00:01',
    dstMac: 'aa:bb:cc:00:00:02',
    hex: '48656c6c6f20776f726c64',
  );

  testWidgets('shows every layer of a TCP packet and the hex dump', (tester) async {
    await tester.pumpWidget(themed(const PacketDetails(row: tcp)));
    expect(find.text('Packet #42'), findsOneWidget);
    expect(find.text('Ethernet II'), findsOneWidget);
    expect(find.text('Internet Protocol Version 4'), findsOneWidget);
    // the list is lazy: scroll down to the transport layer before checking it
    await tester.scrollUntilVisible(find.text('Transmission Control Protocol'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Transmission Control Protocol'), findsOneWidget);
    expect(find.textContaining('PSH, ACK'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Hello world'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Hello world'), findsOneWidget);
  });

  testWidgets('a packet without bytes says so instead of an empty dump', (tester) async {
    const PacketRow bare = PacketRow(time: '10:00:00.000', src: '10.0.0.1', dst: '10.0.0.2', proto: 'UDP', length: 0, sport: 1, dport: 2);
    await tester.pumpWidget(themed(const PacketDetails(row: bare), brightness: Brightness.light));
    expect(find.text('User Datagram Protocol'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Hex dump'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Hex dump')); // closed by default when there is nothing to show
    await tester.pumpAndSettle();
    expect(find.textContaining('No raw bytes'), findsOneWidget);
  });
}
