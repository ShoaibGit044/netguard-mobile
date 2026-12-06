import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:netguard/models/snapshot.dart';
import 'package:netguard/models/traffic_history.dart';
import 'package:netguard/theme.dart';

// 30 real snapshots made by the Python backend.
List<Snapshot> loadSnapshots() {
  List<dynamic> raw = jsonDecode(File('test/fixtures/sample_snapshots.json').readAsStringSync());
  return [for (var m in raw) Snapshot.fromJson(m as Map<String, dynamic>)];
}

TrafficHistory filledHistory() {
  TrafficHistory history = TrafficHistory();
  for (Snapshot s in loadSnapshots()) {
    history.add(s);
  }
  return history;
}

// Wraps a widget in the app theme, like the real app does.
Widget themed(Widget child, {Brightness brightness = Brightness.dark}) {
  return MaterialApp(
    theme: buildTheme(brightness),
    home: Scaffold(body: child),
  );
}
