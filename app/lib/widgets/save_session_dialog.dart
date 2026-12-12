import 'package:flutter/material.dart';

import '../models/session.dart';
import '../services/app_services.dart';
import '../services/location_service.dart';
import '../utils/formatters.dart';

// "Save session": name, optional note, optional GPS tag, then a Firestore write.
Future<void> showSaveSessionDialog(BuildContext context) async {
  if (AppServices.traffic.recorder.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Nothing recorded yet. Connect to the backend first.')),
    );
    return;
  }
  String? message = await showDialog<String>(
    context: context,
    builder: (context) => const _SaveSessionDialog(),
  );
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SaveSessionDialog extends StatefulWidget {
  const _SaveSessionDialog();

  @override
  State<_SaveSessionDialog> createState() => _SaveSessionDialogState();
}

class _SaveSessionDialogState extends State<_SaveSessionDialog> {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  final TextEditingController nameController = TextEditingController(text: defaultSessionName(DateTime.now()));
  final TextEditingController noteController = TextEditingController();
  bool withLocation = false;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    nameController.dispose();
    noteController.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!(formKey.currentState?.validate() ?? false)) return;
    String? uid = AppServices.auth.currentUser?.uid;
    if (uid == null) return;
    setState(() {
      saving = true;
      error = null;
    });

    SessionLocation? place;
    String extra = '';
    if (withLocation) {
      try {
        place = await AppServices.location.current();
      } on LocationProblem catch (problem) {
        extra = ' ${problem.message}';
      } catch (e) {
        extra = ' The location could not be read.';
      }
    }

    if (!mounted) return;
    Session? session = AppServices.traffic.buildSession(
      name: nameController.text,
      note: noteController.text,
      location: place,
    );
    if (session == null) {
      setState(() {
        saving = false;
        error = 'Nothing recorded yet.';
      });
      return;
    }
    try {
      await AppServices.sessions.add(uid, session);
      if (mounted) Navigator.pop(context, 'Session "${session.name}" saved.$extra');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = 'Could not save: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    var recorder = AppServices.traffic.recorder;
    Duration length = (recorder.lastAt ?? DateTime.now()).difference(recorder.startedAt ?? DateTime.now());

    return AlertDialog(
      title: const Text('Save session'),
      content: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${formatDuration(length)} of traffic, ${formatBytes((recorder.totalBits / 8).round())}. '
                  'Only the summary is saved, never packet contents.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              TextFormField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Name'),
                maxLength: Session.maxNameLength,
                validator: Session.validateName,
              ),
              TextFormField(
                controller: noteController,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
                maxLines: 2,
                maxLength: Session.maxNoteLength,
                validator: Session.validateNote,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: withLocation,
                onChanged: saving ? null : (value) => setState(() => withLocation = value),
                title: const Text('Tag with my location'),
                subtitle: const Text('Rounded to about 100 m'),
                secondary: const Icon(Icons.place_outlined),
              ),
              if (error != null)
                Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: saving ? null : save,
          child: saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save'),
        ),
      ],
    );
  }
}
