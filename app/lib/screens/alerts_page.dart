import 'package:flutter/material.dart';

import '../services/app_services.dart';
import '../services/connection_service.dart';
import '../widgets/ids_widgets.dart';

// Intrusion detection alerts, newest first (see widgets/ids_widgets.dart).
class AlertsPage extends StatelessWidget {
  const AlertsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => AlertsView(
        alerts: AppServices.traffic.alerts,
        capabilities: AppServices.connection.idsCapabilities,
        connected: AppServices.traffic.status == ConnectionStatus.connected,
      ),
    );
  }
}
