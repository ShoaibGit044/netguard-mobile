import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/app_user.dart';
import '../models/capture_state.dart';
import '../models/ids.dart';
import '../models/packet_filter.dart';
import '../models/packet_row.dart';
import '../models/session.dart';
import '../models/snapshot.dart';
import '../models/traffic_history.dart';
import 'app_services.dart';
import 'connection_service.dart';

// Owns the live data for every page: the WebSocket, the TrafficHistory, the
// capture on/off state and the packet filter. Pages listen to it and redraw.
// It starts when the signed-in screens appear and stops when they go away.
class TrafficController extends ChangeNotifier {
  TrafficHistory history = TrafficHistory();
  AppSettings settings = AppSettings.defaults;
  ConnectionStatus status = ConnectionStatus.disconnected;
  CaptureState capture = const CaptureState();
  bool isOwner = false;

  // The Wireshark-style filter of the packet table and what the user clicked.
  PacketFilter packetFilter = PacketFilter.empty;
  bool applyToCapture = true; // also tell the backend to capture only matching packets
  PacketRow? selectedPacket;

  // Adds up the traffic since connecting (or since Clear charts), for "Save session".
  final SessionRecorder recorder = SessionRecorder();

  bool _started = false;
  StreamSubscription<Snapshot>? _snapshotSub;
  StreamSubscription<ConnectionStatus>? _statusSub;
  StreamSubscription<CaptureState>? _captureSub;
  StreamSubscription<String>? _sourceSub;

  // Real or fake traffic, as the backend last reported it (null = not known yet).
  String? sourceMode;
  bool switchingSource = false; // a switch was asked for and the answer has not come yet

  // Intrusion detection: the latest state from the snapshots and the alerts, newest first.
  static const int maxAlerts = 200;
  IdsState? ids;
  List<IdsAlert> alerts = [];
  StreamSubscription<List<IdsAlert>>? _alertSub;

  bool get started => _started;

  void start() {
    if (_started) return;
    _started = true;
    settings = AppServices.settings.value;
    history = TrafficHistory(maxPacketRows: settings.maxRows);
    recorder.reset();
    status = ConnectionStatus.connecting;
    capture = const CaptureState();
    packetFilter = PacketFilter.empty;
    selectedPacket = null;

    _snapshotSub = AppServices.connection.snapshots.listen(_onSnapshot);
    _statusSub = AppServices.connection.statuses.listen((newStatus) {
      status = newStatus;
      notifyListeners();
    });
    _captureSub = AppServices.connection.captureStates.listen((state) {
      capture = state;
      notifyListeners();
    });
    sourceMode = null;
    switchingSource = false;
    _sourceSub = AppServices.connection.sourceModes.listen(_onSourceMode);
    ids = null;
    alerts = [];
    _alertSub = AppServices.connection.alertLists.listen(replaceAlerts);
    AppServices.settings.addListener(_onSettingsChanged);

    if (settings.hasAddress) {
      AppServices.connection.start(settings, AppServices.auth.getIdToken);
    } else {
      status = ConnectionStatus.disconnected; // not paired yet: nothing to connect to
    }
    _loadRole();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    AppServices.settings.removeListener(_onSettingsChanged);
    _snapshotSub?.cancel();
    _statusSub?.cancel();
    _captureSub?.cancel();
    _sourceSub?.cancel();
    _alertSub?.cancel();
    AppServices.connection.stop();
    isOwner = false;
  }

  Future<void> _loadRole() async {
    try {
      var user = AppServices.auth.currentUser;
      if (user == null) return;
      AppUser profile = await AppServices.users.getOrCreateProfile(user);
      isOwner = profile.isOwner;
      notifyListeners();
    } catch (e) {
      // No profile = no Owner button. Everything else still works.
    }
  }

  void _onSnapshot(Snapshot snapshot) {
    history.add(snapshot);
    recorder.add(snapshot, DateTime.now());
    ids = snapshot.ids;
    if (snapshot.ids != null) addAlerts(snapshot.ids!.newAlerts);
    notifyListeners();
  }

  // ---- intrusion detection ----

  // New alerts from a snapshot. An alert already in the list is not added twice.
  void addAlerts(List<IdsAlert> newAlerts) {
    if (newAlerts.isEmpty) return;
    Set<int> known = {for (IdsAlert a in alerts) a.id};
    List<IdsAlert> fresh = [
      for (IdsAlert a in newAlerts.reversed)
        if (!known.contains(a.id)) a,
    ];
    alerts = [...fresh, ...alerts];
    if (alerts.length > maxAlerts) alerts = alerts.sublist(0, maxAlerts);
  }

  // The answer to get_alerts: the backend's full list replaces ours (after a
  // reconnect the backend may have restarted and counts ids from 1 again).
  void replaceAlerts(List<IdsAlert> list) {
    alerts = [...list.reversed];
    if (alerts.length > maxAlerts) alerts = alerts.sublist(0, maxAlerts);
    notifyListeners();
  }

