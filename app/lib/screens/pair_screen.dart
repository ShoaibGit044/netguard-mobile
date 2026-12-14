import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/app_settings.dart';
import '../models/pairing.dart';
import '../services/app_services.dart';
import '../services/backend_directory.dart';
import '../services/health_service.dart';
import '../widgets/suggested_backends.dart';

// Connect to a backend (setups 2 and 3). Three tabs:
//   Suggested - the backends running under this account, found in Firestore (version 2.3);
//               connects by itself when exactly one answers
//   Scan QR   - point the camera at http://localhost:8765/pair on the laptop (Lecture 18: camera)
//   Enter address - type the address by hand (a validated Form)
// Each address is checked with GET /health before it is saved.
class PairScreen extends StatefulWidget {
  const PairScreen({super.key});

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  bool busy = false;
  String? message;
  bool lastFailed = false;
  PairingCode? lastCode; // kept so "Save anyway" can use it
  bool lastSecure = false;

  // Tries every address of [code]; saves the first that answers.
  Future<void> connect(PairingCode code, {bool secure = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = 'Checking ${code.host}:${code.port} ...';
      lastFailed = false;
      lastCode = code;
      lastSecure = secure;
    });

    String? token;
    try {
      token = await AppServices.auth.getIdToken();
    } catch (e) {
      token = null;
    }
    if (!mounted) return;
    if (token == null) {
      setState(() {
        busy = false;
        message = 'You are not signed in.';
        lastFailed = true;
      });
      return;
    }

