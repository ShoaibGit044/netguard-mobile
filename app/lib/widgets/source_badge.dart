import 'package:flutter/material.dart';

import '../theme.dart';

import '../models/app_settings.dart';
import '../services/connection_service.dart';
import '../utils/setup_icons.dart';

// Shows where the data comes from and whether the link is up.
class SourceBadge extends StatelessWidget {
  final AppSettings settings;
  final ConnectionStatus status;

  const SourceBadge({super.key, required this.settings, required this.status});

  @override
  Widget build(BuildContext context) {
    Color color;
    String text;
    switch (status) {
      case ConnectionStatus.connected:
        color = context.good;
        text = 'Connected';
        break;
      case ConnectionStatus.connecting:
        color = context.warn;
        text = 'Connecting...';
        break;
      case ConnectionStatus.disconnected:
        color = context.bad;
        text = 'Disconnected';
        break;
    }
    IconData icon = setupIcon(settings.setup);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(settings.sourceLabel,
                overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          ),
          const SizedBox(width: 8),
          Icon(Icons.circle, size: 10, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 12, color: color)),
        ],
      ),
    );
  }
}
