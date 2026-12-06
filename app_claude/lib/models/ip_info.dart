// Who owns a public IP address: country and network operator.
// Filled from the free ipwho.is web API (Lecture 16: http + jsonDecode).
class IpInfo {
  final String ip;
  final String country;
  final String countryCode;
  final String city;
  final String isp;
  final String org;
  final int? asn;

  const IpInfo({
    required this.ip,
    this.country = '',
    this.countryCode = '',
    this.city = '',
    this.isp = '',
    this.org = '',
    this.asn,
  });

  // https://ipwho.is/8.8.8.8 ->
  // {"ip":"8.8.8.8","success":true,"country":"United States","country_code":"US","city":"Mountain View",
  //  "connection":{"asn":15169,"org":"Google LLC","isp":"Google LLC","domain":"google.com"}}
  // Returns null when the service says it failed (success:false) or the JSON is not an object.
  static IpInfo? fromIpWhoIs(Object? json) {
    if (json is! Map || json['success'] != true) return null;
    Object? connection = json['connection'];
    Map<dynamic, dynamic> c = connection is Map ? connection : const {};
    String text(Object? v) => v is String ? v : '';
    Object? asn = c['asn'];
    return IpInfo(
      ip: text(json['ip']),
      country: text(json['country']),
      countryCode: text(json['country_code']),
      city: text(json['city']),
      isp: text(c['isp']),
      org: text(c['org']),
      asn: asn is num ? asn.toInt() : null,
    );
  }

  // "Google LLC - Mountain View, United States"
  String get summary {
    String owner = org.isNotEmpty ? org : isp;
    String place = [city, country].where((part) => part.isNotEmpty).join(', ');
    if (owner.isEmpty) return place.isEmpty ? 'Unknown' : place;
    return place.isEmpty ? owner : '$owner - $place';
  }
}

// Private, loopback, link-local and multicast addresses have no public owner,
// so they are never sent to the web service.
bool isPublicIpv4(String ip) {
  List<String> parts = ip.split('.');
  if (parts.length != 4) return false;
  List<int> n = [];
  for (String part in parts) {
    int? value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
    n.add(value);
  }
  if (n[0] == 10 || n[0] == 127 || n[0] == 0 || n[0] >= 224) return false;
  if (n[0] == 172 && n[1] >= 16 && n[1] <= 31) return false;
  if (n[0] == 192 && n[1] == 168) return false;
  if (n[0] == 169 && n[1] == 254) return false;
  if (n[0] == 100 && n[1] >= 64 && n[1] <= 127) return false; // carrier-grade NAT
  return true;
}
