import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/models/pairing.dart';

void main() {
  group('PairingCode.parse', () {
    test('reads the code the backend puts in its QR', () {
      PairingCode? code = PairingCode.parse(
          'netguard://pair?v=1&h=192.168.0.104&p=8765&n=SHOAIB%20PC&alt=192.168.137.1,10.0.0.7');
      expect(code, isNotNull);
      expect(code!.host, '192.168.0.104');
      expect(code.port, 8765);
      expect(code.name, 'SHOAIB PC');
      expect(code.altHosts, ['192.168.137.1', '10.0.0.7']);
      expect(code.allHosts, ['192.168.0.104', '192.168.137.1', '10.0.0.7']);
    });

    test('works without a name or other addresses', () {
      PairingCode? code = PairingCode.parse('netguard://pair?v=1&h=10.0.0.5&p=9000');
      expect(code!.name, '');
      expect(code.altHosts, isEmpty);
    });

    test('drops bad or repeated other addresses', () {
      PairingCode? code = PairingCode.parse('netguard://pair?v=1&h=10.0.0.5&p=9000&alt=10.0.0.5,999.1.1.1,,10.0.0.6');
      expect(code!.altHosts, ['10.0.0.6']);
    });

    test('refuses anything that is not a NetGuard pairing code', () {
      for (String text in [
        '',
        'hello',
        'https://example.com',
        'netguard://other?v=1&h=10.0.0.5&p=8765',
        'netguard://pair?v=2&h=10.0.0.5&p=8765', // future version
        'netguard://pair?v=1&p=8765', // no host
        'netguard://pair?v=1&h=10.0.0.5', // no port
        'netguard://pair?v=1&h=10.0.0.5&p=70000',
        'netguard://pair?v=1&h=300.0.0.5&p=8765',
        'netguard://pair?v=1&h=http://x&p=8765',
      ]) {
        expect(PairingCode.parse(text), isNull, reason: text);
      }
    });
  });

  test('a laptop address never uses the secure tunnel', () {
    // found on a real phone: 192.168.56.1 with "Secure tunnel" on made the app speak https
    expect(isNetworkAddress('192.168.1.6'), isTrue);
    expect(isNetworkAddress(' 10.0.0.2 '), isTrue);
    expect(isNetworkAddress('localhost'), isTrue);
    expect(isNetworkAddress('blue-cat.trycloudflare.com'), isFalse);
  });

  group('form checks', () {
    test('host', () {
      expect(validateHost('192.168.0.104'), isNull);
      expect(validateHost(' 10.0.0.1 '), isNull);
      expect(validateHost('my-laptop.local'), isNull);
      expect(validateHost('demo.trycloudflare.com'), isNull);
      expect(validateHost(''), isNotNull);
      expect(validateHost(null), isNotNull);
      expect(validateHost('192.168.0'), isNotNull);
      expect(validateHost('192.168.0.256'), isNotNull);
      expect(validateHost('http://192.168.0.1'), isNotNull);
      expect(validateHost('192.168.0.1/ws'), isNotNull);
      expect(validateHost('bad host'), isNotNull);
      expect(validateHost('-bad-.com'), isNotNull);
    });

    test('port', () {
      expect(validatePort('8765'), isNull);
      expect(validatePort('1'), isNull);
      expect(validatePort('65535'), isNull);
      expect(validatePort('0'), isNotNull);
      expect(validatePort('65536'), isNotNull);
      expect(validatePort('abc'), isNotNull);
      expect(validatePort(''), isNotNull);
      expect(validatePort('', allowEmpty: true), isNull);
    });
  });
}
