import 'endpoint.dart';
import 'packet_row.dart';
import 'snapshot.dart';

// ---- small result classes used by the widgets ----

class ThroughputPoint {
  final double kbps;
  final double packetsPerSec;

  const ThroughputPoint({required this.kbps, required this.packetsPerSec});
}

class BreakdownItem {
  final String label;
  final int value;

  const BreakdownItem({required this.label, required this.value});
}

// Data for the stacked bar chart: one column per recent interval,
// one coloured segment per protocol (or device).
class StackedBreakdown {
  final List<String> series; // names, biggest first ("Others" last)
  final List<List<int>> columns; // columns[column][seriesIndex], oldest column first

  const StackedBreakdown({required this.series, required this.columns});
}

// Who sent how much to whom: a square table, rows = From, columns = To.
class TrafficMatrix {
  final List<String> labels; // one IP per row and per column (same order)
  final List<List<double>> cells; // cells[from][to]
  final double maxValue;
  final String unit; // 'KB', or 'links' when the backend sends no byte counts

  const TrafficMatrix({
    required this.labels,
    required this.cells,
    required this.maxValue,
    required this.unit,
  });
}

class TopologyNode {
  final String ip;
  final String role; // gateway, local or remote
  final bool active; // sent or received traffic in the latest interval
  final int totalBytes;
  final String deviceType; // router, phone, computer, server ... (a guess, see device_types.dart)
  final String name; // e.g. "Google DNS", may be empty
  final String? mac;

  const TopologyNode({
    required this.ip,
    required this.role,
    required this.active,
    required this.totalBytes,
    this.deviceType = 'device',
    this.name = '',
    this.mac,
  });
}

class TopologyEdge {
  final String a;
  final String b;
  final int weight; // bytes (at least 1 so the line is still drawn)

  const TopologyEdge({required this.a, required this.b, required this.weight});
}

class Topology {
  final List<TopologyNode> nodes;
  final List<TopologyEdge> edges;

  const Topology({required this.nodes, required this.edges});
}

// Which column the Top Talkers table is sorted by.
enum TalkerSort { device, role, dataTotal, dataIn, dataOut, packetsTotal, packetsIn, packetsOut }

// One line of the Top Talkers table: data (bytes) and packet counts, split into in and out.
// "in" = received by the device, "out" = sent by the device.
class TalkerRow {
  final String ip;
  final String role;
  final String deviceType;
  final String name;
  final int bytesTotal;
  final int bytesIn;
  final int bytesOut;
  final int packetsTotal;
  final int packetsIn;
  final int packetsOut;

  const TalkerRow({
    required this.ip,
    required this.role,
    required this.deviceType,
    required this.name,
    required this.bytesTotal,
    required this.bytesIn,
    required this.bytesOut,
    required this.packetsTotal,
    required this.packetsIn,
    required this.packetsOut,
  });

  int valueOf(TalkerSort sort) {
    switch (sort) {
      case TalkerSort.dataTotal:
        return bytesTotal;
      case TalkerSort.dataIn:
        return bytesIn;
      case TalkerSort.dataOut:
        return bytesOut;
      case TalkerSort.packetsTotal:
        return packetsTotal;
      case TalkerSort.packetsIn:
        return packetsIn;
      case TalkerSort.packetsOut:
        return packetsOut;
      default:
        return 0;
    }
  }
}

// ---- the history itself ----

// Keeps the recent snapshots and prepares the data each visualization needs.
// It has no Flutter code in it, so it can be tested on its own.
class TrafficHistory {
  static const int windowSize = 60; // snapshots used by the charts
  static const int matrixIntervals = 10; // snapshots added together in the matrix
  static const int topologyNodesPerGroup = 8;
  static const int topologyEdgeWindow = 5; // snapshots whose links are combined

  int maxPacketRows;

  final List<Snapshot> window = [];
  final List<PacketRow> packetFeed = []; // newest first
  final Map<String, Endpoint> endpoints = {};
  String? gateway;
  Snapshot? latest;

  TrafficHistory({this.maxPacketRows = 100});

  void add(Snapshot snapshot) {
    latest = snapshot;
    window.add(snapshot);
    if (window.length > windowSize) window.removeAt(0);

    gateway = snapshot.gateway ?? gateway;
    for (Endpoint endpoint in snapshot.endpoints) {
      endpoints[endpoint.ip] = endpoint;
    }

    packetFeed.insertAll(0, snapshot.packets.reversed);
    trimPacketFeed();
  }

