import '../utils/json_read.dart';

// Intrusion detection (IDS) data from the backend (see docs/api_contract.md).
// Everything is optional: an older backend sends none of it, and then the app
// simply shows that this backend has no IDS.

// Severities from least to most serious.
const List<String> idsSeverities = ['info', 'low', 'medium', 'high'];

// Plain words for the rule names the backend sends.
const Map<String, String> idsRuleNames = {
  'port_scan': 'Port scan',
  'host_sweep': 'Host sweep',
  'syn_flood': 'SYN flood',
  'icmp_flood': 'ICMP flood',
  'arp_spoof': 'ARP spoofing',
  'new_device': 'New device',
  'sql_injection': 'SQL injection',
  'command_injection': 'Command injection',
  'directory_traversal': 'Directory traversal',
  'scanner_user_agent': 'Attack tool (user agent)',
  'http_basic_auth_cleartext': 'Password in clear text',
  'eicar_test_file': 'EICAR test file',
  'traffic_anomaly': 'Unusual traffic',
};

// What each layer looks at, for the details sheet and the empty state.
const Map<String, String> idsLayerNames = {
  'rules': 'Header rules',
  'signature': 'Payload signatures',
  'anomaly': 'Anomaly score',
};

const Map<String, String> idsLayerHelp = {
  'rules': 'Looks at addresses, ports and flags of every packet (works for HTTPS too).',
  'signature': 'Looks for known attack text inside unencrypted traffic (HTTP, DNS, FTP, Telnet).',
  'anomaly': 'Learns what your normal traffic looks like and notices when it changes a lot.',
};

// One alert. It never contains packet contents.
class IdsAlert {
  final int id;
  final double ts; // seconds since 1970 on the backend
  final String layer; // rules | signature | anomaly
  final String severity; // info | low | medium | high
  final String rule;
  final String description;
  final String? src;
  final String? dst;
  final int? sport;
  final int? dport;
  final String? proto;
  final bool simulated; // made from fake traffic

  const IdsAlert({
    required this.id,
    required this.ts,
    required this.layer,
    required this.severity,
    required this.rule,
    this.description = '',
    this.src,
    this.dst,
    this.sport,
    this.dport,
    this.proto,
    this.simulated = false,
  });

  factory IdsAlert.fromJson(Map<String, dynamic> json) {
    String severity = readString(json['severity'], 'info');
    return IdsAlert(
      id: readInt(json['id']),
      ts: readDouble(json['ts']),
      layer: readString(json['layer'], 'rules'),
      severity: idsSeverities.contains(severity) ? severity : 'info',
      rule: readString(json['rule']),
      description: readString(json['description']),
      src: _optionalString(json['src']),
      dst: _optionalString(json['dst']),
      sport: json['sport'] is num ? readInt(json['sport']) : null,
      dport: json['dport'] is num ? readInt(json['dport']) : null,
      proto: _optionalString(json['proto']),
      // only an explicit true counts: a missing field is not "simulated"
      simulated: json['simulated'] == true,
    );
  }

  String get ruleName => idsRuleNames[rule] ?? rule.replaceAll('_', ' ');
  String get layerName => idsLayerNames[layer] ?? layer;
  int get severityRank => idsSeverities.indexOf(severity);
  bool get isHigh => severity == 'high';

  // "192.168.1.66 -> 192.168.1.29:8000", or "" for an anomaly (no addresses)
  String get route {
    String from = src ?? '';
    String to = dst == null ? '' : (dport == null ? dst! : '$dst:$dport');
    if (from.isEmpty && to.isEmpty) return '';
    if (to.isEmpty) return from;
    if (from.isEmpty) return '-> $to';
    return '$from -> $to';
  }

  static List<IdsAlert> listFromJson(Object? data) {
    List<IdsAlert> result = [];
    if (data is List) {
      for (Object? item in data) {
        if (item is Map<String, dynamic>) result.add(IdsAlert.fromJson(item));
      }
    }
    return result;
  }
}

// Which engine one layer uses, and whether it is active, limited or off.
class IdsLayerCapability {
  final String? engine;
  final String status; // active | limited | off
  final String? reason;

  const IdsLayerCapability({this.engine, this.status = 'off', this.reason});

  factory IdsLayerCapability.fromJson(Object? json) {
    if (json is! Map) return const IdsLayerCapability(reason: 'not reported');
    return IdsLayerCapability(
      engine: _optionalString(json['engine']),
      status: readString(json['status'], 'off'),
      reason: _optionalString(json['reason']),
    );
  }

  // "yara-x" -> "yara-x", "builtin" -> "built-in"
  String get engineLabel => engine == null ? '-' : (engine == 'builtin' ? 'built-in' : engine!);
}

// From the hello message: what this backend's IDS can do.
class IdsCapabilities {
  final bool enabled;
  final IdsLayerCapability rules;
  final IdsLayerCapability signature;
  final IdsLayerCapability anomaly;

  const IdsCapabilities({
    required this.enabled,
    required this.rules,
    required this.signature,
    required this.anomaly,
  });

  // null when the backend did not send any (an older backend without IDS).
  static IdsCapabilities? fromJson(Object? json) {
    if (json is! Map) return null;
    return IdsCapabilities(
      enabled: json['enabled'] == true,
      rules: IdsLayerCapability.fromJson(json['rules']),
      signature: IdsLayerCapability.fromJson(json['signature']),
      anomaly: IdsLayerCapability.fromJson(json['anomaly']),
    );
  }

  Map<String, IdsLayerCapability> get layers => {'rules': rules, 'signature': signature, 'anomaly': anomaly};
}

// The `ids` object of one snapshot.
class IdsState {
  final bool enabled;
  final Map<String, String> layers; // layer -> active | limited | off
  final String status; // off | warming_up | active
  final int warmupProgress;
  final int warmupTarget;
  final double? anomalyScore; // 0..1, null while learning
  final bool isAnomaly;
  final String? topReason;
  final List<IdsAlert> newAlerts;
  final int alertCount;
  final int highAlertCount;

  const IdsState({
    this.enabled = false,
    this.layers = const {},
    this.status = 'off',
    this.warmupProgress = 0,
    this.warmupTarget = 0,
    this.anomalyScore,
    this.isAnomaly = false,
    this.topReason,
    this.newAlerts = const [],
    this.alertCount = 0,
    this.highAlertCount = 0,
  });

  // null when the snapshot has no `ids` object (older backend).
  static IdsState? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    Map<String, String> layers = {};
    Object? layerData = json['layers'];
    if (layerData is Map) {
      layerData.forEach((key, value) => layers[key.toString()] = value.toString());
    }
    return IdsState(
      enabled: json['enabled'] == true,
      layers: layers,
      status: readString(json['status'], 'off'),
      warmupProgress: readInt(json['warmup_progress']),
      warmupTarget: readInt(json['warmup_target']),
      anomalyScore: json['anomaly_score'] is num ? readDouble(json['anomaly_score']) : null,
      isAnomaly: json['is_anomaly'] == true,
      topReason: _optionalString(json['top_reason']),
      newAlerts: IdsAlert.listFromJson(json['new_alerts']),
      alertCount: readInt(json['alert_count']),
      highAlertCount: readInt(json['high_alert_count']),
    );
  }

  bool get learning => status == 'warming_up';
}

String? _optionalString(Object? value) {
  if (value == null) return null;
  String text = value.toString();
  return text.isEmpty ? null : text;
}
