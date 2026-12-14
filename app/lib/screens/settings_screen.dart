import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/app_settings.dart';
import '../models/backend_record.dart';
import '../theme.dart';
import '../models/pairing.dart';
import '../services/app_services.dart';
import '../services/connection_service.dart';
import '../services/health_service.dart';
import '../utils/setup_icons.dart';
import '../widgets/section_card.dart';

// Every option is saved at once (shared_preferences) and applied live.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final GlobalKey<FormState> addressForm = GlobalKey<FormState>();
  late final TextEditingController hostController;
  late final TextEditingController portController;

  bool testing = false;
  HealthResult? testResult;
  StreamSubscription<String>? idsNotes; // answers to the IDS buttons below

  AppSettings get settings => AppServices.settings.value;

  @override
  void initState() {
    super.initState();
    hostController = TextEditingController(text: settings.localHost);
    portController = TextEditingController(text: settings.localPort.toString());
    idsNotes = AppServices.connection.idsNotes.listen((note) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
    });
  }

  @override
  void dispose() {
    hostController.dispose();
    portController.dispose();
    idsNotes?.cancel();
    super.dispose();
  }

  Future<void> update(AppSettings changed) async {
    await AppServices.updateSettings(changed);
    if (mounted) setState(() {});
  }

  Future<void> testConnection() async {
    setState(() {
      testing = true;
      testResult = null;
    });
    String? token = await AppServices.auth.getIdToken();
    HealthResult result = token == null
        ? const HealthResult(ok: false, message: 'You are not signed in.')
        : await AppServices.health.check(settings, token);
    if (!mounted) return;
    setState(() {
      testing = false;
      testResult = result;
    });
  }

  Future<void> saveLocalAddress() async {
    if (!(addressForm.currentState?.validate() ?? false)) return;
    await update(settings.copyWith(
      localHost: hostController.text.trim(),
      localPort: int.parse(portController.text.trim()),
    ));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Address saved.')));
    }
  }

  Future<bool> confirm(String title, String text, String action) async {
    bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    return sure ?? false;
  }

  Future<void> resetAll() async {
    if (!await confirm(
        'Reset settings?',
        'Interval, charts, table size, theme and addresses go back to '
            'their defaults. Your chosen setup stays.',
        'Reset')) {
      return;
    }
    await AppServices.resetSettings();
    if (!mounted) return;
    hostController.text = settings.localHost;
    portController.text = settings.localPort.toString();
    if (mounted) setState(() => testResult = null);
  }

  Future<void> forgetDeviceTypes() async {
    if (!await confirm(
        'Forget device types?', 'All types you set by hand go back to the backend\'s guess.', 'Forget')) {
      return;
    }
    await AppServices.deviceTypeStore.clearAll();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    TextTheme text = Theme.of(context).textTheme;
    ColorScheme colors = Theme.of(context).colorScheme;
    AppSettings s = settings;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ---- connection ----
              SectionCard(
                icon: Icons.hub_outlined,
                title: 'Connection',
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(setupIcon(s.setup), color: colors.primary),
                    title: Text(s.sourceLabel),
                    subtitle: Text(s.hasAddress ? s.addressLabel : 'Not paired yet'),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: testing || !s.hasAddress ? null : testConnection,
                        icon: testing
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.network_check),
                        label: const Text('Test connection'),
                      ),
                      if (s.setup != RunSetup.rootedPhone)
                        OutlinedButton.icon(
                          onPressed: () => context.go('/pair'),
                          icon: const Icon(Icons.travel_explore),
                          label: const Text('Find backends'),
                        ),
                      OutlinedButton.icon(
                        onPressed: () => context.go('/setup'),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Change setup'),
                      ),
                    ],
                  ),
                  if (testResult != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(testResult!.ok ? Icons.check_circle : Icons.error_outline,
                              size: 18, color: testResult!.ok ? context.good : colors.error),
                          const SizedBox(width: 8),
                          Expanded(child: Text(testResult!.message, style: text.bodySmall)),
                        ],
                      ),
                    ),
                  if (s.setup.isLocal)
                    Theme(
                      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text('Backend address on this device', style: text.bodyMedium),
                        subtitle:
                            Text('Only change this if you started the backend on another port', style: text.bodySmall),
                        children: [
                          Form(
                            key: addressForm,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: TextFormField(
                                    controller: hostController,
                                    decoration: const InputDecoration(labelText: 'Host', isDense: true),
                                    validator: validateHost,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: portController,
                                    decoration: const InputDecoration(labelText: 'Port', isDense: true),
                                    keyboardType: TextInputType.number,
                                    validator: validatePort,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Save address',
                                  onPressed: saveLocalAddress,
                                  icon: const Icon(Icons.save_outlined),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // ---- live data ----
              SectionCard(
                icon: Icons.speed,
                title: 'Live data',
                children: [
                  Text('Update interval (shared with the backend)', style: text.bodyMedium),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (double value in AppSettings.intervalChoices)
                        ChoiceChip(
                          label: Text('${value % 1 == 0 ? value.toInt() : value} s'),
                          selected: s.intervalSec == value,
                          onSelected: (_) => update(s.copyWith(intervalSec: value)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('Rows kept in the packet table', style: text.bodyMedium),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (int rows in AppSettings.rowChoices)
                        ChoiceChip(
                          label: Text('$rows'),
                          selected: s.maxRows == rows,
                          onSelected: (_) => update(s.copyWith(maxRows: rows)),
                        ),
                    ],
                  ),
                  if (AppServices.traffic.status == ConnectionStatus.connected)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: OutlinedButton.icon(
                        onPressed: () {
                          AppServices.traffic.clearCharts();
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Charts cleared.')));
                        },
                        icon: const Icon(Icons.cleaning_services_outlined),
                        label: const Text('Clear charts and tables'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // ---- the backend's Local network / Tunnel switches (version 2.3) ----
              _BackendAccessSettings(
                  onNotSent: () => ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Not connected to the backend.')))),
              const SizedBox(height: 12),

              // ---- intrusion detection ----
              _IdsSettings(
                  onNotSent: () => ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Not connected to the backend.')))),
              const SizedBox(height: 12),

              // ---- look ----
              SectionCard(
                icon: Icons.palette_outlined,
                title: 'Appearance',
                children: [
                  Text('Theme', style: text.bodyMedium),
                  const SizedBox(height: 6),
                  SegmentedButton<ThemeChoice>(
                    segments: const [
                      ButtonSegment(
                          value: ThemeChoice.system, label: Text('System'), icon: Icon(Icons.brightness_auto)),
                      ButtonSegment(value: ThemeChoice.light, label: Text('Light'), icon: Icon(Icons.light_mode)),
                      ButtonSegment(value: ThemeChoice.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode)),
                    ],
                    selected: {s.theme},
                    onSelectionChanged: (value) => update(s.copyWith(theme: value.first)),
                  ),
                  const SizedBox(height: 14),
                  Text('Protocols chart', style: text.bodyMedium),
                  const SizedBox(height: 6),
                  SegmentedButton<ChartType>(
                    segments: const [
                      ButtonSegment(value: ChartType.pie, label: Text('Pie'), icon: Icon(Icons.pie_chart_outline)),
                      ButtonSegment(
                          value: ChartType.stackedBar, label: Text('Stacked bars'), icon: Icon(Icons.bar_chart)),
                    ],
                    selected: {s.chartType},
                    onSelectionChanged: (value) => update(s.copyWith(chartType: value.first)),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ---- data on this device ----
              SectionCard(
                icon: Icons.storage_outlined,
                title: 'Data on this device',
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Device types set by hand'),
                    subtitle: Text('${AppServices.deviceTypeStore.count} saved'),
                    trailing: TextButton(
                      onPressed: AppServices.deviceTypeStore.count == 0 ? null : forgetDeviceTypes,
                      child: const Text('Forget'),
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Reset settings'),
                    subtitle: const Text('Back to the defaults; the chosen setup stays'),
                    trailing: TextButton(onPressed: resetAll, child: const Text('Reset')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'NetGuard Mobile 2.0. Watch only networks you own or have permission to monitor.',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Settings -> Intrusion detection: learn normal traffic again, and (fake traffic only)
// send a test attack to see what an alert looks like.
// Two switches for the connected backend, the same as typing "local on|off" or
// "tunnel on|off" in its terminal. Turning off the way this app is connected asks first,
// because the app loses its connection.
class _BackendAccessSettings extends StatelessWidget {
  final VoidCallback onNotSent;

  const _BackendAccessSettings({required this.onNotSent});

  Future<void> change(BuildContext context, {bool? local, bool? tunnel}) async {
    AppSettings s = AppServices.settings.value;
    bool viaTunnel = s.setup == RunSetup.laptopWifi && s.useSecureTunnel;
    bool viaLocal = s.setup == RunSetup.laptopWifi && !s.useSecureTunnel;
    bool cutsMe = (local == false && viaLocal) || (tunnel == false && viaTunnel);
    if (cutsMe) {
      bool? sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Disconnect this app?'),
          content: Text('This app is connected through the ${viaTunnel ? 'tunnel' : 'local network'}. '
              'Turning it off ends this connection. You can turn it on again in the backend\'s '
              'terminal, or connect another way.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Turn off')),
          ],
        ),
      );
      if (sure != true) return;
    }
    if (!AppServices.connection.setAccess(local: local, tunnel: tunnel)) onNotSent();
  }

  @override
  Widget build(BuildContext context) {
    TextTheme text = Theme.of(context).textTheme;
    // rebuilt when the connection changes (traffic) and when the switches change (access)
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) => StreamBuilder<BackendAccess?>(
        stream: AppServices.connection.accessStates,
        initialData: AppServices.connection.access,
        builder: (context, snapshot) {
          BackendAccess? a = snapshot.data;
          bool connected = AppServices.traffic.status == ConnectionStatus.connected;
          String lan = a == null ? '' : a.lanHosts.map((h) => h.ip).join(', ');
          return SectionCard(
            icon: Icons.router_outlined,
            title: 'Backend access',
            children: [
              if (!connected || a == null)
                Text(
                    !connected
                        ? 'Connect to the backend to change these.'
                        : 'This backend is older than version 2.3 and has no access switches.',
                    style: text.bodySmall)
              else ...[
                Text(
                    a.owner.isEmpty
                        ? 'The backend is not logged in, so the app cannot find it by itself.'
                        : (a.registered
                            ? 'Logged in as ${a.owner}. Your devices find it under Suggested.'
                            : 'Logged in as ${a.owner}, but not saved in Firebase: ${a.cloudError ?? 'unknown error'}'),
                    style: text.bodySmall),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Local network'),
                  subtitle: Text(!a.localAvailable
                      ? 'Not available: this backend listens on 127.0.0.1 only'
                      : (a.localEnabled ? 'On: $lan' : 'Off: devices on the network are refused')),
                  value: a.localEnabled,
                  onChanged: a.localAvailable ? (value) => change(context, local: value) : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tunnel'),
                  subtitle: Text(!a.tunnelAvailable
                      ? 'Not available: ${a.tunnelError ?? 'needs the login check'}'
                      : (a.tunnelEnabled
                          ? 'On: ${a.tunnelUrl ?? 'starting, the address follows'}'
                          : 'Off${a.tunnelError == null ? '' : ' (${a.tunnelError})'}')),
                  value: a.tunnelEnabled,
                  onChanged: a.tunnelAvailable ? (value) => change(context, tunnel: value) : null,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _IdsSettings extends StatelessWidget {
  final VoidCallback onNotSent;

  const _IdsSettings({required this.onNotSent});

  static const Map<String, String> attacks = {
    'portscan': 'Port scan',
    'synflood': 'SYN flood',
    'signature': 'SQL injection + EICAR',
    'arpspoof': 'ARP spoofing',
  };

  @override
  Widget build(BuildContext context) {
    TextTheme text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: AppServices.traffic,
      builder: (context, _) {
        bool connected = AppServices.traffic.status == ConnectionStatus.connected;
        var caps = AppServices.connection.idsCapabilities;
        bool available = connected && caps != null && caps.enabled;
        bool fake = AppServices.connection.isSimulated;
        return SectionCard(
          icon: Icons.gpp_maybe_outlined,
          title: 'Intrusion detection',
          children: [
            if (!available)
              Text(
                  !connected
                      ? 'Connect to the backend to change these.'
                      : (caps == null
                          ? 'This backend has no intrusion detection.'
                          : 'Intrusion detection is off on the backend (--ids off).'),
                  style: text.bodySmall)
            else ...[
              Text(
                  'The anomaly score learns what normal traffic looks like. Learn again after a big '
                  'change, for example a new network or a new device that is always busy.',
                  style: text.bodySmall),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  if (!AppServices.traffic.resetIdsBaseline()) onNotSent();
                },
                icon: const Icon(Icons.restart_alt),
                label: const Text('Re-learn normal traffic'),
              ),
              if (fake) ...[
                const SizedBox(height: 16),
                Text('Test attacks (fake traffic only)', style: text.bodyMedium),
                const SizedBox(height: 4),
                Text('Sends a made-up attack through the IDS. Its alert is tagged Simulated.', style: text.bodySmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (MapEntry<String, String> attack in attacks.entries)
                      OutlinedButton(
                        onPressed: () {
                          if (!AppServices.traffic.simulateAttack(attack.key)) onNotSent();
                        },
                        child: Text(attack.value),
                      ),
                  ],
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                      'Test attacks are only offered with fake traffic. '
                      'For real alerts, see docs/ids_demo.md.',
                      style: text.bodySmall),
                ),
            ],
          ],
        );
      },
    );
  }
}
