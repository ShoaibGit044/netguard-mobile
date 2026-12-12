import 'package:flutter/material.dart';

import '../models/ids.dart';
import '../theme.dart';

// Pieces of the intrusion detection screens. They get their data as
// parameters (no services), so the widget tests can build them directly.
// Calm on purpose: no flashing or animation, only the theme's warn and error colours.

Color severityColor(BuildContext context, String severity) {
  switch (severity) {
    case 'high':
      return context.bad;
    case 'medium':
      return context.warn;
    case 'low':
      return context.colors.primary;
    default:
      return context.muted;
  }
}

String alertTime(double ts) {
  if (ts <= 0) return '--:--:--';
  DateTime time = DateTime.fromMillisecondsSinceEpoch((ts * 1000).round());
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

class SeverityChip extends StatelessWidget {
  final String severity;

  const SeverityChip({super.key, required this.severity});

  @override
  Widget build(BuildContext context) {
    Color color = severityColor(context, severity);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(severity.toUpperCase(),
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color, letterSpacing: 0.4)),
    );
  }
}

// Marks alerts made from fake traffic, so they never look like real ones.
class SimulatedTag extends StatelessWidget {
  const SimulatedTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: context.muted),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text('Simulated', style: TextStyle(fontSize: 10, color: context.muted)),
    );
  }
}

class AlertTile extends StatelessWidget {
  final IdsAlert alert;
  final VoidCallback? onTap;

  const AlertTile({super.key, required this.alert, this.onTap});

  @override
  Widget build(BuildContext context) {
    String route = alert.route;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(alertTime(alert.ts), style: TextStyle(fontSize: 12, color: context.muted)),
                  const SizedBox(width: 8),
                  SeverityChip(severity: alert.severity),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(alert.layerName,
                        overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.muted)),
                  ),
                  if (alert.simulated) const SimulatedTag(),
                ],
              ),
              const SizedBox(height: 6),
              Text(alert.ruleName, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (route.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(route, style: TextStyle(fontSize: 12, color: context.soft)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showAlertDetails(BuildContext context, IdsAlert alert) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SeverityChip(severity: alert.severity),
                const SizedBox(width: 8),
                if (alert.simulated) const SimulatedTag(),
              ],
            ),
            const SizedBox(height: 10),
            Text(alert.ruleName, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(alert.description),
            const SizedBox(height: 14),
            _DetailRow('Time', alertTime(alert.ts)),
            _DetailRow('Layer', alert.layerName),
            if (alert.src != null) _DetailRow('Source', alert.sport == null ? alert.src! : '${alert.src}:${alert.sport}'),
            if (alert.dst != null) _DetailRow('Destination', alert.dport == null ? alert.dst! : '${alert.dst}:${alert.dport}'),
            if (alert.proto != null) _DetailRow('Protocol', alert.proto!),
            _DetailRow('Rule id', alert.rule),
            const SizedBox(height: 10),
            Text(idsLayerHelp[alert.layer] ?? '', style: TextStyle(fontSize: 12, color: context.muted)),
            if (alert.simulated)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('This alert came from fake traffic (test mode). It is not about your network.',
                    style: TextStyle(fontSize: 12, color: context.muted)),
              ),
          ],
        ),
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 100, child: Text(label, style: TextStyle(color: context.muted))),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }
}

// The Alerts page body: severity filter, list (newest first) and an empty state.
class AlertsView extends StatefulWidget {
  final List<IdsAlert> alerts; // newest first
  final IdsCapabilities? capabilities; // null: the backend has no IDS (or not connected yet)
  final bool connected;

  const AlertsView({super.key, required this.alerts, required this.capabilities, required this.connected});

  @override
  State<AlertsView> createState() => _AlertsViewState();
}

class _AlertsViewState extends State<AlertsView> {
  String? severity; // null = all

  @override
  Widget build(BuildContext context) {
    List<IdsAlert> shown = [
      for (IdsAlert a in widget.alerts)
        if (severity == null || a.severity == severity) a,
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: Text('All (${widget.alerts.length})'),
              selected: severity == null,
              onSelected: (_) => setState(() => severity = null),
            ),
            for (String level in idsSeverities.reversed)
              ChoiceChip(
                label: Text('${level[0].toUpperCase()}${level.substring(1)}'
                    ' (${widget.alerts.where((a) => a.severity == level).length})'),
                selected: severity == level,
                onSelected: (_) => setState(() => severity = severity == level ? null : level),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          _EmptyAlerts(
            capabilities: widget.capabilities,
            connected: widget.connected,
            filtered: widget.alerts.isNotEmpty,
          )
        else
          for (IdsAlert alert in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AlertTile(alert: alert, onTap: () => showAlertDetails(context, alert)),
            ),
      ],
    );
  }
}

class _EmptyAlerts extends StatelessWidget {
  final IdsCapabilities? capabilities;
  final bool connected;
  final bool filtered;

  const _EmptyAlerts({required this.capabilities, required this.connected, required this.filtered});

