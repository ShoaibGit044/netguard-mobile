import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/ip_info.dart';

void main() {
  test('reads an ipwho.is answer', () {
    IpInfo? info = IpInfo.fromIpWhoIs({
      'ip': '8.8.8.8',
      'success': true,
      'country': 'United States',
      'country_code': 'US',
      'city': 'Mountain View',
      'connection': {'asn': 15169, 'org': 'Google LLC', 'isp': 'Google LLC', 'domain': 'google.com'},
    });
    expect(info!.org, 'Google LLC');
    expect(info.asn, 15169);
    expect(info.countryCode, 'US');
    expect(info.summary, 'Google LLC - Mountain View, United States');
  });

  test('a failed or strange answer gives null or safe defaults', () {
    expect(IpInfo.fromIpWhoIs({'success': false, 'message': 'Reserved range'}), isNull);
    expect(IpInfo.fromIpWhoIs('nope'), isNull);
    expect(IpInfo.fromIpWhoIs(null), isNull);
    IpInfo? bare = IpInfo.fromIpWhoIs({'success': true, 'connection': 'x', 'country': 7});
    expect(bare!.country, '');
    expect(bare.asn, isNull);
    expect(bare.summary, 'Unknown');
    expect(const IpInfo(ip: '1.1.1.1', isp: 'Cloudflare').summary, 'Cloudflare');
    expect(const IpInfo(ip: '1.1.1.1', country: 'Australia').summary, 'Australia');
  });

  test('only public IPv4 addresses are looked up', () {
    for (String ip in ['8.8.8.8', '1.1.1.1', '142.250.1.1', '172.32.0.1', '100.128.0.1']) {
      expect(isPublicIpv4(ip), isTrue, reason: ip);
    }
    for (String ip in ['10.0.0.1', '192.168.0.104', '172.16.5.5', '172.31.255.255', '127.0.0.1',
        '169.254.1.1', '224.0.0.251', '239.255.255.250', '255.255.255.255', '0.0.0.0', '100.64.0.1',
        'fe80::1', 'abc', '1.2.3', '1.2.3.400']) {
      expect(isPublicIpv4(ip), isFalse, reason: ip);
    }
  });
}
