import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../models/session.dart';
import '../services/app_services.dart';
import '../utils/colors.dart';
import '../utils/formatters.dart';
import '../utils/setup_icons.dart';
import '../widgets/section_card.dart';
import '../widgets/state_views.dart';

// One saved session in three tabs: Summary, Devices (DataTable), Protocols.
// Rename/note edit and delete are in the app bar (Firestore update and delete).
class SessionDetailScreen extends StatelessWidget {
  final String id;

  const SessionDetailScreen({super.key, required this.id});

  Future<void> edit(BuildContext context, String uid, Session session) async {
    GlobalKey<FormState> formKey = GlobalKey<FormState>();
    TextEditingController name = TextEditingController(text: session.name);
    TextEditingController note = TextEditingController(text: session.note);
    bool? save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit session'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Name'),
                maxLength: Session.maxNameLength,
                validator: Session.validateName,
              ),
              TextFormField(
                controller: note,
                decoration: const InputDecoration(labelText: 'Note'),
                maxLines: 3,
                maxLength: Session.maxNoteLength,
                validator: Session.validateNote,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (save == true) {
      await AppServices.sessions.update(uid, session.id, name: name.text, note: note.text);
    }
    // the controllers are left to the garbage collector: the dialog may still be closing
  }

  Future<void> delete(BuildContext context, String uid, Session session) async {
    bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete session?'),
        content: Text('"${session.name}" will be removed for good.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (sure != true) return;
    await AppServices.sessions.delete(uid, session.id);
    if (context.mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('"${session.name}" deleted.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    String? uid = AppServices.auth.currentUser?.uid;
    if (uid == null) return const Scaffold(body: EmptyView(icon: Icons.lock_outline, title: 'Not signed in', message: ''));

    return StreamBuilder<Session?>(
      stream: AppServices.sessions.watchOne(uid, id),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(appBar: AppBar(), body: ErrorView(message: '${snapshot.error}'));
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(appBar: AppBar(), body: const LoadingView());
        }
        Session? session = snapshot.data;
        if (session == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const EmptyView(icon: Icons.search_off, title: 'Session not found', message: 'It may have been deleted.'),
          );
        }
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(session.name, overflow: TextOverflow.ellipsis),
              actions: [
                IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => edit(context, uid, session)),
                IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => delete(context, uid, session)),
              ],
              bottom: const TabBar(tabs: [
                Tab(text: 'Summary'),
                Tab(text: 'Devices'),
                Tab(text: 'Protocols'),
              ]),
            ),
            body: TabBarView(
              children: [
                _SummaryTab(session: session),
                _DevicesTab(session: session),
                _ProtocolsTab(session: session),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SummaryTab extends StatelessWidget {
  final Session session;

  const _SummaryTab({required this.session});

  @override
  Widget build(BuildContext context) {
    ColorScheme colors = Theme.of(context).colorScheme;
    RunSetup setup = RunSetupText.fromKey(session.setup, RunSetup.laptopWifi);
    List<(String, String)> facts = [
      ('Started', formatDateTime(session.startedAt)),
      ('Length', formatDuration(session.duration)),
      ('Setup', setup.title),
      ('Total data', formatBytes(session.totalBytes)),
      ('Packets', '${session.totalPackets}'),
      ('Average speed', formatRate(session.avgKbps)),
      ('Peak speed', formatRate(session.peakKbps)),
      ('Devices seen', '${session.deviceCount}'),
      if (session.alertCount != null)
        ('IDS alerts', '${session.alertCount} (${session.highAlertCount ?? 0} high)'),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Center(
          child: Hero(
            tag: 'session-${session.id}',
            child: CircleAvatar(
              radius: 32,
              backgroundColor: colors.primaryContainer,
              child: Icon(setupIcon(setup), size: 32, color: colors.onPrimaryContainer),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SectionCard(
          icon: Icons.summarize_outlined,
          title: 'Summary',
          children: [
            for ((String, String) fact in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(child: Text(fact.$1, style: TextStyle(color: colors.onSurfaceVariant))),
                    SelectableText(fact.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          icon: Icons.place_outlined,
          title: 'Location',
          children: [
            if (session.location == null)
              Text('Saved without a location.', style: TextStyle(color: colors.onSurfaceVariant))
            else ...[
              SelectableText(session.location!.label, style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
              const SizedBox(height: 4),
              Text('Accuracy about ${session.location!.accuracyM.toStringAsFixed(0)} m (rounded to 100 m when saved)',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
        if (session.note.isNotEmpty) ...[
          const SizedBox(height: 12),
          SectionCard(icon: Icons.notes, title: 'Note', children: [SelectableText(session.note)]),
        ],
      ],
    );
  }
}

class _DevicesTab extends StatelessWidget {
  final Session session;

  const _DevicesTab({required this.session});

  @override
  Widget build(BuildContext context) {
    if (session.topTalkers.isEmpty) {
      return const EmptyView(icon: Icons.devices_other, title: 'No devices', message: 'This session had no device data.');
    }
    // DataTable inside two scroll views: sideways for the columns, down for the page (Lab 13-14)
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Card(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('Device')),
              DataColumn(label: Text('Role')),
              DataColumn(label: Text('In'), numeric: true),
              DataColumn(label: Text('Out'), numeric: true),
              DataColumn(label: Text('Packets'), numeric: true),
            ],
            rows: [
              for (SessionTalker t in session.topTalkers)
                DataRow(cells: [
                  DataCell(SelectableText(t.ip, style: const TextStyle(fontFamily: 'monospace'))),
                  DataCell(Text(t.role)),
                  DataCell(Text(formatBytes(t.bytesIn))),
                  DataCell(Text(formatBytes(t.bytesOut))),
                  DataCell(Text('${t.packets}')),
                ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProtocolsTab extends StatelessWidget {
  final Session session;

  const _ProtocolsTab({required this.session});

  @override
  Widget build(BuildContext context) {
    List<MapEntry<String, int>> rows = session.protocolBytes.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    int total = rows.fold(0, (sum, e) => sum + e.value);
    if (rows.isEmpty || total == 0) {
      return const EmptyView(icon: Icons.pie_chart_outline, title: 'No protocol data', message: '');
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                for (MapEntry<String, int> row in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.circle, size: 10, color: colorForProtocol(row.key)),
                            const SizedBox(width: 6),
                            Expanded(child: Text(row.key)),
                            Text('${formatBytes(row.value)}  (${(row.value * 100 / total).toStringAsFixed(1)}%)'),
                          ],
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: row.value / total,
                          color: colorForProtocol(row.key),
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
