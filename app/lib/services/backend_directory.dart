import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_settings.dart';
import '../models/backend_record.dart';

// Version 2.3: finds the user's running backends in Firestore (users/{uid}/backends)
// and works out which addresses fit the chosen setup:
//
//   Laptop over Wi-Fi : each local address, only when this phone is on the same network,
//                       then the tunnel while it runs
//   Laptop browser    : 127.0.0.1 on this computer, then the tunnel while it runs
//   This phone        : nothing to suggest (the backend is on the phone itself)
//
// The screen then asks each address with GET /health and only offers the ones that answer.
class BackendDirectory {
  CollectionReference<Map<String, dynamic>> _backends(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('backends');

  // Live list of every saved record (fresh or not; plan() drops the old ones).
  Stream<List<BackendRecord>> watch(String uid) {
    return _backends(uid).snapshots().map((snapshot) => [
          for (QueryDocumentSnapshot<Map<String, dynamic>> doc in snapshot.docs)
            BackendRecord.fromMap(doc.id, doc.data(),
                lastSeen: (doc.data()['lastSeen'] as Timestamp?)?.toDate(),
                expireAt: (doc.data()['expireAt'] as Timestamp?)?.toDate()),
        ]);
  }

  // Cleans up after crashed backends: deletes this user's records whose expireAt has passed.
  // Errors are ignored; the record is simply tried again next time.
  Future<void> deleteExpired(String uid, List<BackendRecord> records, DateTime now) async {
    for (BackendRecord record in records) {
      if (!record.isExpired(now)) continue;
      try {
        await _backends(uid).doc(record.id).delete();
      } catch (error) {
        // offline or refused: harmless, the app ignores old records anyway
      }
    }
  }
}

enum RouteKind { thisComputer, local, tunnel }

enum RouteStatus { checking, ok, failed }

// One way to reach one backend, with the settings the app would save for it.
class BackendRoute {
  final RouteKind kind;
  final String address; // shown to the user
  final AppSettings settings;
  final RouteStatus status;
  final String? message; // why it failed

  const BackendRoute({
    required this.kind,
    required this.address,
    required this.settings,
    this.status = RouteStatus.checking,
    this.message,
  });

  BackendRoute withResult(RouteStatus status, String? message) =>
      BackendRoute(kind: kind, address: address, settings: settings, status: status, message: message);

  String get label {
    switch (kind) {
      case RouteKind.thisComputer:
        return 'This computer';
      case RouteKind.local:
        return 'Local network';
      case RouteKind.tunnel:
        return 'Tunnel';
    }
  }
}

// One backend and the routes worth trying, best first.
class BackendSuggestion {
  final String id; // the Firestore record id ('' = found only on 127.0.0.1)
  final String name;
  final bool simulated;
  final List<BackendRoute> routes;
  final List<String> notes; // e.g. "10.120.11.90 is on another network"

  const BackendSuggestion({
    required this.id,
    required this.name,
    this.simulated = false,
    required this.routes,
    this.notes = const [],
  });

  BackendSuggestion copyWith({List<BackendRoute>? routes, List<String>? notes, String? id, String? name}) =>
      BackendSuggestion(
        id: id ?? this.id,
        name: name ?? this.name,
        simulated: simulated,
        routes: routes ?? this.routes,
        notes: notes ?? this.notes,
      );

  // The first route that answered, in the order local -> tunnel.
  BackendRoute? get best {
    for (BackendRoute route in routes) {
      if (route.status == RouteStatus.ok) return route;
    }
    return null;
  }

  bool get stillChecking => routes.any((route) => route.status == RouteStatus.checking);
}

// Pure planning step (unit tested): which backends and addresses to try for [setup].
// [myIps] null = unknown (web). [base] is the current settings (interval, theme ... kept).
List<BackendSuggestion> planSuggestions({
  required RunSetup setup,
  required List<BackendRecord> records,
  required List<String>? myIps,
  required AppSettings base,
  required DateTime now,
}) {
  if (setup == RunSetup.rootedPhone) return const [];
  List<BackendSuggestion> result = [];
  if (setup == RunSetup.laptopBrowser) {
    // 127.0.0.1 is always worth asking; /health then tells which record it is.
    result.add(BackendSuggestion(id: '', name: 'This computer', routes: [
      BackendRoute(
        kind: RouteKind.thisComputer,
        address: '127.0.0.1:${AppSettings.defaultPort}',
        settings: base.copyWith(
            setup: RunSetup.laptopBrowser, localHost: '127.0.0.1', localPort: AppSettings.defaultPort),
      ),
    ]));
  }
  for (BackendRecord record in records) {
    if (!record.isFresh(now)) continue; // stopped or crashed
    List<BackendRoute> routes = [];
    List<String> notes = [];
    if (setup == RunSetup.laptopWifi && record.localEnabled) {
      List<String> allIps = [for (LanHost h in record.lanHosts) h.ip];
      for (LanHost host in record.lanHosts) {
        if (onSameNetwork(host, myIps) == false) {
          notes.add('${host.ip} is on another network than this device');
          continue;
        }
        routes.add(BackendRoute(
          kind: RouteKind.local,
          address: '${host.ip}:${record.port}',
          settings: base.copyWith(
            setup: RunSetup.laptopWifi,
            remoteHost: host.ip,
            remotePort: record.port,
            remoteName: record.name,
            remoteAltHosts: [for (String ip in allIps) if (ip != host.ip) ip],
            useSecureTunnel: false,
          ),
        ));
      }
    } else if (setup == RunSetup.laptopWifi && !record.localEnabled) {
      notes.add('Local network is switched off on this backend');
    }
    String? tunnelHost = record.tunnelHost;
    if (record.tunnelEnabled && tunnelHost != null) {
      routes.add(BackendRoute(
        kind: RouteKind.tunnel,
        address: tunnelHost,
        settings: base.copyWith(
          setup: RunSetup.laptopWifi,
          remoteHost: tunnelHost,
          setRemotePortToNull: true,
          remoteName: record.name,
          remoteAltHosts: const [],
          useSecureTunnel: true,
        ),
      ));
    } else if (record.tunnelEnabled) {
      notes.add('The tunnel is starting, its address follows in a few seconds');
    }
    result.add(BackendSuggestion(
        id: record.id, name: record.name, simulated: record.simulated, routes: routes, notes: notes));
  }
  return result;
}

// After /health on 127.0.0.1 named its record: put that route into the record's card
// (first, it is the fastest) and drop the separate "This computer" card.
List<BackendSuggestion> mergeThisComputer(List<BackendSuggestion> list, String backendId) {
  int pseudo = list.indexWhere((s) => s.id.isEmpty);
  int real = list.indexWhere((s) => s.id == backendId);
  if (pseudo < 0 || real < 0) return list;
  List<BackendSuggestion> copy = [...list];
  BackendSuggestion target = copy[real];
  copy[real] = target.copyWith(routes: [...copy[pseudo].routes, ...target.routes]);
  copy.removeAt(pseudo);
  return copy;
}
