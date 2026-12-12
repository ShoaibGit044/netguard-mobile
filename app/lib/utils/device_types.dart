import 'package:flutter/material.dart';

// The kinds of device the topology map can show. The backend only guesses
// (see backend/devices.py), so the user can change the type by hand.
class DeviceTypeInfo {
  final String label;
  final IconData icon;

  const DeviceTypeInfo(this.label, this.icon);
}

const Map<String, DeviceTypeInfo> deviceTypes = {
  'router': DeviceTypeInfo('Router', Icons.router),
  'phone': DeviceTypeInfo('Phone / tablet', Icons.smartphone),
  'computer': DeviceTypeInfo('Computer', Icons.laptop),
  'tv': DeviceTypeInfo('Smart TV', Icons.tv),
  'printer': DeviceTypeInfo('Printer', Icons.print),
  'iot': DeviceTypeInfo('IoT device', Icons.memory),
  'virtual': DeviceTypeInfo('Virtual machine', Icons.layers),
  'raspberry-pi': DeviceTypeInfo('Raspberry Pi', Icons.developer_board),
  'dns': DeviceTypeInfo('DNS server', Icons.dns),
  'server': DeviceTypeInfo('Internet server', Icons.public),
  'device': DeviceTypeInfo('Unknown device', Icons.devices_other),
};

DeviceTypeInfo deviceTypeInfo(String type) =>
    deviceTypes[type] ?? deviceTypes['device']!;

// Size of a node on the topology map, by device type: big network equipment and
// servers are drawn larger than phones and tiny IoT boards, so the map shows at a
// glance what kind of device each node is. The gateway is always the biggest.
const Map<String, double> _nodeRadius = {
  'router': 22,
  'server': 17,
  'dns': 16,
  'computer': 17,
  'tv': 16,
  'virtual': 15,
  'printer': 14,
  'raspberry-pi': 13,
  'phone': 13,
  'device': 13,
  'iot': 11,
};

double nodeRadius(String type, String role) {
  if (role == 'gateway') return 22;
  return _nodeRadius[type] ?? 13;
}
