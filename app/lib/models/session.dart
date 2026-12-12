import 'ids.dart';
import 'snapshot.dart';
import 'traffic_history.dart';

// A saved capture session: a short summary of what the backend saw between
// "start" (connecting or Clear charts) and "Save session". Stored in Firestore at
// users/{uid}/sessions/{id}. Only summaries are saved, never packet bytes.
// From the IDS only two numbers are saved (how many alerts, how many high), never the alerts.

class SessionLocation {
  final double lat;
  final double lng;
  final double accuracyM;

  const SessionLocation({required this.lat, required this.lng, required this.accuracyM});

  // Rounded to 3 decimals (about 100 m), which is enough for "home" or "university".
  factory SessionLocation.rounded(double lat, double lng, double accuracyM) {
    double r(double v) => (v * 1000).roundToDouble() / 1000;
    return SessionLocation(lat: r(lat), lng: r(lng), accuracyM: accuracyM.roundToDouble());
  }

  Map<String, dynamic> toMap() => {'lat': lat, 'lng': lng, 'accuracyM': accuracyM};

  static SessionLocation? fromMap(Object? data) {
    if (data is! Map) return null;
    Object? lat = data['lat'];
    Object? lng = data['lng'];
    if (lat is! num || lng is! num) return null;
    Object? acc = data['accuracyM'];
    return SessionLocation(lat: lat.toDouble(), lng: lng.toDouble(), accuracyM: acc is num ? acc.toDouble() : 0);
  }

  String get label => '${lat.toStringAsFixed(3)}, ${lng.toStringAsFixed(3)}';
}

class SessionTalker {
  final String ip;
  final String role;
  final int bytesIn;
  final int bytesOut;
  final int packets;

  const SessionTalker({required this.ip, required this.role, required this.bytesIn, required this.bytesOut, required this.packets});

  int get bytes => bytesIn + bytesOut;

  Map<String, dynamic> toMap() => {'ip': ip, 'role': role, 'bytesIn': bytesIn, 'bytesOut': bytesOut, 'packets': packets};

  static SessionTalker fromMap(Map<dynamic, dynamic> m) => SessionTalker(
        ip: m['ip'] is String ? m['ip'] as String : '',
        role: m['role'] is String ? m['role'] as String : 'remote',
        bytesIn: _int(m['bytesIn']),
        bytesOut: _int(m['bytesOut']),
        packets: _int(m['packets']),
      );
}

class Session {
  static const int maxNameLength = 60;
  static const int maxNoteLength = 500;
  static const int maxTalkers = 5;
  static const List<String> setups = ['rooted_phone', 'laptop_wifi', 'laptop_browser'];

  final String id; // Firestore document id ('' before it is saved)
  final String name;
  final String note;
  final String setup; // one of [setups]
  final DateTime startedAt;
  final DateTime endedAt;
  final int totalBytes;
  final int totalPackets;
  final double avgKbps;
  final double peakKbps;
  final int deviceCount;
  final Map<String, int> protocolBytes; // "HTTPS" -> bytes
  final List<SessionTalker> topTalkers;
  final SessionLocation? location;
  final int? alertCount; // IDS alerts during the session; null = older backend or older session
  final int? highAlertCount; // of which severity high

  const Session({
    this.id = '',
    required this.name,
    this.note = '',
    required this.setup,
    required this.startedAt,
    required this.endedAt,
    required this.totalBytes,
    required this.totalPackets,
    required this.avgKbps,
    required this.peakKbps,
    required this.deviceCount,
    required this.protocolBytes,
    required this.topTalkers,
    this.location,
    this.alertCount,
    this.highAlertCount,
  });

  Duration get duration => endedAt.difference(startedAt);

  // The fields written to Firestore (dates are added by the repository as Timestamps).
  Map<String, dynamic> toMap() => {
        'name': name,
        'note': note,
        'setup': setup,
        'durationSec': duration.inSeconds,
        'totalBytes': totalBytes,
        'totalPackets': totalPackets,
        'avgKbps': avgKbps,
        'peakKbps': peakKbps,
        'deviceCount': deviceCount,
        'protocols': protocolBytes,
        'topTalkers': [for (SessionTalker t in topTalkers) t.toMap()],
        'location': location?.toMap(),
        // only when the backend has an IDS (the rules allow both fields to be missing)
        if (alertCount != null) 'alertCount': alertCount,
        if (alertCount != null) 'highAlertCount': highAlertCount ?? 0,
      };

