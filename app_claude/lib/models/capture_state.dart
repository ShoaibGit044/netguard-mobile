import '../utils/json_read.dart';

// What the backend is doing right now: capturing or not, and with which filter.
// (The backend sends this in "hello" and "capture_state" messages.)
class CaptureState {
  final bool enabled;
  final String src;
  final String dst;
  final String proto;

  const CaptureState({this.enabled = true, this.src = '', this.dst = '', this.proto = ''});

  bool get filterActive => src.isNotEmpty || dst.isNotEmpty || proto.isNotEmpty;

  factory CaptureState.fromJson(Object? data) {
    if (data is! Map) return const CaptureState();
    Object? filter = data['filter'];
    Map<dynamic, dynamic> f = filter is Map ? filter : const {};
    return CaptureState(
      enabled: data['enabled'] != false,
      src: readString(f['src']),
      dst: readString(f['dst']),
      proto: readString(f['proto']),
    );
  }
}
