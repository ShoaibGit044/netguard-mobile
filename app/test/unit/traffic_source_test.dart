import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/services/connection_service.dart';

// The real / fake traffic toggle: how the app reads the backend's messages.
void main() {
  String msg(Map<String, Object?> m) => jsonEncode(m);

  test('hello tells the mode and whether the backend can switch', () async {
    ConnectionService connection = ConnectionService();
    List<String> modes = [];
    connection.sourceModes.listen(modes.add);

    connection.handleMessageForTest(msg({
      'type': 'hello', 'version': 1, 'source': 'scapy', 'can_switch_source': true,
      'interval_sec': 1.0, 'capture': {'enabled': true},
    }));
    await Future<void>.delayed(Duration.zero);
    expect(connection.backendSource, 'scapy');
    expect(connection.isSimulated, isFalse);
    expect(connection.canSwitchSource, isTrue);
    expect(modes, ['real']);
  });

  test('an old backend without the field cannot switch', () {
    ConnectionService connection = ConnectionService();
    connection.handleMessageForTest(msg({'type': 'hello', 'version': 1, 'source': 'simulate'}));
    expect(connection.canSwitchSource, isFalse);
    expect(connection.isSimulated, isTrue);
  });

  test('a source message switches the mode, a failed switch keeps it', () async {
    ConnectionService connection = ConnectionService();
    List<String> modes = [];
    connection.sourceModes.listen(modes.add);
    connection.handleMessageForTest(msg({'type': 'hello', 'version': 1, 'source': 'scapy', 'can_switch_source': true}));

    connection.handleMessageForTest(msg({'type': 'source', 'source': 'simulate', 'mode': 'simulate', 'error': null}));
    expect(connection.isSimulated, isTrue);
    expect(connection.sourceError, isNull);

    connection.handleMessageForTest(
        msg({'type': 'source', 'source': 'simulate', 'mode': 'simulate', 'error': 'Packet capture needs Npcap'}));
    expect(connection.isSimulated, isTrue);
    expect(connection.sourceError, contains('Npcap'));

    await Future<void>.delayed(Duration.zero);
    expect(modes, ['real', 'simulate', 'simulate']);
  });
}