  // [startedAt]/[endedAt] come from Firestore Timestamps, converted by the repository.
  static Session fromMap(String id, Map<String, dynamic> m, {required DateTime startedAt, required DateTime endedAt}) {
    Object? protocols = m['protocols'];
    Object? talkers = m['topTalkers'];
    return Session(
      id: id,
      name: m['name'] is String ? m['name'] as String : 'Session',
      note: m['note'] is String ? m['note'] as String : '',
      setup: m['setup'] is String ? m['setup'] as String : 'laptop_wifi',
      startedAt: startedAt,
      endedAt: endedAt,
      totalBytes: _int(m['totalBytes']),
      totalPackets: _int(m['totalPackets']),
      avgKbps: _double(m['avgKbps']),
      peakKbps: _double(m['peakKbps']),
      deviceCount: _int(m['deviceCount']),
      protocolBytes: protocols is Map ? {for (var e in protocols.entries) e.key.toString(): _int(e.value)} : {},
      topTalkers: talkers is List ? [for (var t in talkers) if (t is Map) SessionTalker.fromMap(t)] : [],
      location: SessionLocation.fromMap(m['location']),
      alertCount: m['alertCount'] is num ? _int(m['alertCount']) : null,
      highAlertCount: m['highAlertCount'] is num ? _int(m['highAlertCount']) : null,
    );
  }

  // Name checks for the Save and Rename dialogs (null = fine).
  static String? validateName(String? value) {
    String text = (value ?? '').trim();
    if (text.isEmpty) return 'Give the session a name';
    if (text.length > maxNameLength) return 'At most $maxNameLength characters';
    return null;
  }

  static String? validateNote(String? value) {
    if ((value ?? '').length > maxNoteLength) return 'At most $maxNoteLength characters';
    return null;
  }
}

// Adds up every snapshot since the last reset, so a session can be saved at any time.
class SessionRecorder {
  DateTime? startedAt;
  DateTime? lastAt;
  double totalBits = 0;
  double totalPacketsExact = 0;
  double peakKbps = 0;
  int snapshotCount = 0;
  final Map<String, int> protocolBytes = {};
  int? alertCount; // stays null while no snapshot had an ids object
  int highAlertCount = 0;

  bool get isEmpty => snapshotCount == 0;

  void reset() {
    startedAt = null;
    lastAt = null;
    totalBits = 0;
    totalPacketsExact = 0;
    peakKbps = 0;
    snapshotCount = 0;
    protocolBytes.clear();
    alertCount = null;
    highAlertCount = 0;
  }

  void add(Snapshot snapshot, DateTime now) {
    startedAt ??= now;
    lastAt = now;
    snapshotCount++;
    // kbps = kilobits per second, measured over the interval
    totalBits += snapshot.totalKbps * 1000 * snapshot.intervalSec;
    totalPacketsExact += snapshot.packetsPerSec * snapshot.intervalSec;
    if (snapshot.totalKbps > peakKbps) peakKbps = snapshot.totalKbps;
    snapshot.byProtocol.forEach((name, stat) {
      protocolBytes[name] = (protocolBytes[name] ?? 0) + stat.bytes;
    });
    IdsState? ids = snapshot.ids;
    if (ids != null && ids.enabled) {
      alertCount = (alertCount ?? 0) + ids.newAlerts.length;
      highAlertCount += ids.newAlerts.where((a) => a.isHigh).length;
    }
  }

  // Builds the session to save. Returns null when nothing was recorded yet.
  Session? toSession({required String name, required String note, required String setup,
      required TrafficHistory history, SessionLocation? location}) {
    DateTime? start = startedAt;
    DateTime? end = lastAt;
    if (start == null || end == null || isEmpty) return null;
    double seconds = end.difference(start).inMilliseconds / 1000;
    List<TalkerRow> top = history.talkerRows(sort: TalkerSort.dataTotal);
    return Session(
      name: name.trim(),
      note: note.trim(),
      setup: setup,
      startedAt: start,
      endedAt: end,
      totalBytes: (totalBits / 8).round(),
      totalPackets: totalPacketsExact.round(),
      avgKbps: seconds > 0 ? _round1(totalBits / 1000 / seconds) : _round1(peakKbps),
      peakKbps: _round1(peakKbps),
      deviceCount: history.endpoints.length,
      protocolBytes: Map<String, int>.from(protocolBytes),
      topTalkers: [
        for (TalkerRow r in top.take(Session.maxTalkers))
          SessionTalker(ip: r.ip, role: r.role, bytesIn: r.bytesIn, bytesOut: r.bytesOut, packets: r.packetsTotal),
      ],
      location: location,
      alertCount: alertCount,
      highAlertCount: alertCount == null ? null : highAlertCount,
    );
  }
}

int _int(Object? v) => v is num ? v.toInt() : 0;
double _double(Object? v) => v is num ? v.toDouble() : 0;
double _round1(double v) => (v * 10).roundToDouble() / 10;
