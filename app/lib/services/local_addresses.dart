// This device's own IPv4 addresses, used to check whether a backend's local address
// is on the same network before trying it. The browser cannot read them, so on the
// web the answer is null and only asking the backend (/health) can tell.
import 'local_addresses_stub.dart' if (dart.library.io) 'local_addresses_io.dart' as impl;

Future<List<String>?> deviceIpv4Addresses() => impl.deviceIpv4Addresses();
