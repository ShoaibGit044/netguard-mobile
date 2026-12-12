import 'package:flutter/material.dart';

import '../services/app_services.dart';
import '../services/connection_service.dart';
import '../services/traffic_controller.dart';
import '../theme.dart';

// Real traffic or fake traffic. The backend does the switch, so every connected
// app changes together. Fake traffic is only for testing the app without a
// network card that can capture.
class TrafficSourceToggle extends StatelessWidget {
  const TrafficSourceToggle({super.key});

  void _switch(BuildContext context, bool fake) {
    bool sent = AppServices.traffic.switchSource(fake: fake);
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not connected to the backend, so the traffic source cannot be switched.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    TrafficController traffic = AppServices.traffic;
    ConnectionService connection = AppServices.connection;
    if (traffic.status != ConnectionStatus.connected || traffic.sourceMode == null) {
      return const SizedBox.shrink();
    }
    if (!connection.canSwitchSource) {
      return Text('This backend cannot switch traffic source. Update the backend to use this.',
          style: TextStyle(fontSize: 12, color: context.muted));
    }
    bool fake = traffic.sourceMode == 'simulate';
    String? error = connection.sourceError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Traffic source', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        Row(
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.wifi), label: Text('Real traffic')),
                ButtonSegment(value: true, icon: Icon(Icons.science_outlined), label: Text('Fake (test)')),
              ],
              selected: {fake},
              showSelectedIcon: false,
              onSelectionChanged:
                  traffic.switchingSource ? null : (choice) => _switch(context, choice.first),
            ),
            if (traffic.switchingSource) ...[
              const SizedBox(width: 10),
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          fake
              ? 'Made-up traffic for testing. It is not your network.'
              : 'Packets from the network card of the computer running the backend.',
          style: TextStyle(fontSize: 12, color: context.muted),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Could not switch to real traffic: $error',
                style: TextStyle(fontSize: 12, color: context.bad)),
          ),
      ],
    );
  }
}
