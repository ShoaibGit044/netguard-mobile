import 'dart:io';

// Android (and desktop): every IPv4 address of this device except 127.0.0.1.
Future<List<String>?> deviceIpv4Addresses() async {
  try {
    List<NetworkInterface> cards =
        await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    return [
      for (NetworkInterface card in cards)
        for (InternetAddress address in card.addresses) address.address,
    ];
  } catch (error) {
    return null; // unknown: let /health decide
  }
}
