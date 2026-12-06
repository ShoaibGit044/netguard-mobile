import 'package:flutter/material.dart';

import '../models/endpoint.dart';
import '../models/ip_info.dart';
import '../services/app_services.dart';
import '../utils/colors.dart';
import '../utils/device_types.dart';
import '../utils/formatters.dart';

// Everything known about one device, in a bottom sheet: type (changeable),
// traffic in/out, MAC address, and for internet servers the owner and
// country from the web (FutureBuilder + http, Lecture 16).
Future<void> showDeviceSheet(BuildContext context, String ip) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _DeviceSheet(ip: ip),
  );
}

class _DeviceSheet extends StatelessWidget {
  final String ip;

  const _DeviceSheet({required this.ip});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([AppServices.traffic, AppServices.deviceTypeStore]),
      builder: (context, _) {
        Endpoint? e = AppServices.traffic.history.endpoints[ip];
        ColorScheme colors = Theme.of(context).colorScheme;
        String role = e?.role ?? 'remote';
        String type = AppServices.deviceTypeStore.typeFor(ip, e?.deviceType ?? Endpoint.defaultDeviceType(role));
        DeviceTypeInfo info = deviceTypeInfo(type);
        bool custom = AppServices.deviceTypeStore.hasOverride(ip);

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: colorForRole(role),
                      child: Icon(info.icon, color: Colors.black87),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(ip, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontFamily: 'monospace')),
                          Text('${info.label}${custom ? ' (set by you)' : ''}  -  $role',
                              style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Change device type',
                      icon: const Icon(Icons.edit_outlined),
                      onSelected: (choice) => AppServices.deviceTypeStore.setType(ip, choice == 'auto' ? null : choice),
                      itemBuilder: (context) => [
                        const PopupMenuItem(value: 'auto', child: Text('Automatic (backend guess)')),
                        for (MapEntry<String, DeviceTypeInfo> entry in deviceTypes.entries)
                          PopupMenuItem(
                            value: entry.key,
                            child: Row(children: [Icon(entry.value.icon, size: 18), const SizedBox(width: 10), Text(entry.value.label)]),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (e == null)
                  Text('No traffic from this device in this session.', style: TextStyle(color: colors.onSurfaceVariant))
                else ...[
                  _row(context, 'Data in / out', '${formatBytes(e.totalBytesIn)}  /  ${formatBytes(e.totalBytesOut)}'),
                  _row(context, 'Packets in / out', '${e.totalPacketsIn}  /  ${e.totalPacketsOut}'),
                  _row(context, 'Right now', '${formatBytes(e.bytes)} in the last interval'),
                  if (e.mac != null) _row(context, 'MAC address', e.mac!),
                  if (e.name.isNotEmpty) _row(context, 'Known as', e.name),
                ],
                const SizedBox(height: 12),
                Text('On the internet', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (!isPublicIpv4(ip))
                  Text('A private address: it belongs to your own network, so there is nothing to look up.',
                      style: TextStyle(color: colors.onSurfaceVariant))
                else
                  FutureBuilder<IpInfo?>(
                    future: AppServices.ipInfo.lookup(ip),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      IpInfo? whois = snapshot.data;
                      if (whois == null) {
                        return Text('Could not look this address up (offline, or the lookup service is busy).',
                            style: TextStyle(color: colors.onSurfaceVariant));
                      }
                      return Column(
                        children: [
                          _row(context, 'Owner', whois.org.isNotEmpty ? whois.org : (whois.isp.isEmpty ? '-' : whois.isp)),
                          _row(context, 'Place', [whois.city, whois.country].where((p) => p.isNotEmpty).join(', ')),
                          if (whois.asn != null) _row(context, 'Network (AS)', 'AS${whois.asn}'),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 4),
                Text('Lookups use ipwho.is and send only public addresses.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: SelectableText(value.isEmpty ? '-' : value)),
        ],
      ),
    );
  }
}
