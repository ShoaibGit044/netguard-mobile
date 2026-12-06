import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';

// All shared_preferences code for the settings lives here
// (Lecture 13: screens never touch the plugin directly).
class SettingsService {
  static const String setupDoneKey = 'netguard_setup_done';
  static const String setupKey = 'netguard_setup';
  static const String localHostKey = 'netguard_local_host';
  static const String localPortKey = 'netguard_local_port';
  static const String remoteHostKey = 'netguard_remote_host';
  static const String remotePortKey = 'netguard_remote_port'; // 0 means "no port"
  static const String remoteNameKey = 'netguard_remote_name';
  static const String remoteAltKey = 'netguard_remote_alt';
  static const String secureTunnelKey = 'netguard_secure_tunnel';
  static const String chartTypeKey = 'netguard_chart_type';
  static const String intervalKey = 'netguard_interval_sec';
  static const String maxRowsKey = 'netguard_max_rows';
  static const String themeKey = 'netguard_theme';

  static const List<String> allKeys = [
    setupDoneKey, setupKey, localHostKey, localPortKey, remoteHostKey, remotePortKey,
    remoteNameKey, remoteAltKey, secureTunnelKey, chartTypeKey, intervalKey, maxRowsKey, themeKey,
  ];

  // [fallbackSetup] is the setup a fresh install starts with (browser on the web).
  Future<AppSettings> load({RunSetup fallbackSetup = RunSetup.laptopWifi}) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    AppSettings d = AppSettings.defaults;

    int remotePortValue = prefs.getInt(remotePortKey) ?? (d.remotePort ?? 0);
    double interval = prefs.getDouble(intervalKey) ?? d.intervalSec;
    int rows = prefs.getInt(maxRowsKey) ?? d.maxRows;
    String alt = prefs.getString(remoteAltKey) ?? '';

    return AppSettings(
      setupDone: prefs.getBool(setupDoneKey) ?? false,
      setup: RunSetupText.fromKey(prefs.getString(setupKey), fallbackSetup),
      localHost: prefs.getString(localHostKey) ?? d.localHost,
      localPort: prefs.getInt(localPortKey) ?? d.localPort,
      remoteHost: prefs.getString(remoteHostKey) ?? d.remoteHost,
      remotePort: remotePortValue == 0 ? null : remotePortValue,
      remoteName: prefs.getString(remoteNameKey) ?? '',
      remoteAltHosts: [for (String part in alt.split(',')) if (part.isNotEmpty) part],
      useSecureTunnel: prefs.getBool(secureTunnelKey) ?? d.useSecureTunnel,
      chartType: prefs.getString(chartTypeKey) == 'stacked_bar' ? ChartType.stackedBar : ChartType.pie,
      // a bad saved value falls back to the default
      intervalSec: AppSettings.intervalChoices.contains(interval) ? interval : d.intervalSec,
      maxRows: AppSettings.rowChoices.contains(rows) ? rows : d.maxRows,
      theme: _themeFrom(prefs.getString(themeKey)),
    );
  }

  Future<void> save(AppSettings s) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(setupDoneKey, s.setupDone);
    await prefs.setString(setupKey, s.setup.key);
    await prefs.setString(localHostKey, s.localHost);
    await prefs.setInt(localPortKey, s.localPort);
    await prefs.setString(remoteHostKey, s.remoteHost);
    await prefs.setInt(remotePortKey, s.remotePort ?? 0);
    await prefs.setString(remoteNameKey, s.remoteName);
    await prefs.setString(remoteAltKey, s.remoteAltHosts.join(','));
    await prefs.setBool(secureTunnelKey, s.useSecureTunnel);
    await prefs.setString(chartTypeKey, s.chartType == ChartType.stackedBar ? 'stacked_bar' : 'pie');
    await prefs.setDouble(intervalKey, s.intervalSec);
    await prefs.setInt(maxRowsKey, s.maxRows);
    await prefs.setString(themeKey, s.theme.name);
  }

  // "Reset to Defaults": removes only NetGuard's own keys, but keeps the chosen setup.
  Future<AppSettings> reset(AppSettings current) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    for (String key in allKeys) {
      await prefs.remove(key);
    }
    AppSettings fresh = AppSettings.defaults.copyWith(setupDone: current.setupDone, setup: current.setup);
    await save(fresh);
    return fresh;
  }

  static ThemeChoice _themeFrom(String? name) {
    for (ThemeChoice choice in ThemeChoice.values) {
      if (choice.name == name) return choice;
    }
    return ThemeChoice.system;
  }
}
