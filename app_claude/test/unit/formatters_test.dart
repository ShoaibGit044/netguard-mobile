import 'package:flutter_test/flutter_test.dart';
import 'package:netguard/utils/formatters.dart';

void main() {
  test('durations', () {
    expect(formatDuration(const Duration(seconds: 0)), '0 s');
    expect(formatDuration(const Duration(seconds: 59)), '59 s');
    expect(formatDuration(const Duration(seconds: 60)), '1 min');
    expect(formatDuration(const Duration(seconds: 75)), '1 min 15 s');
    expect(formatDuration(const Duration(hours: 1)), '1 h');
    expect(formatDuration(const Duration(hours: 1, minutes: 1, seconds: 40)), '1 h 1 min');
    expect(formatDuration(const Duration(seconds: -5)), '0 s');
  });

  test('dates and default session names', () {
    expect(formatDateTime(DateTime(2026, 12, 6, 14, 5)), '6 Dec 2026, 14:05');
    expect(formatDateTime(DateTime(2027, 1, 1, 0, 0)), '1 Jan 2027, 00:00');
    expect(defaultSessionName(DateTime(2026, 12, 6, 9, 7)), 'Session 6 Dec 09:07');
  });
}
