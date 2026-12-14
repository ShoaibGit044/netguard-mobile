import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/app_settings.dart';
import '../models/backend_record.dart';
import '../models/capture_state.dart';
import '../models/ids.dart';
import '../models/snapshot.dart';
import '../utils/formatters.dart';
import '../utils/json_read.dart';

enum ConnectionStatus { connecting, connected, disconnected }

// Gives a fresh Firebase ID token (see AuthService.getIdToken).
typedef TokenProvider = Future<String?> Function({bool forceRefresh});

// Keeps one WebSocket open to the backend:
//   * sends the Firebase ID token with every connection
//   * reconnects after 2, 4, 8 ... up to 30 seconds
//   * treats a long silence as a dead link
//   * sends {"action": "set_interval", ...} when the interval changes
class ConnectionService {
  static const int maxRetrySeconds = 30;

  final StreamController<Snapshot> _snapshotController =
      StreamController<Snapshot>.broadcast();
  final StreamController<ConnectionStatus> _statusController =
      StreamController<ConnectionStatus>.broadcast();

  final StreamController<CaptureState> _captureController =
      StreamController<CaptureState>.broadcast();

  Stream<Snapshot> get snapshots => _snapshotController.stream;
  Stream<CaptureState> get captureStates => _captureController.stream;

  // Real or fake traffic ("real" / "simulate"). Sent on every hello and after a switch.
  final StreamController<String> _sourceController = StreamController<String>.broadcast();
  Stream<String> get sourceModes => _sourceController.stream;
  Stream<ConnectionStatus> get statuses => _statusController.stream;

  // Intrusion detection: the full alert list (answer to get_alerts) and short notes for the user.
  final StreamController<List<IdsAlert>> _alertListController = StreamController<List<IdsAlert>>.broadcast();
  Stream<List<IdsAlert>> get alertLists => _alertListController.stream;
  final StreamController<String> _idsNoteController = StreamController<String>.broadcast();
  Stream<String> get idsNotes => _idsNoteController.stream;

  // Version 2.3: the backend's Local network / Tunnel switches (null for older backends).
  final StreamController<BackendAccess?> _accessController = StreamController<BackendAccess?>.broadcast();
  Stream<BackendAccess?> get accessStates => _accessController.stream;
  BackendAccess? access;

  ConnectionStatus status = ConnectionStatus.disconnected;
  String? lastError; // why the last attempt failed
  String? backendSource; // "scapy", "procnet" or "simulate" (from the hello message)
  bool canSwitchSource = false; // older backends cannot switch between real and fake traffic
  String? sourceError; // why the last switch to real traffic failed (e.g. no Npcap)
  bool get isSimulated => backendSource == 'simulate';
  IdsCapabilities? idsCapabilities; // null: this backend has no intrusion detection
  CaptureState captureState = const CaptureState(); // capture on/off and filter, set by the backend

  AppSettings? _settings;
  TokenProvider? _tokenProvider;
  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _retryTimer;
  Timer? _watchdog;
  int _retrySeconds = 2;
  bool _forceTokenRefresh = false;
  bool _running = false;
  DateTime _lastMessageTime = DateTime.now();

  // Every connection attempt gets a number. A late answer from an old attempt
  // is ignored, so two connections can never run at the same time.
  int _generation = 0;

  void start(AppSettings settings, TokenProvider tokenProvider) {
    stop();
    _settings = settings;
    _tokenProvider = tokenProvider;
    _running = true;
    _retrySeconds = 2;
    _watchdog = Timer.periodic(const Duration(seconds: 1), (timer) => _checkSilence());
    _connect();
  }

  void stop() {
    _running = false;
    _generation++;
    _retryTimer?.cancel();
    _watchdog?.cancel();
    _closeChannel();
    _setStatus(ConnectionStatus.disconnected);
  }

  // Called when only the interval changed (no reconnect needed).
  void setInterval(double seconds) {
    AppSettings? current = _settings;
    if (current != null) _settings = current.copyWith(intervalSec: seconds);
    _send({'action': 'set_interval', 'interval_sec': seconds});
  }

  // Switches the capture on the backend on or off. The backend answers with
  // a capture_state message, so every connected app sees the same state.
  bool setCaptureEnabled(bool enabled) {
    return _send({'action': 'set_capture', 'enabled': enabled});
  }

  // Asks the backend to switch between real traffic ("real") and fake traffic
  // ("simulate"). It answers with a source message to every connected app.
  bool setSource(String mode) {
    return _send({'action': 'set_source', 'source': mode});
  }

  // Switches the backend's local network access or its tunnel on or off. Every
  // connected app gets the new state in an "access" message.
  bool setAccess({bool? local, bool? tunnel}) {
    return _send({
      'action': 'set_access',
      if (local != null) 'local': local,
      if (tunnel != null) 'tunnel': tunnel,
    });
  }

  // ---- intrusion detection ----
  bool requestAlerts() => _send({'action': 'get_alerts'});
  bool resetIdsBaseline() => _send({'action': 'reset_ids_baseline'});
  // kind: portscan | synflood | signature | arpspoof (the backend allows it only with fake traffic)
  bool simulateAttack(String kind) => _send({'action': 'simulate_attack', 'kind': kind});

  // Only packets that match are captured. Empty strings mean "any".
  bool setCaptureFilter({String src = '', String dst = '', String proto = ''}) {
    return _send({'action': 'set_filter', 'src': src, 'dst': dst, 'proto': proto});
  }

  // Returns false when the message could not be sent (not connected).
  bool _send(Map<String, dynamic> message) {
    if (status != ConnectionStatus.connected) return false;
    try {
      _channel?.sink.add(jsonEncode(message));
      return true;
    } catch (error) {
      lastError = 'Could not send: $error';
      return false;
    }
  }

