import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'firebase_options.dart';
import 'services/app_services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? startupError;
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  } catch (e) {
    startupError = 'Firebase could not start: $e\nRun "flutterfire configure" (see docs/firebase_setup.md).';
  }

  await AppServices.init();
  runApp(NetGuardApp(startupError: startupError));
}
