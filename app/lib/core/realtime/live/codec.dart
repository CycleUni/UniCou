/// JSON readers shared by the live models and reducers: tolerant of missing / wrongly typed fields.
int liveInt(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
int? liveIntOrNull(Object? v) => v is num ? v.toInt() : null;
Map<String, int> liveCounts(Object? v) => v is Map ? {for (final e in v.entries) '${e.key}': liveInt(e.value)} : const {};
Map<String, dynamic> liveMap(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};
