import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/app_user.dart';
import '../models/capture_state.dart';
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
    notifyListeners();
  }

  // Runs every time Settings changes something.
  void _onSettingsChanged() {
    AppSettings old = settings;
    AppSettings now = AppServices.settings.value;
    settings = now;

    if (now.needsNewConnection(old)) {
      _clearAll(); // old numbers belong to the old source
      selectedPacket = null;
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
