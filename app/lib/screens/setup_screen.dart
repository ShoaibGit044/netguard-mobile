import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/app_settings.dart';
import '../services/app_services.dart';

// First screen after login (and Settings -> Change setup): which of the three
// setups is used. It decides where the app looks for the backend.
class SetupScreen extends StatelessWidget {
  const SetupScreen({super.key});

  // Version 2.3: both laptop setups open the pairing screen, whose Suggested tab lists
  // the backends running under this account (and connects by itself when only one answers).
  Future<void> choose(BuildContext context, RunSetup setup) async {
    AppSettings current = AppServices.settings.value;
    if (setup == RunSetup.laptopWifi) {
      // the address comes from the suggestions, the QR code or the manual form
      await AppServices.updateSettings(current.copyWith(setup: setup));
      if (context.mounted) context.go('/pair');
      return;
    }
    await AppServices.updateSettings(current.copyWith(
      setup: setup,
      setupDone: true,
      localHost: '127.0.0.1',
      localPort: AppSettings.defaultPort,
    ));
    if (!context.mounted) return;
    context.go(setup == RunSetup.laptopBrowser ? '/pair' : '/');
  }

  @override
  Widget build(BuildContext context) {
    RunSetup recommended = kIsWeb ? RunSetup.laptopBrowser : RunSetup.laptopWifi;
    bool firstTime = !AppServices.settings.value.setupDone;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose your setup'),
        automaticallyImplyLeading: !firstTime,
        leading: firstTime ? null : BackButton(onPressed: () => context.go('/')),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Where does the NetGuard backend run?',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'The backend captures the traffic; this app shows it. You can change this later in Settings.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              _SetupCard(
                setup: RunSetup.laptopWifi,
                icon: Icons.laptop_chromebook,
                recommended: recommended == RunSetup.laptopWifi,
                where: 'Backend on a laptop, this app on a phone',
                steps: const [
                  'On the laptop: scripts\\start_laptop_wifi.ps1 (Administrator), log in there',
                  'The next screen finds the laptop by itself',
                  'No luck? Scan the QR code at http://localhost:8765/pair',
                ],
                note: 'Shows the laptop\'s traffic, and every phone that uses the laptop\'s hotspot.',
                onTap: () => choose(context, RunSetup.laptopWifi),
              ),
              _SetupCard(
                setup: RunSetup.rootedPhone,
                icon: Icons.phone_android,
                recommended: false,
                where: 'Backend in Termux and this app on the same phone',
                steps: const [
                  'In Termux: bash scripts/start_termux.sh',
                  'Root gives full packet capture; without root only totals',
                ],
                note: 'Connects to 127.0.0.1:8765 on this phone.',
                onTap: () => choose(context, RunSetup.rootedPhone),
              ),
              _SetupCard(
                setup: RunSetup.laptopBrowser,
                icon: Icons.web,
                recommended: recommended == RunSetup.laptopBrowser,
                where: 'Backend and app both on a laptop, app in Chrome',
                steps: const [
                  'Build once: flutter build web',
                  'Run scripts\\start_laptop_browser.ps1, Chrome opens by itself',
                ],
                note: 'Connects to 127.0.0.1:8765 on the laptop.',
                onTap: () => choose(context, RunSetup.laptopBrowser),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetupCard extends StatelessWidget {
  final RunSetup setup;
  final IconData icon;
  final bool recommended;
  final String where;
  final List<String> steps;
  final String note;
  final VoidCallback onTap;

  const _SetupCard({
    required this.setup,
    required this.icon,
    required this.recommended,
    required this.where,
    required this.steps,
    required this.note,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    bool current = AppServices.settings.value.setupDone && AppServices.settings.value.setup == setup;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: current ? colors.primary : colors.outlineVariant),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Hero(
                  tag: 'setup-${setup.key}',
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: colors.primaryContainer,
                    child: Icon(icon, color: colors.onPrimaryContainer),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(setup.title, style: Theme.of(context).textTheme.titleMedium),
                          if (recommended) const _Pill(text: 'Recommended'),
                          if (current) const _Pill(text: 'In use'),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(where, style: Theme.of(context).textTheme.bodyMedium),
                      const SizedBox(height: 8),
                      for (int i = 0; i < steps.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text('${i + 1}. ${steps[i]}', style: Theme.of(context).textTheme.bodySmall),
                        ),
                      const SizedBox(height: 6),
                      Text(note,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant, fontStyle: FontStyle.italic)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;

  const _Pill({required this.text});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: colors.secondaryContainer, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(fontSize: 11, color: colors.onSecondaryContainer)),
    );
  }
}
