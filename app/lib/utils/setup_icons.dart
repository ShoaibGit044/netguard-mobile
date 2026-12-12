import 'package:flutter/material.dart';

import '../models/app_settings.dart';

IconData setupIcon(RunSetup setup) {
  switch (setup) {
    case RunSetup.rootedPhone:
      return Icons.phone_android;
    case RunSetup.laptopWifi:
      return Icons.laptop_chromebook;
    case RunSetup.laptopBrowser:
      return Icons.web;
  }
}
