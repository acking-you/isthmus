/// JSON readers the models share. Each one is tolerant: a value of the
/// wrong type reads as the fallback, never as an error.
library;

/// A JSON object, or an empty one when [value] is anything else.
Map<String, Object?> jsonMap(Object? value) =>
    value is Map ? value.cast<String, Object?>() : const <String, Object?>{};

/// A JSON array, or an empty one when [value] is anything else.
List<Object?> jsonList(Object? value) =>
    value is List ? value.cast<Object?>() : const <Object?>[];

String jsonString(Object? value, [String fallback = '']) =>
    value is String ? value : fallback;

bool jsonBool(Object? value, bool fallback) => value is bool ? value : fallback;

int jsonInt(Object? value, int fallback) =>
    value is num ? value.toInt() : fallback;

/// A deep copy of a decoded JSON value, so an edit never reaches the map the
/// previous [Settings] still holds.
Object? jsonCopy(Object? value) => switch (value) {
  Map() => <String, Object?>{
    for (final MapEntry(:key, :value) in value.entries) '$key': jsonCopy(value),
  },
  List() => [for (final item in value) jsonCopy(item)],
  _ => value,
};

/// Whether two decoded JSON values are equal, member by member.
bool jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      if (!b.containsKey(key) || !jsonEquals(value, b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