  void trimPacketFeed() {
    if (packetFeed.length > maxPacketRows) {
      packetFeed.removeRange(maxPacketRows, packetFeed.length);
    }
  }

  void clear() {
    window.clear();
    packetFeed.clear();
    endpoints.clear();
    gateway = null;
    latest = null;
  }

  // True if the backend sends real byte counts. The /proc/net fallback does not,
  // and then charts count packets instead.
  bool get hasByteData {
    for (Snapshot snapshot in window) {
      for (ProtocolStat stat in snapshot.byProtocol.values) {
        if (stat.bytes > 0) return true;
      }
    }
    return false;
  }

  String get unitLabel => hasByteData ? 'bytes' : 'packets';

  List<ThroughputPoint> get points {
    return [
      for (Snapshot s in window)
        ThroughputPoint(kbps: s.totalKbps, packetsPerSec: s.packetsPerSec),
    ];
  }

  // Traffic per protocol over the whole window, biggest first.
  List<BreakdownItem> protocolBreakdown() {
    bool useBytes = hasByteData;
    Map<String, int> totals = {};
    for (Snapshot snapshot in window) {
      snapshot.byProtocol.forEach((name, stat) {
        totals[name] = (totals[name] ?? 0) + (useBytes ? stat.bytes : stat.packets);
      });
    }
    return _sorted(totals);
  }

  // Traffic per device over the whole window. The biggest [top] stay separate,
  // the rest are added together as "Others".
  List<BreakdownItem> deviceBreakdown({int top = 5}) {
    bool useBytes = hasByteData;
    Map<String, int> totals = {};
    for (Snapshot snapshot in window) {
      for (Endpoint endpoint in snapshot.endpoints) {
        totals[endpoint.ip] =
            (totals[endpoint.ip] ?? 0) + (useBytes ? endpoint.bytes : endpoint.packets);
      }
    }
    List<BreakdownItem> all = _sorted(totals);
    if (all.length <= top) return all;
    int others = 0;
    for (BreakdownItem item in all.sublist(top)) {
      others += item.value;
    }
    return [...all.sublist(0, top), BreakdownItem(label: 'Others', value: others)];
  }

  List<BreakdownItem> _sorted(Map<String, int> totals) {
    List<BreakdownItem> items = [
      for (MapEntry<String, int> e in totals.entries)
        if (e.value > 0) BreakdownItem(label: e.key, value: e.value),
    ];
    items.sort((a, b) => b.value.compareTo(a.value));
    return items;
  }

  // Ranked by total bytes, then total packets.
  List<Endpoint> topTalkers({int limit = 10}) {
    List<Endpoint> list = endpoints.values.toList();
    list.sort((a, b) {
      int byBytes = b.totalBytes.compareTo(a.totalBytes);
      if (byBytes != 0) return byBytes;
      return b.totalPackets.compareTo(a.totalPackets);
    });
    return list.take(limit).toList();
  }

  // The stacked bar chart: the last [columnsWanted] intervals side by side.
  // The biggest [topSeries] protocols (or devices) get their own colour,
  // everything else is added together as "Others".
  StackedBreakdown stackedBreakdown({
    required bool byDevice,
    int columnsWanted = 12,
    int topSeries = 5,
  }) {
    bool useBytes = hasByteData;
    List<Snapshot> recent = window.length > columnsWanted
        ? window.sublist(window.length - columnsWanted)
        : List<Snapshot>.from(window);

    // value of every series in every column
    List<Map<String, int>> perColumn = [];
    Map<String, int> totals = {};
    for (Snapshot snapshot in recent) {
      Map<String, int> values = {};
      if (byDevice) {
        for (Endpoint e in snapshot.endpoints) {
          values[e.ip] = useBytes ? e.bytes : e.packets;
        }
      } else {
        snapshot.byProtocol.forEach((name, stat) {
          values[name] = useBytes ? stat.bytes : stat.packets;
        });
      }
      values.forEach((name, value) => totals[name] = (totals[name] ?? 0) + value);
      perColumn.add(values);
    }

    List<String> ranked = [for (BreakdownItem item in _sorted(totals)) item.label];
    List<String> series = ranked.take(topSeries).toList();
    bool hasOthers = ranked.length > topSeries;
    if (hasOthers) series.add('Others');

    List<List<int>> columns = [];
    for (int i = 0; i < columnsWanted - recent.length; i++) {
      columns.add(List<int>.filled(series.length, 0)); // empty columns on the left
    }
    for (Map<String, int> values in perColumn) {
      List<int> column = List<int>.filled(series.length, 0);
      values.forEach((name, value) {
        int index = series.indexOf(name);
        if (index >= 0) {
          column[index] += value;
        } else if (hasOthers) {
          column[series.length - 1] += value;
        }
      });
      columns.add(column);
    }
    return StackedBreakdown(series: series, columns: columns);
  }