  @override
  Widget build(BuildContext context) {
    TextStyle small = TextStyle(fontSize: 12, color: context.muted);
    if (filtered) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(child: Text('No alerts with this severity.', style: small)),
      );
    }
    IdsCapabilities? caps = capabilities;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_outlined, color: context.colors.primary),
                const SizedBox(width: 8),
                const Expanded(child: Text('No alerts so far', style: TextStyle(fontWeight: FontWeight.w600))),
              ],
            ),
            const SizedBox(height: 8),
            if (!connected)
              Text('Not connected to the backend, so nothing is being watched right now.', style: small)
            else if (caps == null)
              Text('This backend has no intrusion detection. Update the backend to get alerts.', style: small)
            else if (!caps.enabled)
              Text('Intrusion detection is off (the backend was started with --ids off).', style: small)
            else ...[
              Text('NetGuard is watching the traffic in three ways:', style: small),
              const SizedBox(height: 8),
              for (MapEntry<String, IdsLayerCapability> layer in caps.layers.entries)
                LayerLine(name: layer.key, capability: layer.value),
            ],
          ],
        ),
      ),
    );
  }
}

// "Header rules: active (built-in)" with a short help line, or the reason when limited.
class LayerLine extends StatelessWidget {
  final String name;
  final IdsLayerCapability capability;
  final bool showHelp;

  const LayerLine({super.key, required this.name, required this.capability, this.showHelp = true});

  @override
  Widget build(BuildContext context) {
    String status = capability.status;
    Color color = status == 'active' ? context.good : (status == 'limited' ? context.warn : context.muted);
    String? note = status == 'active' ? (showHelp ? idsLayerHelp[name] : null) : capability.reason;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Icon(Icons.circle, size: 8, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${idsLayerNames[name] ?? name}: $status (${capability.engineLabel})',
                    style: const TextStyle(fontSize: 13)),
                if (note != null) Text(note, style: TextStyle(fontSize: 11, color: context.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// The small IDS card on Home.
class IdsCard extends StatelessWidget {
  final IdsState? state; // from the latest snapshot
  final IdsCapabilities? capabilities; // from the hello message
  final VoidCallback? onOpenAlerts;

  const IdsCard({super.key, required this.state, required this.capabilities, this.onOpenAlerts});

  @override
  Widget build(BuildContext context) {
    IdsState? ids = state;
    IdsCapabilities? caps = capabilities;
    TextStyle small = TextStyle(fontSize: 12, color: context.muted);

    List<Widget> body;
    if (caps == null && ids == null) {
      body = [Text('This backend has no intrusion detection (or it is not connected yet).', style: small)];
    } else if ((caps != null && !caps.enabled) || (ids != null && !ids.enabled)) {
      body = [Text('Off. The backend was started with --ids off.', style: small)];
    } else {
      body = [
        _statusLine(context, ids),
        if (ids != null && ids.learning && ids.warmupTarget > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: LinearProgressIndicator(
              value: ids.warmupProgress / ids.warmupTarget,
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            _Number(label: 'Anomaly score', value: _score(ids)),
            _Number(label: 'Alerts', value: '${ids?.alertCount ?? 0}'),
            _Number(
              label: 'High',
              value: '${ids?.highAlertCount ?? 0}',
              color: (ids?.highAlertCount ?? 0) > 0 ? context.bad : null,
            ),
          ],
        ),
        if (ids != null && ids.isAnomaly)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Unusual traffic: ${ids.topReason ?? 'several numbers far from normal'}',
                style: TextStyle(fontSize: 13, color: context.bad)),
          ),
        if (caps != null) ...[
          const SizedBox(height: 8),
          for (MapEntry<String, IdsLayerCapability> layer in caps.layers.entries)
            LayerLine(name: layer.key, capability: layer.value, showHelp: false),
        ],
      ];
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.gpp_maybe_outlined, size: 20, color: context.colors.primary),
                const SizedBox(width: 8),
                const Expanded(
                    child: Text('Intrusion detection', style: TextStyle(fontWeight: FontWeight.w600))),
                if (onOpenAlerts != null)
                  TextButton(onPressed: onOpenAlerts, child: const Text('Open alerts')),
              ],
            ),
            const SizedBox(height: 6),
            ...body,
          ],
        ),
      ),
    );
  }

  Widget _statusLine(BuildContext context, IdsState? ids) {
    String text;
    if (ids == null) {
      text = 'Waiting for the first numbers...';
    } else if (ids.learning) {
      text = 'Learning normal traffic: ${ids.warmupProgress} of ${ids.warmupTarget} intervals';
    } else if (ids.status == 'active') {
      text = 'Active';
    } else {
      text = 'Off';
    }
    return Text(text, style: const TextStyle(fontSize: 14));
  }

  String _score(IdsState? ids) {
    double? score = ids?.anomalyScore;
    if (score == null) return '-';
    return score.toStringAsFixed(2);
  }
}

class _Number extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _Number({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: context.muted)),
        Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color)),
      ],
    );
  }
}
