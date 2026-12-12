import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/snapshot.dart';
import '../services/app_services.dart';
import '../services/connection_service.dart';
import '../services/traffic_controller.dart';
import '../theme.dart';
import '../utils/formatters.dart';
import '../widgets/save_session_dialog.dart';
import '../widgets/ids_widgets.dart';
import '../widgets/source_badge.dart';
import '../widgets/traffic_source_toggle.dart';
import 'app_shell.dart';

// Overview: link status, a few live numbers and a tile for every page.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) {
        TrafficController traffic = AppServices.traffic;
        Snapshot? latest = traffic.history.latest;
        String? error = AppServices.connection.lastError;

        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SourceBadge(settings: traffic.settings, status: traffic.status),
            ),
            if (traffic.status != ConnectionStatus.connected && error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error, style: TextStyle(color: context.warn, fontSize: 12)),
              ),
            const SizedBox(height: 12),
            const TrafficSourceToggle(),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _Stat(
                  icon: Icons.speed,
                  label: 'Throughput',
                  value: latest == null ? '-' : formatRate(latest.totalKbps),
                ),
                _Stat(
                  icon: Icons.swap_vert,
                  label: 'Packets / s',
                  value: latest == null ? '-' : latest.packetsPerSec.toStringAsFixed(0),
                ),
                _Stat(
                  icon: Icons.devices,
                  label: 'Devices seen',
                  value: '${traffic.history.endpoints.length}',
                ),
                _Stat(
                  icon: traffic.capture.enabled ? Icons.fiber_manual_record : Icons.pause_circle_outline,
                  label: 'Capture',
                  value: traffic.capture.enabled
                      ? (traffic.capture.filterActive ? 'ON (filtered)' : 'ON')
                      : 'OFF',
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (traffic.status == ConnectionStatus.connected) ...[
              IdsCard(
                state: traffic.ids,
                capabilities: AppServices.connection.idsCapabilities,
                onOpenAlerts: () => context.go('/alerts'),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (!traffic.settings.hasAddress)
                  FilledButton.icon(
                    onPressed: () => context.go('/pair'),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Pair with your laptop'),
                  )
                else
                  FilledButton.icon(
                    onPressed: () => showSaveSessionDialog(context),
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Save session'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => context.go('/sessions'),
                  icon: const Icon(Icons.history),
                  label: const Text('Saved sessions'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Pages', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, box) {
              int columns = box.maxWidth >= 700 ? 3 : 2;
              double gap = 10;
              double width = (box.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (NavPage page in navPages)
                    if (page.path != '/') SizedBox(width: width, child: _PageTile(page: page)),
                ],
              );
            }),
          ],
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _Stat({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: context.colors.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: context.muted)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PageTile extends StatelessWidget {
  final NavPage page;

  const _PageTile({required this.page});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(page.path),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(page.icon, color: context.colors.primary),
              const SizedBox(height: 10),
              Text(page.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(page.subtitle, style: TextStyle(fontSize: 11, color: context.muted)),
            ],
          ),
        ),
      ),
    );
  }
}