  // The rows of the Top Talkers table.
  //   now = false: running totals since the backend started
  //   now = true : only the latest interval
  // role is "all", "gateway", "local" or "remote"; query matches part of the IP or name.
  List<TalkerRow> talkerRows({
    bool now = false,
    TalkerSort sort = TalkerSort.dataTotal,
    bool ascending = false,
    String role = 'all',
    String query = '',
  }) {
    Map<String, Endpoint> latestByIp = {};
    Snapshot? last = latest;
    if (last != null) {
      for (Endpoint e in last.endpoints) {
        latestByIp[e.ip] = e;
      }
    }

    String q = query.trim().toLowerCase();
    List<TalkerRow> rows = [];
    for (Endpoint e in endpoints.values) {
      if (role != 'all' && e.role != role) continue;
      if (q.isNotEmpty && !e.ip.toLowerCase().contains(q) && !e.name.toLowerCase().contains(q)) {
        continue;
      }
      if (now) {
        Endpoint? current = latestByIp[e.ip];
        rows.add(TalkerRow(
          ip: e.ip, role: e.role, deviceType: e.deviceType, name: e.name,
          bytesTotal: current?.bytes ?? 0,
          bytesIn: current?.bytesIn ?? 0,
          bytesOut: current?.bytesOut ?? 0,
          packetsTotal: current?.packets ?? 0,
          packetsIn: current?.packetsIn ?? 0,
          packetsOut: current?.packetsOut ?? 0,
        ));
      } else {
        rows.add(TalkerRow(
          ip: e.ip, role: e.role, deviceType: e.deviceType, name: e.name,
          bytesTotal: e.totalBytes,
          bytesIn: e.totalBytesIn,
          bytesOut: e.totalBytesOut,
          packetsTotal: e.totalPackets,
          packetsIn: e.totalPacketsIn,
          packetsOut: e.totalPacketsOut,
        ));
      }
    }

    int Function(TalkerRow, TalkerRow) compare;
    if (sort == TalkerSort.device) {
      compare = (a, b) => a.ip.compareTo(b.ip);
    } else if (sort == TalkerSort.role) {
      compare = (a, b) => a.role.compareTo(b.role);
    } else {
      compare = (a, b) => a.valueOf(sort).compareTo(b.valueOf(sort));
    }
    rows.sort((a, b) {
      int result = compare(a, b);
      if (result == 0) result = a.ip.compareTo(b.ip); // stable order for equal values
      return ascending ? result : -result;
    });
    return rows;
  }

  // Finds a packet of the live feed by its number (null if it already scrolled out).
  PacketRow? findPacket(int no) {
    for (PacketRow row in packetFeed) {
      if (row.no == no) return row;
    }
    return null;
  }

  // Adjacency matrix: how much traffic went from each device (row) to each
  // device (column) in the last [matrixIntervals] snapshots. Only the [size]
  // busiest devices are shown. The diagonal is always 0.
  TrafficMatrix trafficMatrix({int size = 6}) {
    int start = window.length > matrixIntervals ? window.length - matrixIntervals : 0;
    List<Snapshot> recent = window.sublist(start);

    bool anyBytes = false;
    for (Snapshot snapshot in recent) {
      for (Link link in snapshot.links) {
        if (link.bytes > 0) anyBytes = true;
      }
    }

    Map<String, Map<String, int>> pairs = {}; // from -> to -> amount
    Map<String, int> totals = {};
    for (Snapshot snapshot in recent) {
      for (Link link in snapshot.links) {
        if (link.src == link.dst) continue;
        int amount = anyBytes ? link.bytes : 1;
        Map<String, int> row = pairs.putIfAbsent(link.src, () => {});
        row[link.dst] = (row[link.dst] ?? 0) + amount;
        totals[link.src] = (totals[link.src] ?? 0) + amount;
        totals[link.dst] = (totals[link.dst] ?? 0) + amount;
      }
    }

    // Pick the devices from the heaviest links first, so the matrix always shows
    // real traffic between its rows and columns. (Taking only the N busiest devices
    // could pick N hosts that never talk to each other and leave every cell empty.)
    List<MapEntry<String, int>> rankedPairs = [
      for (MapEntry<String, Map<String, int>> row in pairs.entries)
        for (MapEntry<String, int> cell in row.value.entries)
          if (cell.value > 0) MapEntry('${row.key}\n${cell.key}', cell.value),
    ]..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    Set<String> chosen = {};
    for (MapEntry<String, int> pair in rankedPairs) {
      if (chosen.length >= size) break;
      List<String> ends = pair.key.split('\n');
      if (chosen.length + ends.where((e) => !chosen.contains(e)).length > size) continue;
      chosen.addAll(ends);
    }
    List<String> labels = [
      for (BreakdownItem item in _sorted(totals))
        if (chosen.contains(item.label)) item.label,
    ];
    double divisor = anyBytes ? 1000 : 1; // bytes -> KB
    List<List<double>> cells = [];
    double maxValue = 0;
    for (String from in labels) {
      List<double> line = [];
      for (String to in labels) {
        double value = (pairs[from]?[to] ?? 0) / divisor;
        line.add(value);
        if (value > maxValue) maxValue = value;
      }
      cells.add(line);
    }
    return TrafficMatrix(
      labels: labels,
      cells: cells,
      maxValue: maxValue,
      unit: anyBytes ? 'KB' : 'links',
    );
  }

