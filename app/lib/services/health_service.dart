import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/app_settings.dart';
import '../utils/formatters.dart';

class HealthResult {
  final bool ok;
  final String message;
  final String? backendId; // version 2.3 backends say which Firebase record they are

  const HealthResult({required this.ok, required this.message, this.backendId});
}

// The "Test Connection" button: calls GET /health with the Firebase token.
class HealthService {
  // [timeout] is shorter when the app tries several suggested addresses at once.
  Future<HealthResult> check(AppSettings settings, String token,
      {Duration timeout = const Duration(seconds: 6)}) async {
    Uri address = settings.healthUri(token);
    try {
      http.Response response = await http.get(address).timeout(timeout);

      if (response.statusCode == 200) {
        Object? body = jsonDecode(response.body);
        if (body is Map && body['status'] == 'ok') {
          Object? access = body['access'];
          return HealthResult(
            ok: true,
            message: 'Connected. Source: ${body['source']}, '
                'interval: ${body['interval_sec']}s.',
            backendId: access is Map ? access['backend_id']?.toString() : null,
          );
        }
        return const HealthResult(ok: false, message: 'Reached a server, but it is not NetGuard.');
      }
      if (response.statusCode == 401) {
        return const HealthResult(ok: false, message: 'The server refused your login token (401).');
      }
      if (response.statusCode == 403) {
        return const HealthResult(ok: false, message: 'The backend has the local network switched off (403).');
      }
      return HealthResult(ok: false, message: 'Server answered with status ${response.statusCode}.');
    } on TimeoutException {
      return HealthResult(
          ok: false,
          message: 'No answer after ${timeout.inSeconds} seconds. Check the address and that the backend is running.');
    } on FormatException {
      return const HealthResult(ok: false, message: 'The server sent an unexpected answer.');
    } catch (error) {
      return HealthResult(ok: false, message: friendlyNetworkError(error));
    }
  }
}
