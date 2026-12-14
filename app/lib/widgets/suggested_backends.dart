import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../models/backend_record.dart';
import '../services/app_services.dart';
import '../services/backend_directory.dart';
import '../services/health_service.dart';
import '../services/local_addresses.dart';

// Version 2.3: the "Suggested" tab of the pairing screen. Lists the backends that are
// running under this account right now (saved by the backend in Firestore), asks each
// address with GET /health, and offers the ones that answer. When exactly one backend
// answers, it connects by itself.
class SuggestedBackends extends StatefulWidget {
  final RunSetup setup;
  final bool enabled;
  final Future<void> Function(BackendRoute route, String name) onConnect;

  const SuggestedBackends({super.key, required this.setup, required this.enabled, required this.onConnect});

  @override
  State<SuggestedBackends> createState() => _SuggestedBackendsState();
}

class _SuggestedBackendsState extends State<SuggestedBackends> {
  static const Duration probeTimeout = Duration(seconds: 3);

  StreamSubscription<List<BackendRecord>>? subscription;
  Timer? staleTimer;
  List<BackendRecord> records = [];
  List<BackendSuggestion> suggestions = [];
  List<String>? myIps;
  String? error;
  bool loaded = false;
  bool autoConnectDone = false;
  String signature = '';

  @override
  void initState() {
    super.initState();
    start();
  }

  Future<void> start() async {
    myIps = await deviceIpv4Addresses();
    User? user = AppServices.auth.currentUser;
    if (!mounted) return;
    if (user == null) {
      setState(() => error = 'You are not signed in.');
      return;
    }
    subscription = AppServices.backends.watch(user.uid).listen(
      (list) {
        records = list;
        loaded = true;
        AppServices.backends.deleteExpired(user.uid, list, DateTime.now()); // crashed backends
        replan();
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          loaded = true;
          error = 'Could not read your backends from Firebase ($e). '
              'Use Scan QR or Enter address instead.';
        });
      },
    );
    // a backend that stops writing drops out after 90 s, even when nothing else changes
    staleTimer = Timer.periodic(const Duration(seconds: 15), (_) => replan());
    replan();
  }

  @override
  void dispose() {
    subscription?.cancel();
    staleTimer?.cancel();
    super.dispose();
  }

  // Builds the list again. Addresses that were already checked keep their result,
  // so the 30-second heartbeat of a backend does not start every check again.
  void replan() {
    if (!mounted) return;
    List<BackendSuggestion> planned = planSuggestions(
      setup: widget.setup,
      records: records,
      myIps: myIps,
      base: AppServices.settings.value,
      now: DateTime.now(),
    );
    String newSignature = [
      for (BackendSuggestion s in planned) '${s.id}:${[for (BackendRoute r in s.routes) r.address].join(',')}',
    ].join('|');
    if (newSignature == signature) {
      // same addresses: only the notes may have changed
      setState(() {
        suggestions = [
          for (BackendSuggestion old in suggestions)
            old.copyWith(notes: planned.where((p) => p.id == old.id).firstOrNull?.notes ?? old.notes),
        ];
      });
      return;
    }
    signature = newSignature;
    setState(() => suggestions = planned);
    probeAll(planned);
  }

  Future<void> probeAll(List<BackendSuggestion> planned) async {
    String? token = await AppServices.auth.getIdToken();
    if (!mounted || token == null) return;
    String mySignature = signature;
    List<Future<void>> checks = [];
    for (BackendSuggestion suggestion in planned) {
      for (BackendRoute route in suggestion.routes) {
        checks.add(probe(suggestion.id, route, token, mySignature));
      }
    }
    await Future.wait(checks);
    if (mounted && mySignature == signature) maybeAutoConnect();
  }

  Future<void> probe(String id, BackendRoute route, String token, String mySignature) async {
    HealthResult result = await AppServices.health.check(route.settings, token, timeout: probeTimeout);
    if (!mounted || mySignature != signature) return; // the list changed meanwhile
    setState(() {
      suggestions = [
        for (BackendSuggestion s in suggestions)
          s.id == id
              ? s.copyWith(routes: [
                  for (BackendRoute r in s.routes)
                    r.address == route.address
                        ? r.withResult(result.ok ? RouteStatus.ok : RouteStatus.failed, result.ok ? null : result.message)
                        : r,
                ])
              : s,
      ];
      // 127.0.0.1 answered and said which record it is: show them as one backend
      String? backendId = result.backendId;
      if (result.ok && route.kind == RouteKind.thisComputer && backendId != null) {
        suggestions = mergeThisComputer(suggestions, backendId);
      }
      // "This computer" without an answer is not a suggestion
      suggestions = [
        for (BackendSuggestion s in suggestions)
          if (!(s.id.isEmpty && !s.stillChecking && s.best == null)) s,
      ];
    });
  }

  void maybeAutoConnect() {
    if (autoConnectDone || !widget.enabled) return;
    if (suggestions.any((s) => s.stillChecking)) return;
    List<BackendSuggestion> answering = [for (BackendSuggestion s in suggestions) if (s.best != null) s];
    if (answering.length != 1) return;
    autoConnectDone = true;
    widget.onConnect(answering.first.best!, answering.first.name);
  }

  @override
  Widget build(BuildContext context) {
    TextTheme text = Theme.of(context).textTheme;
    if (widget.setup == RunSetup.rootedPhone) {
      return const _Message(text: 'In this setup the backend runs on this phone (127.0.0.1). Nothing to look up.');
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Backends running under your account', style: text.titleMedium),
        const SizedBox(height: 4),
        Text(
          widget.setup == RunSetup.laptopWifi
              ? 'Local addresses are shown only when this device is on the same network. '
                  'A tunnel works from any network.'
              : 'This computer first, then any running tunnel.',
          style: text.bodySmall,
        ),
        const SizedBox(height: 12),
        if (error != null)
          _Message(text: error!)
        else if (!loaded)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else if (suggestions.isEmpty)
          const _Message(
            text: 'No running backend found. Start the backend on your laptop and log in there with this '
                'same account; it shows up here within a few seconds. '
                'You can also use Scan QR or Enter address.',
          )
        else
          for (BackendSuggestion s in suggestions)
            _BackendCard(
              suggestion: s,
              enabled: widget.enabled,
              onConnect: (route) => widget.onConnect(route, s.name),
            ),
      ],
    );
  }
}