  // Nodes: the gateway, the busiest local devices and the busiest remote servers.
  // Edges: who talked to whom in the last few intervals. A local device and a
  // remote server are joined through the gateway when it is known.
  Topology topology() {
    List<Endpoint> all = endpoints.values.toList();
    all.sort((a, b) => b.totalBytes != a.totalBytes
        ? b.totalBytes.compareTo(a.totalBytes)
        : b.totalPackets.compareTo(a.totalPackets));

    Set<String> activeNow = {};
    Snapshot? last = latest;
    if (last != null) {
      for (Endpoint e in last.endpoints) {
        if (e.bytes > 0 || e.packets > 0) activeNow.add(e.ip);
      }
    }

    List<TopologyNode> nodes = [];
    int locals = 0;
    int remotes = 0;
    for (Endpoint e in all) {
      bool isGateway = e.ip == gateway || e.role == 'gateway';
      if (isGateway) {
        nodes.add(_node(e, 'gateway', activeNow));
      } else if (e.role == 'local' && locals < topologyNodesPerGroup) {
        nodes.add(_node(e, 'local', activeNow));
        locals++;
      } else if (e.role == 'remote' && remotes < topologyNodesPerGroup) {
        nodes.add(_node(e, 'remote', activeNow));
        remotes++;
      }
    }
    Map<String, String> roleOf = {for (TopologyNode n in nodes) n.ip: n.role};

    Map<String, int> weights = {};
    void addEdge(String x, String y, int bytes) {
      if (!roleOf.containsKey(x) || !roleOf.containsKey(y) || x == y) return;
      String key = x.compareTo(y) < 0 ? '$x|$y' : '$y|$x';
      weights[key] = (weights[key] ?? 0) + (bytes < 1 ? 1 : bytes);
    }

    int start = window.length > topologyEdgeWindow ? window.length - topologyEdgeWindow : 0;
    for (Snapshot snapshot in window.sublist(start)) {
      for (Link link in snapshot.links) {
        String? roleA = endpoints[link.src]?.role;
        String? roleB = endpoints[link.dst]?.role;
        if (roleA == null || roleB == null) continue;
        bool aRemote = roleA == 'remote';
        bool bRemote = roleB == 'remote';
        if (aRemote && bRemote) continue; // two servers: not our network
        if (aRemote != bRemote && gateway != null) {
          String local = aRemote ? link.dst : link.src;
          String remote = aRemote ? link.src : link.dst;
          if (local != gateway) addEdge(local, gateway!, link.bytes);
          addEdge(gateway!, remote, link.bytes);
        } else {
          addEdge(link.src, link.dst, link.bytes);
        }
      }
    }

    List<TopologyEdge> edges = [];
    weights.forEach((key, weight) {
      List<String> parts = key.split('|');
      edges.add(TopologyEdge(a: parts[0], b: parts[1], weight: weight));
    });
    return Topology(nodes: nodes, edges: edges);
  }

  TopologyNode _node(Endpoint e, String role, Set<String> activeNow) {
    return TopologyNode(
      ip: e.ip,
      role: role,
      active: activeNow.contains(e.ip),
      totalBytes: e.totalBytes,
      deviceType: e.deviceType,
      name: e.name,
      mac: e.mac,
    );
  }
}
