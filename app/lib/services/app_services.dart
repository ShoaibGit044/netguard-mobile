import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import 'auth_service.dart';
import 'backend_directory.dart';
import 'device_type_store.dart';
import 'traffic_controller.dart';
import 'connection_service.dart';
import 'health_service.dart';
import 'ip_info_service.dart';
import 'location_service.dart';
import 'session_repository.dart';
import 'settings_service.dart';
import 'user_repository.dart';

// One shared copy of each service, so every screen uses the same ones.
class AppServices {
  static final SettingsService settingsService = SettingsService();
  static final AuthService auth = AuthService();
  static final UserRepository users = UserRepository();
  static final ConnectionService connection = ConnectionService();
  static final HealthService health = HealthService();
  static final BackendDirectory backends = BackendDirectory();
  static final DeviceTypeStore deviceTypeStore = DeviceTypeStore();
  static final SessionRepository sessions = SessionRepository();
  static final IpInfoService ipInfo = IpInfoService();
  static final LocationService location = LocationService();

  // The live data shared by every page (starts when the signed-in screens open).
  static final TrafficController traffic = TrafficController();

  // The current settings. Screens listen to this and update when it changes.
  static final ValueNotifier<AppSettings> settings = ValueNotifier<AppSettings>(AppSettings.defaults);

  // Called once from main() before the app starts.
  static Future<void> init() async {
    // On the web the app runs in the laptop's browser (setup 3) unless the user picks another.
    settings.value = await settingsService.load(
        fallbackSetup: kIsWeb ? RunSetup.laptopBrowser : RunSetup.laptopWifi);
    await deviceTypeStore.load();
  }

  // Changes the settings in memory and saves them to the phone.
  static Future<void> updateSettings(AppSettings newSettings) async {
    settings.value = newSettings;
    await settingsService.save(newSettings);
  }

  static Future<void> resetSettings() async {
    settings.value = await settingsService.reset(settings.value);
  }
}