    AppSettings base = AppServices.settings.value.copyWith(
      setup: RunSetup.laptopWifi,
      remotePort: code.port,
      remoteName: code.name,
      useSecureTunnel: secure,
    );
    HealthResult? last;
    for (String host in code.allHosts) {
      if (!mounted) return;
      setState(() => message = 'Checking $host:${code.port} ...');
      AppSettings candidate = base.copyWith(
        remoteHost: host,
        remoteAltHosts: [for (String h in code.allHosts) if (h != host) h],
      );
      last = await AppServices.health.check(candidate, token);
      if (last.ok) {
        await AppServices.updateSettings(candidate.copyWith(setupDone: true));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paired with ${code.name.isEmpty ? host : code.name} ($host)')),
        );
        context.go('/');
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      lastFailed = true;
      message = '${last?.message ?? 'No answer.'}\n'
          'Is the backend running, and is the phone on the same Wi-Fi or the laptop\'s hotspot?';
    });
  }

  // A suggested route already answered /health, so it is saved straight away.
  Future<void> connectRoute(BackendRoute route, String name) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    await AppServices.updateSettings(route.settings.copyWith(setupDone: true));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Connected to $name (${route.label.toLowerCase()}: ${route.address})')),
    );
    context.go('/');
  }

  // Keeps the address even though the check failed (the backend may be off right now).
  Future<void> saveAnyway() async {
    PairingCode? code = lastCode;
    if (code == null) return;
    await AppServices.updateSettings(AppServices.settings.value.copyWith(
      setup: RunSetup.laptopWifi,
      setupDone: true,
      remoteHost: code.host,
      remotePort: code.port,
      remoteName: code.name,
      remoteAltHosts: code.altHosts,
      useSecureTunnel: lastSecure,
    ));
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    bool canScan = !kIsWeb;
    RunSetup setup = AppServices.settings.value.setup;
    return DefaultTabController(
      length: canScan ? 3 : 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Connect to your backend'),
          leading: BackButton(onPressed: () => context.go('/setup')),
          bottom: TabBar(
            tabs: [
              const Tab(icon: Icon(Icons.travel_explore), text: 'Suggested'),
              if (canScan) const Tab(icon: Icon(Icons.qr_code_scanner), text: 'Scan QR'),
              const Tab(icon: Icon(Icons.edit_outlined), text: 'Enter address'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (message != null) _StatusBanner(text: message!, failed: lastFailed, busy: busy, onSaveAnyway: saveAnyway),
            Expanded(
              child: TabBarView(
                physics: const NeverScrollableScrollPhysics(), // swiping would fight the camera view
                children: [
                  SuggestedBackends(setup: setup, enabled: !busy, onConnect: connectRoute),
                  if (canScan) _ScanTab(tabIndex: 1, enabled: !busy, onCode: connect),
                  _ManualTab(enabled: !busy, onSubmit: connect),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final String text;
  final bool failed;
  final bool busy;
  final VoidCallback onSaveAnyway;

  const _StatusBanner({required this.text, required this.failed, required this.busy, required this.onSaveAnyway});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    return Material(
      color: failed ? colors.errorContainer : colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            if (busy)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(failed ? Icons.error_outline : Icons.check_circle_outline,
                  color: failed ? colors.onErrorContainer : colors.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text,
                  style: TextStyle(color: failed ? colors.onErrorContainer : colors.onSecondaryContainer)),
            ),
            if (failed) TextButton(onPressed: onSaveAnyway, child: const Text('Save anyway')),
          ],
        ),
      ),
    );
  }
}

class _ScanTab extends StatefulWidget {
  final int tabIndex;
  final bool enabled;
  final Future<void> Function(PairingCode code) onCode;

  const _ScanTab({required this.tabIndex, required this.enabled, required this.onCode});

  @override
  State<_ScanTab> createState() => _ScanTabState();
}

// The camera runs only while this tab is the chosen one. Before 2.3.1 it started as soon
// as the page was built, which also happens for a moment when the view slides past it
// (Suggested -> Enter address). That left a camera permission request open, and the next
// start failed with "genericError".
class _ScanTabState extends State<_ScanTab> with WidgetsBindingObserver {
  final MobileScannerController controller =
      MobileScannerController(formats: [BarcodeFormat.qrCode], autoStart: false);
  TabController? tabs;
  bool starting = false;
  String? wrongCode;

  bool get chosen => tabs != null && tabs!.index == widget.tabIndex && !tabs!.indexIsChanging;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    TabController? now = DefaultTabController.maybeOf(context);
    if (now != tabs) {
      tabs?.removeListener(tabChanged);
      tabs = now;
      tabs?.addListener(tabChanged);
      tabChanged();
    }
  }

  void tabChanged() {
    if (chosen) {
      startCamera();
    } else if (controller.value.isRunning) {
      controller.stop();
    }
  }

  Future<void> startCamera() async {
    if (starting || !mounted || !chosen) return;
    starting = true;
    try {
      await controller.start(); // asks for the camera permission the first time
    } catch (_) {
      // the error is in controller.value and shown by errorBuilder
    } finally {
      starting = false;
    }
  }

  // Back from Android settings (camera allowed there) or from another app: try again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!controller.value.hasCameraPermission && state != AppLifecycleState.resumed) return;
    if (state == AppLifecycleState.resumed) {
      startCamera();
    } else if (state == AppLifecycleState.inactive && controller.value.isRunning) {
      controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    tabs?.removeListener(tabChanged);
    controller.dispose();
    super.dispose();
  }

  String errorText(MobileScannerException error) {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Camera access is off. Allow it in Android settings > Apps > NetGuard > Permissions, '
            'or use "Enter address".';
      case MobileScannerErrorCode.unsupported:
        return 'This phone has no camera NetGuard can use. Use "Enter address".';
      default:
        String detail = error.errorDetails?.message ?? error.errorCode.name;
        return 'The camera could not start ($detail).\n'
            'Close other apps that use the camera and try again, or use "Enter address".';
    }
  }

  void onDetect(BarcodeCapture capture) {
    if (!widget.enabled) return;
    for (Barcode barcode in capture.barcodes) {
      String? text = barcode.rawValue;
      if (text == null) continue;
      PairingCode? code = PairingCode.parse(text);
      if (code != null) {
        widget.onCode(code);
        return;
      }
      if (wrongCode != text) setState(() => wrongCode = text);
    }
  }

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: controller,
          onDetect: onDetect,
          errorBuilder: (context, error, child) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(errorText(error), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: startCamera,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
        // a frame in the middle shows where to aim
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              border: Border.all(color: colors.primary, width: 3),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                wrongCode == null
                    ? 'On the laptop open http://localhost:8765/pair and point the camera at the QR code.'
                    : 'That QR code is not a NetGuard pairing code.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ManualTab extends StatefulWidget {
  final bool enabled;
  final Future<void> Function(PairingCode code, {bool secure}) onSubmit;

  const _ManualTab({required this.enabled, required this.onSubmit});

  @override
  State<_ManualTab> createState() => _ManualTabState();
}

class _ManualTabState extends State<_ManualTab> {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  late final TextEditingController hostController;
  late final TextEditingController portController;
  bool secure = false;

  @override
  void initState() {
    super.initState();
    AppSettings s = AppServices.settings.value;
    hostController = TextEditingController(text: s.remoteHost);
    portController = TextEditingController(text: s.remotePort?.toString() ?? '');
    secure = s.useSecureTunnel;
  }

  @override
  void dispose() {
    hostController.dispose();
    portController.dispose();
    super.dispose();
  }

  // A laptop address (192.168.1.6) is always plain ws://. Before 2.3.1 the switch could stay
  // on for it, so the app spoke https to the backend ("Invalid HTTP request received").
  bool get networkAddress => isNetworkAddress(hostController.text);
  bool get useSecure => secure && !networkAddress;

  void submit() {
    if (!(formKey.currentState?.validate() ?? false)) return;
    String portText = portController.text.trim();
    int port = portText.isEmpty ? (useSecure ? 443 : AppSettings.defaultPort) : int.parse(portText);
    widget.onSubmit(PairingCode(host: hostController.text.trim(), port: port, name: ''), secure: useSecure);
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('On the laptop, the backend prints "Phone pairing: address ..." when it starts. '
              'Type that address here.',
              style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 16),
          TextFormField(
            controller: hostController,
            decoration: const InputDecoration(
              labelText: 'Laptop address',
              hintText: '192.168.0.104',
              prefixIcon: Icon(Icons.lan_outlined),
            ),
            keyboardType: TextInputType.url,
            autocorrect: false,
            validator: validateHost,
            onChanged: (_) => setState(() {}), // the switch below depends on it
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: portController,
            decoration: InputDecoration(
              labelText: 'Port',
              hintText: useSecure ? 'empty for a tunnel' : '8765',
              prefixIcon: const Icon(Icons.numbers),
            ),
            keyboardType: TextInputType.number,
            validator: (value) => validatePort(value, allowEmpty: useSecure),
            onFieldSubmitted: (_) => submit(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Secure tunnel (wss://)'),
            subtitle: Text(networkAddress
                ? 'Off for a laptop address like 192.168.1.6'
                : 'Only for a tunnel address such as blue-cat.trycloudflare.com'),
            value: useSecure,
            onChanged: networkAddress ? null : (value) => setState(() => secure = value),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: widget.enabled ? submit : null,
            icon: const Icon(Icons.link),
            label: const Text('Check and connect'),
          ),
        ],
      ),
    );
  }
}
