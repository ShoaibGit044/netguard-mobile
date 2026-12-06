import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/app_settings.dart';
import '../utils/formatters.dart';

class HealthResult {
  final bool ok;
  final String message;

  const HealthResult({required this.ok, required this.message});
}

// The "Test Connection" button: calls GET /health with the Firebase token.
class HealthService {
  Future<HealthResult> check(AppSettings settings, String token) async {
    Uri address = settings.healthUri(token);
    try {
      http.Response response = await http.get(address).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        Object? body = jsonDecode(response.body);
        if (body is Map && body['status'] == 'ok') {
          return HealthResult(
            ok: true,
            message: 'Connected. Source: ${body['source']}, '
                'interval: ${body['interval_sec']}s.',
          );
        }
        return const HealthResult(ok: false, message: 'Reached a server, but it is not NetGuard.');
      }
      if (response.statusCode == 401) {
        return const HealthResult(ok: false, message: 'The server refused your login token (401).');
      }
      return HealthResult(ok: false, message: 'Server answered with status ${response.statusCode}.');
    } on TimeoutException {
      return const HealthResult(ok: false, message: 'No answer after 6 seconds. Check the address and that the backend is running.');
    } on FormatException {
      return const HealthResult(ok: false, message: 'The server sent an unexpected answer.');
    } catch (error) {
      return HealthResult(ok: false, message: friendlyNetworkError(error));
    }
  }
}