  // IP addresses that caused a high alert in the last 2 minutes (red ring on the map).
  Set<String> get recentHighAlertIps => highAlertIps(alerts, history.latest?.timestamp ?? 0);

  bool resetIdsBaseline() => AppServices.connection.resetIdsBaseline();
  bool simulateAttack(String kind) => AppServices.connection.simulateAttack(kind);

  // Runs every time Settings changes something.
  void _onSettingsChanged() {
    AppSettings old = settings;
    AppSettings now = AppServices.settings.value;
    settings = now;

    if (now.needsNewConnection(old)) {
      _clearAll(); // old numbers belong to the old source
      selectedPacket = null;
      sourceMode = null; // a new backend reports its own mode in its hello message
      if (now.hasAddress) {
        AppServices.connection.start(now, AppServices.auth.getIdToken);
      } else {
        AppServices.connection.stop();
      }
    } else if (now.intervalSec != old.intervalSec) {
      AppServices.connection.setInterval(now.intervalSec);
    }
    if (now.maxRows != old.maxRows) {
      history.maxPacketRows = now.maxRows;
      history.trimPacketFeed();
    }
    notifyListeners();
  }

  // ---- real or fake traffic ----

  void _onSourceMode(String mode) {
    switchingSource = false;
    if (sourceMode != null && sourceMode != mode) {
      // the charts must not mix fake numbers with real ones
      _clearAll();
      selectedPacket = null;
    }
    sourceMode = mode;
    notifyListeners();
  }

  // Asks the backend for real (fake == false) or fake traffic.
  // Returns false when the backend could not be reached.
  bool switchSource({required bool fake}) {
    bool sent = AppServices.connection.setSource(fake ? 'simulate' : 'real');
    if (sent) {
      switchingSource = true;
      notifyListeners();
    }
    return sent;
  }

  // ---- capture on / off ----

  // Returns false when the backend could not be reached.
  bool setCaptureEnabled(bool enabled) {
    bool sent = AppServices.connection.setCaptureEnabled(enabled);
    if (sent) {
      // show the change at once; the backend's capture_state message confirms it
      capture = CaptureState(enabled: enabled, src: capture.src, dst: capture.dst, proto: capture.proto);
      notifyListeners();
    }
    return sent;
  }

  // ---- packet filter ----

  // Applies the filter to the table. With [toCapture] the backend is told as well,
  // so from now on it only captures matching packets (the older numbers are
  // dropped, because they were not filtered). The time range only hides rows.
  // Returns a message when something could not be done, else null.
  String? applyPacketFilter(PacketFilter filter, {required bool toCapture}) {
    packetFilter = filter;
    applyToCapture = toCapture;
    String? message;

    if (toCapture) {
      bool sent = AppServices.connection.setCaptureFilter(
        src: filter.src.trim(),
        dst: filter.dst.trim(),
        proto: filter.proto,
      );
      if (sent) {
        _clearAll();
        selectedPacket = null;
      } else {
        message = 'Not connected: the filter only hides rows on this screen.';
      }
    } else if (capture.filterActive) {
      // the user wants a display filter only, so stop filtering the capture
      if (AppServices.connection.setCaptureFilter()) {
        _clearAll();
        selectedPacket = null;
      }
    }
    notifyListeners();
    return message;
  }

  void clearPacketFilter() {
    packetFilter = PacketFilter.empty;
    if (capture.filterActive && AppServices.connection.setCaptureFilter()) {
      _clearAll();
      selectedPacket = null;
    }
    notifyListeners();
  }

  // The rows of the packet table after the display filter.
  List<PacketRow> get filteredPackets {
    double nowTs = history.latest?.timestamp ?? 0;
    if (!packetFilter.isActive) return history.packetFeed;
    return [
      for (PacketRow row in history.packetFeed)
        if (packetFilter.matches(row, nowTs: nowTs)) row,
    ];
  }

  // Settings -> "Clear charts and tables": start counting again from now.
  void clearCharts() {
    _clearAll();
    selectedPacket = null;
    notifyListeners();
  }

  void _clearAll() {
    history.clear();
    recorder.reset();
  }

  // The session to save right now (null when nothing was received yet).
  Session? buildSession({required String name, required String note, SessionLocation? location}) {
    return recorder.toSession(
      name: name,
      note: note,
      setup: settings.setup.key,
      history: history,
      location: location,
    );
  }

  void selectPacket(PacketRow? row) {
    selectedPacket = row;
    notifyListeners();
  }
}

// The devices that caused a high alert within [seconds] of [nowTs] (backend clock):
// the source of each alert (anomalies have no address and mark nothing).
Set<String> highAlertIps(List<IdsAlert> alerts, double nowTs, {double seconds = 120}) {
  Set<String> result = {};
  for (IdsAlert alert in alerts) {
    if (!alert.isHigh || nowTs - alert.ts > seconds) continue;
    if (alert.src != null) result.add(alert.src!);
  }
  return result;
}
