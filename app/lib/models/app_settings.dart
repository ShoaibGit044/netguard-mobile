// The three ways NetGuard can run (see docs/setups.md).
//   rootedPhone   : backend in Termux and the app on the same Android phone -> 127.0.0.1
//   laptopWifi    : backend on a laptop, app on a phone over Wi-Fi           -> the laptop's IPv4
//   laptopBrowser : backend on a laptop, app in that laptop's browser       -> 127.0.0.1
enum RunSetup { rootedPhone, laptopWifi, laptopBrowser }

// How the breakdown chart is drawn.
enum ChartType { pie, stackedBar }

// Light, dark, or follow the phone.
enum ThemeChoice { system, light, dark }

extension RunSetupText on RunSetup {
  // Stored in shared_preferences and in saved sessions; never change these words.
  String get key {
    switch (this) {
      case RunSetup.rootedPhone:
        return 'rooted_phone';
      case RunSetup.laptopWifi:
        return 'laptop_wifi';
      case RunSetup.laptopBrowser:
        return 'laptop_browser';
    }
  }

  String get title {
    switch (this) {
      case RunSetup.rootedPhone:
        return 'This phone (rooted)';
      case RunSetup.laptopWifi:
        return 'Laptop over Wi-Fi';
      case RunSetup.laptopBrowser:
        return 'Laptop browser';
    }
  }

  // True when the backend runs on the same device as the app.
  bool get isLocal => this != RunSetup.laptopWifi;

  static RunSetup fromKey(String? key, RunSetup fallback) {
    for (RunSetup setup in RunSetup.values) {
      if (setup.key == key) return setup;
    }
    return fallback;
  }
}

// All options of the app. Saved with shared_preferences (SettingsService).
class AppSettings {
  static const double defaultInterval = 1.0;
  static const List<double> intervalChoices = [0.5, 1, 2, 5, 10];
  static const List<int> rowChoices = [50, 100, 250];
  static const int defaultPort = 8765;

  final bool setupDone; // false until the user picked a setup on the first screen
  final RunSetup setup;
  final String localHost; // setups 1 and 3
  final int localPort;
  final String remoteHost; // setup 2: the laptop's address (from the QR code)
  final int? remotePort; // null = no port (secure tunnel URL)
  final String remoteName; // the laptop's name from the QR code
  final List<String> remoteAltHosts; // other addresses of that laptop
  final bool useSecureTunnel;
  final ChartType chartType;
  final double intervalSec;
  final int maxRows;
  final ThemeChoice theme;

  const AppSettings({
    this.setupDone = false,
    this.setup = RunSetup.laptopWifi,
    this.localHost = '127.0.0.1',
    this.localPort = defaultPort,
    this.remoteHost = '',
    this.remotePort = defaultPort,
    this.remoteName = '',
    this.remoteAltHosts = const [],
    this.useSecureTunnel = false,
    this.chartType = ChartType.pie,
    this.intervalSec = defaultInterval,
    this.maxRows = 100,
    this.theme = ThemeChoice.system,
  });

  static const AppSettings defaults = AppSettings();

  // setRemotePortToNull is needed because "no port" is a real value here.
  AppSettings copyWith({
    bool? setupDone,
    RunSetup? setup,
    String? localHost,
    int? localPort,
    String? remoteHost,
    int? remotePort,
    bool setRemotePortToNull = false,
    String? remoteName,
    List<String>? remoteAltHosts,
    bool? useSecureTunnel,
    ChartType? chartType,
    double? intervalSec,
    int? maxRows,
    ThemeChoice? theme,
  }) {
    return AppSettings(
      setupDone: setupDone ?? this.setupDone,
      setup: setup ?? this.setup,
      localHost: localHost ?? this.localHost,
      localPort: localPort ?? this.localPort,
      remoteHost: remoteHost ?? this.remoteHost,
      remotePort: setRemotePortToNull ? null : (remotePort ?? this.remotePort),
      remoteName: remoteName ?? this.remoteName,
      remoteAltHosts: remoteAltHosts ?? this.remoteAltHosts,
      useSecureTunnel: useSecureTunnel ?? this.useSecureTunnel,
      chartType: chartType ?? this.chartType,
      intervalSec: intervalSec ?? this.intervalSec,
      maxRows: maxRows ?? this.maxRows,
      theme: theme ?? this.theme,
    );
  }

  // True when the app has an address it can try.
  bool get hasAddress => setup.isLocal || remoteHost.trim().isNotEmpty;

  // True when switching from [other] to this needs a new WebSocket connection.
  bool needsNewConnection(AppSettings other) =>
      webSocketUri('x') != other.webSocketUri('x');

  // Short text for badges: "Laptop over Wi-Fi - SHOAIB-PC" or "This phone (rooted)".
  String get sourceLabel {
    if (setup != RunSetup.laptopWifi) return setup.title;
    if (useSecureTunnel) return 'Laptop via tunnel';
    return remoteName.isEmpty ? setup.title : '${setup.title} - $remoteName';
  }

  // "127.0.0.1:8765" or "192.168.0.104:8765"
  String get addressLabel => _port == null ? _host : '$_host:$_port';

  String get _host => setup.isLocal ? localHost : remoteHost;
  int? get _port => setup.isLocal ? localPort : remotePort;
  bool get _secure => setup == RunSetup.laptopWifi && useSecureTunnel;

  // ws://127.0.0.1:8765/ws?token=...   or   wss://name.trycloudflare.com/ws?token=...
  Uri webSocketUri(String token) {
    return Uri(
      scheme: _secure ? 'wss' : 'ws',
      host: _host.trim(),
      port: _port,
      path: '/ws',
      queryParameters: {'token': token},
    );
  }

  // http://192.168.0.104:8765/health?token=...   (the Test Connection button)
  Uri healthUri(String token) {
    return Uri(
      scheme: _secure ? 'https' : 'http',
      host: _host.trim(),
      port: _port,
      path: '/health',
      queryParameters: {'token': token},
    );
  }
}
