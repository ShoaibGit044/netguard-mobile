import 'package:flutter/material.dart';

// One fixed colour per protocol, so a protocol looks the same in every chart.
const Map<String, Color> protocolColors = {
  'TCP': Color(0xFF4FC3F7),
  'UDP': Color(0xFFBA68C8),
  'DNS': Color(0xFFFFB74D),
  'HTTP': Color(0xFF81C784),
  'HTTPS': Color(0xFF26A69A),
  'ICMP': Color(0xFFE57373),
  'OTHER': Color(0xFF90A4AE),
};

// Colours for devices in the breakdown chart (the n-th device gets the n-th colour).
const List<Color> deviceColors = [
  Color(0xFF4FC3F7),
  Color(0xFFFFB74D),
  Color(0xFF81C784),
  Color(0xFFBA68C8),
  Color(0xFFE57373),
  Color(0xFF90A4AE),
];

Color colorForProtocol(String name) => protocolColors[name] ?? const Color(0xFF90A4AE);

Color colorForDevice(int index) => deviceColors[index % deviceColors.length];

// Node colours of the topology map.
Color colorForRole(String role) {
  switch (role) {
    case 'gateway':
      return const Color(0xFFFFB74D);
    case 'local':
      return const Color(0xFF4FC3F7);
    default:
      return const Color(0xFFBA68C8);
  }
}
