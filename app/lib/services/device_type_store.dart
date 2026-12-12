import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/device_types.dart';

// Remembers the device types the user chose by hand (ip -> type), because the
// backend can only guess. The choice is saved on this phone only.
class DeviceTypeStore extends ChangeNotifier {
  static const String storageKey = 'device_type_overrides';

  Map<String, String> _overrides = {};

  Future<void> load() async {
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      String? text = prefs.getString(storageKey);
      if (text == null) return;
      Object? decoded = jsonDecode(text);
      if (decoded is! Map) return;
      Map<String, String> loaded = {};
      decoded.forEach((key, value) {
        if (value is String && deviceTypes.containsKey(value)) loaded[key.toString()] = value;
      });
      _overrides = loaded;
    } catch (e) {
      // Nothing saved or unreadable: start with the backend's guesses.
    }
  }

  // The type to show: the user's choice, or the backend's guess.
  String typeFor(String ip, String guessed) => _overrides[ip] ?? guessed;

  bool hasOverride(String ip) => _overrides.containsKey(ip);

  int get count => _overrides.length;

  // Settings -> "Forget device types I set": back to the backend's guesses.
  Future<void> clearAll() async {
    _overrides = {};
    notifyListeners();
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(storageKey);
    } catch (e) {
      // nothing saved yet
    }
  }

  // Pass null to go back to the backend's guess.
  Future<void> setType(String ip, String? type) async {
    if (type == null) {
      _overrides.remove(ip);
    } else if (deviceTypes.containsKey(type)) {
      _overrides[ip] = type;
    } else {
      return;
    }
    notifyListeners();
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, jsonEncode(_overrides));
    } catch (e) {
      // The choice still works until the app closes.
    }
  }
}
