import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/ip_info.dart';

// Looks up the owner and country of public IP addresses (Lecture 16: http + JSON).
// Answers are kept in memory, so each address is asked for once per app run.
class IpInfoService {
  final http.Client _client;
  final Map<String, Future<IpInfo?>> _cache = {};

  IpInfoService({http.Client? client}) : _client = client ?? http.Client();

  // Returns null for private addresses, when offline, or when the service refuses.
  Future<IpInfo?> lookup(String ip) {
    if (!isPublicIpv4(ip)) return Future.value(null);
    return _cache.putIfAbsent(ip, () => _fetch(ip));
  }

  Future<IpInfo?> _fetch(String ip) async {
    try {
      http.Response response = await _client
          .get(Uri.https('ipwho.is', '/$ip'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return _forget(ip);
      IpInfo? info = IpInfo.fromIpWhoIs(jsonDecode(response.body));
      return info ?? _forget(ip);
    } catch (e) {
      return _forget(ip); // offline or timeout: try again next time
    }
  }

  IpInfo? _forget(String ip) {
    _cache.remove(ip);
    return null;
  }
}
