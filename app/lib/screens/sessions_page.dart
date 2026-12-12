import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/app_settings.dart';
import '../models/session.dart';
import '../services/app_services.dart';
import '../utils/formatters.dart';
import '../utils/setup_icons.dart';
import '../widgets/save_session_dialog.dart';
import '../widgets/state_views.dart';

// Saved sessions, live from Firestore (StreamBuilder). Tap one for details.
class SessionsPage extends StatelessWidget {
  const SessionsPage({super.key});

  @override
  Widget build(BuildContext context) {
    String? uid = AppServices.auth.currentUser?.uid;
    if (uid == null) return const EmptyView(icon: Icons.lock_outline, title: 'Not signed in', message: '');

    return Stack(
      children: [
        StreamBuilder<List<Session>>(
          stream: AppServices.sessions.watchAll(uid),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ErrorView(message: 'Could not load your sessions.\n${snapshot.error}');
            }
            if (!snapshot.hasData) return const LoadingView(text: 'Loading sessions...');
            List<Session> sessions = snapshot.data!;
            if (sessions.isEmpty) {
              return const EmptyView(
                icon: Icons.history,
                title: 'No saved sessions yet',
                message: 'While traffic is coming in, press "Save session" to keep a summary: '
                    'how much data, which protocols, the busiest devices and, if you like, where it was.',
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
              itemCount: sessions.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) => _SessionTile(session: sessions[index]),
            );
          },
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            heroTag: 'save-session',
            onPressed: () => showSaveSessionDialog(context),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save session'),
          ),
        ),
      ],
    );
  }
}

class _SessionTile extends StatelessWidget {
  final Session session;

  const _SessionTile({required this.session});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    RunSetup setup = RunSetupText.fromKey(session.setup, RunSetup.laptopWifi);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/sessions/${session.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Hero(
                tag: 'session-${session.id}',
                child: CircleAvatar(
                  backgroundColor: colors.primaryContainer,
                  child: Icon(setupIcon(setup), color: colors.onPrimaryContainer),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(session.name, style: Theme.of(context).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      '${formatDateTime(session.startedAt)}  -  ${formatDuration(session.duration)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _Chip(icon: Icons.data_usage, text: formatBytes(session.totalBytes)),
                        _Chip(icon: Icons.devices, text: '${session.deviceCount} devices'),
                        if (session.alertCount != null)
                          _Chip(icon: Icons.gpp_maybe_outlined, text: '${session.alertCount} alerts'),
                        if (session.location != null) const _Chip(icon: Icons.place_outlined, text: 'Located'),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Chip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: colors.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
        ],
      ),
    );
  }
}