class _BackendCard extends StatelessWidget {
  final BackendSuggestion suggestion;
  final bool enabled;
  final void Function(BackendRoute route) onConnect;

  const _BackendCard({required this.suggestion, required this.enabled, required this.onConnect});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    TextTheme text = Theme.of(context).textTheme;
    BackendRoute? best = suggestion.best;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.laptop_outlined, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(suggestion.name, style: text.titleMedium)),
                if (suggestion.simulated) Text('Fake traffic', style: text.labelSmall),
              ],
            ),
            const SizedBox(height: 6),
            for (BackendRoute route in suggestion.routes) _RouteRow(route: route, enabled: enabled, onTap: onConnect),
            for (String note in suggestion.notes)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(note, style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
              ),
            if (suggestion.routes.isEmpty && suggestion.notes.isEmpty)
              Text('No address can be used right now.', style: text.bodySmall),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: enabled && best != null ? () => onConnect(best) : null,
                child: Text(best == null
                    ? (suggestion.stillChecking ? 'Checking...' : 'Not reachable')
                    : 'Connect (${best.label.toLowerCase()})'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteRow extends StatelessWidget {
  final BackendRoute route;
  final bool enabled;
  final void Function(BackendRoute route) onTap;

  const _RouteRow({required this.route, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    IconData icon = switch (route.kind) {
      RouteKind.thisComputer => Icons.computer,
      RouteKind.local => Icons.lan_outlined,
      RouteKind.tunnel => Icons.cloud_outlined,
    };
    Widget status = switch (route.status) {
      RouteStatus.checking => const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      RouteStatus.ok => Icon(Icons.check_circle, color: colors.primary, size: 20),
      RouteStatus.failed => Icon(Icons.block, color: colors.error, size: 20),
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text('${route.label}: ${route.address}'),
      subtitle: route.status == RouteStatus.failed && route.message != null ? Text(route.message!) : null,
      trailing: status,
      enabled: enabled && route.status == RouteStatus.ok,
      onTap: () => onTap(route),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;

  const _Message({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
    );
  }
}
