import 'package:geolocator/geolocator.dart';

import '../models/session.dart';

// Where a session was recorded (Lecture 19: GPS with geolocator).
class LocationService {
  // Asks for permission when needed. Throws a [LocationProblem] with a plain message.
  Future<SessionLocation> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationProblem('Location is turned off. Turn on GPS/location and try again.');
    }
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw const LocationProblem('Location permission was refused, so the session is saved without a place.');
    }
    if (permission == LocationPermission.deniedForever) {
      throw const LocationProblem('Location is blocked for NetGuard. Allow it in the phone settings.');
    }
    Position position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 15),
      ),
    );
    return SessionLocation.rounded(position.latitude, position.longitude, position.accuracy);
  }
}

class LocationProblem implements Exception {
  final String message;

  const LocationProblem(this.message);

  @override
  String toString() => message;
}