  Future<void> _connect() async {
    AppSettings? settings = _settings;
    TokenProvider? tokenProvider = _tokenProvider;
    if (!_running || settings == null || tokenProvider == null) return;

    int myGeneration = ++_generation;
    _closeChannel();
    _setStatus(ConnectionStatus.connecting);

    try {
      String? token = await tokenProvider(forceRefresh: _forceTokenRefresh);
      if (myGeneration != _generation) return;
      if (token == null) {
        lastError = 'You are not signed in.';
        _scheduleRetry(myGeneration);
        return;
      }

      WebSocketChannel channel = WebSocketChannel.connect(settings.webSocketUri(token));
      _channel = channel;
      await channel.ready; // throws if the backend is unreachable or refuses the token
      if (myGeneration != _generation) {
        channel.sink.close();
        return;
      }

      _retrySeconds = 2;
      _forceTokenRefresh = false;
      lastError = null;
      _lastMessageTime = DateTime.now();
      _setStatus(ConnectionStatus.connected);
      // tell the backend the interval saved in Settings
      _send({'action': 'set_interval', 'interval_sec': settings.intervalSec});

      _subscription = channel.stream.listen(
        (message) => _handleMessage(message, myGeneration),
        onError: (error) {
          lastError = friendlyNetworkError(error);
          _scheduleRetry(myGeneration);
        },
        onDone: () => _scheduleRetry(myGeneration),
      );
    } catch (error) {
      if (myGeneration != _generation) return;
      lastError = friendlyNetworkError(error);
      _forceTokenRefresh = true; // the token may have expired, get a new one next time
      _scheduleRetry(myGeneration);
    }
  }

  // Lets unit tests feed a backend message without a real WebSocket.
  @visibleForTesting
  void handleMessageForTest(String message) => _handleMessage(message, _generation);

  void _handleMessage(dynamic message, int generation) {
    if (generation != _generation) return;
    _lastMessageTime = DateTime.now();
    try {
      Object? decoded = jsonDecode(message.toString());
      if (decoded is! Map<String, dynamic>) return;
      String type = readString(decoded['type']);
      if (type == 'snapshot') {
        _snapshotController.add(Snapshot.fromJson(decoded));
      } else if (type == 'hello') {
        backendSource = readString(decoded['source']);
        canSwitchSource = decoded['can_switch_source'] == true;
        idsCapabilities = IdsCapabilities.fromJson(decoded['ids_capabilities']);
        sourceError = null;
        if (idsCapabilities != null) requestAlerts(); // alerts from before this app connected
        _sourceController.add(isSimulated ? 'simulate' : 'real');
        _setCaptureState(CaptureState.fromJson(decoded['capture']));
        _setAccess(BackendAccess.fromJson(decoded['access']));
      } else if (type == 'access') {
        _setAccess(BackendAccess.fromJson(decoded));
      } else if (type == 'source') {
        Object? error = decoded['error'];
        if (error != null) {
          sourceError = error.toString(); // the switch failed, the old mode keeps running
        } else {
          sourceError = null;
          backendSource = readString(decoded['source']);
        }
        idsCapabilities = IdsCapabilities.fromJson(decoded['ids_capabilities']) ?? idsCapabilities;
        _sourceController.add(isSimulated ? 'simulate' : 'real');
      } else if (type == 'capture_state') {
        _setCaptureState(CaptureState.fromJson(decoded));
      } else if (type == 'alerts') {
        _alertListController.add(IdsAlert.listFromJson(decoded['alerts']));
      } else if (type == 'attack_sent') {
        _idsNoteController.add('Test attack sent (${readString(decoded['kind'])}). '
            'Its alert shows up in a moment, tagged Simulated.');
      } else if (type == 'ids_baseline_reset') {
        _idsNoteController.add('The IDS is learning normal traffic again.');
      } else if (type == 'error') {
        lastError = readString(decoded['message']);
        _idsNoteController.add(lastError!);
      }
    } catch (error) {
      // A broken message is ignored. The stream keeps running.
    }
  }

  void _setAccess(BackendAccess? value) {
    access = value;
    _accessController.add(value);
  }

  void _setCaptureState(CaptureState state) {
    captureState = state;
    _captureController.add(state);
  }

  void _checkSilence() {
    AppSettings? settings = _settings;
    if (!_running || settings == null || status != ConnectionStatus.connected) return;
    // the backend sends one message per interval, so allow three intervals plus a margin
    int limit = (settings.intervalSec * 3 + 3).ceil();
    if (DateTime.now().difference(_lastMessageTime).inSeconds >= limit) {
      lastError = 'No data for $limit seconds.';
      _scheduleRetry(_generation);
    }
  }

  void _scheduleRetry(int generation) {
    if (!_running || generation != _generation) return;
    if (_retryTimer != null && _retryTimer!.isActive) return;
    _closeChannel();
    _setStatus(ConnectionStatus.disconnected);

    _retryTimer = Timer(Duration(seconds: _retrySeconds), _connect);
    _retrySeconds = _retrySeconds * 2;
    if (_retrySeconds > maxRetrySeconds) _retrySeconds = maxRetrySeconds;
  }

  void _closeChannel() {
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  void _setStatus(ConnectionStatus newStatus) {
    if (status == newStatus) return;
    status = newStatus;
    _statusController.add(newStatus);
  }

  void dispose() {
    stop();
    _snapshotController.close();
    _statusController.close();
    _captureController.close();
    _sourceController.close();
    _alertListController.close();
    _idsNoteController.close();
    _accessController.close();
  }
}
