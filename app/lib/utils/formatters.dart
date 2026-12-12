// Small helpers that turn numbers into readable text.

// 320 -> "320 Kbps",  2500 -> "2.50 Mbps"
String formatRate(double kbps) {
  if (kbps >= 1000) return '${(kbps / 1000).toStringAsFixed(2)} Mbps';
  return '${kbps.toStringAsFixed(kbps >= 100 ? 0 : 1)} Kbps';
}

// 1536 -> "1.5 KB"
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

// 0.5 -> "0.5s",  2 -> "2s"
String formatInterval(double seconds) {
  if (seconds == seconds.roundToDouble()) return '${seconds.toInt()}s';
  return '${seconds}s';
}

// Shortens a long text so it fits in a table cell.
String shorten(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength - 1)}…';
}

// Turns a network exception into a short message. The Firebase token is part of the
// address in the error text, so it is removed (a token must never show on screen).
String friendlyNetworkError(Object error) {
  String text = error.toString();
  text = text.replaceAll(RegExp(r'token=[^&\s,)]+'), 'token=...');
  if (text.contains('Connection refused') || text.contains('errno = 111')) {
    return 'Connection refused. The address was reached but nothing is listening on that port. '
        'Start the backend (python main.py --host 0.0.0.0) and check the host and port.';
  }
  if (text.contains('timed out') || text.contains('TimeoutException')) {
    return 'No answer. Check that phone and PC are on the same Wi-Fi and the firewall allows port 8765.';
  }
  if (text.contains('Network is unreachable') || text.contains('No route to host')) {
    return 'No route to that address. Check the IP address and the Wi-Fi connection.';
  }
  return 'Could not connect: $text';
}

// 75 s -> "1 min 15 s", 3700 s -> "1 h 1 min"
String formatDuration(Duration d) {
  int seconds = d.inSeconds;
  if (seconds < 0) seconds = 0;
  if (seconds < 60) return '$seconds s';
  int minutes = seconds ~/ 60;
  if (minutes < 60) {
    int rest = seconds % 60;
    return rest == 0 ? '$minutes min' : '$minutes min $rest s';
  }
  int hours = minutes ~/ 60;
  int restMinutes = minutes % 60;
  return restMinutes == 0 ? '$hours h' : '$hours h $restMinutes min';
}

const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// 2026-12-06 14:05 -> "6 Dec 2026, 14:05"
String formatDateTime(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.day} ${_months[t.month - 1]} ${t.year}, ${two(t.hour)}:${two(t.minute)}';
}

// The name suggested in the Save session dialog: "Session 6 Dec 14:05"
String defaultSessionName(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Session ${t.day} ${_months[t.month - 1]} ${two(t.hour)}:${two(t.minute)}';
}
