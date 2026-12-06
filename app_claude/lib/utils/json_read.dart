// Safe readers for JSON values. A wrong type gives the fallback instead of a crash.

int readInt(Object? value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

double readDouble(Object? value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

String readString(Object? value, [String fallback = '']) =>
    value == null ? fallback : value.toString();
