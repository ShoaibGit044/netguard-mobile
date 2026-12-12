import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/app_settings.dart';
import 'package:netguard/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a fresh install starts with the setup screen and the given setup', () async {
    SharedPreferences.setMockInitialValues({});
    AppSettings s = await SettingsService().load(fallbackSetup: RunSetup.laptopBrowser);
    expect(s.setupDone, isFalse);
    expect(s.setup, RunSetup.laptopBrowser);
    expect(s.theme, ThemeChoice.system);
  });

  test('save then load gives the same settings', () async {
    SharedPreferences.setMockInitialValues({});
    SettingsService service = SettingsService();
    AppSettings saved = const AppSettings(
      setupDone: true,
      setup: RunSetup.laptopWifi,
      remoteHost: '192.168.0.104',
      remotePort: 8765,
      remoteName: 'SHOAIB-PC',
      remoteAltHosts: ['192.168.137.1'],
      chartType: ChartType.stackedBar,
      intervalSec: 2,
      maxRows: 250,
      theme: ThemeChoice.dark,
    );
    await service.save(saved);
    AppSettings loaded = await service.load();
    expect(loaded.setupDone, isTrue);
    expect(loaded.remoteHost, '192.168.0.104');
    expect(loaded.remoteName, 'SHOAIB-PC');
    expect(loaded.remoteAltHosts, ['192.168.137.1']);
    expect(loaded.chartType, ChartType.stackedBar);
    expect(loaded.intervalSec, 2.0);
    expect(loaded.maxRows, 250);
    expect(loaded.theme, ThemeChoice.dark);
  });

  test('bad saved values fall back to defaults', () async {
    SharedPreferences.setMockInitialValues({
      'netguard_interval_sec': 3.3,
      'netguard_max_rows': 7,
      'netguard_theme': 'purple',
      'netguard_setup': 'moon',
    });
    AppSettings s = await SettingsService().load();
    expect(s.intervalSec, AppSettings.defaultInterval);
    expect(s.maxRows, 100);
    expect(s.theme, ThemeChoice.system);
    expect(s.setup, RunSetup.laptopWifi);
  });

  test('reset keeps the chosen setup but clears the rest', () async {
    SharedPreferences.setMockInitialValues({});
    SettingsService service = SettingsService();
    AppSettings current = const AppSettings(setupDone: true, setup: RunSetup.rootedPhone, maxRows: 250, theme: ThemeChoice.light);
    await service.save(current);
    AppSettings fresh = await service.reset(current);
    expect(fresh.setupDone, isTrue);
    expect(fresh.setup, RunSetup.rootedPhone);
    expect(fresh.maxRows, 100);
    expect(fresh.theme, ThemeChoice.system);
  });
}
